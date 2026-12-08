# AGENTS.md — Guia de Instruções para Agentes de IA

> **Atenção Agente:** Este documento foi criado para orientar qualquer agente de IA que for continuar o desenvolvimento deste projeto. Ele resume as decisões arquiteturais críticas, regras do projeto, armadilhas já resolvidas e os comandos essenciais de compilação e teste.

---

## 1. Perfil de Atuação e Diretrizes Globais

Ao trabalhar neste repositório, atue estritamente como um **Engenheiro de Software Sênior e Tech Lead**:
1. **Consistência e Clean Architecture:** Mantenha os padrões de pastas em `app/lib/` (`core/`, `data/`, `domain/`, `presentation/`). Não introduza novos padrões arquiteturais sem necessidade justificada.
2. **SOLID e DRY:** Funções pequenas, com responsabilidade única. Reutilize componentes e demuxers existentes.
3. **Programação Defensiva:**
   - Faça verificações explícitas de nulidade e tipos antes de manipular payloads JSON ou streams de rede.
   - Trate operações de I/O, sockets TCP, parsing JSON e codecs em blocos `try/catch` adequados.
   - Nunca assuma que o gravador responde apenas no caminho feliz.
4. **Verificação Obrigatória:**
   - **Sempre** execute o type-check antes de concluir qualquer tarefa:
     ```powershell
     cd app; C:\Apps\flutter\bin\flutter.bat analyze
     ```
   - O projeto deve se manter sempre com **0 problemas** (`No issues found!`).

---

## 2. Decisões Arquiteturais e Armadilhas Críticas Já Resolvidas

### 2.1 Vídeo Nunca Achatado (Surveillance Aspect Ratio Inviolável)
- **Problema Antigo:** Câmeras com proporção nativa 16:9 ficavam esmagadas/achatadas quando a janela do PC ficava larga ou estreita.
- **Solução Mandatória:**
  - O contêiner de mosaico de monitoramento (`_buildVideoGrid` em `monitor_screen.dart`) **DEVE** estar sempre encapsulado em:
    ```dart
    Container(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: _buildVideoGrid(channels),
        ),
      ),
    )
    ```
  - No player `Video(...)`, use **exclusivamente `fit: BoxFit.contain`**. **NUNCA use `BoxFit.fill`** para câmeras de segurança, pois distorce a geometria óptica.

### 2.2 Protocolo DVRIP (Porta 34567) e Códigos de Retorno
- Gravadores Xiongmai usam pacotes TCP com cabeçalho de 20 bytes e corpo JSON/Binário.
- **Código `Ret = 205`:** O gravador pode retornar `Ret: 205` em transições de canal ou requisições repetidas. **Não encerre a sessão nem lance exceção fatal**; ignore ou trate como transição normal.
- **Descoberta de Canais do NVR:** O número total de canais deve ser lido de `SystemInfo.ChannelNum` e `ChannelTitle`. O NVR pode ter 8 ou mais canais enquanto apenas uma câmera física está conectada no momento.

### 2.3 Fluidez de Vídeo e Pipeline MPEG-TS
- O vídeo não vem em RTSP puro; o gravador envia pacotes com cabeçalhos proprietários Xiongmai (`OPMonitor` e `OPPlay`).
- `XiongmaiDemuxer` extrai NAL units H.264 / HEVC.
- `MpegTsMuxer` encapsula os frames em tempo real para um servidor HTTP/Socket local consumido pelo `media_kit` (libmpv).
- Isso garante reprodução fluida de 15 a 25 FPS sem atraso cumulativo e sem "supapos".

### 2.4 Câmeras de Lente Dupla (Dual Lens — Ex: CH-06)
- Câmeras com 2 lentes possuem dois sensores ópticos empilhados verticalmente no mesmo fluxo (resolução alta e estreita).
- São suportados dois modos de exibição:
  - `doubleHeight`: ocupa 100% da altura da coluna no mosaico.
  - `splitLenses`: corta o quadro ao meio, gerando duas células 16:9 independentes (lente superior e lente inferior).

### 2.5 Persistência e Dimensionamento da Janela Windows (Win32)
- Localizado em `app/windows/runner/win32_window.cpp` e `flutter_window.cpp`.
- A janela salva tamanho, posição e estado maximizado no registro: `HKEY_CURRENT_USER\Software\XmeyeLocalPro\Window`.
- A posição é salva em `WM_EXITSIZEMOVE`, `WM_CLOSE` e `WM_DESTROY`.
- Ao inicializar, `GetOptimalBounds` consulta `SPI_GETWORKAREA` e valida contra `MonitorFromRect`: a janela nunca abre fora da tela de notebooks ou monitores desconectados.
- Tamanho inicial ideal: proporção ~0.85 (~800x940), centralizada na tela.

### 2.6 Reprodução Remota (Playback) e Horário de Evento Real
- O tempo exibido na tela de reprodução **DEVE ser o horário real do evento** gravado (ex: `2026-10-24 14:35:10`), correspondendo ao OSD da câmera, e **NÃO** a duração relativa do vídeo (`00:01 / 00:02`).
- A linha do tempo possui 6 níveis de zoom (`24h`, `12h`, `4h`, `1h`, `30m`, `10m`) com cores por tipo de evento (azul = normal, laranja = movimento, vermelho = alarme).

### 2.7 NVR × Câmera (`DeviceKind`) e Escopo das Configurações
- O tipo é resolvido por `DeviceKind.resolve` (`domain/entities/device_kind.dart`): `IPC` → câmera; `DVR/HVR/XVR` → DVR; demais por quantidade de canais. Use `device.kind` e `formatChannelCount` para textos; **não escreva "NVR" fixo** na UI.
- Antes do login, `ILanDiscoveryService.probeHost(ip)` identifica o tipo sem credenciais (unicast UDP 34569, encerra ao receber a resposta).
- `NvrSettingsScreen` tem dois escopos: use `NvrSettingsScreen.openDevice(...)` (menu do aparelho) ou `NvrSettingsScreen.openCamera(..., channel:)` (câmera do canal: IP via `NetWork.RemoteDeviceV3`, fluxo, movimento, gravação). As abas vêm de `sectionsFor(...)`.
- Usuários: `DvripUserService` + `DeviceUsersPanel` (validado em HVR real). Listar `Users` 1472/`Groups` 1474 e criar `User` 1482 usam o envelope `{Name, <Name>: data}`; **alterar 1484, excluir 1486 e trocar senha 1488 usam corpo plano** via `requestRawJson` (o envelope é recusado com Ret=101/106). Excluir uma conta com sessão aberta retorna Ret=104. Ao trocar a senha da própria conta, a credencial salva no app é atualizada.
- Câmeras do NVR: em `NetWork.RemoteDeviceV3` o `Enable` do decodificador pode vir `false` com o canal funcionando (use o `Enable` do canal); `NetWork.RemoteDevice` (legado) traz valores de fábrica (`192.168.0.10`). `CameraVersionInfo.[ch]` pode retornar Ret=607 (sem suporte).
- Novos comandos DVRIP devem usar `DvripClient.requestJson(...)` em um serviço próprio, em vez de crescer o `DvripClient`.

### 2.8 Atualização Automática e Releases
- `GithubReleaseService` (`data/update/`) consulta `releases/latest` (repositório em `AppReleaseConfig`, sobrescrevível por `--dart-define=UPDATE_REPOSITORY`). `AppUpdateInstaller` baixa, valida SHA-256 (`checksums.txt`) e instala: APK via canal nativo `xmeye_local_pro/updater` (`UpdaterChannel.kt` + FileProvider), Setup Inno silencioso no Windows, substituição de pasta no Windows portátil/Linux.
- A UI fica em `presentation/widgets/update/app_update_flow.dart`. Falhas de rede na verificação automática nunca devem bloquear o app.
- **Não renomeie os artefatos** gerados em `.github/workflows/release.yml` sem ajustar `AppUpdateInfo.packageFor`.
- Releases são disparados por tag `vX.Y.Z`. O APK de release precisa sempre da mesma chave (`key.properties`/secrets `ANDROID_*`); **nunca versione `key.properties` ou `.jks`**.
- O Flutter 3.50 deprecou `package:flutter/material.dart`: use `package:material_ui/material_ui.dart`.

### 2.9 Dados Sensíveis
- Nunca grave senhas reais, IPs/MACs de equipamentos reais ou caminhos locais em código, testes, docs ou logs. Testes ao vivo leem `XMEYE_TEST_HOST/USER/PASS` do ambiente.

---

## 3. Comandos Essenciais para o Agente

### 3.1 Verificação de Código (Obrigatório antes de encerrar)
```powershell
cd app
C:\Apps\flutter\bin\flutter.bat analyze
```

### 3.2 Executar em Desenvolvimento
- **Windows Desktop:**
  ```powershell
  cd app
  C:\Apps\flutter\bin\flutter.bat run -d windows
  ```
- **Android (USB / Emulador):**
  ```powershell
  adb devices
  cd app
  C:\Apps\flutter\bin\flutter.bat run -d <device_id>
  ```

### 3.3 Gerar Instaladores e Pacotes de Produção
O repositório possui scripts automatizados que compilam e empacotam os instaladores em `dist/`:
- **Via Batch na raiz:**
  - `.\build.bat windows` — Compila o `Setup.exe` (Inno Setup) e `Portable.zip`.
  - `.\build.bat android` — Compila o APK release `XMEye-Local-Pro-vX.X.X.apk`.
  - `.\build.bat install` — Compila o APK e instala diretamente no celular via ADB.
  - `.\build.bat all` — Compila instaladores para todas as plataformas.
- **Via PowerShell direto:**
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\build.ps1" -Platform All
  ```

---

## 4. Como Consultar o Código Oficial Descompilado

Quando precisar entender novos comandos do protocolo ou implementar novas funcionalidades:
1. **Onde está:** Na pasta `decompiled/` (não versionada no Git, mantida localmente).
2. **Classes Chave para Consultar:**
   - `decompiled/jadx/sources/com/lib/FunSDK.java` — Definições de constantes, tipos de mensagens e comandos nativos.
   - `decompiled/jadx/sources/com/manager/device/` — Gerenciadores de conexão, busca de dispositivos e controle.
   - `decompiled/jadx/sources/com/mobile/myeye/` — Lógica das telas, PTZ, intercom e configurações.
3. **Documentação já extraída:**
   - Consulte antes os arquivos em `docs/` (`PROTOCOLO.md`, `FLUXOS.md`, `SDK_DISPOSITIVO.md`, `TELAS.md`).

---

## 5. Próximos Recursos Previstos no Roadmap

Caso a solicitação do usuário envolva novas etapas do projeto:
1. **Controle PTZ Completo:** Envio de comandos direcionais (`PTZControl`: Up, Down, Left, Right, ZoomIn, ZoomOut, Presets) sobre o socket de controle DVRIP.
2. **Áudio Bidirecional (Talk / Intercom):** Captura de microfone do celular/PC, codificação em G.711A (8kHz 16-bit mono) e envio de pacotes de fala via sub-stream DVRIP.
3. **Configurações Remotas do NVR:** Telas para ajuste de codificação (FPS, Bitrate, Qualidade), ajuste de data/hora do gravador e sensibilidade de detecção de movimento.
4. **Push de Alarmes / Eventos em Tempo Real:** Socket permanente escutando mensagens assíncronas `NetAlarm` do gravador para exibir notificações com miniatura do evento.

