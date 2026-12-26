param(
    [Parameter(Mandatory = $true)][string]$VariantId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$Build = @($Registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $VariantId }) | Select-Object -First 1
if (-not $Build) { throw "Сборка $VariantId не установлена." }
$server = Join-Path (Join-Path $Paths.Engines $Build.relativePath) 'llama-server.exe'
if (-not (Test-Path -LiteralPath $server -PathType Leaf)) { throw "Исполняемый файл сборки не найден: $server" }
$Registry.engineBuilds.selectedVariantId = $VariantId
Write-AllamaRegistry -Paths $Paths -Registry $Registry
Write-Host ''
Write-Host "  [ok] Выбрана сборка: $($Build.displayName)." -ForegroundColor Green
