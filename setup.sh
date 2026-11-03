#!/usr/bin/env bash
# Builds the SupoClip images on TrueNAS SCALE and renders the "Install via YAML" config.
# Safe to re-run: secrets are generated once and kept in <dir>/secrets.env.
set -euo pipefail

usage() {
  cat <<EOF
Usage: sudo bash setup.sh --ip <NAS_LAN_IP> --dir <APP_DIR> [options]

  --ip IP              LAN IP (or hostname) your browser uses to reach the NAS, e.g. 192.168.1.50
  --dir DIR            Dataset folder holding src/ (the git clone), e.g. /mnt/tank/apps/supoclip
  --model NAME         Ollama model, without the "ollama:" prefix   (default: gpt-oss:20b)
  --whisper SIZE       tiny|base|small|medium|large|large-v3        (default: medium)
  --ollama-port N      API port of the TrueNAS Ollama app           (default: 30068)
  --frontend-port N    Web UI port                                  (default: 3107)
  --backend-port N     API port, also used by the browser           (default: 8000)
  --gpu                Build the backend with CUDA PyTorch (NVIDIA) instead of CPU-only
  --skip-build         Only re-render supoclip.yaml
EOF
  exit 1
}

die() { echo "error: $*" >&2; exit 1; }

NAS_IP="" APP_DIR="" OLLAMA_MODEL="gpt-oss:20b" WHISPER_MODEL="medium"
OLLAMA_PORT=30068 FRONTEND_PORT=3107 BACKEND_PORT=8000 CPU_ONLY=true SKIP_BUILD=false

while [ $# -gt 0 ]; do
  case "$1" in
    --ip) NAS_IP="$2"; shift 2 ;;
    --dir) APP_DIR="${2%/}"; shift 2 ;;
    --model) OLLAMA_MODEL="${2#ollama:}"; shift 2 ;;
    --whisper) WHISPER_MODEL="$2"; shift 2 ;;
    --ollama-port) OLLAMA_PORT="$2"; shift 2 ;;
    --frontend-port) FRONTEND_PORT="$2"; shift 2 ;;
    --backend-port) BACKEND_PORT="$2"; shift 2 ;;
    --gpu) CPU_ONLY=false; shift ;;
    --skip-build) SKIP_BUILD=true; shift ;;
    *) usage ;;
  esac
done

[ -n "$NAS_IP" ] && [ -n "$APP_DIR" ] || usage
[ "$(id -u)" -eq 0 ] || die "run as root (sudo -i first)"
SRC="$APP_DIR/src"
KIT="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$KIT/supoclip.yaml.template"
[ -f "$SRC/docker-compose.yml" ] || die "$SRC is not a SupoClip clone (git clone it there first)"
[ -f "$TEMPLATE" ] || die "missing $TEMPLATE"

echo "==> Creating data folders under $APP_DIR/data"
mkdir -p "$APP_DIR"/data/{postgres,redis,uploads,clips,whisper-cache,youtube}
chmod 700 "$APP_DIR/data/youtube"   # cookies.txt there is a signed-in YouTube session
# Files on an ACL dataset come out 770 root:root, and the images copy them as they are. Then
# Postgres (uid 70) can't read init.sql ("Permission denied" during initdb) and Next.js (uid
# 1001) can't list public/ ("EACCES: scandir '/app/public/blog'"). Rerun after every git pull.
chmod -R a+rX "$SRC"

SECRETS="$APP_DIR/secrets.env"
if [ ! -f "$SECRETS" ]; then
  echo "==> Generating secrets in $SECRETS"
  # Hex only: these end up inside URLs and sed replacements.
  umask 077
  cat > "$SECRETS" <<EOF
DB_PASSWORD=$(openssl rand -hex 24)
BETTER_AUTH_SECRET=$(openssl rand -hex 32)
BACKEND_AUTH_SECRET=$(openssl rand -hex 32)
APP_SETTINGS_ENCRYPTION_KEY=$(openssl rand -hex 32)
EOF
fi
# shellcheck disable=SC1090
. "$SECRETS"

if [ "$SKIP_BUILD" = false ]; then
  # The frontend Dockerfile needs BuildKit (RUN --mount). If this TrueNAS has no buildx
  # plugin, run the docker:cli image (which ships buildx) against the host daemon.
  if docker buildx version >/dev/null 2>&1; then
    DOCKER=(docker)
  else
    echo "==> No buildx on the host; building through the docker:27-cli container"
    DOCKER=(docker run --rm -i -v /var/run/docker.sock:/var/run/docker.sock -v "$SRC:$SRC" -w "$SRC" docker:27-cli docker)
  fi

  # Docker's overlay storage on ZFS answers EAGAIN when uv or pnpm reflink files out of their
  # caches ("Failed to clone ... Resource temporarily unavailable (os error 11)"). Each
  # Dockerfile goes in through stdin with an ENV after its first FROM that makes them copy
  # instead, so the git checkout stays untouched.
  with_env() { awk -v line="$1" '{print} /^FROM / && !done {print line; done=1}' "$2"; }

  # Each patch in patches/<image>/ runs inside the image right after the source is copied in.
  # The fork (MCristoni/supoclip) carries its fixes in code, so these folders are usually
  # absent; the hook stays for a quick fix on top of a plain upstream checkout.
  # Usage: with_patches <line prefix that copies the source> <interpreter> <patch dir>
  with_patches() {
    local line f
    while IFS= read -r line; do
      printf '%s\n' "$line"
      case "$line" in
        "$1"*)
          for f in "$3"/*; do
            [ -f "$f" ] || continue
            printf "RUN %s - <<'PATCH'\n" "$2"; cat "$f"; printf 'PATCH\n'
          done ;;
      esac
    done
  }

  echo "==> Building supoclip-backend:local (BACKEND_CPU_ONLY=$CPU_ONLY)"
  with_env "ENV UV_LINK_MODE=copy" "$SRC/backend/Dockerfile" \
    | with_patches "COPY src/" python3 "$KIT/patches/backend" \
    | "${DOCKER[@]}" build -t supoclip-backend:local \
    -f - \
    --build-arg BACKEND_CPU_ONLY="$CPU_ONLY" \
    "$SRC/backend"

  # NEXT_PUBLIC_* values are baked into the frontend bundle at build time.
  echo "==> Building supoclip-frontend:local"
  with_env "ENV npm_config_package_import_method=copy" "$SRC/frontend/Dockerfile" \
    | with_patches "COPY frontend/ ." node "$KIT/patches/frontend" \
    | "${DOCKER[@]}" build -t supoclip-frontend:local \
    -f - --target runner \
    --build-arg NEXT_PUBLIC_API_URL="http://$NAS_IP:$BACKEND_PORT" \
    --build-arg NEXT_PUBLIC_APP_URL="http://$NAS_IP:$FRONTEND_PORT" \
    --build-arg NEXT_PUBLIC_SELF_HOST=true \
    "$SRC"
fi

OUT="$APP_DIR/supoclip.yaml"
echo "==> Writing $OUT"
umask 077
sed -e "s|__NAS_IP__|$NAS_IP|g" \
    -e "s|__APP_DIR__|$APP_DIR|g" \
    -e "s|__OLLAMA_MODEL__|$OLLAMA_MODEL|g" \
    -e "s|__WHISPER_MODEL__|$WHISPER_MODEL|g" \
    -e "s|__OLLAMA_PORT__|$OLLAMA_PORT|g" \
    -e "s|__FRONTEND_PORT__|$FRONTEND_PORT|g" \
    -e "s|__BACKEND_PORT__|$BACKEND_PORT|g" \
    -e "s|__DB_PASSWORD__|$DB_PASSWORD|g" \
    -e "s|__BETTER_AUTH_SECRET__|$BETTER_AUTH_SECRET|g" \
    -e "s|__BACKEND_AUTH_SECRET__|$BACKEND_AUTH_SECRET|g" \
    -e "s|__APP_SETTINGS_ENCRYPTION_KEY__|$APP_SETTINGS_ENCRYPTION_KEY|g" \
    "$TEMPLATE" > "$OUT"
grep -q '__[A-Z_]*__' "$OUT" && die "unfilled placeholder left in $OUT"

cat <<EOF

Done. Next:
  1. Apps > Discover Apps > ⋮ > Install via YAML, name it "supoclip",
     and paste the contents of:  cat "$OUT"
  2. Pull the model into the ollama-gpu app (skip if already done):
       docker exec ollama-gpu ollama pull $OLLAMA_MODEL
  3. Open http://$NAS_IP:$FRONTEND_PORT and create an account.
EOF
