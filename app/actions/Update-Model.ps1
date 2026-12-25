param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$OpenCodeConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json'),
    [string]$DisplayName,
    [Nullable[int]]$OutputLimit,
    [string]$Reasoning
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$Registry = Read-LocalAIRegistry -Paths $Paths
$Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
if (-not $Model) { throw "Model '$ModelId' was not found in the local registry." }

if ($PSBoundParameters.ContainsKey('DisplayName')) {
    if ([string]::IsNullOrWhiteSpace($DisplayName)) { throw 'Model display name cannot be empty.' }
    $Model.displayName = $DisplayName.Trim()
}
if ($PSBoundParameters.ContainsKey('OutputLimit')) {
    if ($OutputLimit -lt 1 -or $OutputLimit -gt 2147483647) { throw 'Output limit must be a positive 32-bit integer.' }
    $Model.outputLimit = [int]$OutputLimit
}
if ($PSBoundParameters.ContainsKey('Reasoning')) {
    if ($Reasoning -notmatch '^(?i:auto|on|off)$') { throw "Invalid reasoning mode: $Reasoning" }
    $Model.reasoning = $Reasoning.ToLowerInvariant()
}
Write-LocalAIRegistry -Paths $Paths -Registry $Registry
try {
    & (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'connectors\opencode\Install-OpenCode.ps1') -ProjectRoot $ProjectRoot -ConfigPath $OpenCodeConfigPath
} catch {
    throw "Model '$ModelId' was saved locally, but OpenCode sync failed. Retry the connector update. $($_.Exception.Message)"
}
Write-Host "Профиль модели обновлён: $($Model.displayName)"
