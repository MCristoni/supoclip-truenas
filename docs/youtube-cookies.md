# YouTube: "Sign in to confirm you're not a bot"

## O sintoma

Ao colar um link do YouTube, o SupoClip responde:

> We couldn't verify this video's length. Please try again shortly or upload the video file.

No log do backend (`docker logs supoclip-backend`, procure o Trace ID):

```
ERROR: [youtube] <id>: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies ...
Fallback YouTube metadata provider youtube_data_api failed ...: Missing YOUTUBE_DATA_API_KEY and GOOGLE_API_KEY
```

## A causa

Não é o SupoClip nem o yt-dlp: o Google marcou o IP público da casa. Em 03/11/2026 o NAS saía
por `177.55.229.213`, e qualquer pedido anônimo ao YouTube era redirecionado para
`google.com/sorry` (a página de captcha) ou levava `HTTP 429 Too Many Requests`. O NAS quase não
tinha feito pedidos nas 24 h anteriores, então o bloqueio vem do endereço em si. Provavelmente é
CGNAT da operadora, compartilhado com outros clientes. No navegador o YouTube funciona porque
você está logado.

O que foi testado e **não** resolve:

- **PO token (bgutil).** O plugin já vem na imagem do backend e um servidor
  `brainicism/bgutil-ytdlp-pot-provider:2.0.2` de teste respondeu, mas PO token não passa por
  bloqueio de IP: continuou dando 429 e "Sign in to confirm".
- **IPv6.** O NAS só tem endereços locais (`fdd0::`), sem saída IPv6.
- **YouTube Data API.** Precisa de chave do Google, e só resolveria a duração; o download continuaria bloqueado.

## A solução: cookies de uma conta logada

O fork lê `YOUTUBE_COOKIES_FILE` (arquivo `cookies.txt` no formato Netscape) e o entrega a toda
chamada do yt-dlp: metadados, download, trechos e legendas. No NAS o caminho é
`/mnt/MIRROR 4TB POOL/supoclip/data/youtube/cookies.txt`, montado só leitura em
`/app/youtube/cookies.txt` no backend e no worker. Sem o arquivo, tudo funciona como antes.

**Use uma conta secundária do Google.** Contas usadas com yt-dlp podem ser limitadas ou banidas
pelo Google. O cookie é uma sessão aberta da conta: quem tem o arquivo entra nela. Por isso ele
não vai para nenhum repositório nem para o `P:\`/Syncthing.

### Exportar (no Windows)

Do jeito que a [wiki do yt-dlp](https://github.com/yt-dlp/yt-dlp/wiki/Extractors#exporting-youtube-cookies)
recomenda, para o YouTube não trocar os cookies logo depois:

1. Abra uma **janela anônima** e faça login no YouTube com a conta secundária.
2. Na mesma aba, abra `https://www.youtube.com/robots.txt`.
3. Exporte os cookies de `youtube.com` com uma extensão como "Get cookies.txt LOCALLY" (permita-a
   em janelas anônimas). Salve como `cookies.txt` em Downloads.
4. **Feche a janela anônima** sem sair da conta.

Se a extensão não roda na janela anônima (no Chrome: `chrome://extensions` → Detalhes →
"Permitir no modo anônimo"; no Edge: "Permitir no InPrivate"; às vezes uma política bloqueia),
use um **perfil separado** do navegador no lugar dela. A janela anônima serve só para que nada
mais use aquela sessão depois da exportação, e um perfil dedicado faz o mesmo:

1. Crie um perfil novo (ícone do perfil → Adicionar), sem sincronizar.
2. Instale a extensão nele, entre no YouTube com a conta secundária, abra
   `https://www.youtube.com/robots.txt` e exporte.
3. Feche as janelas desse perfil sem sair da conta e não abra mais o YouTube nele. Sair da conta
   invalida os cookies exportados. Usar o YouTube nesse perfil faz o Google trocá-los com o tempo.

### Copiar para o NAS

No PowerShell, com o seu usuário do NAS:

```powershell
scp "$env:USERPROFILE\Downloads\cookies.txt" <seu-usuario>@192.168.18.18:/tmp/cookies.txt
```

No shell do NAS:

```bash
sudo install -m 600 /tmp/cookies.txt "/mnt/MIRROR 4TB POOL/supoclip/data/youtube/cookies.txt"
rm /tmp/cookies.txt
```

Depois apague o `cookies.txt` de Downloads. Não precisa reiniciar nada: o arquivo é lido a cada
chamada.

### Conferir

```bash
sudo docker exec supoclip-backend .venv/bin/python -c 'from src.youtube_utils import get_video_duration; print(get_video_duration("https://www.youtube.com/watch?v=jNQXAC9IVRw"))'
```

Deve imprimir `19` (é o mesmo caminho que o SupoClip usa ao criar a tarefa). `None` significa
que o bloqueio continua.

### Quando parar de funcionar

Os cookies vencem ou são invalidados (sair da conta no navegador também invalida). O sintoma volta
a ser o mesmo erro. Repita a exportação. Enquanto isso, baixar o vídeo e usar **Upload** sempre funciona.
