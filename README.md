# XMEye Local Pro (Open Source)

> **Cliente de videomonitoramento local para gravadores DVR/NVR e câmeras IP Xiongmai (Sofia/NetSDK), desenvolvido em Flutter para Windows Desktop x64 e Android Mobile.**
> 
> Projeto focado em alto desempenho, baixa latência, operação 100% local (sem dependência de nuvem P2P chinesa), fidelidade visual com o app oficial XMEye Pro e código limpo seguindo princípios **SOLID** e **Clean Architecture**.

---

## 📑 Sumário

- [1. Visão Geral do Projeto](#1-visão-geral-do-projeto)
- [2. Arquitetura e Engenharia Reversa](#2-arquitetura-e-engenharia-reversa)
  - [2.1 Protocolo DVRIP (Porta 34567)](#21-protocolo-dvrip-porta-34567)
  - [2.2 Pipeline de Vídeo de Baixa Latência (OPMonitor + MPEG-TS)](#22-pipeline-de-vídeo-de-baixa-latência-opmonitor--mpeg-ts)
  - [2.3 Câmeras de Lente Dupla (Dual Lens)](#23-câmeras-de-lente-dupla-dual-lens)
  - [2.4 Proporção Geométrica e Persistência de Janela no Windows](#24-proporção-geométrica-e-persistência-de-janela-no-windows)
  - [2.5 Reprodução Remota com Linha do Tempo Zoomável](#25-reprodução-remota-com-linha-do-tempo-zoomável)
- [3. Geração Rápida de Instaladores (Windows e Android)](#3-geração-rápida-de-instaladores-windows-e-android)
  - [3.1 Menu Interativo com 1 Clique (`build.bat`)](#31-menu-interativo-com-1-clique-buildbat)
  - [3.2 Parâmetros de Linha de Comando](#32-parâmetros-de-linha-de-comando)
  - [3.3 Artefatos Gerados na Pasta `dist/`](#33-artefatos-gerados-na-pasta-dist)
  - [3.4 CI/CD e Publicação de Versões (GitHub Actions)](#34-cicd-e-publicação-de-versões-github-actions)
  - [3.5 Atualização Automática do App](#35-atualização-automática-do-app)
- [4. Estrutura de Pastas do Repositório](#4-estrutura-de-pastas-do-repositório)
- [5. Guia para Prosseguir o Desenvolvimento](#5-guia-para-prosseguir-o-desenvolvimento)
  - [5.1 Execução em Modo de Desenvolvimento](#51-execução-em-modo-de-desenvolvimento)
  - [5.2 Padrões de Código e Diretrizes](#52-padrões-de-código-e-diretrizes)
  - [5.3 Como Usar a Engenharia Reversa (`decompiled/`)](#53-como-usar-a-engenharia-reversa-decompiled)
  - [5.4 Histórico Técnico e Logs](#54-histórico-técnico-e-logs)

---

## 1. Visão Geral do Projeto

O objetivo deste projeto é recriar de forma independente (*clean-room implementation*) as capacidades do aplicativo comercial **XMEye Pro**, trazendo:
1. **Conexão Direta em Rede Local / VPN:** Conecta-se diretamente aos gravadores NVR/DVR na porta TCP 34567, eliminando latências e servidores intermediários na nuvem.
2. **Suporte Multiplataforma Nativo:** Código unificado em Dart/Flutter com renderização acelerada por hardware via `media_kit` (libmpv) no Windows e Android.
3. **Mosaico Inteligente:** Visualização em 1, 4, 9 ou 16 telas com troca rápida de canais e adaptação para câmeras de lente dupla.
4. **Reprodução Remota Sincronizada:** Busca de gravações por data e tipo de evento (movimento, alarme, contínuo) com navegação fluida por linha do tempo.

---

## 2. Arquitetura e Engenharia Reversa

### 2.1 Protocolo DVRIP (Porta 34567)
Os gravadores Xiongmai utilizam um protocolo binário proprietário sobre TCP com cabeçalho de 20 bytes:
- `Head`: `0xFF`
- `Version`: `0x00`
- `SessionId`: Identificador único de 32 bits fornecido no login.
- `SequenceNumber`: Contador incremental de pacotes.
- `MessageId`: Código do comando (ex: `1000` = Login, `1410` = Monitor/Vídeo, `1420` = Playback, `1020` = Config).
- `DataLength`: Tamanho do corpo JSON ou binário subsequente.

> **Regra Importante:** O gravador pode responder a comandos com `Ret: 205` caso haja transição de canal ou requisição repetida. O código do cliente trata retornos de status sem derrubar a conexão.

### 2.2 Pipeline de Vídeo de Baixa Latência (OPMonitor + MPEG-TS)
- O fluxo de monitoramento (`OPMonitor`) envia frames compactados com cabeçalhos proprietários Xiongmai.
- O demuxer interno (`XiongmaiDemuxer`) extrai pacotes NAL H.264 / HEVC e áudio G.711A.
- O muxer em tempo real (`MpegTsMuxer`) converte esses frames em um stream MPEG-TS contínuo transmitido por socket local para o player `media_kit`.
- Essa arquitetura elimina atrasos, "engasgos" e o efeito de "vídeo em supapo", garantindo sincronismo estável de ~15-25 FPS.

### 2.3 Câmeras de Lente Dupla (Dual Lens)
Câmeras como a **CH-06** possuem dois sensores ópticos empilhados verticalmente no mesmo fluxo de vídeo (3840x1080 ou 1920x2160):
- **Modo Dobro de Altura (`doubleHeight`):** Atribui 100% de altura à câmera de lente dupla no mosaico e organiza as outras câmeras nas colunas laterais.
- **Modo Lentes Divididas (`splitLenses`):** Divide matematicamente o quadro em duas metades (superior e inferior), gerando duas células 16:9 limpas.

### 2.4 Proporção Geométrica e Persistência de Janela no Windows
- **Aspect Ratio 16:9 Inviolável:** O contêiner de monitoramento é encapsulado com `Center(child: AspectRatio(aspectRatio: 16 / 9, ...))` e `BoxFit.contain`. Vídeos nunca são achatados ou esticados, independentemente de a janela estar larga, estreita ou em tela cheia.
- **Persistência de Janela no Registro do Windows:** A posição `(X, Y)`, largura, altura e estado maximizado são gravados em `HKCU\Software\XmeyeLocalPro\Window` no momento em que o usuário redimensiona (`WM_EXITSIZEMOVE`) ou fecha a janela (`WM_CLOSE` / `WM_DESTROY`).
- **Proteção Contra Janela Fora da Tela:** Ao iniciar, o app consulta a área de trabalho do monitor ativo (`SPI_GETWORKAREA`). Se o usuário desconectou um monitor secundário ou reduziu a resolução, a janela é trazida de volta e ajustada (*clamped*) para permanecer 100% visível.
- **Tamanho Inicial Recomendado:** Inicia com proporção ~0.85 (aproximadamente 800x940), centralizada na tela, garantindo que o mosaico 16:9 e os controles fiquem totalmente visíveis sem rolagem.

### 2.5 Reprodução Remota com Linha do Tempo Zoomável
- **Sincronismo com Horário Real:** O indicador de reprodução exibe a hora real da gravação (OSD da câmera, ex: `2026-10-24 14:35:10`) e não o tempo relativo do arquivo (`00:01 / 00:02`).
- **Linha do Tempo com 6 Níveis de Zoom:** `24h`, `12h`, `4h`, `1h`, `30m` e `10m`.
- **Cores por Tipo de Evento:**
  - 🔵 Azul: Gravação Regular / Contínua.
  - 🟠 Laranja: Detecção de Movimento.
  - 🔴 Vermelho: Alarme / Inteligência de Vídeo.

---

## 3. Geração Rápida de Instaladores (Windows e Android)

Para compilar e gerar os instaladores de produção sem complicação, utilize o script mestre incluído na raiz do projeto.

### 3.1 Menu Interativo com 1 Clique (`build.bat`)
Dê um **duplo clique** no arquivo `build.bat` no Windows Explorer ou execute no terminal:

```cmd
build.bat
```

Será exibido o menu interativo:
```text
==============================================================
          GERADOR DE INSTALADORES - XMEYE LOCAL PRO
==============================================================

  [1] Gerar Instaladores para TUDO (Windows + Android)
  [2] Gerar Instalador apenas para WINDOWS (Setup .exe + Portable .zip)
  [3] Gerar Instalador apenas para ANDROID (Release .apk)
  [4] Gerar e Instalar no celular Android conectado (ADB)
  [5] Limpar cache (Clean) e Recompilar Tudo
  [0] Sair

==============================================================
Escolha uma opção [0-5]:
```

### 3.2 Parâmetros de Linha de Comando
Você também pode invocar comandos diretamente:

```cmd
:: Compila tudo (Windows Setup + Portable + Android APK)
build.bat all

:: Compila instaladores para Windows (Setup .exe e Portable .zip)
build.bat windows

:: Compila pacote APK Release para Android
build.bat android

:: Compila o APK e instala diretamente no celular via cabo USB (ADB)
build.bat install

:: Limpa cache (flutter clean) e recompila tudo do zero
build.bat clean
```

### 3.3 Artefatos Gerados na Pasta `dist/`

Os instaladores gerados são gravados em `dist/`:

| Arquivo | Plataforma | Tipo | Descrição |
| :--- | :--- | :--- | :--- |
| `dist/windows/XMEye-Local-Pro-v1.0.0-Setup.exe` | Windows | **Instalador Oficial** | Instalador executável via Inno Setup com assistente em Português/Inglês, ícone oficial, atalhos na Área de Trabalho e Menu Iniciar, e desinstalador limpo. |
| `dist/windows/XMEye-Local-Pro-v1.0.0-Windows-x64-Portable.zip` | Windows | **Portátil** | Pacote ZIP descompactável que roda diretamente sem necessidade de instalação. |
| `dist/android/XMEye-Local-Pro-v1.0.0.apk` | Android | **APK Release** | Pacote APK universal pronto para instalação em smartphones e tablets Android. |
| `dist/checksums.txt` | Geral | **Integridade** | Hashes de verificação SHA-256 de todos os artefatos gerados. |

### 3.4 CI/CD e Publicação de Versões (GitHub Actions)

| Workflow | Quando roda | O que faz |
| :--- | :--- | :--- |
| [`ci.yml`](.github/workflows/ci.yml) | Push em `main` e Pull Requests | `flutter analyze` + `flutter test` |
| [`release.yml`](.github/workflows/release.yml) | Tag `vX.Y.Z` (ou manual) | Testa e compila **APK Android**, **Setup.exe + ZIP portátil Windows** e **tar.gz Linux x64**, gera `checksums.txt` e publica o GitHub Release |

**Publicar uma nova versão:**
```bash
git tag v1.0.1
git push origin v1.0.1
```
A versão do app (`--build-name`) vem da tag e o `--build-number` do número da execução do workflow, então não é preciso editar o `pubspec.yaml`.

**Assinatura Android (obrigatória para releases):** todas as versões precisam ser assinadas com a mesma chave, senão o Android recusa instalar a atualização por cima. A chave fica **fora do Git** (`app/android/key.properties` + arquivo `.jks`, ambos ignorados). Para cadastrar os secrets do workflow (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`):
```powershell
powershell -ExecutionPolicy Bypass -File scripts\set-android-secrets.ps1
```
> Guarde uma cópia de segurança do `.jks` e das senhas. Se a chave for perdida, os usuários terão que desinstalar o app para instalar versões novas.

**Linux:** o pacote `tar.gz` requer `libmpv` instalado (`sudo apt install libmpv2`).

### 3.5 Atualização Automática do App

- Ao abrir (no máximo a cada 6 h) e pelo botão **Configurações → Atualizações → Verificar agora**, o app consulta `releases/latest` do repositório no GitHub (somente leitura, nenhum dado é enviado). A verificação automática pode ser desligada na mesma tela.
- O pacote da plataforma é baixado e conferido com o SHA-256 do `checksums.txt` antes de instalar:
  - **Android:** abre o instalador do sistema (na primeira vez pede a permissão "instalar apps desconhecidos").
  - **Windows instalado:** executa o `Setup.exe` em modo silencioso, que fecha e reabre o app.
  - **Windows portátil / Linux:** substitui os arquivos da pasta do app após ele fechar e o reabre.
- Para tornar uma versão **obrigatória**, inclua `[obrigatoria]` nas notas do Release: o diálogo não poderá ser dispensado.
- Forks podem apontar para o próprio repositório com `--dart-define=UPDATE_REPOSITORY=dono/repositorio`.
- **Os nomes dos arquivos anexados ao Release fazem parte do contrato do atualizador** (`*.apk`, `*-Setup.exe`, `*Windows*.zip`, `*Linux*.tar.gz`, `checksums.txt`).

---

## 4. Estrutura de Pastas do Repositório

```text
├── app/                      # Código-fonte principal da aplicação Flutter
│   ├── android/              # Configurações do Android nativo (Gradle, Manifest)
│   ├── windows/              # Runner nativo Windows C++ (Win32Window, WndProc, DPI)
│   │   └── runner/           # Lógica Win32 de persistência e proporção de janela
│   ├── lib/                  # Código Dart (Clean Architecture)
│   │   ├── core/             # Cores, temas, constantes e utilitários
│   │   ├── data/             # Implementação DVRIP, demuxer, muxer MPEG-TS, sockets
│   │   ├── domain/           # Entidades (Device, Channel, RecordSegment) e contratos
│   │   └── presentation/     # Telas (DeviceList, MonitorScreen, PlaybackScreen)
│   └── pubspec.yaml          # Dependências e versão oficial do projeto
├── build.bat                 # Script batch com menu interativo para gerar instaladores
├── scripts/                  # Scripts de automação e empacotamento
│   ├── build.ps1             # Motor de compilação PowerShell (Windows + Android)
│   └── installer.iss         # Script do Inno Setup para compilar o Setup.exe
├── docs/                     # Documentação de arquitetura da engenharia reversa
│   ├── PROTOCOLO.md          # Especificação técnica completa do protocolo DVRIP
│   ├── FLUXOS.md             # Diagramas de sequência de login, monitor e playback
│   ├── SDK_DISPOSITIVO.md    # Estruturas de canais e capacidades Xiongmai
│   └── TELAS.md              # Mapeamento de telas do app oficial
├── logs/                     # Relatórios técnicos cronológicos de cada fase desenvolvida
└── decompiled/               # Código Java descompilado do APK oficial (apenas referência)
```

---

## 5. Guia para Prosseguir o Desenvolvimento

### 5.1 Execução em Modo de Desenvolvimento

#### Executar no Windows:
```bash
cd app
flutter run -d windows
```

#### Executar no Android:
1. Conecte o aparelho com a **Depuração USB** ativada.
2. Verifique o dispositivo:
   ```bash
   adb devices
   ```
3. Execute:
   ```bash
   cd app
   flutter run -d <device-id>
   ```

### 5.2 Padrões de Código e Diretrizes (Importante)
- **Consistência e Clean Architecture:** Mantenha a separação rígida entre `data/` (protocolos, rede), `domain/` (regras e entidades) e `presentation/` (widgets e telas).
- **Tratamento Defensivo:** Nunca assuma que o gravador responde no caminho feliz. Trate timeouts de socket, erros `Ret != 100`, desconexões de rede e streams corrompidos sem travar a interface.
- **Análise Estática Obrigatória:** Sempre rode `flutter analyze` na pasta `app/` antes de concluir qualquer alteração. O repositório deve se manter com **0 erros e 0 avisos**.
- **Nunca Versionar Binários Pesados:** Pacotes `.apk`, `.xapk`, pastas de build e ferramentas de compilação permanecem rigorosamente ignorados no [`.gitignore`](.gitignore).

### 5.3 Como Usar a Engenharia Reversa (`decompiled/`)
A pasta `decompiled/` contém o código Java extraído via JADX do APK original do XMEye Pro. Quando surgir uma dúvida sobre comandos, parâmetros JSON ou novas funcionalidades (como controle de PTZ, envio de áudio bidirecional *Talk*, ou alertas de inteligência artificial):
1. Pesquise pelas classes em `decompiled/com/lib/FunSDK` ou `decompiled/com/manager/device`.
2. Consulte os parâmetros JSON esperados no gravador.
3. Implemente a solução de forma limpa e moderna em Dart dentro de `app/lib/data/protocol/`.

### 5.4 Histórico Técnico e Logs
Para entender decisões de design ou soluções de problemas anteriores, consulte os relatórios técnicos em [`logs/`](logs/):
- [`02-protocolo.md`](logs/02-protocolo.md): Análise detalhada do protocolo Sofia/DVRIP.
- [`07-solucao-mosaico-4-canais-e-latencia.md`](logs/07-solucao-mosaico-4-canais-e-latencia.md): Solução de latência com pipeline MPEG-TS.
- [`09-fluidez-de-video-sem-supapo-e-lente-dupla.md`](logs/09-fluidez-de-video-sem-supapo-e-lente-dupla.md): Eliminação de engasgos e suporte a lentes duplas.
- [`11-layout-lista-cameras-e-zoom-timeline-playback.md`](logs/11-layout-lista-cameras-e-zoom-timeline-playback.md): Linha do tempo zoomável e horários sincronizados.
- [`12-proporcao-janela-windows-e-aspect-ratio-video.md`](logs/12-proporcao-janela-windows-e-aspect-ratio-video.md): Persistência de janela e proporção 16:9 anti-achatamento.
- [`13-automacao-geracao-instaladores-windows-android.md`](logs/13-automacao-geracao-instaladores-windows-android.md): Automação completa de instaladores Inno Setup e APK.
