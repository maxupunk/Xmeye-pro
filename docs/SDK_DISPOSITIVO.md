# Documentação do SDK de Dispositivo (`FunSDK`, `EUIMSG`, `EDEV_JSON_ID`)

## 1. Inicialização e Ciclo de Vida (`com.lib.FunSDK`)

Na inicialização da aplicação (`static {}`), o `FunSDK` carrega três bibliotecas nativas em ordem:
1. `System.loadLibrary("vrsoft")` — Desentrelaçamento e projeção panorâmica/VR.
2. `System.loadLibrary("fisheye")` — Correção geométrica de lentes olho-de-peixe (`SDK_FishEyeFrameSW/HW/CM`).
3. `System.loadLibrary("FunSDK")` — Motor completo de rede DVRIP/XTSC, criptografia e mídia.

> [!TIP]
> O próprio `FunSDK` possui o método nativo `FunSDK.DisableConnectExtranet()` (linha 511 de `FunSDK.java`), documentado com a anotação `@FunSDKAnnotation(method = "禁止需要连接外网相关服务，为了局域网环境的设备，减少流量消耗")`, criado especificamente para ambientes puramente locais (LAN).

---

## 2. Principais Métodos JNI de Acesso Local

| Método em `com.lib.FunSDK` | Mensagem `EUIMSG` | Comando DVRIP Equivalente | Descrição |
|---|---|---|---|
| `DevSearchDevice(int hUser, int nTimeout, int nSeq)` | `DEV_SEARCH_DEVICES (5126)` | UDP `34569` `msg_id = 1530 / 1531` | Descobre dispositivos Xiongmai na LAN via broadcast UDP |
| `DevLogin(int hUser, String szDevId, String szUser, String szPwd, int nSeq)` | `DEV_LOGIN (5139)` | TCP `34567` `msg_id = 1000 / 1001` | Autentica no dispositivo usando hash Sofia MD5 |
| `DevLogout(int hUser, String szDevId, int nSeq)` | — | TCP `34567` `msg_id = 1002 / 1003` | Encerra a sessão ativa no NVR/IPC |
| `DevGetChnName(int hUser, String szDevId, String szUser, String szPwd, int nSeq)` | `DEV_GET_CHN_NAME (5100)` | `msg_id = 1048 / 1049` (`ChannelTitle`) | Obtém os nomes configurados de todos os canais |
| `DevGetConfigByJson(int hUser, String szDevId, String szCmd, int nOutLen, int nChn, int nTimeout, int nSeq)` | `DEV_GET_JSON (5128)` | `msg_id = 1042 / 1043` ou `1020 / 1021` | Lê configurações JSON (`SystemInfo`, `Simplify.Encode`, `NetWork.NetCommon`) |
| `DevSetConfigByJson(int hUser, String szDevId, String szCmd, String szJson, int nChn, int nTimeout, int nSeq)` | `DEV_SET_JSON (5129)` | `msg_id = 1040 / 1041` | Altera configurações JSON no dispositivo |
| `DevPTZControl(int hUser, String szDevId, int nChn, int nPTZCommand, int bStop, int nSpeed, int nSeq)` | `DEV_PTZ_CONTROL (5105)` | `msg_id = 1400 / 1401` (`OPPTZControl`) | Envia comando de movimento PTZ, Zoom, Foco, Íris ou Preset |
| `DevFindFile(int hUser, String szDevId, byte[] pFindInfo, int nMaxCount, int nTimeout, int nSeq)` | `DEV_FIND_FILE (5101)` | `msg_id = 1440 / 1441` (`OPFileQuery`) | Busca arquivos de gravação (`.h264`/`.jpg`) por intervalo de tempo e canal |
| `DevFindFileByTime(int hUser, String szDevId, byte[] pFindInfo, int nTimeout, int nSeq)` | `DEV_FIND_FILE_BY_TIME (5102)` | `msg_id = 1444 / 1445` | Busca mapa de gravação segundo-a-segundo do dia |
| `MediaRealPlay(int hUser, String szDevId, int nChn, int nStreamType, Object hWnd, int nSeq)` | `START_PLAY (5501)` | `msg_id = 1413 / 1410 / 1412` ou RTSP `554` | Inicia streaming ao vivo (`nStreamType = 0` HD Main, `1` SD Extra) |
| `MediaNetRecordPlay(int hUser, String szDevId, byte[] pFileInfo, Object hWnd, int nSeq)` | `START_PLAY (5501)` | `msg_id = 1424 / 1420 / 1422` (`OPPlayBack`) | Reproduz arquivo de gravação remota do NVR |
| `MediaPause(int hPlayer, int bPause, int nSeq)` | `PAUSE_PLAY (5503)` | `msg_id = 1420` (`Action = Pause / Resume`) | Pausa ou retoma reprodução remota |
| `MediaSnapImage(int hPlayer, String szFileName, int nSeq)` | `SAVE_IMAGE_FILE (5507)` | Local | Salva snapshot do quadro atual decodificado |
| `DevMD5Encrypt(String szPwd)` | Síncrono | Algoritmo Sofia MD5 (8 caracteres) | Calcula o hash de senha proprietário de 8 bytes da Xiongmai |

---

## 3. Tabela de `EDEV_JSON_ID` e `JsonConfig`

| Constante | Valor (`msg_id`) | Nome JSON (`JsonConfig`) | Uso |
|---|---|---|---|
| `Dev_Get_Chn_Name_REQ` | `1048` (`0x0418`) | `"ChannelTitle"` | Lista com os nomes dos canais do NVR/DVR |
| `CONFIG_CHANNELTILE_DOT_SET` | `1050` (`0x041A`) | `"ChannelTitleDot"` | Bitmap OSD do título do canal |
| `FISH_EYE_PLATFORM` | `1360` (`0x0550`) | `"FishEye"` | Parâmetros de lente fisheye |
| `OPTALK_REQ` | `1430` (`0x0596`) | `"OPTalk"` | Reivindicação/controle de áudio bidirecional |
| `FILESEARCH_BYTIME_REQ` | `1444` (`0x05A4`) | `"OPFileQuery"` | Busca de gravações por matriz de tempo |
| `CALENDAR_MONTH_REQ` | `1446` (`0x05A6`) | `"OPCalendar"` | Máscara de bits dos dias do mês que possuem gravação |
| `OPMACHINE` | `1450` (`0x05AA`) | `"OPMachine"` | Reboot / Shutdown do dispositivo |
| `SYSTEM_TIME_REQ` | `1452` (`0x05AC`) | `"OPTimeQuery"` / `"OPTimeSetting"` | Consulta ou ajuste do relógio interno do NVR |

