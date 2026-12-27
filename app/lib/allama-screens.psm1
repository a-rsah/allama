# Presentation only. Callers supply state and handle input and side effects.
Import-Module (Join-Path $PSScriptRoot 'allama-ui.psm1')
$UiContract = Get-AllamaUiContract -ProjectRoot (Join-Path $PSScriptRoot '..\..')

function Write-MenuEnd {
    param([string]$Prompt = 'Выбери действие', [switch]$IsRoot)
    $label = if ($IsRoot) { $UiContract.actions.exit } else { $UiContract.actions.back }
    Write-AllamaUiMenuItem -Contract $UiContract -Key '0' -Label $label -Muted
    Write-Host ''
    Write-AllamaUiPrompt -Contract $UiContract -Text $Prompt
}

function Format-CheckTime {
    param($Timestamp)
    if (-not $Timestamp) { return 'ещё не выполнялась' }
    try { return [DateTimeOffset]::Parse([string]$Timestamp,[Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('dd.MM.yyyy HH:mm') }
    catch { return [string]$Timestamp }
}

function Get-AllamaAvailableVersion {
    param($Preferences)
    $version = $Preferences.updateAvailableVersion
    if ($version -and [version]$version -gt [version]$UiContract.version) { return $version }
}

function Write-AllamaHomeScreen {
    param($Models, $Selected, [bool]$EngineReady, $Connectors, $Preferences, $UpdateResult)
    Write-AllamaUiBrandHeader -Contract $UiContract
    $availableUpdate = Get-AllamaAvailableVersion $Preferences
    if ($availableUpdate) {
        Write-AllamaUiNotice -Contract $UiContract -Name 'updateAvailable' -Values @{ version = $availableUpdate }
    }
    if ($UpdateResult) {
        $resultState = if ($updateResult.state -ceq 'installed') { 'ok' } else { 'warn' }
        Write-AllamaUiStatus -Contract $UiContract -State $resultState -Text ([string]$updateResult.message)
    }
    if ($selected) {
        if ($engineReady) { $engineStatus = $UiContract.homeStatusStates.engineReady; $engineSummary = "Движок: {0} · {1} (build {2})" -f $selected.displayName,$selected.stableTag,$selected.buildTag }
        else { $engineStatus = $UiContract.homeStatusStates.engineUnavailable; $engineSummary = "Движок: не найден llama-server.exe для {0}" -f $selected.displayName }
    }
    else { $engineStatus = $UiContract.homeStatusStates.engineUnavailable; $engineSummary = 'Движок: не выбран' }
    $availableModels = @($models | Where-Object { $_.available })
    if ($models.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.modelsEmpty -Text 'Модели: пока нет зарегистрированных GGUF' }
    elseif ($availableModels.Count -lt $models.Count -and $engineReady) { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.modelsUnavailable -Text ("Модели: {0} из {1} готовы к запуску · проверь остальные GGUF" -f $availableModels.Count,$models.Count) }
    elseif ($availableModels.Count -lt $models.Count) { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.modelsUnavailable -Text ("Модели: {0} из {1} с доступными файлами · проверь остальные GGUF" -f $availableModels.Count,$models.Count) }
    elseif (-not $engineReady) { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.modelsWaitingForEngine -Text ("Модели: {0} из {1} с доступными файлами · выбери движок для запуска" -f $availableModels.Count,$models.Count) }
    else { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.modelsReady -Text ("Модели: готовы к запуску ({0})" -f $availableModels.Count) }
    Write-AllamaUiStatus -Contract $UiContract -State $engineStatus -Text $engineSummary
    $enabledConnectors = @($connectors | Where-Object { $_.Enabled })
    $connectorsNeedingSync = @($enabledConnectors | Where-Object { $_.Status -ceq 'needs-sync' })
    if ($connectors.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.connectorsUnconfigured -Text 'Коннекторы: ещё не настроены' }
    elseif ($enabledConnectors.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.connectorsDisabled -Text 'Коннекторы: все выключены' }
    elseif ($connectorsNeedingSync.Count -gt 0) {
        Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.connectorsNeedsSync -Text ("Коннекторы: нужна синхронизация ({0} из {1})" -f $connectorsNeedingSync.Count,$enabledConnectors.Count)
    }
    elseif (@($enabledConnectors | Where-Object { $_.Status -ne 'synced' }).Count -eq 0) {
        Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.connectorsReady -Text ("Коннекторы: синхронизированы ({0})" -f $enabledConnectors.Count)
    }
    else { Write-AllamaUiStatus -Contract $UiContract -State $UiContract.homeStatusStates.connectorsPending -Text ("Коннекторы: ожидают синхронизации ({0})" -f $enabledConnectors.Count) }
    Write-Host ''
    Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.modelsAndProfiles
    Write-AllamaUiMenuItem -Contract $UiContract -Key '2' -Label $UiContract.actions.manageEngineBuilds
    Write-AllamaUiMenuItem -Contract $UiContract -Key '3' -Label $UiContract.actions.manageIntegrations
    Write-AllamaUiMenuItem -Contract $UiContract -Key '4' -Label $UiContract.actions.manageAppUpdates
    Write-MenuEnd -IsRoot
}

function Write-AllamaUpdatesScreen {
    param($Preferences)
    $availableVersion = Get-AllamaAvailableVersion $Preferences
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.updates.title
    if ($availableVersion) {
        Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text ("Доступна версия {0}" -f $availableVersion)
    } elseif (-not $Preferences.updateCheckLastError) {
        Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text ("Установлена версия {0}" -f $UiContract.version)
    }
    if ($Preferences.updateCheckLastError) {
        Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Не удалось получить актуальный статус обновлений'
        Write-AllamaUiDetail -Contract $UiContract -Label 'Причина' -Value $Preferences.updateCheckLastError
    }
    Write-AllamaUiDetail -Contract $UiContract -Label 'Проверено' -Value (Format-CheckTime $Preferences.updateCheckCheckedAt)
    Write-Host ''
    Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.checkAppUpdates
    $autoCheckLabel = if ($Preferences.autoCheckUpdates -ne $false) { 'при запуске · каждые 10 минут' } else { 'выключена' }
    $installHint = if ($availableVersion) { "версия $availableVersion" } else { 'нет доступного обновления' }
    Write-AllamaUiMenuItem -Contract $UiContract -Key '2' -Label $UiContract.actions.installAppUpdate -Hint $installHint
    Write-AllamaUiMenuItem -Contract $UiContract -Key '3' -Label $UiContract.actions.toggleAutoUpdateCheck -Hint $autoCheckLabel
    Write-MenuEnd
}

function Write-AllamaEngineScreen {
    param($Catalog, $Builds, $Notice)
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.engine.title
    if ($Notice) {
        Write-AllamaUiStatus -Contract $UiContract -State $Notice.State -Text $Notice.Text
        if ($Notice.Detail) { Write-AllamaUiDetail -Contract $UiContract -Label 'Причина' -Value $Notice.Detail }
    }
    if ($Catalog.stableTag) {
        Write-AllamaUiDetail -Contract $UiContract -Label 'Каталог' -Value ("{0} · build {1}" -f $Catalog.stableTag,$Catalog.buildTag)
    } else { Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Каталог ещё не загружен' }
    if ($Catalog.checkedAt) { Write-AllamaUiDetail -Contract $UiContract -Label 'Проверен' -Value (Format-CheckTime $Catalog.checkedAt) }
    Write-Host ''
    $installed = @($Builds.installed)
    $selectedBuild = @($installed | Where-Object { $_.variantId -ceq $Builds.selectedVariantId }) | Select-Object -First 1
    if ($installed.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Установленные сборки ещё не добавлены' }
    elseif ($selectedBuild) { Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text ("Активная сборка: {0} · {1}" -f $selectedBuild.displayName,$selectedBuild.stableTag) }
    else { Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text ("Установлено сборок: {0} · активная сборка не выбрана" -f $installed.Count) }
    Write-Host ''
    Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.installOrUpdateEngine
    if ($installed.Count -gt 0) { Write-AllamaUiMenuItem -Contract $UiContract -Key '2' -Label $UiContract.actions.manageInstalledEngines }
    Write-MenuEnd
}

function Write-AllamaVariantsScreen {
    param($Catalog, $Builds)
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.engineVariants.title
    if (-not @($Catalog.variants).Count) {
        Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Список пуст · проверь сеть и снова открой раздел «Движок»'
    }
    $index = 0
    foreach ($variant in $Catalog.variants) {
        $installed = $Builds.installed.variantId -ccontains $variant.variantId
        $state = if (-not $variant.installable) { 'unavailable' } elseif ($installed) { 'installed' } else { 'available' }
        if ($variant.installable) {
            $index++
            Write-AllamaUiListItem -Contract $UiContract -Index $index -Label $variant.displayName -State $state -Selectable
        } else {
            Write-AllamaUiListItem -Contract $UiContract -Label $variant.displayName -State $state
            Write-AllamaUiDetail -Contract $UiContract -Label 'Причина' -Value $variant.unavailableReason
        }
    }
    if ($index) { Write-MenuEnd 'Выбери сборку для установки' } else { Write-MenuEnd 'Введи 0, чтобы вернуться' }
}

function Write-AllamaInstalledScreen {
    param($Builds)
    $installed = @($Builds.installed)
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.installed.title
    Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.updateInstalledEngines
    for ($i = 0; $i -lt $installed.Count; $i++) {
        $build = $installed[$i]
        $isSelected = $build.variantId -ceq $Builds.selectedVariantId
        $state = if ($isSelected) { 'selected' } else { 'installed' }
        Write-AllamaUiListItem -Contract $UiContract -Index ([string]($i + 2)) -Label ("{0} · {1}" -f $build.displayName,$build.stableTag) -State $state -Selectable
    }
    Write-MenuEnd 'Выбери сборку или действие'
}

function Write-AllamaBuildScreen {
    param($Build, [bool]$IsSelected)
    Write-AllamaUiSection -Contract $UiContract -Title ("{0}: {1}" -f $UiContract.screens.installedBuild.title,$build.displayName)
    Write-AllamaUiDetail -Contract $UiContract -Label 'Версия' -Value $build.stableTag
    Write-AllamaUiDetail -Contract $UiContract -Label 'Build' -Value $build.buildTag
    if ($isSelected) { Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text 'Активная сборка' }
    else { Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Установлена' }
    Write-Host ''
    Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.updateEngineBuild
    if (-not $IsSelected) { Write-AllamaUiMenuItem -Contract $UiContract -Key '2' -Label $UiContract.actions.activateEngineBuild }
    $deviceChoice = if ($IsSelected) { '2' } else { '3' }
    Write-AllamaUiMenuItem -Contract $UiContract -Key $deviceChoice -Label $UiContract.actions.showEngineDevices
    Write-MenuEnd
}

function Write-AllamaModelsScreen {
    param($Models)
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.models.title
    if ($models.Count -eq 0) {
        Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Моделей пока нет'
        Write-Host ''
    }
    Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.addModel
    for ($i = 0; $i -lt $models.Count; $i++) {
        $state = if ($models[$i].available) { 'available' } else { 'missingFile' }
        Write-AllamaUiListItem -Contract $UiContract -Index ([string]($i + 2)) -Label $models[$i].displayName -State $state -Selectable
    }
    Write-MenuEnd 'Выбери модель или действие'
}

function Write-AllamaProfileScreen {
    param($Model, [switch]$Edit)
    $screen = if ($Edit) { $UiContract.screens.profileSettings } else { $UiContract.screens.profile }
    Write-AllamaUiSection -Contract $UiContract -Title ("{0}: {1}" -f $screen.title,$model.displayName)
    $primaryFile = [IO.Path]::GetFileName([string]$model.primaryPath)
    $fileState = if ($model.available) { 'доступен' } else { 'не найден' }
    Write-AllamaUiDetail -Contract $UiContract -Label 'GGUF' -Value ("{0} · {1}" -f $primaryFile,$fileState)
    Write-AllamaUiDetail -Contract $UiContract -Label 'API alias' -Value ("{0} · порт {1}" -f $model.apiAlias,$model.port)
    Write-AllamaUiDetail -Contract $UiContract -Label 'Вывод' -Value ("{0} токенов · reasoning {1}" -f $model.outputLimit,$model.reasoning)
    if (-not $model.available) {
        $hint = if ($Edit) { 'Укажи новый путь к GGUF' } else { 'Выбери «Изменить профиль» → «Путь к GGUF»' }
        Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text $hint
    }
    Write-Host ''
    if ($Edit) {
        $key = 0
        foreach ($item in $UiContract.profileFields) {
            $key++
            $hint = switch ($item.field) {
                'primaryPath' { $primaryFile }
                'outputLimit' { "$($Model.outputLimit) токенов" }
                default { $Model.($item.field) }
            }
            Write-AllamaUiMenuItem -Contract $UiContract -Key $key -Label $item.label -Hint $hint
        }
        Write-MenuEnd 'Выбери поле'
    } else {
        Write-AllamaUiMenuItem -Contract $UiContract -Key '1' -Label $UiContract.actions.startModel
        Write-AllamaUiMenuItem -Contract $UiContract -Key '2' -Label $UiContract.actions.editProfile
        Write-AllamaUiMenuItem -Contract $UiContract -Key '3' -Label $UiContract.actions.serverSettings
        Write-AllamaUiMenuItem -Contract $UiContract -Key '4' -Label $UiContract.actions.removeProfile -Hint 'GGUF останутся на диске'
        Write-MenuEnd
    }
}

function Write-AllamaServerSettingsScreen {
    param($Model, $Options)
    Write-AllamaUiSection -Contract $UiContract -Title ("{0}: {1}" -f $UiContract.screens.serverSettings.title,$model.displayName)
    $key = 0
    foreach ($item in $UiContract.serverFields) {
        $key++
        $value = $Options.($item.field)
        $hint = switch ($item.field) {
            'gpuLayers' { "$value · auto зависит от сборки" }
            { $_ -in 'kvOffload','fit' } { if ($value) { 'включён' } else { 'выключен' } }
            { $_ -in 'jinja','metrics' } { if ($value) { 'включены' } else { 'выключены' } }
            'fitTarget' { "$value MiB" }
            'fitContext' { "$value токенов" }
            default { [string]$value }
        }
        Write-AllamaUiMenuItem -Contract $UiContract -Key $key -Label $item.label -Hint $hint
    }
    Write-MenuEnd 'Выбери параметр'
}

function Get-AllamaIntegrationActions {
    param($Connectors)
    $enabled = @($Connectors | Where-Object { $_.Enabled })
    if ($enabled.Count) { 'syncConnectors' }
    if ($enabled.Id -ccontains 'opencode') { 'repairOpenCodeProvider' }
}

function Write-AllamaIntegrationsScreen {
    param($Connectors)
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.integrations.title
    if ($connectors.Count -eq 0) { Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Подключённые коннекторы не найдены' }
    foreach ($connector in $connectors) {
        if (-not $connector.Enabled) { Write-AllamaUiStatus -Contract $UiContract -State 'off' -Text ("{0}: выключен" -f $connector.DisplayName) }
        elseif ($connector.Status -ceq 'synced') { Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text ("{0}: синхронизирован" -f $connector.DisplayName) }
        elseif ($connector.Status -ceq 'needs-sync') {
            Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text ("{0}: нужна синхронизация" -f $connector.DisplayName)
            if ($connector.LastError) { Write-AllamaUiDetail -Contract $UiContract -Label 'Причина' -Value $connector.LastError }
        } else { Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text ("{0}: ещё не синхронизирован" -f $connector.DisplayName) }
    }
    Write-Host ''
    $actions = @(Get-AllamaIntegrationActions $Connectors)
    for ($i = 0; $i -lt $actions.Count; $i++) {
        Write-AllamaUiMenuItem -Contract $UiContract -Key ($i + 1) -Label $UiContract.actions.($actions[$i])
    }
    if ($actions.Count) { Write-MenuEnd } else { Write-MenuEnd 'Введи 0, чтобы вернуться' }
}

function Write-AllamaLaunchScreen {
    param($Model, $Build, $ServerOptions)
    Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.serverConsole.title
    Write-AllamaUiDetail -Contract $UiContract -Label 'Модель' -Value $Model.displayName
    Write-AllamaUiDetail -Contract $UiContract -Label 'Сборка' -Value ("{0} · {1} (build {2})" -f $Build.displayName,$Build.stableTag,$Build.buildTag)
    if ($ServerOptions.fit) { Write-AllamaUiDetail -Contract $UiContract -Label 'Контекст' -Value ("авто, минимум {0} токенов" -f $ServerOptions.fitContext) }
    else { Write-AllamaUiDetail -Contract $UiContract -Label 'Контекст' -Value 'fit выключен, значение задаёт движок и модель' }
    Write-AllamaUiDetail -Contract $UiContract -Label 'API' -Value ("http://127.0.0.1:{0}/v1" -f $Model.port)
    $fitState = if ($ServerOptions.fit) { 'вкл' } else { 'выкл' }
    $kvState = if ($ServerOptions.kvOffload) { 'вкл' } else { 'выкл' }
    Write-AllamaUiDetail -Contract $UiContract -Label 'GPU layers' -Value ("{0} · fit {1} · KV offload {2}" -f $ServerOptions.gpuLayers,$fitState,$kvState)
}

function Write-AllamaRepairConfirmation {
    Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text 'Настройки интеграции OpenCode будут восстановлены'
    Write-AllamaUiText -Contract $UiContract -Tone 'muted' -Text 'Текущие настройки попадут в резервную копию'
    Write-AllamaUiPrompt -Contract $UiContract -Text 'Введи RESET для продолжения (Enter — отмена)'
}

function Write-AllamaUpdateConfirmation {
    param([string]$Version)
    Write-AllamaUiPrompt -Contract $UiContract -Text ("Установить Allama {0}? Введи ДА (Enter — отмена)" -f $Version)
}

function Write-AllamaRemovalConfirmation {
    param($Model)
    Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text "Профиль '$($Model.displayName)' будет удалён"
    Write-AllamaUiText -Contract $UiContract -Tone 'muted' -Text 'GGUF-файлы останутся на диске'
    Write-AllamaUiPrompt -Contract $UiContract -Text 'Подтверди Y (Enter — отмена)'
}

function Write-AllamaRegistrationScreen {
    param([string]$Family)
    Write-AllamaUiText -Contract $UiContract -Text 'Параметры ниже распознаны по имени файла' -Tone 'muted'
    Write-AllamaUiText -Contract $UiContract -Text 'Нажми Enter, чтобы принять значение, или введи своё' -Tone 'separator'
    Write-AllamaModelField -Label 'Семейство' -DefaultValue $Family
}

function Write-AllamaModelField {
    param([string]$Label,[string]$DefaultValue)
    $prompt = if ($DefaultValue) { "$Label (Enter — $DefaultValue)" } else { "$Label (значение не распознано, введи вручную)" }
    Write-AllamaUiPrompt -Contract $UiContract -Text $prompt
}

Export-ModuleMember -Function Get-AllamaIntegrationActions, Write-Allama*Screen, Write-Allama*Confirmation, Write-AllamaModelField, Get-AllamaAvailableVersion
