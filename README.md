# SupoClip no TrueNAS SCALE 25.04 (Fangtooth), 100% local

Kit para rodar o [SupoClip](https://github.com/FujiwaraChoki/supoclip) no NAS sem nenhuma chave de
API: o Whisper transcreve dentro do worker do SupoClip e o Ollama, na GTX 1060, escolhe os clipes.
Segue a seção "fully local" do [guia oficial](https://www.supoclip.com/blog/self-host-supoclip-docker#local),
adaptada ao TrueNAS.

O código vem do fork privado [MCristoni/supoclip](https://github.com/MCristoni/supoclip), branch
`truenas`: o SupoClip original mais as correções e os recursos de editor descritos em
[`docs/fork.md`](docs/fork.md).

| Arquivo | Para quê |
|---|---|
| [`setup.sh`](setup.sh) | Gera os segredos, cria as pastas de dados, faz o build das imagens e gera o `supoclip.yaml` |
| [`docs/fork.md`](docs/fork.md) | O que o fork muda no SupoClip (correções e recursos do editor) e como trazer atualizações do original |
| [`supoclip.yaml.template`](supoclip.yaml.template) | Os 6 containers do SupoClip, com marcadores que o `setup.sh` preenche |
| [`ollama.yaml`](ollama.yaml) | App customizado do Ollama 0.9.6 com a GPU |
| [`docs/ollama-gtx1060.md`](docs/ollama-gtx1060.md) | Por que o Ollama está fixo na 0.9.6 e tudo o que foi testado com a GPU |
| [`docs/syncthing-nas.md`](docs/syncthing-nas.md) | Como o `P:\` sincroniza com o NAS, o que quebrou em 02/11/2026 e as regras para não repetir |
| [`docs/youtube-cookies.md`](docs/youtube-cookies.md) | Links do YouTube falhando com "Sign in to confirm you're not a bot": por quê, e como pôr os cookies de uma conta |
| [`tools/editor-harness`](tools/editor-harness) | Página de teste que abre só a linha do tempo do editor num navegador real, sem login (uso em `docs/fork.md`) |

Os exemplos usam o pool `MIRROR 4TB POOL`, a pasta `/mnt/MIRROR 4TB POOL/supoclip` e o IP
`192.168.18.18`. O nome do pool tem espaços: mantenha as aspas nos comandos.

## O que roda onde

| Container | App no TrueNAS | Função | Porta |
|---|---|---|---|
| ollama-gpu | `ollama-gpu` ([`ollama.yaml`](ollama.yaml)) | LLM que escolhe os clipes (`qwen3:4b-instruct-2507-q4_K_M` na GTX 1060) | 30068 |
| supoclip-frontend | `supoclip` | Interface web (Next.js) | 3107 |
| supoclip-backend | `supoclip` | API (FastAPI); o navegador envia os vídeos direto para ela | 8000 |
| supoclip-worker | `supoclip` | Download, Whisper, chamada ao LLM, render | — |
| supoclip-ai-worker | `supoclip` | "AI edit" do estúdio (usa Claude; fica ocioso sem chave) | — |
| supoclip-postgres | `supoclip` | Banco | só interna |
| supoclip-redis | `supoclip` | Fila de jobs | só interna |

Os seis containers do SupoClip são um app só porque se acham pelo nome numa rede privada. O
worker chega ao Ollama por `host.docker.internal:30068`.

| Dado | Onde fica |
|---|---|
| Código do SupoClip (fork, branch `truenas`) | `P:\supoclip` no Windows → `Projects/supoclip` → copiado para `/mnt/MIRROR 4TB POOL/supoclip/src` |
| Este kit no NAS | `/mnt/MIRROR 4TB POOL/supoclip/truenas` (copiado de `Projects/supoclip-truenas`) |
| Banco, Redis, uploads, clipes, cache do Whisper | `/mnt/MIRROR 4TB POOL/supoclip/data/` |
| Senhas e chaves geradas | `/mnt/MIRROR 4TB POOL/supoclip/secrets.env` (**faça backup**) |
| YAML do app, com as senhas | `/mnt/MIRROR 4TB POOL/supoclip/supoclip.yaml` (não compartilhe) |
| Modelos do Ollama | `/mnt/MIRROR 4TB POOL/ollama` |

**Dimensionamento (15 GiB de RAM, 8 núcleos, GTX 1060 6 GB):** o `gpt-oss:20b` do guia oficial
(~14 GB) não cabe; use o `qwen3:4b-instruct-2507-q4_K_M`. O SupoClip pede as respostas ao Ollama
por chamada de ferramentas, então o modelo precisa suportar *tools*: o `qwen3` suporta, o
`gemma3` não. Use a variante **instruct** (sem "pensamento"): o `qwen3:4b` comum escreve um bloco
`<think>` enorme antes de cada resposta e estoura o limite fixo de 600 s por janela de análise do
SupoClip (`AI analysis exceeded the 600s time budget`). O Whisper `small` roda na CPU e usa
~2 GB de RAM enquanto transcreve.

## 1. Ollama com a GPU (app customizado)

Detalhes e o histórico dos testes em [`docs/ollama-gtx1060.md`](docs/ollama-gtx1060.md).

1. Ative **Apps → Configuration → Settings → Install NVIDIA Drivers**, se ainda não estiver.
2. Se o app **Ollama** do catálogo estiver instalado, apague-o (**Apps → ollama → Delete**): os
   dois usam a porta 30068, e o do catálogo não usa a GTX 1060.
3. Em **Datasets**, crie `ollama` dentro de `MIRROR 4TB POOL` (preset **Apps**).
4. **Apps → Discover Apps → ⋮ → Install via YAML**, nome `ollama-gpu`, cole o
   [`ollama.yaml`](ollama.yaml).
5. Baixe o modelo e confira que ele foi para a GPU (shell como root):
   ```bash
   docker exec ollama-gpu ollama pull qwen3:4b-instruct-2507-q4_K_M
   docker exec ollama-gpu sh -c 'ollama run qwen3:4b-instruct-2507-q4_K_M "Say ok" && ollama ps'
   ```
   O `ollama ps` deve mostrar `100% GPU` (~5,1 GB). Se aparecer uma parte em CPU, baixe
   `OLLAMA_CONTEXT_LENGTH` para `12288` (**Edit**).

**Nunca atualize o `ollama-gpu`** para uma imagem mais nova: a checagem de driver volta e ele cai
para a CPU.

## 2. Dataset e shell de root

1. Em **Datasets**, selecione `MIRROR 4TB POOL` → **Add Dataset**, nome `supoclip`, preset
   **Apps**. Não use o `Projects` nem o zvol `Android Projects` (veja "Armadilhas").
2. Abra **System → Shell** (ou `ssh mmontanarii@192.168.18.18`) e vire root:
   ```bash
   sudo -i
   ```

## 3. Código do SupoClip e este kit

O código e o kit chegam ao NAS pelo Syncthing: `P:\supoclip` (checkout do fork, branch `truenas`)
→ `Projects/supoclip`, e `P:\supoclip-truenas` → `Projects/supoclip-truenas`. O NAS não precisa
de acesso ao GitHub. Copie os dois para fora da pasta sincronizada:
```bash
cd "/mnt/MIRROR 4TB POOL/supoclip"
rsync -a --delete --exclude .git --exclude node_modules --exclude .next "/mnt/MIRROR 4TB POOL/Projects/supoclip/" ./src/
rsync -a --delete --exclude .git "/mnt/MIRROR 4TB POOL/Projects/supoclip-truenas/" ./truenas/
```
Se uma alteração não aparecer no NAS, clique em **Rescan** no SyncTrayzor. O checkout do Windows
usa finais de linha LF (`.gitattributes` do fork), então serve direto para o build.

## 4. Build e geração do YAML

```bash
bash "/mnt/MIRROR 4TB POOL/supoclip/truenas/setup.sh" --ip 192.168.18.18 --dir "/mnt/MIRROR 4TB POOL/supoclip" --model qwen3:4b-instruct-2507-q4_K_M --whisper small
```
O script:
- cria `data/{postgres,redis,uploads,clips,whisper-cache}`;
- gera os segredos uma única vez em `secrets.env` (rodar de novo mantém os mesmos);
- deixa o código em `src/` legível por todos (`chmod -R a+rX`), por causa das ACLs do dataset;
- faz o build de `supoclip-backend:local` (PyTorch só CPU) e `supoclip-frontend:local` (build de
  produção com o IP do NAS embutido), forçando `uv` e `pnpm` a copiar arquivos em vez de clonar.
  O primeiro build leva 10–20 min;
- escreve `supoclip.yaml`.

Opções: `--model`, `--whisper`, `--frontend-port 3107`, `--backend-port 8000`,
`--ollama-port 30068`, `--gpu` (PyTorch CUDA; não funciona na GTX 1060 com driver 550),
`--skip-build` (só gera o YAML de novo).

## 5. Instalar o app `supoclip`

1. Copie o YAML: `cat "/mnt/MIRROR 4TB POOL/supoclip/supoclip.yaml"`
2. **Apps → Discover Apps → ⋮ → Install via YAML**, nome `supoclip`, cole em **Custom Config**,
   **Save**.
3. Espere os seis containers ficarem *healthy* (o Postgres tem 3 min de tolerância na primeira
   subida).

## 6. Verificação

```bash
docker ps --filter name=supoclip --format 'table {{.Names}}\t{{.Status}}'
docker exec supoclip-worker curl -s http://host.docker.internal:30068/api/tags | grep -o '"qwen3:4b-instruct-2507-q4_K_M"'
curl -sf http://192.168.18.18:8000/health/db && echo " backend ok"
```
Abra **http://192.168.18.18:3107**, crie a conta e teste primeiro com um vídeo curto,
acompanhando `docker logs -f supoclip-worker`. O primeiro job baixa o Whisper `small` (~460 MB)
para `data/whisper-cache`.

## Atualizar o SupoClip

1. No Windows, traga as novidades do original para o fork (detalhes em [`docs/fork.md`](docs/fork.md)):
   ```bash
   cd /p/supoclip && git fetch upstream && git merge upstream/main && git push
   ```
2. No NAS (como root), depois que o Syncthing sincronizar:
   ```bash
   cd "/mnt/MIRROR 4TB POOL/supoclip"
   docker exec supoclip-postgres pg_dump -U supoclip supoclip > backup-$(date +%F).sql
   rsync -a --delete --exclude .git --exclude node_modules --exclude .next "/mnt/MIRROR 4TB POOL/Projects/supoclip/" ./src/
   rsync -a --delete --exclude .git "/mnt/MIRROR 4TB POOL/Projects/supoclip-truenas/" ./truenas/
   bash truenas/setup.sh --ip 192.168.18.18 --dir "/mnt/MIRROR 4TB POOL/supoclip" --model qwen3:4b-instruct-2507-q4_K_M --whisper small
   ```
Depois, recrie os containers com as imagens novas: **Apps → supoclip → Edit → Save** (sem mudar
nada) ou `midclt call -j app.redeploy supoclip`. O `init.sql` só roda na primeira subida do banco: migrations novas em
`backend/migrations/` e `frontend/prisma/migrations/` precisam ser aplicadas à mão, como manda a
seção "Upgrades" do guia oficial. Nunca rode `docker compose down -v`.

## Armadilhas (todas encontradas na instalação de 02/11/2026)

- **"Failed to clone ... Resource temporarily unavailable (os error 11)" no build.** O
  armazenamento do Docker sobre ZFS recusa os *reflinks* que o `uv` e o `pnpm` usam. O
  `setup.sh` injeta `UV_LINK_MODE=copy` e `npm_config_package_import_method=copy` nos Dockerfiles,
  só no build (o clone em `src/` fica intocado).
- **Permissões em dataset com ACL.** No preset **Apps**, o `git clone` deixa os arquivos como
  `770 root:root`, e as imagens copiam assim. Containers que não rodam como root quebram: o
  Postgres para em "init.sql: Permission denied" (fica *unhealthy* e o TrueNAS apaga o app) e o
  frontend reinicia em loop com "EACCES: scandir '/app/public/blog'". O `setup.sh` roda
  `chmod -R a+rX src` antes do build; rode-o de novo depois de toda atualização do código.
- **"AI analysis exceeded the 600s time budget".** O limite de 600 s por janela (e 1800 s no total)
  é fixo no código do SupoClip (`backend/src/ai.py`). Modelos que "pensam" (`qwen3:4b`) não cabem
  nele numa GTX 1060; use o `qwen3:4b-instruct-2507-q4_K_M`. Para ver por que um vídeo falhou:
  `docker exec supoclip-postgres psql -U supoclip -d supoclip -x -c "select created_at, status, error_code, progress_message from tasks order by created_at desc limit 5"`.
- **Whisper: "'NoneType' object is not subscriptable", "cannot reshape tensor of 0 elements" ou
  "The size of tensor a (...) must match".** O worker processa até 4 vídeos ao mesmo tempo com um
  único modelo Whisper, que não aguenta uso simultâneo; depois da primeira quebra, toda
  transcrição falha até o worker reiniciar. O fork corrige isso (um vídeo por vez no Whisper e
  limpeza dos ganchos esquecidos). Na CPU, o Whisper `small` leva ~0,7 s por segundo de áudio.
- **Legenda aparecendo antes da fala** (ex.: "Relax!" na tela 20 s antes de ser dito). O SupoClip
  montava as linhas de legenda só pela contagem de palavras (4 por linha) e ignorava pausas; em
  fala esparsa (gameplay) uma linha juntava palavras ditas com 20 s de diferença. O fork quebra a
  linha também após uma pausa de mais de 1 s, com a mesma regra no render dos clipes, na
  exportação do editor e na prévia do editor. Clipes antigos só mudam se forem exportados de novo.
- **Não envie o mesmo vídeo do YouTube duas vezes seguidas.** Os dois downloads usam o mesmo
  arquivo temporário e um quebra o outro (`No such file or directory: '/app/uploads/<id>.temp.mp4'`).
- **Falha na instalação não deixa log.** Se um container não fica *healthy*, o TrueNAS apaga
  todos. O motivo fica em `/var/log/app_lifecycle.log`; para ver o log do container, rode o
  serviço sozinho com `docker run` (foi assim que o erro do `init.sql` apareceu).
- **O "tempo restante" de tarefas retomadas é absurdo** ("Cerca de 1613 min"). A interface
  extrapola a partir de quando a tarefa foi criada, não de quando foi retomada; ignore. Tempo
  real medido em 02/11/2026: um vídeo de 12 min levou ~15 min de ponta a ponta (3 min de render)
  e gerou 4 clipes; dois vídeos ao mesmo tempo dividem o Whisper e cada um demora um pouco mais.
- **O IP do NAS fica embutido no frontend.** Mudou IP ou porta: rode o `setup.sh` de novo
  (com build) e cole o YAML novo em **Edit**.
- **O aviso amarelo "Importações do YouTube · Instável"** vem de uma linha que uma migration do
  SupoClip cadastra como `degraded` (um incidente antigo do serviço hospedado deles); não diz nada
  sobre esta instalação. Para tirar:
  `docker exec supoclip-postgres psql -U supoclip -d supoclip -c "update service_statuses set status='operational' where id='video-downloads'"`
- **Mantenha o SupoClip fora do `Projects` e do zvol `Android Projects`.** O zvol é um disco
  iSCSI que o Windows formata em NTFS: o TrueNAS não pode gravar nele. O `Projects` é um espelho
  "Receber Somente" do Syncthing: o que o SupoClip gravasse lá viraria "acréscimo local", e um
  "Reverter mudanças locais" apagaria banco e clipes. Veja [`docs/syncthing-nas.md`](docs/syncthing-nas.md).
- **Finais de linha.** O Git do Windows vem com `core.autocrlf=true`, que converte arquivos para
  CRLF e quebra scripts no Linux. O fork tem um `.gitattributes` que força LF; num clone novo no
  Windows, confira com `git ls-files --eol` antes de sincronizar.
- **Ollama "connection refused" ou "model not found":** confira se o `ollama-gpu` está de pé na
  30068 e se o nome do modelo bate exatamente com `--model`.
- **Limites do "100% local":** links do YouTube ainda precisam de internet (arquivos enviados
  não). O "AI edit" do estúdio chama o Claude e não funciona sem `ANTHROPIC_API_KEY`; a geração
  de clipes e a tradução de legendas (que usam o Ollama) não são afetadas.
- **Exposição:** o app serve HTTP puro na rede local. Antes de expor na internet, coloque atrás
  de um proxy com HTTPS e defina `DISABLE_SIGN_UP` como `"true"` depois de criar sua conta.
