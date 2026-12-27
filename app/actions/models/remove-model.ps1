param(
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$ModelId,
    [switch]$Confirm
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-screens.psm1')
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
if ($ModelId) {
    $Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
} else {
    $Models = @($Registry.models | Sort-Object displayName)
    if ($Models.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Список моделей пуст'; return }
    for ($i = 0; $i -lt $Models.Count; $i++) {
        Write-AllamaUiMenuItem -Contract $UiContract -Key ([string]($i + 1)) -Label $Models[$i].displayName
    }
    Write-AllamaUiMenuItem -Contract $UiContract -Key '0' -Label $UiContract.actions.back -Muted
    Write-Host ''
    Write-AllamaUiPrompt -Contract $UiContract -Text 'Номер модели'
    $answer = Read-AllamaMenuChoice -Contract $UiContract -Maximum $Models.Count
    if ($answer -eq '0') { return }
    $Model = $Models[[int]$answer - 1]
}
if (-not $Model) { throw "Модель $ModelId не зарегистрирована." }
if (-not $Confirm) {
    Write-Host ''
    Write-AllamaRemovalConfirmation -Model $Model
    $answer = Read-Host
    if ($answer -notmatch '^(?i)y$') { Write-AllamaUiStatus -Contract $UiContract -State 'off' -Text 'Удаление отменено'; return }
}
$Registry.models = @($Registry.models | Where-Object { $_.id -cne $Model.id })
Write-AllamaRegistry -Paths $Paths -Registry $Registry
& (Join-Path $ProjectRoot 'app\actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Профиль удалён: $($Model.displayName). GGUF-файлы не изменены"
