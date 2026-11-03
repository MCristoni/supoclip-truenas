# O fork do SupoClip

O NAS roda o fork privado [MCristoni/supoclip](https://github.com/MCristoni/supoclip), branch
`truenas`. A branch `main` espelha o original
([FujiwaraChoki/supoclip](https://github.com/FujiwaraChoki/supoclip), AGPL-3.0); a `truenas` é a
`main` mais as mudanças abaixo.

O GitHub não permite fork privado de repositório público, então o fork é um repositório privado
comum com o original cadastrado como remoto `upstream`.

## Onde fica

| Lugar | Caminho |
|---|---|
| Checkout de trabalho (Windows) | `P:\supoclip`, branch `truenas` |
| Remotos | `origin` = MCristoni/supoclip, `upstream` = FujiwaraChoki/supoclip |
| Cópia sincronizada no NAS | `/mnt/MIRROR 4TB POOL/Projects/supoclip` (Syncthing, só leitura) |
| Código usado no build | `/mnt/MIRROR 4TB POOL/supoclip/src` (`rsync` da cópia acima) |

## O que muda em relação ao original

### Correções

- **Whisper em paralelo.** O worker roda até 4 vídeos ao mesmo tempo com um único modelo
  Whisper, que não aguenta uso simultâneo; uma quebra deixava ganchos presos no modelo e toda
  transcrição seguinte falhava com `'NoneType' object is not subscriptable`. Agora a transcrição
  usa uma trava e limpa os ganchos (`backend/src/media/transcription.py`).
- **Legendas quebram nas pausas.** As linhas eram cortadas só por contagem de palavras; em fala
  esparsa, uma palavra aparecia 20 s antes de ser dita. Agora a linha também quebra depois de uma
  pausa de mais de 1 s, com a mesma regra no render dos clipes (`media/captions.py`,
  `caption_line_starts`), na exportação do editor (`editor_document.py`) e na prévia
  (`frontend/src/lib/editor/document.ts`, `captionGroups`).
- **`.gitattributes`** com LF, para o checkout do Windows servir direto para o build no Linux.
- **Limites da análise por IA configuráveis.** `TRANSCRIPT_ANALYSIS_TIMEOUT_SECONDS`,
  `RERANK_TIMEOUT_SECONDS`, `ANALYSIS_TOTAL_TIMEOUT_SECONDS` e `ANALYSIS_WINDOW_CONCURRENCY` vêm
  do ambiente (os padrões do original não mudam), e `LLM_MAX_CONCURRENCY` limita as chamadas ao
  modelo por processo; o prazo de cada chamada só corre depois que ela pega a vaga
  (`_llm_slot` em `backend/src/ai.py`). Por quê e os valores usados: veja
  [ollama-gtx1060.md](ollama-gtx1060.md#análise-lenta-ou-cortada-03112026).
- **Meta de clipes que segue o teto.** Vídeos de até 15 min (uma passada só) pedem ao modelo o
  teto de clipes mais 3 (`SINGLE_PASS_SPARE_SEGMENTS`), em vez de "2-5". Veja
  [ollama-gtx1060.md](ollama-gtx1060.md#poucos-clipes-num-vídeo-curto-03112026).
- **Cookies do YouTube.** Com `YOUTUBE_COOKIES_FILE`, toda chamada do yt-dlp (metadados,
  download, trechos, legendas) vai logada, cada uma com uma cópia do arquivo em memória
  (`cookie_params` em `backend/src/youtube_proxy.py`). É o que contorna o "Sign in to confirm
  you're not a bot" quando o Google marca o IP de casa. Veja [youtube-cookies.md](youtube-cookies.md).

### Recursos do editor

- **Arrastar legendas na linha do tempo.** Arrastar o bloco de uma legenda move a linha no tempo;
  arrastar as bordas estica ou encolhe, redistribuindo o tempo das palavras. A linha não passa
  das vizinhas. Um clique sem arrastar edita o texto. Pelo teclado: foco na borda e setas
  (0,05 s; com Shift, 0,5 s). A faixa inteira segura o ponteiro durante o arraste, porque o bloco
  é redesenhado no lugar novo a cada movimento. (`retimeCaptionGroup` em `document.ts`, faixa de
  legendas em `timeline.tsx`.)
- **Gestos do editor em HTTP puro.** O `crypto.randomUUID` só existe em contexto seguro (HTTPS
  ou localhost); em `http://192.168.18.18:3107` ele não existe, e o `uid()` do editor quebrava
  todo arraste da linha do tempo e do vídeo (legendas, B-roll, título, texto). Agora usa
  `randomId()` de `frontend/src/lib/uuid.ts`, com fallback por `getRandomValues`. Testes de
  componente não pegam isso sozinhos: o jsdom tem `randomUUID`, então
  `timeline.test.tsx` o remove de propósito.
- **Agrupamento manual de legendas.** Em "Palavras por legenda", a opção **Manual** parte das
  linhas atuais e passa a obedecer só às quebras que você define: os botões **Dividir a legenda no
  cursor** e **Juntar a legenda com a próxima**, na barra da linha do tempo, criam ou removem a
  quebra (`lineStart` na palavra). Voltar para um número apaga as quebras manuais.
- **Zoom da linha do tempo pela roda do mouse**, mantendo fixo o ponto sob o cursor; Shift+roda
  rola para os lados. Os atalhos de zoom aproximam em torno do cursor de reprodução.
- **Campos de tempo** (entrada/saída do segmento, B-roll e palavras da transcrição) só aplicam no
  Enter ou ao sair do campo; Esc desfaz. Aceitam vírgula decimal e m:ss,cc.
- **Tamanho da legenda na tela.** Já existia no original: passe o mouse sobre a legenda no vídeo
  e puxe um dos cantos azuis para mudar o tamanho daquela legenda; arraste o meio para mudar a
  posição.
- **Velocidade por segmento** (0,5x a 2x), na barra da linha do tempo, com o ícone de velocímetro.
  Legendas, B-roll e título acompanham; o áudio muda de velocidade sem mudar o tom (`atempo` na
  exportação, `playbackRate` na prévia). O bloco do segmento mostra a velocidade.
- **Fades e transições.** Fade de entrada e de saída por segmento (para o preto, até 2 s), e o
  botão de transição, que liga um fade de 0,3 s entre o segmento selecionado e o próximo. O fade
  escurece só o vídeo e o áudio do segmento; B-roll e textos ficam por cima, na prévia e na
  exportação. Os blocos mostram o fade como um degradê.
- **Legenda principal e secundária, em qualquer idioma**, na aba Legendas → "Idiomas das
  legendas". Cada uma pode ser o **Original** (a fala transcrita) ou uma tradução feita pelo
  Ollama local; por exemplo, um vídeo em japonês com legenda principal em português e secundária
  em inglês. Ao escolher um idioma, as linhas que faltam são traduzidas na hora (em lotes de 30).
  A principal traduzida espalha as palavras pelo tempo da linha original (sem destacar a palavra
  falada); a secundária aparece embaixo, menor. Cada tradução pode ser corrigida linha a linha.
  Se o texto original de uma linha mudar, ela fica sem tradução até você clicar em Traduzir.
  (Endpoint `POST .../editor/translate`, `translate_caption_lines` em `ai.py`, `display_words` no
  servidor e `displayWords` no editor. Rascunhos salvos com o formato anterior, de um idioma só,
  são convertidos ao abrir.)
- **Atalhos no estilo de outros editores.** Um seletor no topo do editor (e na janela de atalhos,
  tecla `?`) troca o layout: SupoClip, Adobe Premiere Pro, DaVinci Resolve, Final Cut Pro, VEGAS
  Pro, Adobe After Effects e CapCut. A escolha fica salva no navegador. Os principais:

  | Ação | SupoClip | Premiere | Resolve / Final Cut | VEGAS | After Effects | CapCut |
  |---|---|---|---|---|---|---|
  | Play / pausa | Espaço | Espaço, L / K | Espaço, L / K | Espaço | Espaço | Espaço |
  | Quadro a quadro | ← → | ← → | ← → | ← → | Page Up / Down | ← → |
  | Dividir no cursor | S | Ctrl+K | Ctrl+B | S | Ctrl+Shift+D | Ctrl+B |
  | Entrada / saída | I / O | I / O | I / O | I / O | Alt+[ / Alt+] | Q / W |
  | Corte anterior / próximo | — | ↑ / ↓ | ↑ / ↓ | Ctrl+← / → | J / K | — |
  | Zoom da linha do tempo | = / - / \\ | = / - / \\ | Ctrl+= / Ctrl+- / Shift+Z | ↑ / ↓ | = / - / ; | Ctrl+= / Ctrl+- / Shift+Z |

  Desfazer (Ctrl+Z), refazer (Ctrl+Shift+Z ou Ctrl+Y) e salvar (Ctrl+S) valem em todos; no Mac,
  ⌘ no lugar de Ctrl. J/K/L não tocam de trás para frente (o player do navegador não faz isso):
  J volta um segundo. (`frontend/src/lib/editor/shortcuts.ts`.)

Velocidade e fades só saem na **exportação em segundo plano** (servidor): a exportação pelo
navegador não tem como mudar a velocidade do áudio, então fica desativada nesses casos.

Testes novos: `backend/tests/unit/test_editor_time_effects.py` e
`frontend/src/lib/editor/time-effects.test.ts`.

Conferido no NAS em 03/11/2026: uma exportação com segmentos a 2x, 1x e 0,5x, fades e legenda
em dois idiomas saiu com a duração esperada (5,0 s), com vídeo e áudio e preto nas pontas dos fades
(render em ~9 s). Traduzir 3 linhas para o português levou ~34 s com o modelo ainda frio; conte
com cerca de 1 a 2 minutos para um clipe inteiro.

## Trazer atualizações do original

No Windows:
```bash
cd /p/supoclip
git fetch upstream
git checkout main && git merge --ff-only upstream/main && git push origin main
git checkout truenas && git merge main
git push origin truenas
```
Os conflitos, se houver, ficam nos arquivos listados acima. Depois do merge, siga "Atualizar o
SupoClip" no [README](../README.md) para levar o código ao NAS e refazer o build.

## Rodar os testes no NAS

Com o código copiado para `/mnt/MIRROR 4TB POOL/supoclip/dev` (mesmo `rsync` do build, para outra
pasta), como root:

```bash
D="/mnt/MIRROR 4TB POOL/supoclip/dev"
# Backend, dentro da imagem já construída
docker run --rm -v "$D/backend/src:/app/src" -v "$D/backend/tests:/app/tests" -w /app supoclip-backend:local \
  .venv/bin/python -m pytest -q -p no:cacheprovider tests/unit/test_editor_time_effects.py tests/unit/test_editor_document.py
# Frontend: tipos e testes do editor
docker run --rm -v "$D/frontend:/app" -v supoclip-pnpm-store:/pnpm/store -w /app node:22.23.4-bookworm-slim sh -c \
  "npm i -g pnpm@10.27.0 && pnpm install --frozen-lockfile --ignore-scripts --store-dir /pnpm/store && pnpm exec prisma generate && pnpm exec tsc --noEmit && pnpm exec vitest run src/lib/editor src/components/editor src/i18n"
```
Rodar só uma parte da suíte do backend acusa "coverage failure": é o limite de cobertura do
projeto, não um teste falhando. No frontend, rodar `vitest run src/lib` inteiro falha só no
`changelog.test.ts`, porque a pasta `dev` não tem o `CHANGELOG.md`.

## Reproduzir um bug da interface no navegador

Os testes rodam no jsdom, que não é um navegador de verdade: ele tem APIs que o Chrome nega a
páginas em HTTP puro (foi assim que o `crypto.randomUUID` passou nos testes e quebrou os arrastes
em `http://192.168.18.18:3107`). Para ver a timeline num navegador real sem fazer login, há uma
página de teste em [`tools/editor-harness`](../tools/editor-harness): ela monta só o componente
`Timeline` com um rascunho salvo e registra os eventos de ponteiro e cada alteração embaixo dele.
No console, `lines()` lista as palavras com seus tempos.

```bash
D="/mnt/MIRROR 4TB POOL/supoclip/dev/frontend"
E="/mnt/MIRROR 4TB POOL/supoclip/data/uploads/editor/<pasta-do-clipe>"   # tem draft.json e asset.json
mkdir -p "$D/harness"
cp "/mnt/MIRROR 4TB POOL/supoclip/truenas/tools/editor-harness/"* "$E/draft.json" "$E/asset.json" "$D/harness/"
V=$(cd "$D" && ls -d node_modules/.pnpm/vite@*/node_modules/vite/bin/vite.js | head -1)
docker run -d --name tl-harness -p 5199:5199 -v "$D:/app" -w /app/harness node:22.23.4-bookworm-slim \
  node "../$V" --config vite.config.ts
```

Abra `http://192.168.18.18:5199` (HTTP puro, como o SupoClip). O `node_modules` precisa já estar
instalado pelo comando de testes acima; o Vite não fica na raiz do `node_modules` com pnpm, por
isso o caminho pelo `.pnpm`. Ao terminar: `docker rm -f tl-harness` e apague `$D/harness`.
