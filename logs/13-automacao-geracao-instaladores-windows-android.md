# Automação de Geração de Instaladores para Windows e Android

## 1. Objetivo
Criar uma solução simples, robusta e automatizada para compilar e empacotar os instaladores de produção do **XMEye Local Pro** para todas as plataformas suportadas:
- **Windows x64:** Instalador oficial executável com assistente de instalação (`Setup.exe`) e pacote portátil descompactável (`Portable.zip`).
- **Android:** Pacote de instalação release universal (`.apk`) e suporte a envio direto para smartphone via USB/Wi-Fi (`adb install`).
- **Verificação de Integridade:** Cálculo automático de hashes SHA-256 de todos os artefatos gerados.

---

## 2. Estrutura Desenvolvida

### 2.1 Script Mestre em PowerShell (`scripts/build.ps1`)
O script gerencia todo o ciclo de build e empacotamento:
- **Leitura Dinâmica de Versão:** Extrai a versão diretamente de `app/pubspec.yaml` (ex: `1.0.0`).
- **Detecção Automática de Ferramentas:**
  - Localiza o Flutter SDK no `PATH` ou no caminho padrão `C:\Apps\flutter\bin\flutter.bat`.
  - Localiza o compilador do Inno Setup (`ISCC.exe`) no `PATH`, em `AppData\Local\Programs` ou `Program Files`.
- **Geração dos Pacotes:**
  - Compila o binário de release em Flutter (`flutter build windows --release` e `flutter build apk --release`).
  - Cria o arquivo portátil `dist/windows/XMEye-Local-Pro-Windows-x64-v{versao}-Portable.zip` contendo o executável, runtime do Flutter e dependências (libmpv, media_kit).
  - Compila o instalador Inno Setup `dist/windows/XMEye-Local-Pro-v{versao}-Setup.exe` com compactação LZMA2 Ultra.
  - Copia e renomeia o APK final para `dist/android/XMEye-Local-Pro-v{versao}.apk`.
  - Se solicitado (`-InstallAndroid`), detecta aparelhos conectados via ADB e instala o APK diretamente.
  - Gera `dist/checksums.txt` com os hashes SHA-256 de todos os arquivos.

### 2.2 Script do Inno Setup (`scripts/installer.iss`)
- Nome da aplicação: **XMEye Local Pro**
- Fabricante: **Master Sistemas**
- Arquitetura nativa: 64-bit (`x64compatible`).
- Ícone oficial do executável e desinstalador: `app_icon.ico`.
- Suporte a idiomas: Português do Brasil e Inglês.
- Criação de atalhos no Menu Iniciar e na Área de Trabalho (Desktop).
- Registro no Painel de Controle / Configurações do Windows para desinstalação limpa.

### 2.3 Executável com Menu Interativo (`build.bat`)
Arquivo batch na raiz do projeto que pode ser executado pelo terminal ou simplesmente com **duplo clique no Windows Explorer**:
```text
==============================================================
          GERADOR DE INSTALADORES - XMEYE LOCAL PRO
==============================================================

  [1] Gerar Instaladores para TUDO (Windows + Android)
  [2] Gerar Instalador apenas para WINDOWS (Setup .exe + Portable .zip)
  [3] Gerar Instalador apenas para ANDROID (Release .apk)
  [4] Gerar e Instalar no celular Android conectado (ADB)
  [5] Limpar cache (Clean) e Recompilar Tudo
  [0] Sair

==============================================================
Escolha uma opção [0-5]:
```

Também suporta argumentos diretos de linha de comando:
- `.\build.bat all`
- `.\build.bat windows`
- `.\build.bat android`
- `.\build.bat install`
- `.\build.bat clean`

---

## 3. Artefatos de Saída (`dist/`)

Todos os arquivos são organizados na pasta `dist/` (adicionada ao `.gitignore` para manter o repositório leve):
- `dist/android/XMEye-Local-Pro-v1.0.0.apk` (~92 MB)
- `dist/windows/XMEye-Local-Pro-v1.0.0-Setup.exe` (~23 MB)
- `dist/windows/XMEye-Local-Pro-Windows-x64-v1.0.0-Portable.zip` (~31 MB)
- `dist/checksums.txt` (Assinaturas SHA-256)
