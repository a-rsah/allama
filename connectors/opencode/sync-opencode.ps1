param(
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$ConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json'),
    [switch]$RepairLocalProvider
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$Template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'opencode.json') -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
$ConnectorState = $Registry.connectors.PSObject.Properties['opencode'].Value
$PreviousManagedIds = @($ConnectorState.managedModelIds | ForEach-Object { [string]$_ })
$CurrentModels = @($Registry.models | Sort-Object displayName)
$providerId = 'local'
$legacyProviderId = 'localai'

function Get-ReadableModelId {
    param($Model)
    $family = [regex]::Replace(([string]$Model.family).ToLowerInvariant(),'[^a-z0-9._-]+','-').Trim('-')
    if (-not $family) { $family = 'model' }
    $parameters = [regex]::Replace(([string]$Model.parameterCount).ToLowerInvariant(),'[^a-z0-9._-]+','-').Trim('-')
    $quantization = [regex]::Replace(([string]$Model.quantization).ToLowerInvariant(),'[^a-z0-9._-]+','-').Trim('-')
    if (-not $parameters) { $parameters = 'unknown' }
    if (-not $quantization) { $quantization = 'unknown' }
    return "$family-$parameters-$quantization"
}

# Re-key profiles created by older Allama versions to readable OpenCode IDs.
$idGroups = @{}
foreach ($model in $CurrentModels) {
    $baseId = Get-ReadableModelId -Model $model
    if (-not $idGroups.ContainsKey($baseId)) { $idGroups[$baseId] = @() }
    $idGroups[$baseId] += $model
}
foreach ($baseId in @($idGroups.Keys)) {
    $group = @($idGroups[$baseId] | Sort-Object primaryPath)
    foreach ($model in $group) {
        $previousId = [string]$model.id
        $previousAlias = [string]$model.apiAlias
        $newId = $baseId
        if ($group.Count -gt 1) {
            $hashAlgorithm = [Security.Cryptography.SHA256]::Create()
            try { $suffix = [BitConverter]::ToString($hashAlgorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$model.primaryPath))).Replace('-','').Substring(0,8).ToLowerInvariant() }
            finally { $hashAlgorithm.Dispose() }
            $newId = "$baseId-$suffix"
        }
        $model.id = $newId
        if (-not $previousAlias -or $previousAlias -ceq $previousId) { $model.apiAlias = $newId }
    }
}
$Registry.models = @($CurrentModels)
$CurrentModels = @($Registry.models | Sort-Object displayName)

function Set-ObjectProperty {
    param($Object,[string]$Name,$Value)
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { Add-Member -InputObject $Object -MemberType NoteProperty -Name $Name -Value $Value }
}

function New-OpenCodeModel {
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

$configExisted = Test-Path -LiteralPath $ConfigPath -PathType Leaf
$configNeedsRecovery = $false
if ($configExisted) {
    $configText = Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw -ErrorAction Stop
    try {
        if ([string]::IsNullOrWhiteSpace($configText)) { throw 'Config file is empty.' }
        $Config = ConvertFrom-Json -InputObject $configText -ErrorAction Stop
        if ($null -eq $Config -or $Config -is [Array] -or $Config -isnot [pscustomobject]) { throw 'Config root must be a JSON object.' }
        $providersProperty = $Config.PSObject.Properties['providers']
        if ($providersProperty -and $null -ne $providersProperty.Value -and $providersProperty.Value -isnot [pscustomobject]) { throw 'Config providers must be a JSON object.' }
        if ($providersProperty -and $providersProperty.Value) {
            $localProperty = $providersProperty.Value.PSObject.Properties[$providerId]
            if ($localProperty -and ($null -eq $localProperty.Value -or $localProperty.Value -isnot [pscustomobject])) { throw "Provider '$providerId' must be a JSON object." }
            if ($localProperty -and $localProperty.Value.models -and $localProperty.Value.models -isnot [pscustomobject]) { throw "Provider '$providerId' models must be a JSON object." }
        }
    } catch {
        $configNeedsRecovery = $true
        $Config = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'opencode.json') -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
        Write-Host ''
        Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Конфиг OpenCode пустой или имеет неверный формат.'
        Write-AllamaUiText -Contract $UiContract -Tone 'muted' -Text 'Перед синхронизацией исходный файл будет сохранён, а структура восстановлена'
    }
} else { $Config = [pscustomobject]@{} }
if (-not $Config.'$schema') { Set-ObjectProperty -Object $Config -Name '$schema' -Value $Template.'$schema' }
if (-not $Config.providers) { Set-ObjectProperty -Object $Config -Name 'providers' -Value ([pscustomobject]@{}) }
$providerProperty = $Config.providers.PSObject.Properties[$providerId]
if ($RepairLocalProvider -and $providerProperty) {
    $Config.providers.PSObject.Properties.Remove($providerId)
    $providerProperty = $null
}
if (-not $providerProperty) {
    $provider = [pscustomobject]@{
        name = 'Local'
        package = $Template.providers.local.package
        settings = [pscustomobject]@{ baseURL = 'http://127.0.0.1:9932/v1' }
        models = [pscustomobject]@{}
    }
    Set-ObjectProperty -Object $Config.providers -Name $providerId -Value $provider
} else {
    $provider = $providerProperty.Value
    if ([string]$provider.package -cne [string]$Template.providers.local.package) { throw "OpenCode provider 'local' already exists and is not managed by Allama." }
    Set-ObjectProperty -Object $provider -Name 'name' -Value 'Local'
    if (-not $provider.models) { Set-ObjectProperty -Object $provider -Name 'models' -Value ([pscustomobject]@{}) }
}

foreach ($managedProviderId in @($providerId,$legacyProviderId)) {
    $managedProviderProperty = $Config.providers.PSObject.Properties[$managedProviderId]
    if (-not $managedProviderProperty) { continue }
    $managedProvider = $managedProviderProperty.Value
    if (-not $managedProvider.models) { continue }
    foreach ($modelId in $PreviousManagedIds) {
        if ($managedProvider.models.PSObject.Properties[$modelId]) { $managedProvider.models.PSObject.Properties.Remove($modelId) }
    }
}
foreach ($model in $CurrentModels) {
    if ($provider.models.PSObject.Properties[[string]$model.id]) { throw "OpenCode model ID collision for '$($model.id)'; no user entry was changed." }
    Set-ObjectProperty -Object $provider.models -Name ([string]$model.id) -Value (New-OpenCodeModel -Model $model)
}

$candidateJson = ConvertTo-AllamaJson -Value $Config
$null = $candidateJson | ConvertFrom-Json -ErrorAction Stop
$changed = $true
if ($configExisted -and -not $configNeedsRecovery) {
    $previousJson = ConvertTo-AllamaJson -Value (Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop)
    $changed = $previousJson -cne $candidateJson
}
if ($changed) {
    $configDirectory = Split-Path -Parent $ConfigPath
    New-Item -ItemType Directory -Path $configDirectory -Force | Out-Null
    if ($configExisted) {
        $backupDirectory = Join-Path $Paths.Backups 'opencode'
        New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
        $backupName = "opencode.json.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').$PID.$([guid]::NewGuid().ToString('N'))"
        $backupPath = Join-Path $backupDirectory $backupName
        Copy-Item -LiteralPath $ConfigPath -Destination $backupPath
        Write-AllamaUiDetail -Contract $UiContract -Label 'Копия' -Value $backupPath
    }
    Write-AllamaJsonAtomic -Path $ConfigPath -Value $Config
}
$ConnectorState.managedModelIds = @($CurrentModels | ForEach-Object { [string]$_.id })
Write-AllamaRegistry -Paths $Paths -Registry $Registry
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "OpenCode синхронизирован: $($CurrentModels.Count) моделей."
