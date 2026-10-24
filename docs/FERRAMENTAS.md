# Inventário de Ferramentas e Ambiente de Engenharia Reversa

## 1. Artefato Analisado

| Propriedade | Valor |
|---|---|
| **Arquivo Original** | `XMEye+Pro_1.5.1(G)_APKPure.xapk` |
| **Tamanho** | `58.969.299` bytes (~56,24 MB) |
| **SHA-256** | `47917BA985DFB1049600ECF7710B6B48D7FF3908ED4ABA4DC16F609772827FCB` |
| **Package Name** | `com.mobile.myeye.pro` |
| **Version Name / Code** | `1.5.1(G)` / `629` |
| **Min / Target SDK** | `24` (Android 7.0) / `35` (Android 15) |

### Conteúdo Extraído do Pacote XAPK (`work/xapk/`)

| Split APK | Tamanho | Função |
|---|---|---|
| `com.mobile.myeye.pro.apk` | `26.860.453` bytes | Base APK (`classes.dex` .. `classes5.dex`, layouts XML, recursos base) |
| `config.arm64_v8a.apk` | `25.565.654` bytes | Bibliotecas nativas C/C++ ARM64 (`libFunSDK.so`, `libvrsoft.so`, `libfisheye.so`, etc.) |
| `config.xxhdpi.apk` | `6.101.844` bytes | Assets gráficos de alta densidade (`drawable-xxhdpi`, `mipmap-xxhdpi`) |
| `config.pt.apk` | `78.590` bytes | Traduções em Português (`values-pt/strings.xml`) |
| `config.en.apk` | `64.618` bytes | Traduções em Inglês (`values-en/strings.xml`) |

---

## 2. Ferramentas Utilizadas no Ambiente

| Ferramenta | Versão | Caminho Local | Uso no Projeto |
|---|---|---|---|
| **Java JDK** | OpenJDK `21.0.7+6-LTS` | `C:\Program Files\Eclipse Adoptium\jdk-21.0.7.6-hotspot\bin\java.exe` | Execução do `jadx` e `apktool` |
| **JADX** | `1.5.6` | `tools\jadx\bin\jadx.bat` | Decompilação de `classes*.dex` para Java (34.860 classes) e decodificação de XML/recursos |
| **Apktool** | `2.9.3` | `C:\Apps\apktools\apktool.bat` | Inspeção auxiliar de recursos Android |
| **ADB** | `1.0.41 (35.0.1)` | `C:\Apps\android-platform-tools\adb.exe` | Comunicação com dispositivos Android |
| **Python** | `3.11.4` | `C:\Python311\python.exe` | Scripts de validação real do protocolo DVRIP/RTSP e análise binária de `.so` |
| **Flutter SDK** | `3.47.8` (Dart `3.13.7`) | `C:\Apps\flutter\bin\flutter.bat` | Construção da aplicação multiplataforma (Windows Desktop + Android) |
| **Visual Studio Build Tools** | `2022 (17.x)` | `C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools` | Compilador C++ MSVC para o executável nativo Windows Desktop |
| **Git** | `2.45.2.windows.1` | `C:\Program Files\Git\cmd\git.exe` | Controle de versão por etapa |

