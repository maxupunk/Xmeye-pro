# Análise das Bibliotecas Nativas (`config.arm64_v8a.apk`)

## 1. Inventário de Bibliotecas `.so` (ARM64-v8a)

Extraídas em `work/config.arm64_v8a/lib/arm64-v8a/`:

| Arquivo `.so` | Tamanho (Bytes) | Origem / Componente | Função Técnica |
|---|---:|---|---|
| `libFunSDK.so` | `35.605.704` | Xiongmai / JFTek | Motor principal C/C++: protocolo DVRIP, P2P XTSC, Nabto, OpenSSL, FFmpeg, decodificador de mídia, criptografia AES/MD5 |
| `libmlkitcommonpipeline.so` | `10.989.136` | Google MLKit | Pipeline nativo para leitura de QR Code |
| `libbarhopper_v3.so` | `4.946.720` | Google MLKit Barcode | Decodificador nativo de códigos de barras e QR Codes |
| `libvrsoft.so` | `1.227.216` | Xiongmai | Renderização esférica/VR OpenGL ES para câmeras panorâmicas |
| `libyuv.so` | `1.162.592` | Chromium libyuv | Conversão e escala rápida de quadros YUV420P -> RGB/NV21 via NEON |
| `libTargetTrack.so` | `711.976` | Xiongmai | Rastreamento de objetos em vídeo |
| `libtt_ugen_layout.so` | `440.672` | ByteDance Pangle Ads | Motor de layout nativo de anúncios da rede Pangle/TikTok |
| `libverbanr.so` | `365.600` | Monitoramento ANR | Captura de sinais de travamento (ANR) |
| `libnms.so` | `302.248` | Ad / Anti-fraud | Biblioteca auxiliar de telemetria de anúncios |
| `libfisheye.so` | `146.832` | Xiongmai | Dewarping de lentes fisheye 180°/360° |
| `libapminsightb.so` | `124.352` | ByteDance APM | Coleta nativa de telemetria e crash reporting |
| `libapminsighta.so` | `102.256` | ByteDance APM | Coleta nativa de telemetria e crash reporting |
| `libpglarmor.so` | `68.776` | ByteDance Pangle | Ofuscação/proteção do SDK de anúncios Pangle |
| `libyuv-decoder.so` | `10.008` | Wrapper JNI | Ponte JNI simples para conversão YUV |
| `libbuffer_pgl.so` | `9.000` | ByteDance Pangle | Buffer mmap de telemetria do SDK de anúncios |
| `libfile_lock_pgl.so` | `6.312` | ByteDance Pangle | Lock de arquivo nativo do SDK de anúncios |

---

## 2. Análise Interna da `libFunSDK.so`

A inspeção binária de símbolos e strings da `libFunSDK.so` revelou:

- **473 símbolos JNI exportados** sob o namespace `Java_com_lib_FunSDK_*`, mapeados diretamente para os métodos `public static native` de `com.lib.FunSDK`.
- **Módulos C++ estaticamente linkados dentro da `libFunSDK.so`:**
  1. **NetSDK / DVRIP Engine:** Implementa as máquinas de estado de socket TCP (`34567`) e UDP (`34569`), serialização JSON (`SystemInfo`, `ChannelTitle`, `NetWork.NetCommon`, `OPPTZControl`, `OPFileQuery`, `OPPlayBack`, `OPMonitor`, `OPTalk`, `KeepAlive`).
  2. **Algoritmo Sofia MD5:** Implementado em `Java_com_lib_FunSDK_DevMD5Encrypt`.
  3. **OpenSSL 1.1.x embutido:** Strings `OPENSSL_init_ssl`, `OPENSSL_cipher`, `AES_ECB_128`, `AES_CBC_128`.
  4. **FFmpeg / libavcodec embutido:** Decodificador H.264 (`h264`), H.265/HEVC (`hevc`) e áudio G.711A (`pcm_alaw`) / AAC, mais demuxer de quadros proprietários `00 00 01 FC/FD/FA/F9`.
  5. **P2P Cloud (XTSC / Nabto):** Usado apenas para acesso remoto via nuvem por Serial Number, completamente desnecessário quando operamos em rede local (LAN).

