param(
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$ModelId,
    [switch]$Confirm
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
if ($ModelId) {
    $Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
} else {
    $Models = @($Registry.models | Sort-Object displayName)
    if ($Models.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Список моделей пуст.'; return }
    for ($i = 0; $i -lt $Models.Count; $i++) {
        Write-Host ("  > [{0}] " -f ($i + 1)) -NoNewline -ForegroundColor Cyan
        Write-Host $Models[$i].displayName -ForegroundColor White
    }
    Write-Host ''
    Write-Host '  > ' -NoNewline -ForegroundColor Cyan
    $answer = Read-Host 'Номер модели (Enter — назад)'
    if (-not $answer) { return }
    $index = 0
    if (-not [int]::TryParse($answer,[ref]$index) -or $index -lt 1 -or $index -gt $Models.Count) { throw 'Такой модели в списке нет.' }
    $Model = $Models[$index - 1]
}
if (-not $Model) { throw "Модель $ModelId не зарегистрирована." }
if (-not $Confirm) {
    Write-Host ''
    Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text "Профиль '$($Model.displayName)' будет удалён. GGUF-файлы останутся на диске."
    Write-Host '  > ' -NoNewline -ForegroundColor Cyan
    $answer = Read-Host 'Подтверди Y (Enter — отмена)'
    if ($answer -notmatch '^(?i)y$') { Write-Host '  [..] Удаление отменено.' -ForegroundColor DarkGray; return }
}
$Registry.models = @($Registry.models | Where-Object { $_.id -cne $Model.id })
Write-AllamaRegistry -Paths $Paths -Registry $Registry
& (Join-Path $ProjectRoot 'app\actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Профиль удалён: $($Model.displayName). GGUF-файлы не изменены."
