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

### Recursos do editor

- **Arrastar legendas na linha do tempo.** Arrastar o bloco de uma legenda move a linha no tempo;
  arrastar as bordas estica ou encolhe, redistribuindo o tempo das palavras. A linha não passa
  das vizinhas. Pelo teclado: foco na borda e setas (0,05 s; com Shift, 0,5 s).
  (`retimeCaptionGroup` em `document.ts`, faixa de legendas em `timeline.tsx`.)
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
- **Tradução de legendas por IA**, na aba Legendas: escolha o idioma e clique em Traduzir. A
  tradução é feita pelo Ollama local (o mesmo modelo que escolhe os clipes), em lotes de 30
  linhas. Um seletor alterna entre **Original**, **Traduzida** (substitui a legenda; as palavras
  traduzidas se espalham pelo tempo da linha original) e **Ambas** (a tradução aparece embaixo,
  menor). Cada linha traduzida pode ser corrigida à mão. Se o texto original mudar, aquela linha
  fica sem tradução até você clicar em "Traduzir linhas novas".
  (Endpoint `POST .../editor/translate` em `api/routes/editor.py`, `translate_caption_lines` em
  `ai.py`, `display_words` no servidor e `displayWords` no editor.)

Velocidade e fades só saem na **exportação em segundo plano** (servidor): a exportação pelo
navegador não tem como mudar a velocidade do áudio, então fica desativada nesses casos.

Testes novos: `backend/tests/unit/test_editor_time_effects.py` e
`frontend/src/lib/editor/time-effects.test.ts`.

Conferido no NAS em 03/11/2026: uma exportação com segmentos a 2x, 1x e 0,5x, fades e legenda
bilíngue saiu com a duração esperada (5,0 s), com vídeo e áudio e preto nas pontas dos fades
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
projeto, não um teste falhando.
