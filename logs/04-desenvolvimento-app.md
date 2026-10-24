# Log 04 — Desenvolvimento da Aplicação Clean-Room Multiplataforma (`app/`)

**Data:** 2026-10-24
**Etapa:** 4 de 5 — Implementação da Arquitetura Limpa (SOLID + DRY) para Windows Desktop e Android

## 1. Estrutura Arquitetural Implementada (`app/lib/`)

A aplicação `xmeye_local_pro` foi construída do zero seguindo **Clean Architecture**, **SOLID** e **DRY**, dividida em 4 camadas desacopladas:

### Camada `core/`
- `core/theme/xmeye_theme.dart`: Paleta oficial extraída de `res/values/colors.xml` (`#5A92FC` primário, `#F0EEEF` fundo, `#444444` fundo de célula de vídeo, `#33ACFF` borda de canal ativo e indicador online, `#FE5353` indicador de gravação).
- `core/utils/sofia_md5.dart`: Implementação limpa do hash de senha proprietário **Sofia MD5** de 8 caracteres (`DvripCryptoUtils.sofiaMd5`), parser de IP hexadecimal little-endian (`parseLittleEndianHexIp`) e decodificador resiliente `UTF-8` com fallback automático para `Latin-1` (`decodePayloadString`).
- `core/utils/result.dart`: Tipo algébrico selado `Result<T>` (`Success<T>` / `Failure<T>`) garantindo tratamento explícito de falhas de I/O e rede.

### Camada `domain/`
- `domain/entities/device_entity.dart`: Entidades imutáveis `DeviceEntity`, `ChannelEntity`, `DiscoveredDevice`, `RecordingSegment`, `StreamQuality` e `PtzCommand`.
- `domain/repositories/i_device_repository.dart`: Interfaces `IDeviceRepository`, `ILanDiscoveryService` e `DvripSessionInfo` (Princípio da Inversão de Dependência — DIP).

### Camada `data/`
- `data/protocol/dvrip_packet.dart`: Empacotador binário little-endian de 20 bytes (`DvripPacket`) e reconstruidor de stream TCP fragmentado (`DvripStreamFramer`).
- `data/protocol/xiongmai_demuxer.dart`: Demuxer em tempo real dos quadros proprietários Xiongmai (`00 00 01 FC/FE` I-frame 16B, `00 00 01 FD` P-frame 8B, `00 00 01 FA` áudio G.711A 8B, `00 00 01 F9` info 8B) para stream de vídeo **H.264/H.265 Annex-B puro**.
- `data/network/dvrip_client.dart`: Cliente TCP `34567` completo com login Sofia MD5 (`1000/1001`), Keep-Alive periódico (`1006`), `SystemInfo` (`1020/1021`), `ChannelTitle` (`1048/1049`), controle PTZ (`1400`) e busca de gravações `OPFileQuery` (`1440/1441`).
- `data/network/lan_discovery_service.dart`: Descoberta automática de dispositivos na LAN via broadcast UDP na porta `34569` (`1530/1531`).
- `data/network/rtsp_url_builder.dart`: Construtor de URLs RTSP de baixa latência (`RtspUrlBuilder`) e servidor HTTP local (`PlaybackProxyServer` em `127.0.0.1:0`) que converte pacotes `OPPlayBack` (`1424/1420/1422`) em stream H.264 Annex-B para o player `media_kit`.
- `data/repositories/local_device_repository.dart`: Persistência local de dispositivos e gerenciamento de snapshots PNG no Álbum Local.

### Camada `presentation/`
- `presentation/screens/main_page_screen.dart`: Abre diretamente no Modo Local (3 abas: **Dispositivos**, **Álbum Local** e **Configurações**), eliminando 100% a tela de login cloud e o popup repetitivo de termos de uso.
- `presentation/screens/device_list_screen.dart`: Lista expansível de NVRs e câmeras locais com indicador Online/Offline, expansão de canais (`CH-01..CH-08`) e atalhos para preview em mosaico ou reprodução remota.
- `presentation/screens/add_device_screen.dart`: Adição manual por IP/Porta (carregando automaticamente a quantidade e os nomes reais dos canais do NVR) e aba de **Busca na Rede Local (LAN UDP 34569)** com seleção em 1 clique.
- `presentation/screens/monitor_screen.dart`: Mosaico de vídeo ao vivo com suporte a **1, 4, 9 e 16 telas**, seleção por clique, **duplo clique para maximizar/restaurar canal**, paginação de canais, troca instantânea **HD / SD**, áudio, captura de foto (Snapshot), tela cheia e **Console PTZ** completo (8 direções, velocidade 1..8, Zoom, Foco e Presets).
- `presentation/screens/playback_screen.dart`: Reprodução remota de gravações do HD do NVR com seletor de data/canal, **Linha do Tempo visual de 24 horas** (`CustomPainter`) e lista de segmentos `.h264`.
- `presentation/screens/album_screen.dart`: Galeria local de capturas com zoom interativo e exclusão.

