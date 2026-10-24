# Mapa Completo de Telas e Navegação

## 1. Diagrama de Navegação (Foco no Acesso Local)

```mermaid
flowchart LR
    Splash["SplashActivity"] --> Login["LoginPageActivity\n(login_page.xml)"]
    Login -->|"Clique em R.id.Local_login\n(Exibe Dialog Privacidade toda vez!)"| Main["MainPageActivity\n(activity_main.xml)"]
    Login -->|"Clique em R.id.Direct_login"| AP["WifiAPDevListAct\n(Modo AP Direto)"]

    subgraph MainTabs["MainPageActivity (Modo Local = 3 Abas)"]
        TabDev["Aba 1: Dispositivos\nDeviceListFragment\n(fragment_device_list.xml)"]
        TabMedia["Aba 2: Álbum Local\nLocalMediaFragment"]
        TabMe["Aba 3: Configurações\nPersonalCenterFragment"]
    end

    Main --> TabDev
    Main --> TabMedia
    Main --> TabMe

    TabDev -->|"Botão + (btn_add_dev)"| AddMenu["AddDeviceMenuActivity"]
    AddMenu -->|"IP / Porta / Serial"| AddDev["AddDeviceActivity\n(fragment_add_device.xml)"]
    AddMenu -->|"Busca na Rede Local"| LanSearch["AddDeviceBySearchActivity\n(UDP 34569 Broadcast)"]

    TabDev -->|"Toque no Dispositivo / Canal"| Monitor["MonitorActivity\n(activity_monitor.xml)"]
    Monitor -->|"Grid: Reprodução Remota (id=3)"| Playback["DevRemotePlayActivity\n(Reprodução por Tempo/Arquivo)"]
    Monitor -->|"Grid: PTZ / Console (id=4)"| PTZ["Painel PTZ + Presets"]
```

---

## 2. Detalhamento das Telas Principais

### 2.1. Tela de Login (`LoginPageActivity` — `res/layout/login_page.xml`)
- **Elementos de UI:**
  - Campos de usuário/senha para nuvem (`et_login_username`, `et_login_password`), botão `btn_login`.
  - Checkbox de aceite de termos (`cb_agree_privacy`).
  - Barra inferior **Quick Login** com 3 ícones:
    - `R.id.Local_login` ("Local" — ícone `local_login_selector`)
    - `R.id.Direct_login` ("Login Direto" — ícone `ap_login_selector`)
    - `R.id.btn_facebook_login` / `R.id.btn_wechat_login`

### 2.2. Tela Principal (`MainPageActivity` — `res/layout/activity_main.xml`)
- **Estrutura:** `NoScrollViewPager` (`vp_main`) + `BottomNavigationView` (`bnv_main`).
- **Comportamento no Modo Local (`C14890D.m45491j().m45486b() == false`):**
  - Oculta a aba de Alarmes Cloud (`R.id.item_alarm` invisível).
  - Mantém:
    1. **Dispositivos (`DeviceListFragment`)**
    2. **Álbum Local (`LocalMediaFragment`)** — fotos (`.jpg`/`.png`) e gravações locais (`.mp4`)
    3. **Eu / Configurações (`PersonalCenterFragment`)**

### 2.3. Lista de Dispositivos (`DeviceListFragment` — `res/layout/fragment_device_list.xml`)
- **Barra de Título (`layout_top`):**
  - Título "Lista de Dispositivos"
  - Ações no topo direito: Busca/Filtro (`iv_search_dev`), Ordenação (`iv_sort_dev`), Adicionar (`btn_add_dev` / `+`).
- **Corpo:**
  - `PullToRefreshExpandableListView` (`lv_devices`):
    - **Grupo (Pai):** Card do dispositivo exibindo Nome (`NVR-Master`), IP/Serial (`10.0.0.10:34567`), Status Online/Offline (`#33ACFF`), botão de configurações e botão de expandir canais.
    - **Filhos (Canais):** Grid/Lista com `CH-01` .. `CH-08` (ex.: `Casa fachada`, `Lateral esq.`, `Terraço`, `Rua dir.`) e botão de iniciar preview multi-canal.

### 2.4. Adicionar Dispositivo (`AddDeviceFragment` / `AddDeviceBySearchActivity` — `res/layout/fragment_add_device.xml`)
- **Aba Manual (IP/Domínio ou Serial):**
  - Nome do dispositivo (`edit_dev_name`)
  - Endereço IP ou Serial (`edit_dev_id`, ex.: `10.0.0.10`)
  - Porta TCP (`edit_dev_port`, padrão `34567`)
  - Usuário (`edit_dev_user`, padrão `admin`)
  - Senha (`edit_dev_pwd`)
- **Busca LAN (`btn_add_dev_search` -> `AddDeviceBySearchActivity`):**
  - Envia broadcast UDP na porta `34569` (`msg_id = 1530`) e lista imediatamente todos os NVRs/DVRs/IPCs encontrados na sub-rede local com IP, Nome, MAC, Quantidade de Canais e Serial.

### 2.5. Monitor ao Vivo (`MonitorActivity` — `res/layout/activity_monitor.xml`)
- **Topo:** Botão Voltar, Título dinâmico (`<NomeDispositivo>-CH-01`), botão Tela Cheia/Paisagem.
- **Barra de Status:** Taxa de bits em tempo real (`KB/s`) acima do vídeo.
- **Área de Vídeo (`NewMultiWinLayout` / `wnd_layout`):**
  - Suporta divisão em **1, 4, 9 ou 16 telas** (`#444444` fundo de célula, borda azul `#33ACFF` na célula selecionada).
  - **Toque simples:** seleciona o canal ativo.
  - **Duplo toque:** alterna entre tela única maximizada (canal selecionado) e visualização em mosaico (4/9/16 telas).
- **Barra Central de 5 Ações Rápidas (`center_menu`):**
  1. Intercomunicador / Áudio Bidirecional (`btn_talk`)
  2. Som / Mute (`btn_voice`)
  3. Gravação Local (`btn_record`)
  4. Captura de Foto / Snapshot (`btn_capture`)
  5. Configurações do Dispositivo (`btn_dev_set`)
- **Grade Inferior de Funções (`gv_monitor` — 4 colunas):**
  - `id 0`: **1 Tela**
  - `id 1`: **4 Telas**
  - `id 2`: **9 Telas** (e **16 Telas**)
  - `id 3`: **Reprodução Remota** (abre `DevRemotePlayActivity`)
  - `id 4`: **PTZ / Console** (abre controle direcional 8 direções + Velocidade 1..8 + Zoom/Foco/Íris + Presets)
  - `id 5`: **HD / SD** (alterna entre Main Stream `0` e Extra Stream `1`)
- **Gaveta Inferior (`TR_Channel_Manager`):** Seleção rápida de canais.

### 2.6. Reprodução Remota (`DevRemotePlayActivity`)
- **Player de Vídeo:** Reproduz gravações armazenadas no HD do NVR via protocolo `OPPlayBack` (`msg 1420/1422/1424`).
- **Seletor de Data e Canal:** Botões `< Dia Anterior`, Calendário (`YYYY-MM-DD`), `Próximo Dia >` e seletor de canal (`CH 1..8`).
- **Controles de Mídia:** Play/Pause, Captura de Foto, Velocidade, Barra de Linha do Tempo 24h (`00:00` a `23:59`) destacando blocos gravados + Lista de Segmentos (`.h264`) retornados por `OPFileQuery` (`msg 1440`).

---

## 3. Paleta de Cores Oficial Extraída (`res/values/colors.xml`)

| Nome no XML | Hexadecimal | Uso na Interface |
|---|---|---|
| `app_theme_color` / `theme` | `#5A92FC` | Azul principal do XMEye Pro (botões primários, ícones ativos, destaques) |
| `theme_color_pressed` | `#3660EE` | Estado pressionado de botões primários |
| `default_bg_color` | `#F0EEEF` | Fundo geral das telas de listagem e configurações |
| `wnd_bg` | `#444444` | Fundo das células da grade de vídeo (`MonitorActivity`) |
| `online_color` | `#33ACFF` | Indicador de dispositivo online e borda de canal selecionado |
| `record_red` | `#FE5353` | Indicador de gravação ativa / alerta |
| `title_bg` | `#FFFFFF` | Barra superior (AppBar) com texto `#141414` |

