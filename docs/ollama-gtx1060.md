# Ollama na GTX 1060 (Pascal) com TrueNAS 25.04

**Resumo:** o Ollama atual não usa a GTX 1060 com o driver do TrueNAS 25.04. A solução é um app
customizado com o Ollama **0.9.6**, que roda o `qwen3:4b` 100% na GPU. Investigação de
02/11/2026.

## O ambiente

| Item | Valor |
|---|---|
| GPU | NVIDIA GeForce GTX 1060 6 GB (Pascal, compute capability 6.1) |
| Driver | 550.142 (CUDA 12.4), o que vem no TrueNAS 25.04 |
| RAM do NAS | 15 GiB, 8 núcleos |
| Modelo | `qwen3:4b` (~2,5 GB) |

## O problema

Com o app **Ollama** do catálogo (v0.40.13), o modelo era morto por falta de memória
(`llama-server process has terminated: signal: killed`; o `dmesg` mostra o OOM do cgroup no
limite de 4096 MB). O motivo era rodar na CPU, não na GPU. O log diz por quê:

```
WARN "NVIDIA driver too old" device="NVIDIA GeForce GTX 1060 6GB" compute=6.1 driver=550 required_driver="570 or newer"
```

O Ollama exige driver 570+ para placas de compute 5.0–6.2 ([docs](https://docs.ollama.com/gpu)),
porque as bibliotecas CUDA dele são compiladas com CUDA 12.8/13. O TrueNAS 25.04 traz o 550.

## Por que não dá para atualizar o driver

- O TrueNAS é um sistema fechado: o driver vem num pacote (sysext) da iXsystems, amarrado à
  versão do sistema.
- O **TrueNAS 25.10** traz o 580, mas na versão "open", que exige Turing (GTX 16xx) ou mais nova;
  Pascal, Maxwell e Volta saíram oficialmente
  ([notas 25.10](https://www.truenas.com/docs/scale/25.10/gettingstarted/versionnotes/)).
- Existe um pacote da comunidade com o 580 proprietário para Pascal
  ([truenas-community-sysexts](https://github.com/truenas-community-sysexts/nvidia-driver-support)),
  mas é pré-release, com relatos contraditórios, e quebra a cada atualização.
- O **TrueNAS 26** usa o driver 590, e a NVIDIA encerrou o suporte à série GTX 10 depois do 580.
  Qualquer gambiarra no 25.10 seria um beco sem saída.

**Não atualize o TrueNAS para 25.10/26 esperando que a GTX 1060 funcione melhor: ela para de
funcionar.**

## O que foi tentado (e não funcionou): Vulkan

A imagem do Ollama traz um backend Vulkan, que não passa pela checagem do driver 570.

| Passo | Resultado |
|---|---|
| Variável `NVIDIA_DRIVER_CAPABILITIES=all` | Recusada: o TrueNAS já define `all` sozinho quando a GPU é selecionada |
| Montar `nvidia_icd.json` em `/etc/vulkan/icd.d` | O carregador acha o driver, mas o `libGLX_nvidia.so.0` não carrega: `libXext.so.6 => not found` |
| Montar `libXext.so.6` (do Ubuntu 24.04) em `/usr/local/nvidia/lib` | Biblioteca resolve, mas `Could not get 'vkCreateInstance' via 'vk_icdGetInstanceProcAddr' for ICD libGLX_nvidia.so.0` |
| Criar `/dev/nvidia-modeset` (`mknod ... c 195 254`) e passar ao container | Mesmo erro; só aparece o `llvmpipe` (emulação por software) |

Conclusão: o driver do TrueNAS não entrega um Vulkan da NVIDIA que funcione dentro dos
containers. O dispositivo `/dev/nvidia-modeset` criado à mão some no reboot e **não** foi
cadastrado como Init Script. As pastas `supoclip/vulkan-icd` e `supoclip/vulkan-libs` podem ser
apagadas.

## O que funcionou: Ollama 0.9.6

A versão 0.9.6 é anterior à checagem do driver 570. As bibliotecas CUDA dela também são 12.8,
mas o CUDA 12.x é compatível entre versões menores, e o build inclui a arquitetura da placa
(`CUDA.0.ARCHS=500,600,610,...`). Teste:

```
inference compute ... library=cuda variant=v12 compute=6.1 driver=12.4 name="NVIDIA GeForce GTX 1060 6GB"
load_tensors: offloaded 37/37 layers to GPU
qwen3:4b    5.1 GB    100% GPU
```

Ajuste da memória de vídeo: com 16k de contexto e cache em 16 bits, o total era 7,1 GB e o
`ollama ps` mostrava `13%/87% CPU/GPU`. Com `OLLAMA_FLASH_ATTENTION=1` e
`OLLAMA_KV_CACHE_TYPE=q8_0` (cache em 8 bits), ficou em **5,1 GB e 100% GPU**, com os mesmos 16k.

A configuração final está em [`../ollama.yaml`](../ollama.yaml):
- imagem fixa `ollama/ollama:0.9.6`, porta `30068:11434` (a mesma do app do catálogo, então o
  SupoClip não muda);
- `OLLAMA_CONTEXT_LENGTH=24576` (era 16384; veja abaixo), `OLLAMA_NUM_PARALLEL=1`, flash
  attention, cache `q8_0`;
- GPU por `deploy.resources.reservations.devices` (driver `nvidia`), limite de 4 GB de RAM;
- modelos em `/mnt/MIRROR 4TB POOL/ollama`.

## Cuidados

- **Nunca atualize a imagem** do `ollama-gpu`. Um app customizado não recebe atualização
  automática do TrueNAS; mantenha assim.
- Modelos novos lançados depois de meados de 2025 podem não rodar no 0.9.6 (ele não conhece as
  arquiteturas). O `qwen3` roda.
- O Whisper do SupoClip continua na CPU: o PyTorch atual com CUDA tem as mesmas exigências de
  driver e já não inclui Pascal.
- O qwen3 "pensa" antes de responder (bloco `<think>`); é normal e consome parte do contexto.

## Qual modelo usar

Os testes acima foram com o `qwen3:4b`, que é um modelo que "pensa": antes de responder, ele
escreve um bloco `<think>` longo. No SupoClip isso foi fatal. Os dois primeiros vídeos do
YouTube falharam com `AI analysis exceeded the 600s time budget`, porque o limite de 600 s por
janela de análise era fixo no código do SupoClip, e o raciocínio somado às novas tentativas de
corrigir o formato da resposta passa disso numa GTX 1060.

Use o **`qwen3:4b-instruct-2507-q4_K_M`**: mesmo tamanho (~2,5 GB), mesma arquitetura (roda no
Ollama 0.9.6), suporta *tools*, mas responde direto, sem o bloco de raciocínio.

```bash
docker exec ollama-gpu ollama pull qwen3:4b-instruct-2507-q4_K_M
```

## Análise lenta ou cortada (03/11/2026)

Com o modelo instruct, dois vídeos do YouTube de ~20 min falharam de novo com "The AI analysis
service took too long to respond". Medido no worker, com a transcrição em cache:

- Uma janela de 12 min em português dá **~13.100 tokens de prompt** e ~1.900 de resposta: 15.000
  de 16.384. Uma resposta um pouco maior passa do contexto, sai cortada, não valida, e o
  pydantic-ai pede de novo. A chamada que deu certo levou 263 s; a que falhou, 7 min mais a
  nova tentativa.
- O Ollama atende **uma chamada por vez** (`OLLAMA_NUM_PARALLEL=1`, porque dois contextos não
  cabem nos 6 GB). O SupoClip disparava as janelas de um vídeo, e os vídeos entre si, ao mesmo
  tempo, e cada chamada contava seus 600 s desde o disparo, inclusive o tempo esperando na fila.

O que mudou:

- Contexto de **24.576** no `ollama.yaml`. Continua 100% na GPU: 6,1 GB no `ollama ps`, 4,6 de
  6 GB no `nvidia-smi`.
- O fork lê os limites do ambiente, e o `supoclip.yaml` os define: `LLM_MAX_CONCURRENCY=1`
  (uma chamada ao modelo por vez no worker; o relógio de cada uma só começa quando ela chega à
  GPU), `TRANSCRIPT_ANALYSIS_TIMEOUT_SECONDS=900` por janela, `RERANK_TIMEOUT_SECONDS=600` e
  `ANALYSIS_TOTAL_TIMEOUT_SECONDS=5400` para todas as janelas de um vídeo (o job inteiro tem 3 h).

Conta de tempo: ~4-5 min por janela de 12 min, então um vídeo de 1 h (6 janelas, mais a
comparação final) leva uns 30 min só na análise. Vídeos enviados juntos esperam a vez.

O limite de uma chamada por vez vale dentro do worker. Um script rodado à parte (um teste no
container, por exemplo) disputa a GPU com as tarefas e as faz estourar o prazo. Não rode testes
contra o Ollama com tarefas em andamento.

## Poucos clipes num vídeo curto (03/11/2026)

Um vídeo de 14 min saiu com 1 clipe só. O teto era 5: cerca de 1 clipe a cada 5 min, no
mínimo 5 e no máximo `MAX_CLIPS` (`max_final_clips_for_duration` em `backend/src/ai.py`). Mas o
teto só corta. Quem escolhe é o modelo, e o prompt do original pedia "2-5" para vídeos de até
15 min, preferindo menos clipes e mais fortes. O qwen3 4B parava em 1.

O fork agora pede, numa passada só, o teto mais 3 de reserva (5-8 para 14 min). Pede também que
o modelo chegue ao mínimo quando a transcrição tiver momentos bons, sem completar com
enchimento. As sobras servem de reserva quando um clipe é recusado pelo enquadramento. Vídeos
mais longos seguem com 3-5 por janela de 12 min.
