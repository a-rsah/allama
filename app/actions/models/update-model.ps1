param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$DisplayName,
    [Nullable[int]]$OutputLimit,
    [string]$Reasoning,
    [string]$PrimaryPath,
    [string]$ApiAlias,
    [Nullable[int]]$Port
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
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
if ($PSBoundParameters.ContainsKey('ApiAlias')) {
    if ($ApiAlias -cnotmatch '^[a-z0-9][a-z0-9._-]{0,127}$') { throw 'API alias должен начинаться с латинской буквы или цифры · допустимы a–z, 0–9, точка, дефис и подчёркивание · до 128 символов' }
    if (@($Registry.models | Where-Object { $_.id -cne $Model.id -and $_.apiAlias -ceq $ApiAlias }).Count -gt 0) { throw "API alias '$ApiAlias' уже используется другой моделью." }
    $Model.apiAlias = $ApiAlias
}
if ($PSBoundParameters.ContainsKey('Port')) {
    if ($Port -lt 1024 -or $Port -gt 65535) { throw 'Порт должен быть в диапазоне 1024–65535.' }
    if (@($Registry.models | Where-Object { $_.id -cne $Model.id -and [int]$_.port -eq $Port }).Count -gt 0) { throw "Порт $Port уже назначен другой модели." }
    $Model.port = [int]$Port
}
Write-AllamaRegistry -Paths $Paths -Registry $Registry
& (Join-Path $ProjectRoot 'app\actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot
Write-Host ''
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Профиль обновлён: $($Model.displayName)"
