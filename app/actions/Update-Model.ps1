param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$DisplayName,
    [Nullable[int]]$OutputLimit,
    [string]$Reasoning,
    [string]$PrimaryPath
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\local-ai-state.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$Registry = Read-LocalAIRegistry -Paths $Paths
$Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
if (-not $Model) { throw "Модель $ModelId не зарегистрирована." }

if ($PSBoundParameters.ContainsKey('DisplayName')) {
    if ([string]::IsNullOrWhiteSpace($DisplayName)) { throw 'Имя модели не может быть пустым.' }
    $Model.displayName = $DisplayName.Trim()
}
if ($PSBoundParameters.ContainsKey('OutputLimit')) {
    if ($OutputLimit -lt 1 -or $OutputLimit -gt 2147483647) { throw 'Лимит вывода должен быть положительным целым числом.' }
    $Model.outputLimit = [int]$OutputLimit
}
if ($PSBoundParameters.ContainsKey('Reasoning')) {
    if ($Reasoning -notmatch '^(?i:auto|on|off)$') { throw 'Допустимы режимы reasoning: auto, on, off.' }
    $Model.reasoning = $Reasoning.ToLowerInvariant()
}
if ($PSBoundParameters.ContainsKey('PrimaryPath')) {
    $sourceFiles = @(Get-GGUFSegmentSet -SourcePath $PrimaryPath | Sort-Object Name)
    $Model.primaryPath = [IO.Path]::GetFullPath($sourceFiles[0].FullName)
    $Model.files = @($sourceFiles | ForEach-Object { [IO.Path]::GetFullPath($_.FullName) })
}
Write-LocalAIRegistry -Paths $Paths -Registry $Registry
& (Join-Path $ProjectRoot 'app\actions\sync-connectors.ps1') -ProjectRoot $ProjectRoot
Write-Host ''
Write-Host "  [ok] Профиль обновлён: $($Model.displayName)." -ForegroundColor Green
