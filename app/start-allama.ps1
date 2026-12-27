$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Import-Module (Join-Path $PSScriptRoot 'lib\allama-state.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\allama-ui.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\allama-screens.psm1') -Force
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot

function Get-Registry { Read-AllamaRegistry -Paths $Paths }

function Get-UpdatePreferenceValue {
    param([Parameter(Mandatory = $true)]$Registry,[Parameter(Mandatory = $true)][string]$Name,$DefaultValue)
    $property = $Registry.preferences.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $DefaultValue
}

function Get-RegisteredModels {
    param($Registry = (Get-Registry))
    foreach ($model in @($Registry.models | Sort-Object displayName)) {
        $missing = @($model.files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
        # Keep presentation state out of the registry.
        $model | Select-Object *, @{Name='available'; Expression={ $missing.Count -eq 0 }}
    }
}

function Get-ConnectorStates {
    param([Parameter(Mandatory = $true)]$Registry)
    $connectorRoot = Join-Path $ProjectRoot 'connectors'
    $states = @()
    foreach ($directory in @(Get-ChildItem -LiteralPath $connectorRoot -Directory | Sort-Object Name)) {
        $manifestPath = Join-Path $directory.FullName 'connector.json'
        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { continue }
        $manifest = Get-Content -LiteralPath $manifestPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
        $id = [string]$manifest.id
        if ($id -notmatch '^[a-z0-9][a-z0-9-]*$') { throw "Invalid connector ID in $manifestPath" }
        $stateProperty = $Registry.connectors.PSObject.Properties[$id]
        $connectorState = if ($stateProperty) { $stateProperty.Value } else {
            [pscustomobject]@{ enabled = [bool]$manifest.defaultEnabled; status = 'not-synced'; lastError = $null }
        }
        $displayName = if ([string]::IsNullOrWhiteSpace([string]$manifest.displayName)) { $id } else { [string]$manifest.displayName }
        $states += [pscustomobject]@{
            Id = $id
            DisplayName = $displayName
            Enabled = [bool]$connectorState.enabled
            Status = [string]$connectorState.status
            LastError = [string]$connectorState.lastError
        }
    }
    return @($states | Sort-Object DisplayName)
}

function Read-UiChoice {
    param([string]$Prompt)
    Write-AllamaUiPrompt -Contract $UiContract -Text $Prompt
    return Read-Host
}

function Invoke-UiOperation {
    param([scriptblock]$Action)
    try { & $Action }
    catch { Write-AllamaUiStatus -Contract $UiContract -State 'error' -Text $_.Exception.Message }
    if (-not $script:ExitAfterAppUpdate) {
        Write-Host ''
        [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
    }
}

function Show-Overview {
    $registry = Get-Registry
    $updateResult = $null
    $updateResultPath = Join-Path $Paths.Staging 'app-update-result.json'
    if (Test-Path -LiteralPath $updateResultPath -PathType Leaf) {
        try {
            $updateResult = Get-Content -LiteralPath $updateResultPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
            Remove-Item -LiteralPath $updateResultPath -Force
        } catch { $updateResult = @{ state = 'failed'; message = 'Не удалось прочитать результат обновления Allama.' } }
    }
    $selected = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $registry.engineBuilds.selectedVariantId }) | Select-Object -First 1
    $engineReady = $false
    if ($selected) {
        $serverPath = Join-Path (Join-Path $Paths.Engines $selected.relativePath) 'llama-server.exe'
        $engineReady = Test-Path -LiteralPath $serverPath -PathType Leaf
    }
    $models = @(Get-RegisteredModels -Registry $registry)
    $connectors = @(Get-ConnectorStates -Registry $registry)
    Clear-Host
    Write-AllamaHomeScreen -Models $models -Selected $selected -EngineReady $engineReady -Connectors $connectors -Preferences $registry.preferences -UpdateResult $updateResult
}

function Show-AppUpdateManager {
    while ($true) {
        $registry = Get-Registry
        Clear-Host
        Write-AllamaUpdatesScreen -Preferences $registry.preferences
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum 3
        if ($choice -eq '0') { return }
        if ($choice -eq '3') {
            $registry.preferences.autoCheckUpdates = -not [bool](Get-UpdatePreferenceValue -Registry $registry -Name 'autoCheckUpdates' -DefaultValue $true)
            Write-AllamaRegistry -Paths $Paths -Registry $registry
            continue
        }
        Invoke-UiOperation {
            if ($choice -eq '1') {
                $result = & (Join-Path $PSScriptRoot 'actions\updates\check-app-updates.ps1') -ProjectRoot $ProjectRoot -ForceCheck
                Write-Host ''
                if ($result.Status -eq 'available') {
                    Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text ("Доступна версия {0}" -f $result.AvailableVersion)
                } elseif ($result.Status -eq 'current') {
                    Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text ("У тебя последняя версия {0}" -f $UiContract.version)
                } else {
                    Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Не удалось проверить обновления'
                    Write-AllamaUiText -Contract $UiContract -Text $result.Error -Tone 'muted'
                }
                return
            }
            $availableVersion = Get-AllamaAvailableVersion $registry.preferences
            if (-not $availableVersion) {
                Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Нет доступного обновления · выбери [1] для повторной проверки'
                return
            }
            Write-AllamaUpdateConfirmation -Version $availableVersion
            if ((Read-Host) -cne 'ДА') { Write-AllamaUiStatus -Contract $UiContract -State 'off' -Text 'Обновление отменено'; return }
            & (Join-Path $PSScriptRoot 'actions\updates\install-app-update.ps1') -ProjectRoot $ProjectRoot
            $script:ExitAfterAppUpdate = $true
        }
        if ($script:ExitAfterAppUpdate) { return }
    }
}

function Update-EngineCatalogIfNeeded {
    param($Registry)
    $refreshCatalog = $true
    if ($registry.engineCatalog.checkedAt -and @($registry.engineCatalog.variants).Count -gt 0) {
        try {
            $checkedAt = [DateTimeOffset]::Parse([string]$registry.engineCatalog.checkedAt,[Globalization.CultureInfo]::InvariantCulture)
            $catalogAge = [DateTimeOffset]::UtcNow - $checkedAt.ToUniversalTime()
            $refreshCatalog = ($catalogAge.TotalHours -ge 24 -or $catalogAge.TotalMinutes -lt 0)
        } catch { $refreshCatalog = $true }
    }
    if ($refreshCatalog) {
        Write-Host ''
        Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Проверяю каталог сборок llama.cpp'
        try {
            & (Join-Path $PSScriptRoot 'actions\engines\refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot
            return @{ State = 'ok'; Text = 'Каталог сборок обновлён' }
        } catch {
            $text = if (@($Registry.engineCatalog.variants).Count) { 'Не удалось обновить каталог · показаны сохранённые данные' }
                    else { 'Не удалось загрузить каталог сборок · проверь сеть и снова открой раздел «Движок»' }
            return @{ State = 'warn'; Text = $text; Detail = $_.Exception.Message }
        }
    }
}

function Show-InstalledEngineBuild {
    param([Parameter(Mandatory = $true)][string]$VariantId)
    while ($true) {
        $registry = Get-Registry
        $build = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $VariantId }) | Select-Object -First 1
        if (-not $build) { return }
        $isSelected = $build.variantId -ceq $registry.engineBuilds.selectedVariantId
        Clear-Host
        Write-AllamaBuildScreen -Build $build -IsSelected $isSelected
        $deviceChoice = if ($isSelected) { 2 } else { 3 }
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum $deviceChoice
        if ($choice -eq '0') { return }
        Invoke-UiOperation {
            if ($choice -eq '1') {
                & (Join-Path $PSScriptRoot 'actions\engines\update-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $VariantId
            } elseif (-not $isSelected -and $choice -eq '2') {
                & (Join-Path $PSScriptRoot 'actions\engines\select-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $VariantId
            } elseif ($choice -eq $deviceChoice) {
                $server = Join-Path (Join-Path $Paths.Engines $build.relativePath) 'llama-server.exe'
                $deviceCheck = Invoke-AllamaExecutable -FilePath $server -Arguments @('--list-devices')
                if ($deviceCheck.ExitCode -ne 0) { throw "Проверка устройств завершилась с кодом $($deviceCheck.ExitCode)." }
                $deviceCheck.Output | Where-Object { $_ } | ForEach-Object { Write-AllamaUiText -Contract $UiContract -Text $_ -Tone 'muted' }
            }
        }
    }
}

function Show-InstalledEngineManager {
    while ($true) {
        $registry = Get-Registry
        $installed = @($registry.engineBuilds.installed)
        if ($installed.Count -eq 0) { return }
        Clear-Host
        Write-AllamaInstalledScreen -Builds $registry.engineBuilds
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum ($installed.Count + 1)
        if ($choice -eq '0') { return }
        if ($choice -eq '1') {
            Invoke-UiOperation {
                & (Join-Path $PSScriptRoot 'actions\engines\update-engine-build.ps1') -ProjectRoot $ProjectRoot -All
            }
        } else {
            Show-InstalledEngineBuild -VariantId $installed[[int]$choice - 2].variantId
        }
    }
}

function Show-EngineManager {
    $notice = Update-EngineCatalogIfNeeded -Registry (Get-Registry)
    while ($true) {
        $registry = Get-Registry
        Clear-Host
        Write-AllamaEngineScreen -Catalog $registry.engineCatalog -Builds $registry.engineBuilds -Notice $notice
        $notice = $null
        $maximum = if (@($registry.engineBuilds.installed).Count) { 2 } else { 1 }
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum $maximum
        if ($choice -eq '0') { return }
        if ($choice -eq '2') { Show-InstalledEngineManager; continue }
        Clear-Host
        Write-AllamaVariantsScreen -Catalog $registry.engineCatalog -Builds $registry.engineBuilds
        $variants = @($registry.engineCatalog.variants | Where-Object { $_.installable })
        $number = Read-AllamaMenuChoice -Contract $UiContract -Maximum $variants.Count
        if ($number -eq '0') { continue }
        $variant = $variants[[int]$number - 1]
        Invoke-UiOperation {
            & (Join-Path $PSScriptRoot 'actions\engines\add-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $variant.variantId
        }
    }
}

function Show-ModelActions {
    param([Parameter(Mandatory = $true)][string]$ModelId)
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
        if (-not $model) { return }
        Clear-Host
        Write-AllamaProfileScreen -Model $model
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum 4
        switch ($choice) {
            '0' { return }
            '1' { Invoke-UiOperation { & (Join-Path $PSScriptRoot 'actions\models\start-model.ps1') -ProjectRoot $ProjectRoot -ModelId $ModelId } }
            '2' { Update-ModelProfile -ModelId $ModelId }
            '3' { Update-ModelServerSettings -ModelId $ModelId }
            '4' { Invoke-UiOperation { & (Join-Path $PSScriptRoot 'actions\models\remove-model.ps1') -ProjectRoot $ProjectRoot -ModelId $ModelId } }
        }
    }
}

function Show-ModelManager {
    while ($true) {
        $models = @(Get-RegisteredModels)
        Clear-Host
        Write-AllamaModelsScreen -Models $models
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum ($models.Count + 1)
        if ($choice -eq '0') { return }
        if ($choice -eq '1') {
            Invoke-UiOperation { & (Join-Path $PSScriptRoot 'actions\models\register-model.ps1') -ProjectRoot $ProjectRoot }
        } else {
            Show-ModelActions -ModelId $models[[int]$choice - 2].id
        }
    }
}

function Show-IntegrationManager {
    while ($true) {
        $registry = Get-Registry
        $connectors = @(Get-ConnectorStates -Registry $registry)
        $actions = @(Get-AllamaIntegrationActions $connectors)
        Clear-Host
        Write-AllamaIntegrationsScreen -Connectors $connectors
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum $actions.Count
        if ($choice -eq '0') { return }
        $repair = $actions[[int]$choice - 1] -eq 'repairOpenCodeProvider'
        Invoke-UiOperation {
            if ($repair) {
                Write-AllamaRepairConfirmation
                if ((Read-Host) -cne 'RESET') { Write-AllamaUiStatus -Contract $UiContract -State 'off' -Text 'Восстановление отменено'; return }
            }
            & (Join-Path $PSScriptRoot 'actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot -RepairOpenCodeProvider:$repair
        }
    }
}

function Update-ModelProfile {
    param([Parameter(Mandatory = $true)][string]$ModelId)
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
        if (-not $model) { return }
        Clear-Host
        Write-AllamaProfileScreen -Model $model -Edit
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum $UiContract.profileFields.Count
        if ($choice -eq '0') { return }
        $item = $UiContract.profileFields[[int]$choice - 1]
        $field = $item.field
        $value = Read-UiChoice $item.prompt
        if (-not $value) { continue }
        Invoke-UiOperation {
            if ($field -in @('Port','OutputLimit')) {
                $number = 0
                if (-not [int]::TryParse($value,[ref]$number)) { Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Введи целое число'; return }
                $value = $number
            }
            $update = @{ ModelId = $ModelId; ProjectRoot = $ProjectRoot }
            $update[$field] = $value
            & (Join-Path $PSScriptRoot 'actions\models\update-model.ps1') @update
        }
    }
}

function Update-ModelServerSettings {
    param([Parameter(Mandatory = $true)][string]$ModelId)
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
        if (-not $model) { return }
        $options = Get-AllamaServerOptions -Model $model
        Clear-Host
        Write-AllamaServerSettingsScreen -Model $model -Options $options
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum $UiContract.serverFields.Count
        if ($choice -eq '0') { return }
        $setting = $UiContract.serverFields[[int]$choice - 1].field
        $prompt = switch ($setting) {
            'GpuLayers' { 'Значение: auto, all или число от 0 до 9999 (Enter — отмена)' }
            { $_ -in @('KvOffload','Fit','Jinja','Metrics') } { 'Значение: on или off (Enter — отмена)' }
            { $_ -in @('CacheTypeK','CacheTypeV') } { 'Тип кэша (Enter — отмена)' }
            { $_ -in @('FitTarget','FitContext','Parallel') } { 'Целое число от 1 до 1048576 (Enter — отмена)' }
            'FlashAttention' { 'Значение: auto, on или off (Enter — отмена)' }
        }
        Write-Host ''
        if ($setting -in @('CacheTypeK','CacheTypeV')) {
            Write-AllamaUiText -Contract $UiContract -Text 'Допустимо: f32, f16, bf16, f8_e4m3, q8_0, q4_0, q4_1' -Tone 'muted'
            Write-AllamaUiText -Contract $UiContract -Text 'iq4_nl, q5_0, q5_1' -Tone 'muted'
        }
        $value = Read-UiChoice $prompt
        if (-not $value) { continue }
        Invoke-UiOperation {
            & (Join-Path $PSScriptRoot 'actions\models\update-model-server-settings.ps1') -ProjectRoot $ProjectRoot -ModelId $model.id -Setting $setting -Value $value
        }
    }
}

$startupRegistry = Get-Registry
if ([bool](Get-UpdatePreferenceValue -Registry $startupRegistry -Name 'autoCheckUpdates' -DefaultValue $true)) {
    [void](& (Join-Path $PSScriptRoot 'actions\updates\check-app-updates.ps1') -ProjectRoot $ProjectRoot -ForceCheck)
}

function Start-PeriodicAppUpdateCheck {
    param([Parameter(Mandatory = $true)][string]$Root)
    return Start-Job -Name 'Allama-AppUpdateCheck' -ArgumentList $Root -ScriptBlock {
        param($jobProjectRoot)
        Import-Module (Join-Path $jobProjectRoot 'app\lib\allama-state.psm1') -Force
        while ($true) {
            Start-Sleep -Seconds 600
            try {
                $jobState = Read-AllamaRegistry -Paths (Get-AllamaPaths -ProjectRoot $jobProjectRoot)
                if ([bool]$jobState.preferences.autoCheckUpdates) {
                    [void](& (Join-Path $jobProjectRoot 'app\actions\updates\check-app-updates.ps1') -ProjectRoot $jobProjectRoot)
                }
            } catch { }
        }
    }
}

$updateCheckJob = Start-PeriodicAppUpdateCheck -Root $ProjectRoot
try {
    while ($true) {
        Show-Overview
        $choice = Read-AllamaMenuChoice -Contract $UiContract -Maximum 4
        try {
            switch ($choice) {
                '1' { Show-ModelManager }
                '2' { Show-EngineManager }
                '3' { Show-IntegrationManager }
                '4' { Show-AppUpdateManager }
                '0' { return }
            }
        } catch {
            Write-Host ''
            Write-AllamaUiStatus -Contract $UiContract -State 'error' -Text $_.Exception.Message
            [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
        }
        if ($script:ExitAfterAppUpdate) { return }
    }
} finally {
    if ($updateCheckJob) {
        Stop-Job -Job $updateCheckJob -ErrorAction SilentlyContinue
        Remove-Job -Job $updateCheckJob -Force -ErrorAction SilentlyContinue
    }
}
