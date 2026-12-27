param([string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-engine-catalog.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$Catalog = Get-LLamaLatestCatalog -StagingDirectory $Paths.Staging
$Registry.engineCatalog.stableTag = $Catalog.stableTag
$Registry.engineCatalog.buildTag = $Catalog.buildTag
$Registry.engineCatalog.checkedAt = $Catalog.checkedAt
$Registry.engineCatalog.variants = @($Catalog.variants)
Write-AllamaRegistry -Paths $Paths -Registry $Registry
Write-Host ''
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Каталог обновлён: $($Catalog.stableTag), binary build $($Catalog.buildTag)"
Write-AllamaUiDetail -Contract $UiContract -Label 'Вариантов' -Value ("Windows x64: {0}" -f @($Catalog.variants).Count)
