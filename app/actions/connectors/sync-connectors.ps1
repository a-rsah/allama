param(
    [ValidateSet('Registry','Context')][string]$Mode = 'Registry',
    [string]$ModelId,
    [int]$ContextSize = 0,
    [int]$OutputLimit = 0,
    [switch]$RepairOpenCodeProvider,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$connectorRoot = Join-Path $ProjectRoot 'connectors'
foreach ($directory in @(Get-ChildItem -LiteralPath $connectorRoot -Directory | Sort-Object Name)) {
    $manifestPath = Join-Path $directory.FullName 'connector.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { continue }
    $manifest = Get-Content -LiteralPath $manifestPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
    $id = [string]$manifest.id
    if ($id -notmatch '^[a-z0-9][a-z0-9-]*$') { throw "Invalid connector ID in $manifestPath" }
    $stateProperty = $Registry.connectors.PSObject.Properties[$id]
    if (-not $stateProperty) {
        $connectorState = [pscustomobject]@{
            enabled = [bool]$manifest.defaultEnabled
            managedModelIds = @()
            status = 'not-synced'
            lastSyncedAt = $null
            lastError = $null
        }
        Add-Member -InputObject $Registry.connectors -MemberType NoteProperty -Name $id -Value $connectorState
    } else { $connectorState = $stateProperty.Value }
    if (-not $connectorState.enabled) { continue }
    $scriptName = if ($Mode -eq 'Context') { [string]$manifest.contextScript } else { [string]$manifest.syncScript }
    if (-not $scriptName) { continue }
    if ([IO.Path]::GetFileName($scriptName) -cne $scriptName) { throw "Connector '$id' contains an unsafe script path." }
    $scriptPath = Join-Path $directory.FullName $scriptName
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw "Connector '$id' script was not found: $scriptPath" }
    try {
        if ($Mode -eq 'Context') {
            & $scriptPath -ProjectRoot $ProjectRoot -ModelId $ModelId -ContextSize $ContextSize -OutputLimit $OutputLimit
        } elseif ($RepairOpenCodeProvider -and $id -ceq 'opencode') {
            & $scriptPath -ProjectRoot $ProjectRoot -RepairLocalProvider
        } else {
            & $scriptPath -ProjectRoot $ProjectRoot
        }
        $fresh = Read-AllamaRegistry -Paths $Paths
        $freshState = $fresh.connectors.PSObject.Properties[$id].Value
        $freshState.status = 'synced'
        $freshState.lastSyncedAt = (Get-Date).ToString('o')
        $freshState.lastError = $null
        Write-AllamaRegistry -Paths $Paths -Registry $fresh
    } catch {
        $fresh = Read-AllamaRegistry -Paths $Paths
        $freshStateProperty = $fresh.connectors.PSObject.Properties[$id]
        if (-not $freshStateProperty) {
            Add-Member -InputObject $fresh.connectors -MemberType NoteProperty -Name $id -Value $connectorState
            $freshStateProperty = $fresh.connectors.PSObject.Properties[$id]
        }
        $freshStateProperty.Value.status = 'needs-sync'
        $freshStateProperty.Value.lastError = $_.Exception.Message
        Write-AllamaRegistry -Paths $Paths -Registry $fresh
        Write-Host ''
        Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text "$($manifest.displayName): синхронизация не выполнена"
        Write-AllamaUiDetail -Contract $UiContract -Label 'Причина' -Value $_.Exception.Message
    }
}
