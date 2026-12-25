param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [Parameter(Mandatory = $true)][ValidateRange(1, 2147483647)][int]$ContextSize,
    [Parameter(Mandatory = $true)][ValidateRange(1, 2147483647)][int]$OutputLimit,
    [string]$ConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json'),
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot

if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    Write-Warning "OpenCode config was not found; context limit was not synced: $ConfigPath"
    exit 0
}
$Config = Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
$Provider = $Config.providers.PSObject.Properties['local']
if (-not $Provider -or -not $Provider.Value.models) {
    Write-Warning 'OpenCode has no Local AI provider; context limit was not synced.'
    exit 0
}
$ModelProperty = $Provider.Value.models.PSObject.Properties[$ModelId]
if (-not $ModelProperty) {
    Write-Warning "OpenCode has no local model '$ModelId'; context limit was not synced."
    exit 0
}
$ModelConfig = $ModelProperty.Value
if (-not $ModelConfig.limit) { Add-Member -InputObject $ModelConfig -MemberType NoteProperty -Name 'limit' -Value ([pscustomobject]@{}) }
if ($ModelConfig.limit.PSObject.Properties['context']) { $ModelConfig.limit.context = $ContextSize }
else { Add-Member -InputObject $ModelConfig.limit -MemberType NoteProperty -Name 'context' -Value $ContextSize }
if ($ModelConfig.limit.PSObject.Properties['output']) { $ModelConfig.limit.output = $OutputLimit }
else { Add-Member -InputObject $ModelConfig.limit -MemberType NoteProperty -Name 'output' -Value $OutputLimit }
Write-LocalAIJsonAtomic -Path $ConfigPath -Value $Config
Write-Host "OpenCode context limit updated: $ContextSize tokens for local/$ModelId"
