# Log 03 — Documentação Completa da Engenharia Reversa (`docs/`)

**Data:** 2026-10-24
**Etapa:** 3 de 5 — Documentação Arquitetural, Mapeamento de Classes, SDK Nativo e Protocolo

## Ações Realizadas
1. **Inspeção Binária das Bibliotecas Nativas (`config.arm64_v8a.apk`):**
   - Inventariadas todas as 16 bibliotecas `.so` em `work/config.arm64_v8a/lib/arm64-v8a/`.
   - Extraídos e catalogados os **473 símbolos JNI** exportados por `libFunSDK.so` (`Java_com_lib_FunSDK_*`) e as strings de comandos do protocolo DVRIP.
2. **Validação do Demuxer de Mídia Proprietário Xiongmai (`00 00 01 FC/FD/FA/F9`):**
   - Testado o parser binário sobre `1.088.928` bytes reais capturados via `OPPlayBack` (`msg_id = 1422`) do NVR `10.0.0.10`.
   - Extraídos com 100% de precisão `1.122` quadros (I-frames `0xFC` com header de 16 bytes, P-frames `0xFD` com header de 8 bytes e quadros de áudio G.711A `0xFA` com header de 8 bytes), gerando `918.200` bytes de stream H.264 Annex-B puro (`00 00 00 01 27 4d ...`).
3. **Geração dos 10 Documentos Técnicos em `docs/`:**
   - `docs/FERRAMENTAS.md`
   - `docs/ARQUITETURA.md`
   - `docs/TELAS.md`
   - `docs/FLUXOS.md`
   - `docs/CLASS_MAP.md`
   - `docs/SDK_DISPOSITIVO.md`
   - `docs/PROTOCOLO.md`
   - `docs/NATIVE.md`
   - `docs/TERCEIROS.md`
   - `docs/RELATORIO_FINAL.md`

