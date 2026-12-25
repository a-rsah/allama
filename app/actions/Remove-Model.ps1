param(
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$OpenCodeConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json'),
    [string]$ModelId,
    [switch]$Confirm
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$Registry = Read-LocalAIRegistry -Paths $Paths
if ($ModelId) {
    $Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
    if (-not $Model) { throw "Model '$ModelId' was not found in the local registry." }
} else {
    $Models = @($Registry.models | Sort-Object displayName)
    if ($Models.Count -eq 0) { Write-Host 'В реестре пока нет моделей.' -ForegroundColor Yellow; return }
    for ($i = 0; $i -lt $Models.Count; $i++) { Write-Host ('  {0,2}. {1}' -f ($i + 1), $Models[$i].displayName) }
    $answer = Read-Host 'Номер модели для удаления из списка (Enter — отмена)'
    if (-not $answer) { return }
    $index = 0
    if (-not [int]::TryParse($answer, [ref]$index) -or $index -lt 1 -or $index -gt $Models.Count) { throw 'Такой модели в списке нет.' }
    $Model = $Models[$index - 1]
}
if (-not $Confirm) {
    $confirmAnswer = Read-Host "Удалить '$($Model.displayName)' из списка и отключить в OpenCode? GGUF-файлы останутся на диске. Введи Y"
    if ($confirmAnswer -notmatch '^(?i)y$') { Write-Host 'Удаление отменено.'; return }
}
$Registry.models = @($Registry.models | Where-Object { $_.id -cne $Model.id })
Write-LocalAIRegistry -Paths $Paths -Registry $Registry
try {
    & (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'connectors\opencode\Install-OpenCode.ps1') -ProjectRoot $ProjectRoot -ConfigPath $OpenCodeConfigPath
} catch {
    throw "Модель удалена из локального списка, но OpenCode sync завершился ошибкой. Повтори обновление коннектора. $($_.Exception.Message)"
}
Write-Host "Модель удалена из списка: $($Model.displayName)"
