# Syncthing entre o `P:\` e o NAS

Como os projetos do Windows chegam ao TrueNAS, o que quebrou em 02/11/2026 e as regras para não
repetir.

## Como está montado

```
Windows                                          TrueNAS (192.168.18.18)
P:\  = zvol "MIRROR 4TB POOL/Android Projects"
       (30 GiB, iSCSI, formatado em NTFS)
  │
  │  Syncthing (SyncTrayzor)                     App "syncthing" (v2.1.7)
  │  pasta "Projects" (447ke-4dywa)   ───────►   pasta "Android Projects" (447ke-4dywa)
  │  tipo: Send Only                             tipo: Receber Somente
  │                                              /data = /mnt/MIRROR 4TB POOL/Projects
  ▼                                              config = /mnt/MIRROR 4TB POOL/syncthing-config
```

- O **Windows é a fonte da verdade**. O NAS só recebe.
- O `P:\` é um zvol: o TrueNAS não enxerga os arquivos dele (é um disco do Windows). O dataset
  `Projects` é a cópia que o Linux consegue usar.
- Interface do NAS: `http://192.168.18.18:20910` (com usuário e senha). Interface do Windows:
  SyncTrayzor (`http://127.0.0.1:8384`).

## Regras

1. **Nada que grava dados vivos dentro do `Projects`.** Bancos (Postgres), apps, caches. O NAS é
   "Receber Somente": o que um app grava ali vira "acréscimo/mudança local", e **"Reverter
   mudanças locais" sobrescreve com a cópia do Windows ou apaga**. Foi assim que o banco do
   app-web-gestao foi danificado (abaixo).
2. **Antes de clicar em "Reverter mudanças locais"**, abra a lista de itens e confira se nenhum é
   de um app em uso no NAS. Na dúvida, tire um snapshot do `Projects` antes.
3. **A config do próprio Syncthing nunca fica dentro da pasta sincronizada.**
4. Se uma alteração feita no Windows não aparecer no NAS, clique em **Rescan** no SyncTrayzor
   (o monitoramento de arquivos às vezes não pega gravações no `P:\`).

## Filtros (padrões de ignorar)

O `.stignore` não é sincronizado: cada lado tem o seu.

**Windows (`P:\.stignore`):**
```
// npm packages ship their own build/ folders; keep node_modules intact
!**/node_modules/**

// Android/Gradle build outputs and caches, at any depth
build
.gradle
.kotlin
.cxx
.externalNativeBuild

/.idea
local.properties
System Volume Information
$RECYCLE.BIN

// Live Postgres data used by an app on the NAS; never sync it
/AppClinicaVi-db-data
```

**NAS (Android Projects → Editar → Filtros):**
```
!**/node_modules/**
(?d)build
(?d).gradle
(?d).kotlin
(?d).cxx
(?d).externalNativeBuild
/AppClinicaVi-db-data
```
O `(?d)` deixa o NAS apagar essas pastas quando um projeto é removido no Windows. A linha do
`node_modules` vem primeiro porque pacotes npm têm pastas `build` próprias. Vale acrescentar
`/.idea` e `local.properties` para ficar igual ao Windows.

**Opção do NAS:** Editar → Avançado → **Ignorar permissões: Sim.** O Windows manda o atributo
"somente leitura" (objetos do `.git`, por exemplo), o dataset `Projects` (com ACL de SMB) não o
guarda, e sem essa opção cerca de 480 arquivos voltavam como "modificados localmente" a cada
verificação.

## O que aconteceu em 02/11/2026

1. **Banco do Syncthing do NAS corrompido.** O app reiniciava em loop com
   `database disk image is malformed`. Causa: a config (`/var/syncthing`) estava em
   `Projects/Syncthing`, dentro da pasta que ele mesmo sincroniza, e o Windows tinha uma cópia
   antiga desse banco no `P:\Syncthing`.
   **Correção:** config copiada (sem o `index-v2`) para o dataset
   `MIRROR 4TB POOL/syncthing-config`, app apontado para lá, `Projects/Syncthing` (3,8 GB) apagado.
2. **Windows pausando a pasta.** `insufficient space on disk for database`: o Syncthing exige 1%
   livre no disco do banco (`C:`), que estava com 98% de uso. **Pendente: liberar espaço no C:.**
3. **Reescaneamento lento e "acréscimos locais".** Normal depois de recriar o banco: o NAS
   reindexa tudo, e numa pasta "Receber Somente" ele nunca resolve diferenças sozinho. Isso
   exigiu: os filtros de build acima, o "Ignorar permissões" e a limpeza do `Projects/Syncthing`.
4. **`ClinicaViWebApp/SalaoWeb/` só existia no NAS.** Eram 54 arquivos `.sync-conflict-*` de
   15–16/08 (versões antigas de arquivos que hoje estão em `ClinicaViWebApp`; 32 idênticos, 8
   mais antigos, nenhum faltando). Backup em
   `C:\Users\monta\Documents\SalaoWeb-backup-2026-11-02`; a reversão os removeu do NAS.
5. **Banco do app-web-gestao danificado pela reversão.** O container
   `ix-app-web-gestao-clinica-vi-db-1` usa `Projects/AppClinicaVi-db-data` como banco em uso. As
   duas reversões (~02:33 e ~02:38) trocaram ~25 arquivos internos dele (`pg_control`, WAL,
   catálogo) pelas versões de agosto do Windows. O Postgres falhou com `Permission denied` e
   `PANIC`, reiniciou às 02:53 e subiu numa mistura de arquivos de agosto e de hoje (contagens
   erradas: `costs` 0, `procedures` 2).
   **Correção:** filtro `/AppClinicaVi-db-data` nos dois lados; app parado; pasta danificada
   guardada em `/mnt/MIRROR 4TB POOL/db-recovery/AppClinicaVi-db-data.broken-2026-11-02`; pasta
   restaurada do snapshot `Projects@manual-2026-11-02_01-26` com
   `rsync -a --delete .zfs/snapshot/manual-2026-11-02_01-26/AppClinicaVi-db-data/ AppClinicaVi-db-data/`;
   app religado. Resultado: `clients` 2, `costs` 1, `procedures` 1, `schema_migrations` 8.
   (A análise anterior à reversão errou ao concluir que o banco estava parado: o `postmaster.pid`
   do NAS já tinha sido sobrescrito pela primeira reversão.)

## Pendências

- [ ] Mover o banco do app-web-gestao para um dataset próprio (ex.: `MIRROR 4TB POOL/app-web-gestao-db`)
  e apontar o app para lá. Depois, apagar `/mnt/MIRROR 4TB POOL/db-recovery/`.
- [ ] Conferir se algum outro container monta algo do `Projects`:
  ```bash
  for c in $(docker ps -aq); do docker inspect -f '{{.Name}} {{range .Mounts}}{{.Source}}|{{end}}' $c; done | grep -i 'Projects'
  ```
- [ ] Liberar espaço no `C:` do Windows.
- [ ] Acrescentar `/.idea` e `local.properties` aos filtros do NAS.

## Diagnóstico útil

- Lista do que o NAS considera mudado: clique no número em "Itens modificados localmente".
- Ler arquivos do NAS pelo Windows: `\\truenas\Projects` (compartilhamento SMB do dataset).
- Snapshots do `Projects`: `zfs list -t snapshot -o name,creation -s creation "MIRROR 4TB POOL/Projects"`
  (há um automático diário à 00:00). Arquivos de um snapshot ficam em
  `/mnt/MIRROR 4TB POOL/Projects/.zfs/snapshot/<nome>/`.
