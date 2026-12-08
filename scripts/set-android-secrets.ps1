<#
.SYNOPSIS
    Cadastra no GitHub os secrets de assinatura Android usados pelo workflow Release.
.DESCRIPTION
    Le o key.properties (storeFile, storePassword, keyAlias, keyPassword) e envia
    os valores via `gh secret set`, sem exibi-los no terminal.
    Requer o GitHub CLI autenticado (`gh auth login`).
.PARAMETER KeyProperties
    Caminho do key.properties. Padrao: app\android\key.properties.
.PARAMETER Repo
    Repositorio no formato dono/nome. Padrao: maxupunk/Xmeye-pro.
#>
[CmdletBinding()]
param(
    [string]$KeyProperties = (Join-Path (Split-Path -Parent $PSScriptRoot) "app\android\key.properties"),
    [string]$Repo = "maxupunk/Xmeye-pro"
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    throw "GitHub CLI (gh) nao encontrado no PATH."
}
if (-not (Test-Path $KeyProperties)) {
    throw "key.properties nao encontrado em $KeyProperties"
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
    throw "Keystore nao encontrado: $($props.storeFile)"
}

$keystoreB64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($props.storeFile))

# --body evita que o pipe do PowerShell acrescente quebra de linha ao valor.
$secrets = [ordered]@{
    ANDROID_KEYSTORE_BASE64   = $keystoreB64
    ANDROID_KEYSTORE_PASSWORD = $props.storePassword
    ANDROID_KEY_ALIAS         = $props.keyAlias
    ANDROID_KEY_PASSWORD      = $props.keyPassword
}
foreach ($name in $secrets.Keys) {
    gh secret set $name -R $Repo --body $secrets[$name]
    if ($LASTEXITCODE -ne 0) { throw "Falha ao cadastrar $name" }
}

Write-Host "Secrets cadastrados em ${Repo}:" -ForegroundColor Green
gh secret list -R $Repo
