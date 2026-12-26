param([string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\local-ai-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\local-ai-engine-catalog.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$Registry = Read-LocalAIRegistry -Paths $Paths
$Catalog = Get-LLamaLatestCatalog -StagingDirectory $Paths.Staging
$Registry.engineCatalog.stableTag = $Catalog.stableTag
$Registry.engineCatalog.buildTag = $Catalog.buildTag
$Registry.engineCatalog.checkedAt = $Catalog.checkedAt
$Registry.engineCatalog.variants = @($Catalog.variants)
Write-LocalAIRegistry -Paths $Paths -Registry $Registry
Write-Host ''
Write-Host "  [ok] Каталог обновлён: $($Catalog.stableTag), binary build $($Catalog.buildTag)." -ForegroundColor Green
Write-Host "  Доступно вариантов Windows x64: $(@($Catalog.variants).Count)." -ForegroundColor Gray
