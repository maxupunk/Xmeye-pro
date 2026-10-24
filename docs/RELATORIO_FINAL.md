# Relatório Final — Engenharia Reversa do XMEye Pro e Nova Aplicação Local Multiplataforma

## 1. Resumo Executivo

Este projeto realizou a engenharia reversa completa do pacote `XMEye+Pro_1.5.1(G)_APKPure.xapk` (`com.mobile.myeye.pro`) e construiu, a partir do zero (clean-room), uma nova aplicação de alta performance para **Windows Desktop** e **Android** focada exclusivamente no **Acesso Local (LAN)** de NVRs, DVRs e Câmeras IP compatíveis com o ecossistema Xiongmai (NetSurveillance / DVRIP).

### Principais Conquistas
1. **Decompilação Completa:** 34.860 classes Java, layouts XML, strings em português e bibliotecas nativas ARM64 extraídas e documentadas em `docs/`.
2. **Diagnóstico Exato do Bug da Mensagem de Privacidade:** Identificado em `com.mobile.myeye.activity.LoginPageActivity` (linhas 736–743 e 862–931), onde o clique em `R.id.Local_login` invocava `m25666oa(..., false)` sem consultar o estado salvo em `SharedPreferences` (`AbstractC14900b.m45673d`).
3. **Engenharia Reversa e Validação Real do Protocolo DVRIP + RTSP:** Todos os comandos de rede foram validados contra o NVR real na rede (`10.0.0.10`):
   - Descoberta LAN via broadcast UDP na porta `34569` (`msg_id = 1530/1531`).
   - Autenticação TCP na porta `34567` com hash **Sofia MD5** de 8 caracteres (`msg_id = 1000/1001`).
   - Consulta de informações do sistema (`msg_id = 1020/1021`) e nomes de canais (`msg_id = 1048/1049`) com decodificação resiliente UTF-8/Latin-1.
   - Controle PTZ direcional, zoom, foco, íris e presets (`msg_id = 1400/1401`).
   - Busca de gravações no HD do NVR (`OPFileQuery`, `msg_id = 1440/1441`) e reprodução remota (`OPPlayBack`, `msg_id = 1424/1420/1422`) com demuxing em tempo real dos quadros proprietários `00 00 01 FC/FD/FA/F9` para H.264 Annex-B puro.
   - Streaming ao vivo RTSP de baixa latência na porta `554` (Main Stream HD e Extra Stream SD).
4. **Nova Aplicação Multiplataforma (`app/`):**
   - Arquitetura limpa baseada em **SOLID** e **DRY** (`core`, `domain`, `data`, `presentation`).
   - Interface idêntica em usabilidade e paleta de cores (`#5A92FC`) ao modo local do XMEye Pro, sem telas de login em nuvem, sem anúncios e sem diálogos repetitivos.
   - Suporte a mosaico de **1, 4, 9 e 16 telas**, duplo clique para maximizar canal, troca instantânea HD/SD, captura de foto (Snapshot), controle PTZ e reprodução remota com linha do tempo de 24 horas.

---

## 2. Índice da Documentação Técnica (`docs/`)

- [FERRAMENTAS.md](docs/FERRAMENTAS.md) — Hash SHA-256 do XAPK, splits extraídos e versões das ferramentas.
- [ARQUITETURA.md](docs/ARQUITETURA.md) — Arquitetura em camadas do APK original e mensageria JNI `FunSDK`.
- [TELAS.md](docs/TELAS.md) — Mapa completo de telas, layouts XML e paleta de cores oficial.
- [FLUXOS.md](docs/FLUXOS.md) — Diagramas de sequência e análise detalhada do bug em `LoginPageActivity.m25666oa`.
- [CLASS_MAP.md](docs/CLASS_MAP.md) — Mapeamento das classes ofuscadas pelo R8 para suas funções reais.
- [SDK_DISPOSITIVO.md](docs/SDK_DISPOSITIVO.md) — Referência dos métodos JNI do `FunSDK`, `EUIMSG` e `EDEV_JSON_ID`.
- [PROTOCOLO.md](docs/PROTOCOLO.md) — Especificação byte-a-byte do protocolo DVRIP (TCP 34567 / UDP 34569), hash Sofia MD5, demuxer `00 00 01 FC/FD` e RTSP.
- [NATIVE.md](docs/NATIVE.md) — Análise de `libFunSDK.so` e demais bibliotecas C/C++ ARM64.
- [TERCEIROS.md](docs/TERCEIROS.md) — Auditoria de redes de anúncios e telemetria removidas na recriação clean-room.

---

## 3. Como Executar e Compilar a Nova Aplicação (`app/`)

### Pré-requisitos
- Flutter SDK `3.47.x` (`C:\Apps\flutter\bin\flutter.bat`)
- Visual Studio 2022 C++ Build Tools (para Windows Desktop)

### Comandos Principais
```powershell
cd "app"

# Verificar tipagem e lints (0 erros)
C:\Apps\flutter\bin\flutter.bat analyze

# Executar testes unitários do protocolo DVRIP, Sofia MD5 e Demuxer H.264
C:\Apps\flutter\bin\flutter.bat test

# Executar no Windows Desktop em modo desenvolvimento
C:\Apps\flutter\bin\flutter.bat run -d windows

# Gerar executável Windows Desktop de alta performance (Release)
C:\Apps\flutter\bin\flutter.bat build windows --release
```
O executável final para Windows fica disponível em:
`app\build\windows\x64\runner\Release\xmeye_local_pro.exe`

