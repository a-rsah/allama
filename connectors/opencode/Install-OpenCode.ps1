param(
    [string]$ConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json'),
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$Registry = Read-LocalAIRegistry -Paths $Paths
$Template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'opencode.json') -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
$State = Get-Content -LiteralPath $Paths.OpenCodeState -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
$PreviousManagedIds = @($State.managedModelIds | ForEach-Object { [string]$_ })
$CurrentModels = @($Registry.models | Sort-Object displayName)
$ManagedIds = @($PreviousManagedIds + @($CurrentModels | ForEach-Object { [string]$_.id }) | Select-Object -Unique)

function Set-ObjectProperty {
    param($Object, [string]$Name, $Value)
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { Add-Member -InputObject $Object -MemberType NoteProperty -Name $Name -Value $Value }
}

function New-ModelConfig {
    param($Model)
    $inputTypes = @($Model.modalities | ForEach-Object { [string]$_ })
    if ($inputTypes.Count -eq 0) { $inputTypes = @('text') }
    return [pscustomobject]@{
        modelID = [string]$Model.apiAlias
        name = [string]$Model.displayName
        settings = [pscustomobject]@{ baseURL = "http://127.0.0.1:$([int]$Model.port)/v1" }
        limit = [pscustomobject]@{ context = 4096; output = [int]$Model.outputLimit }
        capabilities = [pscustomobject]@{ tools = $true; input = $inputTypes; output = @('text') }
    }
}

if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    $Config = Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
} else {
    $Config = [pscustomobject]@{}
}
if (-not $Config.providers) { Set-ObjectProperty -Object $Config -Name 'providers' -Value ([pscustomobject]@{}) }
$providerProperty = $Config.providers.PSObject.Properties['local']
if (-not $providerProperty) {
    $Provider = $Template.providers.local
    Set-ObjectProperty -Object $Provider -Name 'models' -Value ([pscustomobject]@{})
    Set-ObjectProperty -Object $Config.providers -Name 'local' -Value $Provider
} else {
    $Provider = $providerProperty.Value
    if (-not $Provider.settings) { Set-ObjectProperty -Object $Provider -Name 'settings' -Value ([pscustomobject]@{}) }
    if (-not $Provider.models) { Set-ObjectProperty -Object $Provider -Name 'models' -Value ([pscustomobject]@{}) }
    if (-not $Provider.name) { Set-ObjectProperty -Object $Provider -Name 'name' -Value $Template.providers.local.name }
    if (-not $Provider.package) { Set-ObjectProperty -Object $Provider -Name 'package' -Value $Template.providers.local.package }
    if (-not $Provider.settings.baseURL) { Set-ObjectProperty -Object $Provider.settings -Name 'baseURL' -Value $Template.providers.local.settings.baseURL }
}

foreach ($modelId in $ManagedIds) {
    if ($Provider.models.PSObject.Properties[$modelId]) {
        $Provider.models.PSObject.Properties.Remove($modelId)
    }
}
foreach ($Model in $CurrentModels) {
    Set-ObjectProperty -Object $Provider.models -Name ([string]$Model.id) -Value (New-ModelConfig -Model $Model)
}

$currentIds = @($CurrentModels | ForEach-Object { [string]$_.id })
$defaultModel = [string]$Config.model
$wasManagedDefault = $false
foreach ($modelId in $PreviousManagedIds) {
    if ($defaultModel -ceq "local/$modelId") { $wasManagedDefault = $true; break }
}
if ($wasManagedDefault -and $defaultModel -notin @($currentIds | ForEach-Object { "local/$_" })) {
    if ($currentIds.Count -gt 0) { Set-ObjectProperty -Object $Config -Name 'model' -Value "local/$($currentIds[0])" }
    else { $Config.PSObject.Properties.Remove('model') }
} elseif (-not $Config.model -and $currentIds.Count -gt 0) {
    Set-ObjectProperty -Object $Config -Name 'model' -Value "local/$($currentIds[0])"
}
if (-not $Config.'$schema') { Set-ObjectProperty -Object $Config -Name '$schema' -Value $Template.'$schema' }

$ConfigDirectory = Split-Path -Parent $ConfigPath
if ($ConfigDirectory -and -not (Test-Path -LiteralPath $ConfigDirectory -PathType Container)) {
    New-Item -ItemType Directory -Path $ConfigDirectory -Force | Out-Null
}
$ConfigJson = ConvertTo-Json -InputObject $Config -Depth 100
$null = $ConfigJson | ConvertFrom-Json -ErrorAction Stop
if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    $BackupPath = "$ConfigPath.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').$PID.$([guid]::NewGuid().ToString('N'))"
    Copy-Item -LiteralPath $ConfigPath -Destination $BackupPath
    Write-Host "Резервная копия: $BackupPath"
}
Write-LocalAIJsonAtomic -Path $ConfigPath -Value $Config
Write-LocalAIJsonAtomic -Path $Paths.OpenCodeState -Value ([pscustomobject]@{ schemaVersion = 1; managedModelIds = $currentIds })
Write-Host "OpenCode синхронизирован: $($currentIds.Count) моделей, конфиг $ConfigPath"
