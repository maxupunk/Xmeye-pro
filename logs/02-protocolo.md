# 2026-10-24 — Etapa 02: validação do protocolo no NVR real (10.0.0.10)

Scripts de prova (Python, scratch) confirmaram o protocolo DVRIP/NetSurveillance:

| Função | Mensagem (req/resp) | Resultado |
|---|---|---|
| Login (hash Sofia MD5, `DVRIP-Web`) | 1000/1001 | Ret 100, SessionID, ChannelNum 8, AliveInterval 21 s |
| Consulta de config `SystemInfo` | 1020/1021 | Firmware, hardware, nº de canais |
| Títulos dos canais `ChannelTitle` | 1048/1049 | 8 nomes (texto em Latin-1, não UTF-8) |
| Busca de gravações `OPFileQuery` | 1440/1441 | Lista com BeginTime/EndTime/FileName (paginar por EndTime) |
| Playback por tempo `OPPlayBack` | Claim 1424/1425 (2º socket com o mesmo SessionID), Start/Stop 1420/1421 | Mídia chega no 2º socket como msg 1422 |
| Descoberta LAN | UDP broadcast porta 34569, 1530 → 1531 | `NetWork.NetCommon` (HostIP em hex little-endian, SN, MAC, TCPPort) |
| Vídeo ao vivo RTSP | `rtsp://ip:554/user=U&password=P&channel=N&stream=S.sdp?real_stream` | 200 OK, H.264 |

Formato da mídia (msg 1422): quadros Xiongmai com prefixo `00 00 01 xx`:
- `FC` I-frame (cabeçalho de 16 bytes: codec, fps, largura/8, altura/8, data/hora, tamanho)
- `FD` P-frame (8 bytes: tamanho)
- `FA` áudio, `F9` info (8 bytes, tamanho em uint16 no offset 6)

Decisão de arquitetura: ao vivo por RTSP (libmpv, baixa latência); playback por DVRIP,
com demux para H.264/H.265 Annex B servido ao player por um proxy HTTP local (127.0.0.1).

