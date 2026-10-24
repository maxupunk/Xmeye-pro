# Fluxos de Execução e Causa Raiz do Diálogo no Acesso Local

## 1. Causa Raiz Exata da Mensagem ao Clicar em "Local"

Na tela inicial (`com.mobile.myeye.activity.LoginPageActivity`), o botão **Local** (`R.id.Local_login`) é tratado no método `onClick(View view)` (linhas 736–743 de `LoginPageActivity.java`):

```java
case R.id.Local_login /* 2131296712 */:
    m25666oa(new DialogInterface.OnClickListener() {
        @Override
        public void onClick(DialogInterface dialogInterface, int i10) {
            LoginPageActivity.this.m25641Ma();
        }
    }, false);
    break;
```

Ao inspecionar o método `m25666oa(DialogInterface.OnClickListener onClickListener, boolean z10)` (linhas 862–931 de `LoginPageActivity.java`), encontramos o defeito de usabilidade:

- Enquanto o botão de login em nuvem verifica primeiro `if ( this.f24885h0.isChecked() )` (checkbox de privacidade marcado) e só chama `m25666oa` se estiver desmarcado, o clique em **`R.id.Local_login` chama `m25666oa(..., false)` incondicionalmente**, ignorando tanto o estado do checkbox quanto a flag persistida em `SharedPreferences` (`AbstractC14900b.m45673d(this)` / chave `"PREF_AGREE_PRIVACY"`).
- Como resultado, **toda vez** que o usuário tenta entrar pelo modo **Local**, o aplicativo exibe o modal `"Thanks for choosing XMEyePro. We have formulated the Service Agreement and Privacy Policy..."` antes de invocar `m25641Ma()`.

### O Que `m25641Ma()` Faz Após o Clique em "Agree"

```java
public final void m25641Ma() {
    C14890D.m45491j().m45501u(0); // Define LoginType = 0 (LOCAL_LOGIN)
    Intent intent = new Intent();
    intent.setClass(this, MainPageActivity.class);
    intent.putExtra("loginType", "local");
    startActivity(intent);
    finish();
}
```

```mermaid
sequenceDiagram
    participant U as Usuário
    participant LP as LoginPageActivity
    participant LM as C14890D (LoginManager)
    participant MP as MainPageActivity
    participant DL as DeviceListFragment

    U->>LP: Toque em "Local" (R.id.Local_login)
    LP->>LP: Chama m25666oa(listener, false) [Ignora PREF_AGREE_PRIVACY!]
    LP-->>U: Exibe Modal "Service Agreement & Privacy Policy"
    U->>LP: Toque em "Agree"
    LP->>LM: m45501u(0) [Modo Local = 0]
    LP->>MP: startActivity(MainPageActivity, loginType="local")
    MP->>DL: Carrega dispositivos locais do SQLite / FunSDK
```

---

## 2. Fluxo de Descoberta LAN e Adição de Dispositivo

```mermaid
sequenceDiagram
    participant UI as AddDeviceBySearchActivity
    participant SDK as FunSDK / LanDiscoveryService
    participant LAN as Rede Local (255.255.255.255:34569)
    participant NVR as NVR 10.0.0.10

    UI->>SDK: DevSearchDevice(hUser, timeout=5000, seq)
    SDK->>LAN: Broadcast UDP 20 bytes Header (msg_id=1530 / 0x05FA)
    NVR-->>SDK: Resposta UDP (msg_id=1531 / 0x05FB) + JSON NetWork.NetCommon
    SDK-->>UI: EUIMSG.DEV_SEARCH_DEVICES (5126) com IP, Porta, Serial, Canais, MAC
    UI->>SDK: Adicionar dispositivo (IP=10.0.0.10, Porta=34567, User=teste)
```

---

## 3. Fluxo de Login no NVR e Visualização ao Vivo (Live View)

```mermaid
sequenceDiagram
    participant UI as MonitorScreen
    participant DVR as DVRIPClient (TCP 34567)
    participant RTSP as MediaKit Player (RTSP 554)
    participant NVR as NVR 10.0.0.10

    UI->>DVR: Conectar TCP 10.0.0.10:34567
    DVR->>NVR: msg_id=1000 (UserName, PassWord=SofiaMD5("..."), EncryptType="MD5")
    NVR-->>DVR: msg_id=1001 (Ret=100, SessionID="0x00000009", ChannelNum=8)
    DVR->>NVR: msg_id=1048 (Name="ChannelTitle")
    NVR-->>DVR: msg_id=1049 (ChannelTitle=["Casa fachada", "Lateral esq.", ...])
    UI->>RTSP: Abrir rtsp://10.0.0.10:554/user=teste&password=...&channel=1&stream=0.sdp?real_stream
    RTSP->>NVR: DESCRIBE / SETUP / PLAY (RTP/AVP/TCP)
    NVR-->>RTSP: Stream H.264/H.265 + G.711A de baixa latência
```

---

## 4. Fluxo de Reprodução Remota (`OPFileQuery` + `OPPlayBack`)

```mermaid
sequenceDiagram
    participant UI as PlaybackScreen
    participant Ctrl as DVRIP Control Socket (TCP 34567)
    participant Data as DVRIP Data Socket (TCP 34567)
    participant Proxy as Local Loopback Annex-B Proxy
    participant NVR as NVR 10.0.0.10

    UI->>Ctrl: msg_id=1440 (OPFileQuery: BeginTime, EndTime, Channel, Event="*", Type="h264")
    NVR-->>Ctrl: msg_id=1441 (Lista de arquivos: FileName, BeginTime, EndTime, FileLength)
    UI->>Proxy: Iniciar reprodução do arquivo/intervalo selecionado
    Proxy->>Data: Login DVRIP + msg_id=1424 (OPPlayBack Action="Claim")
    NVR-->>Data: msg_id=1425 (Ret=100)
    Proxy->>Ctrl: msg_id=1420 (OPPlayBack Action="Start", Parameter={FileName, PlayMode="ByName"})
    loop Streaming de pacotes de gravação
        NVR-->>Data: msg_id=1422 (Frames 00 00 01 FC/FD/FA/F9)
        Data->>Proxy: Remove header proprietário (16B I-frame / 8B P-frame)
        Proxy-->>UI: Entrega stream H.264 Annex-B limpo ao player MediaKit
    end
```

