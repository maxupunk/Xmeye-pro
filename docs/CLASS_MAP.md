# Mapa de Classes Decompiladas (`CLASS_MAP.md`)

Mapeamento das principais classes do APK `com.mobile.myeye.pro` (incluindo pacotes ofuscados pelo R8) para suas responsabilidades reais:

| Classe no APK Decompilado | Nome / Papel Real | Responsabilidade Técnica |
|---|---|---|
| `com.mobile.myeye.MyApplication` | `MyApplication` | Inicialização do `FunSDK.Init`, banco local, ciclo de vida e SDKs de terceiros |
| `com.mobile.myeye.activity.SplashActivity` | `SplashActivity` | Tela de abertura; decide roteamento inicial e carrega anúncios de splash |
| `com.mobile.myeye.activity.LoginPageActivity` | `LoginPageActivity` | Tela de login; contém o bug `m25666oa(..., false)` no botão `R.id.Local_login` |
| `com.mobile.myeye.activity.MainPageActivity` | `MainPageActivity` | Container principal com `ViewPager` e barra inferior de 3/4 abas |
| `com.mobile.myeye.fragment.DeviceListFragment` | `DeviceListFragment` | Lista expansível de dispositivos e canais (`PullToRefreshExpandableListView`) |
| `com.xm.activity.device.add.AddDeviceMenuActivity` | `AddDeviceMenuActivity` | Menu de escolha do método de adição de dispositivo (Manual, LAN, QR, AP) |
| `com.mobile.myeye.activity.AddDeviceActivity` | `AddDeviceActivity` | Host de `AddDeviceFragment` para adição por IP/Porta ou Serial |
| `com.mobile.myeye.fragment.AddDeviceFragment` | `AddDeviceFragment` | Formulário de adição de dispositivo (`edit_dev_id`, `edit_dev_port = 34567`, `edit_dev_user`, `edit_dev_pwd`) |
| `com.mobile.myeye.activity.AddDeviceBySearchActivity` | `AddDeviceBySearchActivity` | Busca de dispositivos na rede local via broadcast UDP `34569` |
| `com.mobile.myeye.activity.MonitorActivity` | `MonitorActivity` | Visualização ao vivo multi-tela (1/4/9/16), PTZ, captura, gravação e troca HD/SD |
| `com.xm.activity.device.devset.play.view.DevRemotePlayActivity` | `DevRemotePlayActivity` | Reprodução remota de gravações do NVR por linha do tempo (24h) ou lista de arquivos |
| `com.mobile.myeye.fragment.LocalMediaFragment` | `LocalMediaFragment` | Galeria local de snapshots e vídeos gravados no aparelho |
| `com.mobile.myeye.fragment.PersonalCenterFragment` | `PersonalCenterFragment` | Aba de configurações do aplicativo |
| `p997n6.C14890D` | `LoginManager` | Singleton (`m45491j()`) que controla o tipo de sessão (`0 = Local`, `1 = Cloud`, `2 = AP`), login/logout e estado de autenticação (`m45486b()`) |
| `p997n6.AbstractC14900b` | `PrivacyPreferenceHelper` | Utilitário de `SharedPreferences` que lê/grava se o usuário aceitou a política de privacidade (`m45673d`, `m45679j`) |
| `p1190u3.C16236b` | `FunDeviceManager` | Gerenciador central da lista de dispositivos (`XMDevInfo`), cache SQLite local e sincronização com `FunSDK` |
| `p1190u3.C16239e` | `XMDevInfo` | Modelo de domínio de um dispositivo (Serial/IP, Porta, Nome, Tipo, Usuário, Senha, Token, Estado Online) |
| `p1246z3.C17303c` | `AppConfigHelper` | Configurações globais do app e flags de funcionalidades |
| `p127L5.C0756a` | `MonitorPresenter` | Controle de sessões de reprodução ao vivo, PTZ e janelas de vídeo |
| `p105J5.C0646b` | `RemotePlayPresenter` | Controle de busca de gravações (`DevFindFile` / `DevFindFileByTime`) e playback remoto |
| `com.lib.FunSDK` | `FunSDK` | Classe JNI estática com 473 métodos nativos mapeados para `libFunSDK.so` |
| `com.lib.EUIMSG` | `EUIMSG` | Constantes de IDs de mensagens assíncronas enviadas pela camada C++ para o Java |
| `com.lib.EDEV_JSON_ID` | `EDEV_JSON_ID` | Constantes de `msg_id` do protocolo DVRIP JSON (`1048`, `1430`, `1444`, `1446`, `1450`, `1452`, etc.) |
| `com.lib.sdk.bean.JsonConfig` | `JsonConfig` | Nomes de comandos JSON DVRIP (`SystemInfo`, `ChannelTitle`, `OPPTZControl`, `OPMachine`, `NetWork.NetCommon`, etc.) |
| `com.lib.sdk.bean.OPPTZControlBean` | `OPPTZControlBean` | Estrutura JSON do comando `OPPTZControl` (`msg_id = 1400`) com comandos `DirectionUp`, `ZoomTile`, `SetPreset`, `GotoPreset`, etc. |
| `com.lib.sdk.struct.SDK_ConfigNetCommonV2` | `SDK_ConfigNetCommonV2` | Struct binária/JSON retornada na busca LAN (`HostIP`, `Submask`, `Gateway`, `HttpPort`, `TCPPort`, `SSLPort`, `UDPPort`, `MaxConn`, `MonMode`, `sMac`, `HostName`, `DeviceType`) |
| `com.lib.sdk.struct.H264_DVR_FINDINFO` | `H264_DVR_FINDINFO` | Parâmetros de busca de arquivos de gravação no NVR |
| `com.lib.sdk.struct.H264_DVR_FILE_DATA` | `H264_DVR_FILE_DATA` | Metadados de um segmento de gravação retornado pelo NVR |

