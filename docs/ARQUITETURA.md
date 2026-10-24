# Arquitetura do XMEye Pro 1.5.1(G)

## 1. Visão Geral em Camadas

O aplicativo original `com.mobile.myeye.pro` é estruturado sobre uma arquitetura híbrida Java/Kotlin + C/C++ (JNI), na qual toda a comunicação de rede (P2P XTSC, LAN DVRIP TCP `34567`, descoberta UDP `34569` e decodificação de mídia proprietária) é concentrada no monolito nativo `libFunSDK.so` (~35,6 MB).

```mermaid
flowchart TD
    subgraph UI["Camada de Apresentação (Activities / Fragments)"]
        Splash["SplashActivity"]
        Login["LoginPageActivity"]
        Main["MainPageActivity"]
        DevList["DeviceListFragment"]
        AddDev["AddDeviceActivity / AddDeviceBySearchActivity"]
        Monitor["MonitorActivity (Live View)"]
        Playback["DevRemotePlayActivity (Playback)"]
    end

    subgraph MVP["Camada de Controle / Managers (Ofuscada c/ R8)"]
        LoginMgr["p997n6.C14890D (LoginManager)"]
        PrivacyMgr["p997n6.AbstractC14900b (PrivacyPrefs)"]
        DevRepo["p1190u3.C16236b (FunDeviceManager)"]
        PlayCtrl["p127L5 / p105J5 (Monitor & Playback Presenters)"]
    end

    subgraph Bridge["Camada de Ponte JNI (com.lib.*)"]
        FunSDK["com.lib.FunSDK (473 métodos native)"]
        EUIMSG["com.lib.EUIMSG (IDs de mensagens assíncronas)"]
        XMSGHandler["FunSDK.s_wnd_handler (Handler Looper Callback)"]
    end

    subgraph Native["Camada Nativa C/C++ (libFunSDK.so)"]
        NetSDK["NetSDK / DVRIP Client (TCP 34567 / UDP 34569)"]
        XTSC["P2P Cloud / XTSC / Nabto"]
        MediaEngine["FFmpeg / H.264 / H.265 / G.711A Decoder + YUV/OpenGL"]
    end

    UI --> MVP
    MVP --> Bridge
    Bridge <-->|"JNI Call / Message Callback"| Native
    NetSDK <-->|"LAN TCP 34567 / UDP 34569"| NVR["NVR / IPC Xiongmai (ex: 10.0.0.10)"]
```

---

## 2. Mecanismo de Mensageria Assíncrona (`FunSDK` + `IFunSDKResult`)

Diferente de arquiteturas modernas baseadas em `Future`/`Stream`, o `FunSDK` utiliza um modelo estilo Win32 `HWND` (`RegUser`):

1. Uma `Activity`, `Fragment` ou `Presenter` implementa `com.lib.IFunSDKResult`:
   ```java
   int OnFunSDKResult(Message msg, MsgContent ex);
   ```
2. O componente registra-se via `FunSDK.RegUser(this)` (ou `FunSDK.GetId(hUser, this)`), recebendo um inteiro `hUser` associado a um `XMSGHandler` (subclasse de `android.os.Handler`).
3. Todas as chamadas nativas (`FunSDK.DevLogin`, `FunSDK.DevGetConfigByJson`, `FunSDK.MediaRealPlay`, `FunSDK.DevSearchDevice`) recebem `hUser` e `nSeq` e retornam imediatamente.
4. Quando a thread C++ do `libFunSDK.so` conclui a operação de rede, ela invoca o callback JNI que posta uma `android.os.Message` no `XMSGHandler` correspondente, com:
   - `msg.what`: constante de `com.lib.EUIMSG` (ex.: `EUIMSG.DEV_LOGIN = 5139`, `EUIMSG.DEV_SEARCH_DEVICES = 5126`, `EUIMSG.DEV_GET_JSON = 5128`, `EUIMSG.START_PLAY = 5501`).
   - `msg.arg1`: código de retorno (`>= 0` para sucesso; `< 0` para código de erro `EE_DVR_*`).
   - `msg.obj`: instância de `com.lib.MsgContent` contendo `str` (nome do comando ou serial), `pData` (bytes JSON ou struct C) e `seq`.

---

## 3. Organização de Pacotes no APK Decompilado

| Pacote | Ofuscação | Responsabilidade |
|---|---|---|
| `com.mobile.myeye.activity.*` | Parcial (nomes de Activities preservados pelo Manifest) | Telas legadas e principais (`LoginPageActivity`, `MainPageActivity`, `MonitorActivity`, `AddDeviceActivity`) |
| `com.mobile.myeye.fragment.*` | Parcial | Fragments principais (`DeviceListFragment`, `AddDeviceFragment`, `LocalMediaFragment`) |
| `com.xm.activity.*` | Parcial | Telas mais recentes arquitetura MVP (`DevRemotePlayActivity`, `AddDeviceMenuActivity`, configurações avançadas) |
| `com.lib.*` | Não ofuscado (exigência JNI) | `FunSDK`, `EUIMSG`, `EDEV_JSON_ID`, `SDKCONST`, `MsgContent`, `IFunSDKResult` |
| `com.lib.sdk.bean.*` | Não ofuscado (serialização JSON/Gson) | Beans do protocolo JSON DVRIP (`OPPTZControlBean`, `PtzCtrlInfoBean`, `SystemInfoBean`, `ChannelTitleBean`, `JsonConfig`) |
| `com.lib.sdk.struct.*` | Não ofuscado (reflexão JNI por prefixo `st_N_`) | Structs binárias mapeadas byte-a-byte com C (`SDK_ConfigNetCommonV2`, `H264_DVR_FILE_DATA`, `H264_DVR_FINDINFO`) |
| `p000a` .. `p1248z5` | Alta (R8/ProGuard) | Managers de sessão, repositórios locais SQLite, adapters, presenters e SDKs de anúncios |

