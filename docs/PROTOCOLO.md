# Especificação Completa do Protocolo DVRIP / NetSurveillance e RTSP

Todos os formatos abaixo foram extraídos da decompilação do XMEye Pro e **validados experimentalmente contra o NVR real na LAN (`10.0.0.10`)**.

---

## 1. Portas de Rede Padrão

| Porta | Transporte | Protocolo | Função |
|---|---|---|---|
| `34567` | TCP | DVRIP / NetSurveillance | Login, KeepAlive, SystemInfo, Nomes de Canais, PTZ, Busca de Gravações (`OPFileQuery`), Reprodução Remota (`OPPlayBack`) e Stream Ao Vivo (`OPMonitor`) |
| `34569` | UDP Broadcast | DVRIP Discovery | Descoberta automática de NVRs, DVRs e Câmeras IP na sub-rede local (`255.255.255.255:34569`) |
| `554` | TCP / UDP | RTSP 1.0 | Streaming de vídeo H.264/H.265 e áudio G.711A de baixa latência (`real_stream`) |
| `80` | TCP | HTTP | Interface Web embarcada do NVR |

---

## 2. Cabeçalho Binário DVRIP (20 Bytes Little-Endian)

Todo pacote DVRIP (seja TCP na porta `34567` ou UDP na porta `34569`) começa com um cabeçalho fixo de **20 bytes** em formato little-endian (`struct.pack('<BB2xIIBBHI', ...)`):

```
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|  Head (0xFF)  | Version (0/1) |         Reserved (0x0000)     |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                        Session ID (uint32)                    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                      Sequence Number (uint32)                 |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
| Total Packets |  Cur Packet   |        Message ID (uint16)    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                        Body Length (uint32)                   |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                   Payload (JSON + "\n\x00" ou Binário)        |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

- **Terminador de Payload JSON:** Nos pacotes de controle JSON, o corpo é finalizado por `\n\x00` (ou `\x00`) e `Body Length` corresponde exatamente ao número de bytes enviados após o byte 19.
- **Codificação de Caracteres (`Charset`):** Nomes de canais acentuados configurados no NVR (ex.: `"Terraço"`) são frequentemente armazenados em **Latin-1 / Windows-1252** (`0xE7` para `ç`). O cliente deve tentar decodificar em `UTF-8` e, em caso de `FormatException`, fazer fallback automático para `Latin-1`.

---

## 3. Algoritmo de Hash de Senha "Sofia MD5" (`FunSDK.DevMD5Encrypt`)

O NVR Xiongmai não recebe a senha em texto puro nem em MD5 hexadecimal padrão no comando de login `1000`. Ele utiliza o hash **Sofia MD5** de 8 caracteres:

1. Calcula-se o digest MD5 binário (16 bytes) da senha em UTF-8: `D[0..15] = MD5(password)`.
2. Define-se o alfabeto de 62 caracteres:
   ```
   ALPHA = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
   ```
3. Para `i` de `0` a `7` (8 pares de bytes adjacentes):
   ```
   idx = (D[2 * i] + D[2 * i + 1]) % 62
   out[i] = ALPHA[idx]
   ```
4. O resultado é uma string de 8 caracteres alfanuméricos enviada no campo `"PassWord"`.

---

## 4. Mensagens do Protocolo DVRIP

### 4.1. Descoberta LAN via UDP Broadcast (`msg_id = 1530 -> 1531`)
- **Envio:** Pacote UDP de 20 bytes (`Head=0xFF, Ver=0, Session=0, Seq=0, Total=0, Cur=0, MsgID=1530, Len=0`) para `255.255.255.255:34569`.
- **Resposta (`msg_id = 1531`):**
  ```json
  {
    "Name": "NetWork.NetCommon",
    "Ret": 100,
    "SessionID": "0x00000000",
    "NetWork.NetCommon": {
      "DeviceType": 100,
      "Gateway": "0x0100000a",
      "HostIP": "0x0a00000a",
      "HostName": "NVR-Master",
      "HttpPort": 80,
      "MAC": "00:12:00:00:00:01",
      "MaxBps": 0,
      "MonMode": "TCP",
      "SN": "6597b7f55988a556",
      "SSLPort": 8443,
      "Submask": "0x00ffffff",
      "TCPMaxConn": 10,
      "TCPPort": 34567,
      "TransferPlan": "AutoAdapt",
      "UDPPort": 34568,
      "UseHSDownLoad": false,
      "ChannelNum": 8
    }
  }
  ```
  - **Conversão de IP Hexadecimal:** `"0x0a00000a"` é um inteiro de 32 bits em little-endian: `(val & 0xFF).(val >> 8 & 0xFF).(val >> 16 & 0xFF).(val >> 24 & 0xFF)` -> `10.0.0.10`.

### 4.2. Login de Sessão (`msg_id = 1000 -> 1001`)
- **Requisição (`msg_id = 1000`):**
  ```json
  {
    "EncryptType": "MD5",
    "LoginType": "DVRIP-Web",
    "PassWord": "<SOFIA_MD5_8_CHARS>",
    "UserName": "teste"
  }
  ```
- **Resposta (`msg_id = 1001`):**
  ```json
  {
    "AliveInterval": 20,
    "ChannelNum": 8,
    "DeviceType": "HVR",
    "ExtraChannel": 0,
    "Ret": 100,
    "SessionID": "0x00000009"
  }
  ```
  - `Ret == 100` indica sucesso. O `SessionID` retornado deve ser usado no cabeçalho binário e nos corpos JSON subsequentes.

### 4.3. Keep-Alive (`msg_id = 1006 -> 1007`)
- Deve ser enviado a cada `AliveInterval / 2` (~10–15 segundos) para manter o socket de controle aberto:
  ```json
  {
    "Name": "KeepAlive",
    "SessionID": "0x00000009"
  }
  ```

### 4.4. Informações do Sistema (`msg_id = 1020 -> 1021`)
- **Requisição (`msg_id = 1020`):**
  ```json
  {
    "Name": "SystemInfo",
    "SessionID": "0x00000009"
  }
  ```
- **Resposta (`msg_id = 1021`):** Retorna `SerialNo`, `HardWare`, `SoftWareVersion`, `BuildTime`, `VideoInChannel`, `TalkInChannel`, etc.

### 4.5. Nomes dos Canais (`msg_id = 1048 -> 1049`)
- **Requisição (`msg_id = 1048`):**
  ```json
  {
    "Name": "ChannelTitle",
    "SessionID": "0x00000009"
  }
  ```
- **Resposta (`msg_id = 1049`):**
  ```json
  {
    "ChannelTitle": [
      "Casa fachada",
      "Lateral esq.",
      "Terraço",
      "Rua dir.",
      "CANAL 5",
      "CANAL 6",
      "CANAL 7",
      "CANAL 8"
    ],
    "Name": "ChannelTitle",
    "Ret": 100,
    "SessionID": "0x00000009"
  }
  ```

### 4.6. Controle PTZ e Presets (`msg_id = 1400 -> 1401`)
- **Requisição (`msg_id = 1400`):**
  ```json
  {
    "Name": "OPPTZControl",
    "SessionID": "0x00000009",
    "OPPTZControl": {
      "Command": "DirectionUp",
      "Parameter": {
        "AUX": { "Number": 0, "Status": "On" },
        "Channel": 0,
        "MenuOpts": "Enter",
        "POINT": { "bottom": 0, "left": 0, "right": 0, "top": 0 },
        "Pattern": "SetBegin",
        "Preset": -1,
        "Step": 4,
        "Tile": 0
      }
    }
  }
  ```
  - **Comandos (`Command`) suportados:**
    - Direcionais: `"DirectionUp"`, `"DirectionDown"`, `"DirectionLeft"`, `"DirectionRight"`, `"DirectionLeftUp"`, `"DirectionRightUp"`, `"DirectionLeftDown"`, `"DirectionRightDown"`
    - Ópticos: `"ZoomWide"` (Zoom -), `"ZoomTile"` (Zoom +), `"FocusNear"` (Foco +), `"FocusFar"` (Foco -), `"IrisSmall"` (Íris -), `"IrisLarge"` (Íris +)
    - Presets: `"SetPreset"`, `"GotoPreset"`, `"ClearPreset"` (com `"Preset": 1..255`)
  - **Parada de Movimento (`Stop`):** Para iniciar movimento, envia-se `"Preset": -1` (ou `65535`); para parar o movimento ao soltar o botão, envia-se o mesmo comando com `"Preset": 65535` e `"Step": 0` (ou comando de parada correspondente).

### 4.7. Busca de Gravações no HD (`OPFileQuery` — `msg_id = 1440 -> 1441`)
- **Requisição (`msg_id = 1440`):**
  ```json
  {
    "Name": "OPFileQuery",
    "SessionID": "0x00000009",
    "OPFileQuery": {
      "BeginTime": "2026-10-24 00:00:00",
      "Channel": 0,
      "DriverTypeMask": "0x0000FFFF",
      "EndTime": "2026-10-24 23:59:59",
      "Event": "*",
      "StreamType": "0x00000000",
      "Type": "h264"
    }
  }
  ```
- **Resposta (`msg_id = 1441`):**
  - `Ret = 100` com lista `"OPFileQuery"`:
    ```json
    {
      "BeginTime": "2026-10-24 09:00:00",
      "DiskNo": 0,
      "EndTime": "2026-10-24 10:00:00",
      "FileLength": "0x000F2EA4",
      "FileName": "/idea0/2026-10-24/001/09.00.00-10.00.00[R][@6d27][0].h264",
      "SerialNo": 0
    }
    ```
    (`FileLength` é em Kilobytes em hexadecimal).

### 4.8. Reprodução Remota (`OPPlayBack` — `msg_id = 1424/1425`, `1420/1421`, `1422`)
1. Abre-se uma **segunda conexão TCP (`dataSock`)** na porta `34567` e realiza-se login normal (`msg_id = 1000`).
2. No `dataSock`, envia-se `msg_id = 1424` (`Action = "Claim"`):
   ```json
   {
     "Name": "OPPlayBack",
     "SessionID": "0x00000009",
     "OPPlayBack": {
       "Action": "Claim",
       "EndTime": "2026-10-24 10:00:00",
       "Parameter": {
         "FileName": "/idea0/2026-10-24/001/09.00.00-10.00.00[R][@6d27][0].h264",
         "IntelligentPlayBackEvent": "",
         "IntelligentPlayBackSpeed": 0,
         "PlayMode": "ByName",
         "TransMode": "TCP",
         "Value": 0
       },
       "StartTime": "2026-10-24 09:00:00"
     }
   }
   ```
3. Após receber `msg_id = 1425` (`Ret = 100`) no `dataSock`, envia-se no **socket de controle (`ctrlSock`)** `msg_id = 1420` com `"Action": "Start"` e os mesmos parâmetros.
4. O `dataSock` passa a receber pacotes `msg_id = 1422` contendo o stream encapsulado no formato proprietário Xiongmai.

---

## 5. Demuxing do Encapsulamento de Mídia Xiongmai (`00 00 01 FC/FD/FA/F9`)

O fluxo binário entregue nos pacotes `msg_id = 1412` (Live) e `msg_id = 1422` (Playback) intercala quadros de vídeo e áudio com marcadores de 4 bytes `00 00 01 XX`:

| Marcador | Tipo de Quadro | Tamanho do Header | Offset do Tamanho do Payload | Formato do Payload |
|---|---|---|---|---|
| `00 00 01 FC` (ou `FE`) | **Vídeo I-Frame (KeyFrame)** | **16 bytes** | Bytes `12..15` (`uint32` little-endian) | NALS H.264/H.265 Annex-B (`00 00 00 01 67/27...`) |
| `00 00 01 FD` | **Vídeo P-Frame** | **8 bytes** | Bytes `4..7` (`uint32` little-endian) | NAL H.264/H.265 Annex-B (`00 00 00 01 41/21...`) |
| `00 00 01 FA` | **Áudio (G.711A 8kHz)** | **8 bytes** | Bytes `6..7` (`uint16` little-endian) | Bytes de áudio G.711 A-law |
| `00 00 01 F9` | **Info / Metadados OSD** | **8 bytes** | Bytes `6..7` (`uint16` little-endian) | Metadados auxiliares |

Ao remover os 16 bytes de cabeçalho dos quadros `0xFC`/`0xFE` e os 8 bytes de cabeçalho dos quadros `0xFD` (e descartar `0xFA`/`0xF9`), obtém-se um **Elementary Stream H.264/H.265 Annex-B puro**, decodificável por qualquer player FFmpeg/`libmpv` (`media_kit`) com aceleração de hardware!

---

## 6. Formato da URL RTSP de Baixa Latência (Porta `554`)

Para visualização ao vivo de altíssimo desempenho, o NVR Xiongmai expõe um servidor RTSP nativo na porta `554`:

```
rtsp://<IP>:554/user=<USUARIO>&password=<SENHA>&channel=<1..N>&stream=<0|1>.sdp?real_stream
```

- `channel`: `1` a `8` (1-indexed na URL RTSP; no DVRIP JSON é 0-indexed `0` a `7`).
- `stream`:
  - `0`: **Main Stream (HD — 1080p/4MP/4K)**
  - `1`: **Extra Stream (SD — D1/CIF para mosaico multi-tela de baixo uso de CPU/rede)**

