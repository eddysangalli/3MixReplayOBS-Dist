# 3MixReplayOBS-Dist — canal público de distribuição

Este repositório **público** é o canal de distribuição do **3Mix Replay for OBS**:
hospeda os instaladores/ZIPs das releases e o manifesto de atualização
(`version.json`) que o plugin consulta ao abrir.

O **código-fonte** vive no repositório **privado**
[`eddysangalli/3MixReplayOBS`](https://github.com/eddysangalli/3MixReplayOBS).

## Instalar / atualizar

1. Baixe `3MixReplayOBS-Setup.exe` da release mais recente (aba **Releases**).
2. Execute como administrador e aponte para a pasta do OBS Studio 33
   (padrão `C:\Program Files\obs-studio`).
3. Abra o OBS: o plugin aparece em **Painéis → 3Mix Replay**.
   Alternativa manual (sem instalador): feche o OBS, baixe o `.zip` e copie a
   pasta `3mix-replay-obs` para `C:\ProgramData\obs-studio\plugins\`
   (o OBS 33 instalado procura plugins lá; no modo portátil, copie para
   `plugins\` na raiz da pasta portátil do OBS).

## Atualizações automáticas (só aviso)

Ao abrir, o plugin consulta `version.json` deste repositório (1× por sessão,
desligável no SETUP). Se houver versão nova, um selo **⬆ disponível** aparece
na barra superior — clique para baixar o instalador novo. Nenhuma
atualização é instalada automaticamente sem o seu clique.

## Requisitos

- Windows 10/11 x64
- OBS Studio 33.0.0 ou mais novo
- Sem GPU NVIDIA para o replay convencional e para o Super Slow por Blend (CPU).
  Optical Flow/Maxine (IA) estão em desenvolvimento: exigirão RTX Turing+/40-50
  com os SDKs oficiais instalados (não incluídos) — hoje o modo Auto usa Blend
  e o log/preflight avisam o motivo.
