# Log 06 — Correção da Contagem de Canais, Rejeição de `Ret=205` e Streaming Nativo `OPMonitor` (H.264 + H.265/HEVC)

**Data:** 2026-10-24
**Etapa:** Diagnóstico e Correção de Múltiplos Canais e Reprodução de Vídeo Ao Vivo

## 1. Diagnóstico dos Problemas Reportados

Ao inspecionar o estado salvo em `%APPDATA%\com.master.xmeyelocal\xmeye_local_pro\shared_preferences.json` e o tráfego de rede com o NVR `10.0.0.10`, identificamos três causas raiz:

1. **Aceitação Indevida do Código `Ret = 205` (`EE_DVR_PASSWORD_NOT_VALID`):**
   - Em `DvripClient.loginAndFetchInfo`, a condição `if (ret != 100 && ret != 205)` tratava `Ret = 205` (senha inválida) como sucesso.
   - Quando o dispositivo foi adicionado com o usuário padrão `admin` e senha `***REMOVIDO***`, o NVR respondeu `Ret: 205, ChannelNum: 0`, fazendo o aplicativo salvar o NVR como um dispositivo de 1 único canal (`CH-01 CANAL 1`) e credenciais inválidas.
2. **Cálculo de Canais (`ChannelNum` vs `ExtraChannel`):**
   - No NVR `10.0.0.10`, o JSON de login (`msg_id = 1001`) retorna `"ChannelNum": 8` e `"ExtraChannel": 1` (canal composto zero). O número real de câmeras é obtido de `ChannelNum` (`8`), `SystemInfo.DigChannel` (`8`) e `ChannelTitle` (`8` títulos).
3. **Codecs Mistos H.264 e H.265 (HEVC) nos Canais do NVR:**
   - Na análise dos pacotes de mídia do NVR `10.0.0.10`:
     - Canais **1, 2 e 3** enviam vídeo em **H.264** (`00 00 01 FC 02`).
     - Canais **4, 5, 7 e 8** enviam vídeo em **H.265 / HEVC** (`00 00 01 FC 03`).
     - Canal **6** está sem sinal de câmera.
   - O servidor RTSP secundário do NVR (porta `554`) anuncia todos os fluxos como `H264/90000` no SDP, falhando em canais HEVC.
   - O protocolo nativo do XMEye Pro utiliza **`OPMonitor` (`msg_id = 1413` Claim no socket de dados com o mesmo `SessionID` do controle + `msg_id = 1410` Start no socket de controle -> pacotes `msg_id = 1412`)** na própria porta TCP `34567`.

## 2. Soluções Implementadas

- **[`dvrip_client.dart`](app/lib/data/network/dvrip_client.dart):**
  - Exige estritamente `Ret == 100` e traduz códigos de erro (`204`, `205`, `206`, etc.) em mensagens claras em português.
  - Corrige a contagem de canais para usar `ChannelTitle.length` / `ChannelNum` / `SystemInfo.DigChannel` (8 canais).
  - Adiciona `loginSessionOnly()` e `attachSession(int sessionId)` para que sockets secundários de mídia (`OPMonitor` / `OPPlayBack`) compartilhem o `SessionID` autenticado.
- **[`xiongmai_demuxer.dart`](app/lib/data/protocol/xiongmai_demuxer.dart):**
  - Lê o byte 4 do cabeçalho de 16 bytes do I-frame (`00 00 01 FC`) para identificar automaticamente se o canal é `'h264'` (`0x02`) ou `'hevc'` (`0x03`).
- **[`rtsp_url_builder.dart`](app/lib/data/network/rtsp_url_builder.dart):**
  - Implementa `LiveChannelProxy` (`OPMonitor` `1413/1410/1412`), que aguarda o primeiro I-frame, identifica o codec real (`.h264` ou `.hevc`), faz cache do keyframe inicial e serve o stream Annex-B limpo via loopback HTTP (`127.0.0.1`) para o `media_kit`.
  - Corrige `PlaybackProxyServer` (`OPPlayBack` `1424/1420/1422`) para reutilizar o `SessionID` do socket de controle via `attachSession`.
- **[`monitor_screen.dart`](app/lib/presentation/screens/monitor_screen.dart):**
  - Atualiza automaticamente a lista de canais do dispositivo ao abrir o monitor caso estivesse desatualizada.
  - Configura `NativePlayer` (`libmpv`) com `cache=no`, `untimed=yes`, `demuxer-lavf-probesize=32768` e `demuxer-lavf-analyzeduration=0` para renderização imediata.
  - Exibe taxa de bits real (`KB/s`) na barra superior e aviso claro de `"Sem sinal de vídeo"` nos canais desconectados (como o Canal 6).

