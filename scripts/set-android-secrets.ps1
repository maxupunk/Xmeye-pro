<#
.SYNOPSIS
    Cadastra no GitHub os secrets de assinatura Android usados pelo workflow Release.
.DESCRIPTION
    Lê o key.properties (storeFile, storePassword, keyAlias, keyPassword) e envia
    os valores via `gh secret set`, sem exibi-los no terminal.
    Requer o GitHub CLI autenticado (`gh auth login`).
.PARAMETER KeyProperties
    Caminho do key.properties. Padrão: app\android\key.properties.
.PARAMETER Repo
    Repositório no formato dono/nome. Padrão: maxupunk/Xmeye-pro.
#>
[CmdletBinding()]
param(
    [string]$KeyProperties = (Join-Path (Split-Path -Parent $PSScriptRoot) "app\android\key.properties"),
    [string]$Repo = "maxupunk/Xmeye-pro"
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    throw "GitHub CLI (gh) não encontrado no PATH."
}
if (-not (Test-Path $KeyProperties)) {
    throw "key.properties não encontrado em $KeyProperties"
}

$props = @{}
foreach ($line in Get-Content $KeyProperties) {
    if ($line -match '^\s*([^#=]+?)\s*=\s*(.*)$') {
        $props[$Matches[1]] = $Matches[2].Trim()
    }
}
foreach ($k in 'storeFile', 'storePassword', 'keyAlias', 'keyPassword') {
    if (-not $props[$k]) { throw "Campo '$k' ausente em $KeyProperties" }
}
if (-not (Test-Path $props.storeFile)) {
    throw "Keystore não encontrado: $($props.storeFile)"
}

$keystoreB64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($props.storeFile))

$keystoreB64          | gh secret set ANDROID_KEYSTORE_BASE64   -R $Repo
$props.storePassword  | gh secret set ANDROID_KEYSTORE_PASSWORD -R $Repo
$props.keyAlias       | gh secret set ANDROID_KEY_ALIAS         -R $Repo
$props.keyPassword    | gh secret set ANDROID_KEY_PASSWORD      -R $Repo

Write-Host "Secrets cadastrados em $Repo:" -ForegroundColor Green
gh secret list -R $Repo
