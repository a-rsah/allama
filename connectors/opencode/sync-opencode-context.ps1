param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [Parameter(Mandatory = $true)][ValidateRange(1,2147483647)][int]$ContextSize,
    [Parameter(Mandatory = $true)][ValidateRange(1,2147483647)][int]$OutputLimit,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$ConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json')
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$ConnectorState = $Registry.connectors.PSObject.Properties['opencode'].Value
if ($ModelId -notin @($ConnectorState.managedModelIds)) { return }
if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { throw "OpenCode config was not found: $ConfigPath" }
$Config = Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
$providerProperty = $Config.providers.PSObject.Properties['local']
if (-not $providerProperty) { throw 'OpenCode Local provider is missing.' }
$ModelProperty = $providerProperty.Value.models.PSObject.Properties[$ModelId]
if (-not $ModelProperty) { throw "OpenCode model '$ModelId' is missing." }
$ModelConfig = $ModelProperty.Value
if (-not $ModelConfig.limit) { Add-Member -InputObject $ModelConfig -MemberType NoteProperty -Name 'limit' -Value ([pscustomobject]@{}) }
if ($ModelConfig.limit.PSObject.Properties['context']) { $ModelConfig.limit.context = $ContextSize }
else { Add-Member -InputObject $ModelConfig.limit -MemberType NoteProperty -Name 'context' -Value $ContextSize }
if ($ModelConfig.limit.PSObject.Properties['output']) { $ModelConfig.limit.output = $OutputLimit }
else { Add-Member -InputObject $ModelConfig.limit -MemberType NoteProperty -Name 'output' -Value $OutputLimit }
$candidateJson = ConvertTo-AllamaJson -Value $Config
$previousJson = ConvertTo-AllamaJson -Value (Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop)
if ($previousJson -cne $candidateJson) {
    $backupDirectory = Join-Path $Paths.Backups 'opencode'
    New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
    $backupName = "opencode.json.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').$PID.$([guid]::NewGuid().ToString('N'))"
    $backupPath = Join-Path $backupDirectory $backupName
    Copy-Item -LiteralPath $ConfigPath -Destination $backupPath
    Write-AllamaJsonAtomic -Path $ConfigPath -Value $Config
}
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "OpenCode: контекст $ContextSize, вывод $OutputLimit для $ModelId."
