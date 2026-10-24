# Log 05 — Testes Unitários, Validação Real no NVR e Build de Release

**Data:** 2026-10-24
**Etapa:** 5 de 5 — Type-Check (`flutter analyze`), Testes (`flutter test`) e Compilação Nativa (`flutter build windows --release`)

## 1. Análise Estática e Type-Check (`flutter analyze`)
- Comando executado: `C:\Apps\flutter\bin\flutter.bat analyze`
- Resultado: **`No issues found!`** (0 erros, 0 avisos, 0 lints pendentes).

## 2. Testes Unitários e de Integração Real (`flutter test`)
- **Testes Unitários (`app/test/widget_test.dart`):**
  1. `DvripCryptoUtils.sofiaMd5`: Verifica geração determinística do hash Sofia MD5 de 8 caracteres.
  2. `DvripCryptoUtils.parseLittleEndianHexIp`: Verifica conversão de IPs hexadecimais `NetWork.NetCommon` (`"0x0a00000a"` -> `"10.0.0.10"`).
  3. `DvripCryptoUtils.decodePayloadString`: Verifica decodificação com fallback automático para `Latin-1` em nomes de canais acentuados (`"Terraço"`).
  4. `DvripPacket` & `DvripStreamFramer`: Verifica serialização do cabeçalho binário de 20 bytes little-endian e remontagem de pacotes TCP fragmentados.
  5. `XiongmaiDemuxer`: Verifica remoção dos cabeçalhos proprietários de 16 bytes (I-Frame `0xFC`) e 8 bytes (P-Frame `0xFD`, Áudio `0xFA`) produzindo stream H.264 Annex-B puro.
  6. `RtspUrlBuilder`: Verifica construção da URL RTSP `real_stream` na porta `554`.
- **Teste de Integração em Rede Real (`app/test/live_nvr_smoke_test.dart`):**
  7. Executado contra o NVR real na LAN (`10.0.0.10:34567` / UDP `34569`):
     - Descobriu automaticamente o NVR `10.0.0.10` via broadcast UDP `34569` bindado em cada interface IPv4 ativa.
     - Autenticou via `DvripClient.loginAndFetchInfo` (Sofia MD5).
     - Validou os 8 canais e os nomes reais configurados (`"Casa fachada"`, `"Terraço"`, `"Assist Fachada"`, etc.).
     - Validou a consulta `OPFileQuery` (`msg_id = 1440/1441`) retornando as gravações `.h264` do dia.
- Resultado final: **`00:02 +7: All tests passed!`**

## 3. Build de Release Windows Desktop
- Comando executado: `C:\Apps\flutter\bin\flutter.bat build windows --release`
- Artefato gerado:
  - `app\build\windows\x64\runner\Release\xmeye_local_pro.exe` (acompanhado das DLLs nativas de aceleração de vídeo `libmpv-2.dll` / `media_kit_video_plugin.dll`).

