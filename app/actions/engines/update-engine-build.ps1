param(
    [string]$VariantId,
    [switch]$All,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
if (-not $All -and -not $VariantId) { throw 'Укажи VariantId или выбери обновление всех установленных сборок.' }
& (Join-Path $PSScriptRoot 'refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$targets = if ($All) { @($Registry.engineBuilds.installed | ForEach-Object { [string]$_.variantId }) } else { @($VariantId) }
if ($targets.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Установленных сборок для обновления нет.'; return }

$results = @()
foreach ($target in $targets) {
    $current = @($Registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $target }) | Select-Object -First 1
    if (-not $current) {
        $results += [pscustomobject]@{ VariantId = $target; Status = 'missing'; Message = 'Сборка не установлена.' }
        continue
    }
    $available = @($Registry.engineCatalog.variants | Where-Object { $_.variantId -ceq $target }) | Select-Object -First 1
    if (-not $available) {
        $results += [pscustomobject]@{ VariantId = $target; Status = 'unavailable'; Message = 'Вариант отсутствует в последнем стабильном релизе; установленная сборка сохранена.' }
        continue
    }
    if ($current.stableTag -ceq $available.stableTag -and $current.buildTag -ceq $available.buildTag) {
        $results += [pscustomobject]@{ VariantId = $target; Status = 'current'; Message = "Уже актуальна: $($available.stableTag)." }
        continue
    }
    try {
        & (Join-Path $PSScriptRoot 'add-engine-build.ps1') -VariantId $target -ProjectRoot $ProjectRoot
        $results += [pscustomobject]@{ VariantId = $target; Status = 'updated'; Message = "Обновлена до $($available.stableTag)." }
    } catch {
        $results += [pscustomobject]@{ VariantId = $target; Status = 'failed'; Message = $_.Exception.Message }
    }
}
foreach ($result in $results) {
    $status = switch ($result.Status) {
        'updated' { 'ok' }
        'current' { 'info' }
        default { 'warn' }
    }
    Write-AllamaUiStatus -Contract $UiContract -State $status -Text ("{0}: {1}" -f $result.VariantId,$result.Message)
}
