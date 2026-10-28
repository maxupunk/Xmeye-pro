<#
.SYNOPSIS
    Script automatizado de compilação e geração de instaladores do XMEye Local Pro.
.DESCRIPTION
    Compila o aplicativo Flutter e gera os instaladores oficiais:
    - Windows: Instalador executável (Setup.exe via Inno Setup) e Versão Portátil (.zip)
    - Android: Pacote de instalação APK Release (.apk) e instalação opcional via ADB
.PARAMETER Platform
    Define o que compilar: 'All', 'Windows' ou 'Android'. Padrão: 'All'.
.PARAMETER Clean
    Executa 'flutter clean' antes de compilar.
.PARAMETER InstallAndroid
    Instala automaticamente o APK gerado no dispositivo Android conectado via USB (ADB).
.PARAMETER SkipFlutterBuild
    Apenas empacota os instaladores usando o build existente (modo rápido).
#>

[CmdletBinding()]
param(
    [ValidateSet('All', 'Windows', 'Android')]
    [string]$Platform = 'All',

    [switch]$Clean,

    [switch]$InstallAndroid,

    [switch]$SkipFlutterBuild
)

$ErrorActionPreference = 'Stop'
$script:RootPath = Split-Path -Parent $PSScriptRoot
$script:AppPath = Join-Path $script:RootPath "app"
$script:DistPath = Join-Path $script:RootPath "dist"
$script:DistWindows = Join-Path $script:DistPath "windows"
$script:DistAndroid = Join-Path $script:DistPath "android"

function Write-Step([string]$msg) {
    Write-Host "`n=== [XMEye Build] $msg ===" -ForegroundColor Cyan
}

function Write-Success([string]$msg) {
    Write-Host "[OK] $msg" -ForegroundColor Green
}

function Write-Warn([string]$msg) {
    Write-Host "[AVISO] $msg" -ForegroundColor Yellow
}

function Write-Err([string]$msg) {
    Write-Host "[ERRO] $msg" -ForegroundColor Red
}

# 1. Localizar Flutter
$flutterCmd = Get-Command "flutter.bat" -ErrorAction SilentlyContinue
if (-not $flutterCmd) {
    $fallbackFlutter = "C:\Apps\flutter\bin\flutter.bat"
    if (Test-Path $fallbackFlutter) {
        $flutterCmd = $fallbackFlutter
    } else {
        Write-Err "Flutter SDK não foi encontrado no PATH ou em C:\Apps\flutter\bin\flutter.bat."
        exit 1
    }
} else {
    $flutterCmd = $flutterCmd.Source
}

# 2. Localizar Inno Setup (ISCC.exe)
$isccCmd = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
if (-not $isccCmd) {
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
    )
    foreach ($cand in $candidates) {
        if (Test-Path $cand) {
            $isccCmd = $cand
            break
        }
    }
} else {
    $isccCmd = $isccCmd.Source
}

# 3. Ler Versão do pubspec.yaml
$pubspecPath = Join-Path $script:AppPath "pubspec.yaml"
if (-not (Test-Path $pubspecPath)) {
    Write-Err "Arquivo pubspec.yaml não encontrado em $pubspecPath"
    exit 1
}
$pubspecContent = Get-Content $pubspecPath -Raw
$versionMatch = [regex]::Match($pubspecContent, 'version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
if ($versionMatch.Success) {
    $appVersion = $versionMatch.Groups[1].Value
} else {
    $appVersion = "1.0.0"
}

Write-Host "==============================================================" -ForegroundColor DarkCyan
Write-Host "        XMEYE LOCAL PRO - GERADOR DE INSTALADORES             " -ForegroundColor White
Write-Host "==============================================================" -ForegroundColor DarkCyan
Write-Host " Versão do App  : $appVersion" -ForegroundColor Yellow
Write-Host " Plataforma     : $Platform" -ForegroundColor Yellow
Write-Host " Flutter SDK    : $flutterCmd" -ForegroundColor Gray
Write-Host " Inno Setup     : $(if ($isccCmd) { $isccCmd } else { 'Não encontrado (Setup .exe será pulado)' })" -ForegroundColor Gray
Write-Host " Destino        : $script:DistPath" -ForegroundColor Gray
Write-Host "==============================================================`n" -ForegroundColor DarkCyan

# Criar pastas de saída
New-Item -ItemType Directory -Path $script:DistWindows -Force | Out-Null
New-Item -ItemType Directory -Path $script:DistAndroid -Force | Out-Null

# 4. Limpeza opcional
if ($Clean) {
    Write-Step "Limpando artefatos de compilações anteriores (flutter clean)..."
    Push-Location $script:AppPath
    try {
        & $flutterCmd clean
        & $flutterCmd pub get
        Write-Success "Limpeza concluída com sucesso."
    } finally {
        Pop-Location
    }
}

$generatedFiles = @()

# -------------------------------------------------------------
# BUILD ANDROID
# -------------------------------------------------------------
if ($Platform -eq 'All' -or $Platform -eq 'Android') {
    Write-Step "Compilando pacote de instalação Android (APK Release)..."
    Push-Location $script:AppPath
    try {
        if (-not $SkipFlutterBuild) {
            & $flutterCmd build apk --release
            if ($LASTEXITCODE -ne 0) {
                Write-Err "Falha na compilação do APK do Android."
                exit $LASTEXITCODE
            }
        }

        $sourceApk = Join-Path $script:AppPath "build\app\outputs\flutter-apk\app-release.apk"
        if (-not (Test-Path $sourceApk)) {
            $sourceApk = Join-Path $script:AppPath "build\app\outputs\apk\release\app-release.apk"
        }

        if (Test-Path $sourceApk) {
            $targetApk = Join-Path $script:DistAndroid "XMEye-Local-Pro-v$appVersion.apk"
            Copy-Item -Path $sourceApk -Destination $targetApk -Force
            $generatedFiles += $targetApk
            Write-Success "APK Release gerado com sucesso: $targetApk"

            # Instalação automática opcional via ADB
            if ($InstallAndroid) {
                Write-Step "Detectando dispositivos Android via ADB..."
                $adbCmd = Get-Command "adb" -ErrorAction SilentlyContinue
                if ($adbCmd) {
                    $devices = (& adb devices) | Where-Object { $_ -match "\bdevice\b" -and $_ -notmatch "List of devices" }
                    if ($devices) {
                        Write-Host "Instalando APK no dispositivo conectado..." -ForegroundColor Cyan
                        & adb install -r $targetApk
                        if ($LASTEXITCODE -eq 0) {
                            Write-Success "APK instalado no aparelho Android com sucesso!"
                        } else {
                            Write-Warn "ADB falhou ao instalar o APK."
                        }
                    } else {
                        Write-Warn "Nenhum aparelho Android conectado via ADB/USB no momento."
                    }
                } else {
                    Write-Warn "ADB não encontrado no PATH."
                }
            }
        } else {
            Write-Err "Arquivo de saída APK não foi encontrado em: $sourceApk"
        }
    } finally {
        Pop-Location
    }
}

# -------------------------------------------------------------
# BUILD WINDOWS
# -------------------------------------------------------------
if ($Platform -eq 'All' -or $Platform -eq 'Windows') {
    Write-Step "Compilando aplicativo para Windows x64 (Release)..."
    Push-Location $script:AppPath
    try {
        if (-not $SkipFlutterBuild) {
            $setupScript = Join-Path $script:RootPath "scripts\setup_plugin_junctions.py"
            if (Test-Path $setupScript) {
                python $setupScript 2>$null | Out-Null
            }
            & $flutterCmd build windows --release
            if ($LASTEXITCODE -ne 0) {
                Write-Err "Falha na compilação do Windows."
                exit $LASTEXITCODE
            }
        }

        $releaseDir = Join-Path $script:AppPath "build\windows\x64\runner\Release"
        if (-not (Test-Path $releaseDir)) {
            Write-Err "Diretório de build do Windows não encontrado: $releaseDir"
            exit 1
        }

        # 1. Gerar versão Portátil (.zip)
        Write-Step "Criando pacote portátil Windows (.zip)..."
        $portableZip = Join-Path $script:DistWindows "XMEye-Local-Pro-Windows-x64-v$appVersion-Portable.zip"
        if (Test-Path $portableZip) {
            Remove-Item $portableZip -Force
        }
        Compress-Archive -Path "$releaseDir\*" -DestinationPath $portableZip -CompressionLevel Optimal
        $generatedFiles += $portableZip
        Write-Success "Versão portátil criada: $portableZip"

        # 2. Gerar Instalador Executável (Setup.exe via Inno Setup)
        if ($isccCmd) {
            Write-Step "Criando Instalador Oficial Executável Windows (Setup.exe)..."
            $issPath = Join-Path $script:RootPath "scripts\installer.iss"
            if (Test-Path $issPath) {
                & $isccCmd "/DMyAppVersion=$appVersion" $issPath
                if ($LASTEXITCODE -eq 0) {
                    $setupExe = Join-Path $script:DistWindows "XMEye-Local-Pro-v$appVersion-Setup.exe"
                    if (Test-Path $setupExe) {
                        $generatedFiles += $setupExe
                        Write-Success "Instalador Setup.exe criado com sucesso: $setupExe"
                    }
                } else {
                    Write-Warn "A compilação do Inno Setup falhou com código $LASTEXITCODE."
                }
            } else {
                Write-Warn "Arquivo de script do instalador não encontrado: $issPath"
            }
        } else {
            Write-Warn "Inno Setup não encontrado. O instalador Setup.exe não foi gerado, mas o ZIP portátil está pronto."
        }
    } finally {
        Pop-Location
    }
}

# -------------------------------------------------------------
# CHECKSUMS SHA-256
# -------------------------------------------------------------
if ($generatedFiles.Count -gt 0) {
    Write-Step "Gerando hashes de integridade SHA-256..."
    $checksumFile = Join-Path $script:DistPath "checksums.txt"
    $lines = @()
    $lines += "# Hashes SHA-256 dos Instaladores Oficiais do XMEye Local Pro v$appVersion"
    $lines += "# Gerado em: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n"

    foreach ($file in $generatedFiles) {
        $hash = (Get-FileHash -Path $file -Algorithm SHA256).Hash
        $fileName = Split-Path -Leaf $file
        $lines += "$hash  $fileName"
    }

    $lines | Set-Content -Path $checksumFile -Encoding UTF8
    Write-Success "Checksums salvos em: $checksumFile"
}

# -------------------------------------------------------------
# RESUMO FINAL
# -------------------------------------------------------------
Write-Host "`n==============================================================" -ForegroundColor Green
Write-Host "       INSTALADORES GERADOS COM SUCESSO!                      " -ForegroundColor Green
Write-Host "==============================================================" -ForegroundColor Green

foreach ($file in $generatedFiles) {
    $item = Get-Item $file
    $sizeMb = [math]::Round($item.Length / 1MB, 2)
    $name = $item.Name
    Write-Host " • $name ($sizeMb MB)" -ForegroundColor Yellow
    Write-Host "   Local: $($item.FullName)" -ForegroundColor Gray
}

Write-Host "`nPasta de destino: $script:DistPath" -ForegroundColor Cyan
Write-Host "==============================================================`n" -ForegroundColor Green

