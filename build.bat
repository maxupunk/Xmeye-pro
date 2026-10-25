@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion

:: Diretório base do repositório
set "ROOT_DIR=%~dp0"
cd /d "%ROOT_DIR%"

if "%1"=="all" goto :BUILD_ALL
if "%1"=="windows" goto :BUILD_WINDOWS
if "%1"=="android" goto :BUILD_ANDROID
if "%1"=="install" goto :BUILD_INSTALL_ANDROID
if "%1"=="clean" goto :BUILD_CLEAN
if not "%1"=="" goto :USAGE

:MENU
cls
echo ==============================================================
echo           GERADOR DE INSTALADORES - XMEYE LOCAL PRO
echo ==============================================================
echo.
echo   [1] Gerar Instaladores para TUDO (Windows + Android)
echo   [2] Gerar Instalador apenas para WINDOWS (Setup .exe + Portable .zip)
echo   [3] Gerar Instalador apenas para ANDROID (Release .apk)
echo   [4] Gerar e Instalar no celular Android conectado (ADB)
echo   [5] Limpar cache (Clean) e Recompilar Tudo
echo   [0] Sair
echo.
echo ==============================================================
set /p "CHOICE=Escolha uma opção [0-5]: "

if "%CHOICE%"=="1" goto :BUILD_ALL
if "%CHOICE%"=="2" goto :BUILD_WINDOWS
if "%CHOICE%"=="3" goto :BUILD_ANDROID
if "%CHOICE%"=="4" goto :BUILD_INSTALL_ANDROID
if "%CHOICE%"=="5" goto :BUILD_CLEAN
if "%CHOICE%"=="0" exit /b 0

echo.
echo Opção inválida! Tente novamente.
timeout /t 2 >nul
goto :MENU

:BUILD_ALL
echo.
echo Executando build completo para Windows e Android...
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT_DIR%scripts\build.ps1" -Platform All
goto :FINISH

:BUILD_WINDOWS
echo.
echo Executando build para Windows...
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT_DIR%scripts\build.ps1" -Platform Windows
goto :FINISH

:BUILD_ANDROID
echo.
echo Executando build para Android...
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT_DIR%scripts\build.ps1" -Platform Android
goto :FINISH

:BUILD_INSTALL_ANDROID
echo.
echo Executando build para Android e instalando via ADB...
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT_DIR%scripts\build.ps1" -Platform Android -InstallAndroid
goto :FINISH

:BUILD_CLEAN
echo.
echo Limpando cache e executando build completo...
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT_DIR%scripts\build.ps1" -Platform All -Clean
goto :FINISH

:USAGE
echo Uso: %~nx0 [all ^| windows ^| android ^| install ^| clean]
echo Exemplo:
echo   %~nx0 all          - Compila instaladores para Windows e Android
echo   %~nx0 windows      - Compila instalador Setup.exe e Portable.zip para Windows
echo   %~nx0 android      - Compila APK release para Android
echo   %~nx0 install      - Compila e instala no celular via ADB
echo   %~nx0 clean        - Limpa cache e recompila tudo
goto :FINISH

:FINISH
echo.
echo Pressione qualquer tecla para finalizar...
pause >nul
exit /b 0

