# Inventário de SDKs de Terceiros, Anúncios e Telemetria (`TERCEIROS.md`)

A análise do `AndroidManifest.xml`, das 34.860 classes Java e das bibliotecas nativas `.so` demonstra que grande parte do tamanho e da lentidão de inicialização do APK original (`com.mobile.myeye.pro`) decorre de dezenas de redes de anúncios (Ad Mediation) e rastreadores embutidos.

## 1. Redes de Anúncios (Ad Networks & Mediation)

| SDK / Fornecedor | Pacote / Evidência no APK | Impacto no App Original |
|---|---|---|
| **AnyThink / TopOn Mediation** | `com.anythink.core.*`, `com.anythink.splashad.*`, `com.anythink.interstitial.*` | Orquestrador central de anúncios de abertura (Splash Ads) e intersticiais |
| **ByteDance Pangle (TikTok Ads)** | `com.bytedance.sdk.openadsdk.*`, `libpglarmor.so`, `libtt_ugen_layout.so` | Exibe anúncios em vídeo e coleta telemetria de dispositivo |
| **Bigo Ads** | `sg.bigo.ads.*` | Rede de anúncios mobile e banners na lista de dispositivos |
| **Vungle (Liftoff)** | `com.vungle.ads.*` | Anúncios em vídeo pre-roll / intersticiais |
| **Mintegral (Mobvista)** | `com.mbridge.msdk.*` | Anúncios interativos e WebViews em segundo plano |
| **Yandex Mobile Ads** | `com.yandex.mobile.ads.*` | Rede de anúncios e localização |
| **Google AdMob** | `com.google.android.gms.ads.*` | Banners e intersticiais AdMob |
| **Kwai Ads** | `com.kwai.network.*` | Rede de anúncios em vídeo |

## 2. Analytics, Telemetria e Crash Reporting

| SDK / Fornecedor | Pacote / Evidência no APK | Função |
|---|---|---|
| **Yandex AppMetrica** | `io.appmetrica.analytics.*` | Telemetria contínua de eventos e sessão |
| **ByteDance APM Insight** | `com.apm.insight.*`, `libapminsighta.so`, `libapminsightb.so` | Monitoramento nativo de performance e ANR |
| **Tencent Bugly** | `com.tencent.bugly.*` | Relatório de crashes para servidores na China |
| **Firebase Analytics / Messaging** | `com.google.firebase.*` | Eventos de uso e Push Notifications |

## 3. SDKs Sociais e Utilitários

| SDK / Fornecedor | Pacote / Evidência no APK | Função |
|---|---|---|
| **WeChat OpenSDK** | `com.tencent.mm.opensdk.*` | Login social e compartilhamento via WeChat |
| **Facebook Login SDK** | `com.facebook.*` | Login social via conta Facebook |
| **Google MLKit Barcode** | `com.google.mlkit.vision.barcode.*`, `libbarhopper_v3.so` | Leitura de QR Code de número de série |
| **RxJava 2 / Retrofit 2 / OkHttp 3 / Gson** | `io.reactivex.*`, `retrofit2.*`, `okhttp3.*`, `com.google.gson.*` | Comunicação HTTP com APIs de conta nuvem e anúncios |

---

## 4. Comparativo com a Nossa Nova Aplicação Clean-Room (`app/`)

| Critério | APK Original (`XMEye Pro 1.5.1`) | Nossa Aplicação Clean-Room (`XMEye Local Pro`) |
|---|---|---|
| **Redes de Anúncios** | 8+ SDKs (AnyThink, Pangle, Bigo, Vungle, Mintegral, Yandex, AdMob, Kwai) | **Zero (0)** |
| **Rastreadores / Telemetria Externa** | AppMetrica, Bugly, ByteDance APM, Firebase | **Zero (0)** |
| **Modal de Termos ao Abrir Modo Local** | Exibe toda vez por erro em `LoginPageActivity.m25666oa` | **Eliminado — Abre direto na Lista de Dispositivos Local** |
| **Plataformas Suportadas** | Apenas Android | **Windows Desktop (64-bit nativo) + Android** |
| **Dependência do Monolito `libFunSDK.so`** | Obrigatória (35,6 MB fechado) | **Zero — Protocolo DVRIP + Demuxer H.264 + RTSP implementados de forma limpa em Dart puro + `media_kit` (FFmpeg/libmpv)** |

