# 2026-10-24 — Etapa 01: preparação e reconhecimento

- Ferramentas já presentes: JDK 21 (Temurin), apktool (C:\Apps\apktools), git, adb, Python, Node, .NET, Rust.
- Instalando: jadx (tools/jadx), Flutter SDK 3.47.8 (C:\Apps\flutter).
- XAPK extraído em `work/xapk` (SHA-256 original 47917BA985DFB1049600ECF7710B6B48D7FF3908ED4ABA4DC16F609772827FCB).
  - Pacote `com.mobile.myeye.pro` v1.5.1(G) (105101), minSdk 24, targetSdk 35, lib nativa só arm64-v8a.
- Stack escolhida: Flutter + media_kit (Android + Windows, uma base de código).
- NVR de teste 10.0.0.10: portas 34567 (DVRIP), 554 (RTSP), 80 abertas; 8899 fechada.
- Prova de protocolo (script Python): login DVRIP com hash Sofia/MD5 → Ret 100, HVR, 8 canais,
  hardware NBD80N32RA-KL, firmware V4.03.R11. `ChannelTitle` retornou os 8 nomes de canal.

