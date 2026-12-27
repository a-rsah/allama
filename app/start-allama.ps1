$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Import-Module (Join-Path $PSScriptRoot 'lib\allama-state.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\allama-ui.psm1') -Force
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
    $registry = Get-Registry
    return @($registry.models | Sort-Object displayName)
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

function Write-UiSection {
    param([Parameter(Mandatory = $true)][string]$Title)
    Write-AllamaUiSection -Contract $UiContract -Title $Title
}

function Write-UiMenuItem {
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$Label,
        [string]$Hint,
        [switch]$Muted
    )
    Write-AllamaUiMenuItem -Contract $UiContract -Key $Key -Label $Label -Hint $Hint -Muted:$Muted
}

function Read-UiChoice {
    param([string]$Prompt = 'Выбери пункт (Enter — назад)')
    Write-AllamaUiPrompt -Contract $UiContract
    return Read-Host $Prompt
}

function Read-ModelSelection {
    $models = @(Get-RegisteredModels)
    if ($models.Count -eq 0) {
        Write-Host ''
        Write-UiSection $UiContract.screens.modelSelection.title
        Write-Host '  [!] Моделей пока нет.' -ForegroundColor Yellow
        Write-Host ("      Вернись на главный экран и выбери «{0}»." -f $UiContract.actions.addModel) -ForegroundColor Gray
        return $null
    }
    for ($i = 0; $i -lt $models.Count; $i++) {
        $missingFiles = @($models[$i].files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
        Write-Host ("  [{0}] " -f ($i + 1)) -NoNewline -ForegroundColor Yellow
        Write-Host $models[$i].displayName -NoNewline -ForegroundColor White
        $state = if ($missingFiles -eq 0) { '[доступна]' } else { '[файл не найден]' }
        Write-Host ("  $state") -ForegroundColor $(if ($missingFiles -eq 0) { 'Green' } else { 'Red' })
    }
    Write-Host ''
    $answer = Read-UiChoice 'Номер модели (Enter — назад)'
    if (-not $answer) { return $null }
    $number = 0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $models.Count) { throw 'Такой модели в списке нет.' }
    return $models[$number - 1]
}

function Show-Overview {
    $registry = Get-Registry
    Clear-Host
    Write-AllamaUiBrandHeader -Contract $UiContract
    $availableUpdate = Get-UpdatePreferenceValue -Registry $registry -Name 'updateAvailableVersion' -DefaultValue $null
    if ($availableUpdate -and ([version]$availableUpdate -gt [version]$UiContract.version)) {
        Write-AllamaUiNotice -Contract $UiContract -Name 'updateAvailable' -Values @{ version = $availableUpdate }
    }
    $updateResultPath = Join-Path $Paths.Staging 'app-update-result.json'
    if (Test-Path -LiteralPath $updateResultPath -PathType Leaf) {
        try {
            $updateResult = Get-Content -LiteralPath $updateResultPath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
            $resultState = if ($updateResult.state -ceq 'installed') { 'ok' } else { 'warn' }
            Write-UiStatus -State $resultState -Text ([string]$updateResult.message)
            Remove-Item -LiteralPath $updateResultPath -Force
        } catch { Write-UiStatus -State 'warn' -Text 'Не удалось прочитать результат обновления Allama.' }
    }
    $selected = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $registry.engineBuilds.selectedVariantId }) | Select-Object -First 1
    $engineReady = $false
    if ($selected) {
        $serverPath = Join-Path (Join-Path $Paths.Engines $selected.relativePath) 'llama-server.exe'
        $engineReady = Test-Path -LiteralPath $serverPath -PathType Leaf
        if ($engineReady) { Write-UiStatus -State 'ok' -Text ("Движок: {0} · {1} (build {2})" -f $selected.displayName,$selected.stableTag,$selected.buildTag) }
        else { Write-UiStatus -State 'warn' -Text ("Движок: не найден llama-server.exe для {0}" -f $selected.displayName) }
    }
    else { Write-UiStatus -State 'warn' -Text 'Движок: не выбран' }
    $models = @($registry.models)
    $availableModels = @($models | Where-Object {
        $missingFiles = @($_.files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
        $missingFiles -eq 0
    })
    if ($models.Count -eq 0) { Write-UiStatus -State 'info' -Text 'Модели: пока нет зарегистрированных GGUF' }
    elseif ($availableModels.Count -lt $models.Count -and $engineReady) { Write-UiStatus -State 'warn' -Text ("Модели: {0} из {1} готовы к запуску; проверь остальные GGUF" -f $availableModels.Count,$models.Count) }
    elseif ($availableModels.Count -lt $models.Count) { Write-UiStatus -State 'warn' -Text ("Модели: {0} из {1} с доступными файлами; у остальных GGUF не найден" -f $availableModels.Count,$models.Count) }
    elseif (-not $engineReady) { Write-UiStatus -State 'info' -Text ("Модели: {0} из {1} с доступными файлами; выбери движок для запуска" -f $availableModels.Count,$models.Count) }
    else { Write-UiStatus -State 'ok' -Text ("Модели: {0} готовы к запуску" -f $availableModels.Count) }
    $connectors = @(Get-ConnectorStates -Registry $registry)
    $enabledConnectors = @($connectors | Where-Object { $_.Enabled })
    $connectorsNeedingSync = @($enabledConnectors | Where-Object { $_.Status -ceq 'needs-sync' })
    if ($connectors.Count -eq 0) { Write-UiStatus -State 'info' -Text 'Коннекторы: ещё не настроены' }
    elseif ($enabledConnectors.Count -eq 0) { Write-UiStatus -State 'off' -Text 'Коннекторы: все выключены' }
    elseif ($connectorsNeedingSync.Count -gt 0) {
        Write-UiStatus -State 'warn' -Text ("Коннекторы: нужна синхронизация ({0} из {1})" -f $connectorsNeedingSync.Count,$enabledConnectors.Count)
    }
    elseif (@($enabledConnectors | Where-Object { $_.Status -ne 'synced' }).Count -eq 0) {
        Write-UiStatus -State 'ok' -Text ("Коннекторы: синхронизированы ({0})" -f $enabledConnectors.Count)
    }
    else { Write-UiStatus -State 'info' -Text ("Коннекторы: ожидают синхронизации ({0})" -f $enabledConnectors.Count) }
}

function Show-AppUpdateManager {
    while ($true) {
        $registry = Get-Registry
        Clear-Host
        Write-UiSection $UiContract.screens.updates.title
        $availableVersion = Get-UpdatePreferenceValue -Registry $registry -Name 'updateAvailableVersion' -DefaultValue $null
        $releaseUrl = Get-UpdatePreferenceValue -Registry $registry -Name 'updateReleaseUrl' -DefaultValue $null
        if ($availableVersion -and ([version]$availableVersion -gt [version]$UiContract.version)) {
            Write-UiStatus -State 'warn' -Text ("Доступна версия {0}." -f $availableVersion)
            Write-Host ("  Релиз: {0}" -f $releaseUrl) -ForegroundColor DarkGray
        } else {
            $lastUpdateError = Get-UpdatePreferenceValue -Registry $registry -Name 'updateCheckLastError' -DefaultValue $null
            if ($lastUpdateError) {
                Write-UiStatus -State 'warn' -Text 'Не удалось получить актуальный статус обновлений.'
                Write-Host ("  Причина: {0}" -f $lastUpdateError) -ForegroundColor DarkGray
            } else { Write-UiStatus -State 'info' -Text ("Установлена последняя проверенная версия {0}." -f $UiContract.version) }
        }
        $lastUpdateCheck = Get-UpdatePreferenceValue -Registry $registry -Name 'updateCheckCheckedAt' -DefaultValue $null
        if ($lastUpdateCheck) {
            try { $checkedAt = [DateTimeOffset]::Parse([string]$lastUpdateCheck,[Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('dd.MM.yyyy HH:mm') }
            catch { $checkedAt = [string]$lastUpdateCheck }
            Write-Host ("  Последняя проверка: {0}" -f $checkedAt) -ForegroundColor DarkGray
        } else { Write-Host '  Последняя проверка: ещё не выполнялась' -ForegroundColor DarkGray }
        Write-Host ''
        Write-UiMenuItem '1' $UiContract.actions.checkAppUpdates
        $autoCheckEnabled = [bool](Get-UpdatePreferenceValue -Registry $registry -Name 'autoCheckUpdates' -DefaultValue $true)
        $autoCheckLabel = if ($autoCheckEnabled) { 'при запуске · каждые 10 минут' } else { 'выключена' }
        $installHint = if ($availableVersion -and ([version]$availableVersion -gt [version]$UiContract.version)) { "версия $availableVersion" } else { 'нет доступного обновления' }
        Write-UiMenuItem '2' $UiContract.actions.installAppUpdate $installHint
        Write-UiMenuItem '3' $UiContract.actions.toggleAutoUpdateCheck $autoCheckLabel
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        switch ($choice) {
            '1' {
                $result = & (Join-Path $PSScriptRoot 'actions\updates\check-app-updates.ps1') -ProjectRoot $ProjectRoot -ForceCheck
                Write-Host ''
                if ($result.Status -eq 'available') {
                    Write-UiStatus -State 'warn' -Text ("Доступна версия {0}." -f $result.AvailableVersion)
                    Write-Host ("  Открой релиз: {0}" -f $result.ReleaseUrl) -ForegroundColor Gray
                } elseif ($result.Status -eq 'current') {
                    Write-UiStatus -State 'ok' -Text ("У тебя последняя версия {0}." -f $UiContract.version)
                } else {
                    Write-UiStatus -State 'warn' -Text 'Не удалось проверить обновления.'
                    Write-Host ("  {0}" -f $result.Error) -ForegroundColor DarkGray
                }
            }
            '2' {
                if (-not $availableVersion -or ([version]$availableVersion -le [version]$UiContract.version)) {
                    Write-UiStatus -State 'info' -Text 'Сначала проверь обновления.'
                    continue
                }
                $confirmation = Read-UiChoice ("Установить Allama {0}? Введи ДА (Enter — отмена)" -f $availableVersion)
                if ($confirmation -cne 'ДА') { Write-Host '  Обновление отменено.' -ForegroundColor Gray; continue }
                & (Join-Path $PSScriptRoot 'actions\updates\install-app-update.ps1') -ProjectRoot $ProjectRoot
                $script:ExitAfterAppUpdate = $true
                return
            }
            '3' {
                $registry.preferences.autoCheckUpdates = -not $autoCheckEnabled
                Write-AllamaRegistry -Paths $Paths -Registry $registry
            }
            '0' { return }
            default { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow }
        }
        if ($choice -ne '0') {
            Write-Host ''
            [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
        }
    }
}

function Write-UiStatus {
    param([string]$State,[string]$Text)
    Write-AllamaUiStatus -Contract $UiContract -State $State -Text $Text
}

function Get-EngineState {
    $registry = Get-Registry
    $script:EngineCatalogNotice = $null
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
        Write-Host '  [..] Проверяю каталог сборок llama.cpp...' -ForegroundColor Cyan
        try {
            & (Join-Path $PSScriptRoot 'actions\engines\refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot
            $registry = Get-Registry
            $script:EngineCatalogNotice = 'Каталог сборок обновлён.'
            $script:EngineCatalogNoticeTone = 'Green'
        }
        catch {
            $cachedVariants = @($registry.engineCatalog.variants).Count
            if ($cachedVariants -gt 0) { $script:EngineCatalogNotice = 'Не удалось обновить каталог; показаны сохранённые данные.' }
            else { $script:EngineCatalogNotice = 'Не удалось загрузить каталог сборок. Проверь подключение к сети и повтори позже.' }
            $script:EngineCatalogNoticeDetail = $_.Exception.Message
            $script:EngineCatalogNoticeTone = 'Yellow'
        }
    }
    return $registry
}

function Read-EngineVariant {
    param([Parameter(Mandatory = $true)][object[]]$Variants,[string]$Prompt = 'Номер варианта (Enter — отмена)')
    for ($i = 0; $i -lt $Variants.Count; $i++) {
        $variant = $Variants[$i]
        $installed = @((Get-Registry).engineBuilds.installed | Where-Object { $_.variantId -ceq $variant.variantId }) | Select-Object -First 1
        Write-Host ("  [{0}] " -f ($i + 1)) -NoNewline -ForegroundColor Yellow
        Write-Host $variant.displayName -NoNewline -ForegroundColor White
        if ($installed) { Write-Host ("  [установлена $($installed.stableTag)]") -ForegroundColor Green }
        elseif (-not $variant.installable) { Write-Host '  [недоступна]' -ForegroundColor Red }
        else { Write-Host '  [доступна]' -ForegroundColor Gray }
        if (-not $variant.installable) { Write-Host ("      Причина: $($variant.unavailableReason)") -ForegroundColor DarkGray }
    }
    Write-Host ''
    $answer = Read-UiChoice $Prompt
    if (-not $answer) { return $null }
    $number = 0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $Variants.Count) { throw 'Такого варианта нет.' }
    return $Variants[$number - 1]
}

function Show-InstalledEngineManager {
    while ($true) {
        $registry = Get-Registry
        $installed = @($registry.engineBuilds.installed)
        if ($installed.Count -eq 0) { return }
        Clear-Host
        Write-UiSection $UiContract.screens.installed.title
        foreach ($build in $installed) {
            $isSelected = $build.variantId -ceq $registry.engineBuilds.selectedVariantId
            $marker = if ($isSelected) { '[выбрана]' } else { '[установлена]' }
            Write-Host ("  {0} " -f $marker) -NoNewline -ForegroundColor $(if ($isSelected) { 'Green' } else { 'DarkGray' })
            Write-Host "$($build.displayName)  $($build.stableTag)" -ForegroundColor White
        }
        Write-Host ''
        $nextChoice = 1
        $updateChoice = [string]$nextChoice
        Write-UiMenuItem $updateChoice $UiContract.actions.updateInstalledEngines
        $nextChoice++
        $selectedBuild = @($installed | Where-Object { $_.variantId -ceq $registry.engineBuilds.selectedVariantId }) | Select-Object -First 1
        $selectChoice = $null
        if ($installed.Count -gt 1 -or -not $selectedBuild) {
            $selectChoice = [string]$nextChoice
            Write-UiMenuItem $selectChoice $UiContract.actions.selectActiveEngine
            $nextChoice++
        }
        $deviceChoice = $null
        if ($selectedBuild) {
            $deviceChoice = [string]$nextChoice
            Write-UiMenuItem $deviceChoice $UiContract.actions.showEngineDevices
        }
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        if ($choice -eq '0') { return }
        if ($choice -eq $updateChoice) {
            & (Join-Path $PSScriptRoot 'actions\engines\update-engine-build.ps1') -ProjectRoot $ProjectRoot -All
        } elseif ($selectChoice -and $choice -eq $selectChoice) {
            for ($i = 0; $i -lt $installed.Count; $i++) {
                $isSelected = $installed[$i].variantId -ceq $registry.engineBuilds.selectedVariantId
                Write-Host ("  [{0}] " -f ($i + 1)) -NoNewline -ForegroundColor Yellow
                Write-Host $installed[$i].displayName -NoNewline -ForegroundColor White
                if ($isSelected) { Write-Host '  [выбрана]' -ForegroundColor Green } else { Write-Host '' }
            }
            Write-Host ''
            $answer = Read-UiChoice 'Номер активной сборки (Enter — отмена)'
            if ($answer) {
                $number = 0
                if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $installed.Count) { throw 'Такой установленной сборки нет.' }
                & (Join-Path $PSScriptRoot 'actions\engines\select-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $installed[$number - 1].variantId
            }
        } elseif ($deviceChoice -and $choice -eq $deviceChoice) {
            $server = Join-Path (Join-Path $Paths.Engines $selectedBuild.relativePath) 'llama-server.exe'
            $deviceCheck = Invoke-AllamaExecutable -FilePath $server -Arguments @('--list-devices')
            if ($deviceCheck.ExitCode -ne 0) { throw "Проверка устройств завершилась с кодом $($deviceCheck.ExitCode)." }
            $deviceCheck.Output | ForEach-Object { Write-Host ('  ' + $_) -ForegroundColor Gray }
        } else {
            Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow
        }
        Write-Host ''
        [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
    }
}

function Show-EngineManager {
    $registry = Get-EngineState
    while ($true) {
        Clear-Host
        if ($script:EngineCatalogNotice) {
            $noticeMarker = if ($script:EngineCatalogNoticeTone -eq 'Green') { '[ok]' } else { '[!]' }
            Write-Host ("  {0} {1}" -f $noticeMarker,$script:EngineCatalogNotice) -ForegroundColor $script:EngineCatalogNoticeTone
            if ($script:EngineCatalogNoticeDetail) { Write-Host "      $($script:EngineCatalogNoticeDetail)" -ForegroundColor DarkGray }
            Write-Host ''
            $script:EngineCatalogNotice = $null
            $script:EngineCatalogNoticeDetail = $null
        }
        Write-UiSection $UiContract.screens.engine.title
        if ($registry.engineCatalog.stableTag) {
            Write-Host "  Каталог: $($registry.engineCatalog.stableTag) · build $($registry.engineCatalog.buildTag)" -ForegroundColor Gray
        } else { Write-Host '  [!] Каталог ещё не загружен.' -ForegroundColor Yellow }
        if ($registry.engineCatalog.checkedAt) {
            try { $checkedAtText = [DateTimeOffset]::Parse([string]$registry.engineCatalog.checkedAt,[Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('dd.MM.yyyy HH:mm') }
            catch { $checkedAtText = [string]$registry.engineCatalog.checkedAt }
            Write-Host "  Проверен: $checkedAtText" -ForegroundColor DarkGray
        }
        Write-Host ''
        $installed = @($registry.engineBuilds.installed)
        if ($installed.Count -eq 0) { Write-Host '  [i] Установленные сборки ещё не добавлены.' -ForegroundColor DarkGray }
        else {
            foreach ($build in $installed) {
                $isSelected = $build.variantId -ceq $registry.engineBuilds.selectedVariantId
                $marker = if ($isSelected) { '[выбрана]' } else { '[установлена]' }
                Write-Host ("  {0,-12} " -f $marker) -NoNewline -ForegroundColor $(if ($isSelected) { 'Green' } else { 'DarkGray' })
                Write-Host "$($build.displayName)  $($build.stableTag)" -ForegroundColor White
            }
        }
        Write-UiSection $UiContract.auxiliarySections.actions
        Write-UiMenuItem '1' $UiContract.actions.installOrUpdateEngine
        if ($installed.Count -gt 0) { Write-UiMenuItem '2' $UiContract.actions.manageInstalledEngines }
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        switch ($choice) {
            '1' {
                $variants = @($registry.engineCatalog.variants)
                if ($variants.Count -eq 0) {
                    Write-Host ''
                    Write-Host '  [!] Список сборок пуст.' -ForegroundColor Yellow
                    Write-Host '      Обнови каталог релизов, затем повтори выбор.' -ForegroundColor Gray
                    continue
                }
                $variant = Read-EngineVariant -Variants $variants -Prompt 'Номер сборки для установки (Enter — назад)'
                if ($variant -and $variant.installable) { & (Join-Path $PSScriptRoot 'actions\engines\add-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $variant.variantId }
            }
            '2' { Show-InstalledEngineManager }
            '0' { return }
            default { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow }
        }
        if ($choice -ne '0') {
            Write-Host ''
            [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
        }
        $registry = Get-Registry
    }
}

function Show-ModelActions {
    param([Parameter(Mandatory = $true)][string]$ModelId)
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
        if (-not $model) { return }
        Clear-Host
        Write-UiSection ("{0}: {1}" -f $UiContract.screens.profileSettings.title,$model.displayName)
        $missingFiles = @($model.files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
        $fileState = if ($missingFiles -eq 0) { 'доступна' } else { 'файл не найден' }
        Write-Host ("  GGUF      : {0} [{1}]" -f [IO.Path]::GetFileName([string]$model.primaryPath),$fileState) -ForegroundColor $(if ($missingFiles -eq 0) { 'Green' } else { 'Red' })
        Write-Host ("  API alias : {0}  ·  порт: {1}" -f $model.apiAlias,$model.port) -ForegroundColor Gray
        Write-Host ("  Вывод     : {0} токенов  ·  reasoning: {1}" -f $model.outputLimit,$model.reasoning) -ForegroundColor Gray
        Write-Host ''
        Write-UiMenuItem '1' $UiContract.actions.startModel
        Write-UiMenuItem '2' $UiContract.actions.editProfile
        Write-UiMenuItem '3' $UiContract.actions.serverSettings
        Write-UiMenuItem '4' $UiContract.actions.removeProfile 'GGUF останутся на диске'
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'actions\models\start-model.ps1') -ProjectRoot $ProjectRoot -ModelId $ModelId }
            '2' { Update-ModelProfile -ModelId $ModelId }
            '3' { Update-ModelServerSettings -ModelId $ModelId }
            '4' {
                & (Join-Path $PSScriptRoot 'actions\models\remove-model.ps1') -ProjectRoot $ProjectRoot -ModelId $ModelId
                $remainingModel = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
                if (-not $remainingModel) { return }
            }
            '0' { return }
            default { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow }
        }
        if ($choice -ne '0') {
            Write-Host ''
            [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
        }
    }
}

function Show-ModelManager {
    while ($true) {
        $models = @(Get-RegisteredModels)
        Clear-Host
        Write-UiSection $UiContract.screens.models.title
        if ($models.Count -eq 0) { Write-Host '  [i] Моделей пока нет.' -ForegroundColor DarkGray }
        else {
            for ($i = 0; $i -lt $models.Count; $i++) {
                $missingFiles = @($models[$i].files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
                $state = if ($missingFiles -eq 0) { '[доступна]' } else { '[файл не найден]' }
                Write-Host ("  [{0}] " -f ($i + 1)) -NoNewline -ForegroundColor Yellow
                Write-Host $models[$i].displayName -NoNewline -ForegroundColor White
                Write-Host "  $state" -ForegroundColor $(if ($missingFiles -eq 0) { 'Green' } else { 'Red' })
                Write-Host ("      API alias: {0}  ·  порт: {1}" -f $models[$i].apiAlias,$models[$i].port) -ForegroundColor DarkGray
            }
        }
        Write-Host ''
        Write-UiMenuItem ([string]($models.Count + 1)) $UiContract.actions.addModel
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери модель или действие'
        if (-not $choice -or $choice -eq '0') { return }
        $number = 0
        if (-not [int]::TryParse($choice,[ref]$number)) { Write-Host '  [!] Выбери номер из меню.' -ForegroundColor Yellow; [void](Read-UiChoice 'Нажми Enter'); continue }
        if ($number -eq ($models.Count + 1)) {
            & (Join-Path $PSScriptRoot 'actions\models\register-model.ps1') -ProjectRoot $ProjectRoot
            Write-Host ''
            [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
            continue
        }
        if ($number -lt 1 -or $number -gt $models.Count) { Write-Host '  [!] Такого пункта нет.' -ForegroundColor Yellow; [void](Read-UiChoice 'Нажми Enter'); continue }
        Show-ModelActions -ModelId $models[$number - 1].id
    }
}

function Show-IntegrationManager {
    while ($true) {
        $registry = Get-Registry
        $connectors = @(Get-ConnectorStates -Registry $registry)
        $canRepairOpenCode = @($connectors | Where-Object { $_.Id -ceq 'opencode' -and $_.Enabled }).Count -gt 0
        Clear-Host
        Write-UiSection $UiContract.screens.integrations.title
        if ($connectors.Count -eq 0) { Write-UiStatus -State 'info' -Text 'Подключённые коннекторы не найдены.' }
        foreach ($connector in $connectors) {
            if (-not $connector.Enabled) { Write-UiStatus -State 'off' -Text ("{0}: выключен" -f $connector.DisplayName) }
            elseif ($connector.Status -ceq 'synced') { Write-UiStatus -State 'ok' -Text ("{0}: синхронизирован" -f $connector.DisplayName) }
            elseif ($connector.Status -ceq 'needs-sync') {
                Write-UiStatus -State 'warn' -Text ("{0}: нужна синхронизация" -f $connector.DisplayName)
                if ($connector.LastError) { Write-Host ("       Причина: {0}" -f $connector.LastError) -ForegroundColor DarkGray }
            } else { Write-UiStatus -State 'info' -Text ("{0}: ещё не синхронизирован" -f $connector.DisplayName) }
        }
        Write-Host ''
        Write-UiMenuItem '1' $UiContract.actions.syncConnectors
        if ($canRepairOpenCode) { Write-UiMenuItem '2' $UiContract.actions.repairOpenCodeProvider }
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot }
            { $_ -eq '2' -and $canRepairOpenCode } {
                Write-Host '  Будут восстановлены настройки интеграции OpenCode. Текущие настройки попадут в резервную копию.' -ForegroundColor Yellow
                $confirmation = Read-UiChoice 'Введи RESET для продолжения (Enter — отмена)'
                if ($confirmation -ceq 'RESET') {
                    & (Join-Path $PSScriptRoot 'actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot -RepairOpenCodeProvider
                } else { Write-Host '  Восстановление отменено.' -ForegroundColor Gray }
            }
            '0' { return }
            default { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow }
        }
        if ($choice -ne '0') {
            Write-Host ''
            [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
        }
    }
}

function Update-ModelProfile {
    param([string]$ModelId)
    $model = if ($ModelId) { @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1 } else { Read-ModelSelection }
    if (-not $model) { return }
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
        if (-not $model) { return }
        Clear-Host
        Write-UiSection ("{0}: {1}" -f $UiContract.screens.profile.title,$model.displayName)
        $primaryFile = [IO.Path]::GetFileName([string]$model.primaryPath)
        $missingFiles = @($model.files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
        $fileState = if ($missingFiles -eq 0) { 'доступен' } else { 'не найден' }
        Write-Host ("  GGUF      : {0} [{1}]" -f $primaryFile,$fileState) -ForegroundColor Gray
        Write-Host ("  API alias : {0}  ·  порт: {1}" -f $model.apiAlias,$model.port) -ForegroundColor Gray
        Write-Host ("  Вывод     : {0} токенов  ·  reasoning: {1}" -f $model.outputLimit,$model.reasoning) -ForegroundColor Gray
        Write-Host ''
        Write-UiMenuItem '1' $UiContract.actions.profileName $model.displayName
        Write-UiMenuItem '2' $UiContract.actions.apiAlias $model.apiAlias
        Write-UiMenuItem '3' $UiContract.actions.port ([string]$model.port)
        Write-UiMenuItem '4' $UiContract.actions.outputLimit ("{0} токенов" -f $model.outputLimit)
        Write-UiMenuItem '5' $UiContract.actions.reasoning $model.reasoning
        Write-UiMenuItem '6' $UiContract.actions.modelPath $primaryFile
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери поле (Enter — назад)'
        if (-not $choice -or $choice -eq '0') { return }

        $update = @{ ModelId = $model.id; ProjectRoot = $ProjectRoot }
        switch ($choice) {
            '1' {
                $value = Read-UiChoice 'Новое имя (Enter — отмена)'
                if ($value) { $update.DisplayName = $value }
            }
            '2' {
                $value = Read-UiChoice 'Новый API alias (строчные буквы, цифры, . _ -; Enter — отмена)'
                if ($value) { $update.ApiAlias = $value }
            }
            '3' {
                $value = Read-UiChoice 'Новый порт 1024–65535 (Enter — отмена)'
                if ($value) {
                    $number = 0
                    if (-not [int]::TryParse($value,[ref]$number)) { Write-Host '  [!] Введи целое число.' -ForegroundColor Yellow; [void](Read-UiChoice 'Нажми Enter'); continue }
                    $update.Port = $number
                }
            }
            '4' {
                $value = Read-UiChoice 'Новый лимит вывода в токенах (Enter — отмена)'
                if ($value) {
                    $number = 0
                    if (-not [int]::TryParse($value,[ref]$number)) { Write-Host '  [!] Введи положительное целое число.' -ForegroundColor Yellow; [void](Read-UiChoice 'Нажми Enter'); continue }
                    $update.OutputLimit = $number
                }
            }
            '5' {
                $value = Read-UiChoice 'Reasoning: auto, on или off (Enter — отмена)'
                if ($value) { $update.Reasoning = $value }
            }
            '6' {
                $value = Read-UiChoice 'Полный путь к основному GGUF (Enter — отмена)'
                if ($value) { $update.PrimaryPath = $value }
            }
            default { Write-Host '  [!] Выбери поле из меню.' -ForegroundColor Yellow; [void](Read-UiChoice 'Нажми Enter'); continue }
        }
        if ($update.Count -gt 2) {
            try {
                & (Join-Path $PSScriptRoot 'actions\models\update-model.ps1') @update
                Write-Host ''
                [void](Read-UiChoice 'Нажми Enter, чтобы продолжить редактирование')
            }
            catch {
                Write-Host ''
                Write-Host '  [error] ' -NoNewline -ForegroundColor Red
                Write-Host $_.Exception.Message -ForegroundColor Red
                [void](Read-UiChoice 'Нажми Enter, чтобы продолжить редактирование')
            }
        }
    }
}

function Update-ModelServerSettings {
    param([string]$ModelId)
    $model = if ($ModelId) { @((Get-RegisteredModels) | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1 } else { Read-ModelSelection }
    if (-not $model) { return }
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
        $options = Get-AllamaServerOptions -Model $model
        Clear-Host
        Write-UiSection ("{0}: {1}" -f $UiContract.screens.serverSettings.title,$model.displayName)
        Write-Host '  Enter у параметра возвращает к профилю модели.' -ForegroundColor DarkGray
        Write-UiMenuItem '1' $UiContract.actions.gpuLayers "текущее: $($options.gpuLayers); auto зависит от сборки"
        $kvState = if ($options.kvOffload) { 'включён' } else { 'выключен' }
        $fitState = if ($options.fit) { 'включён' } else { 'выключен' }
        $jinjaState = if ($options.jinja) { 'включены' } else { 'выключены' }
        $metricsState = if ($options.metrics) { 'включены' } else { 'выключены' }
        Write-UiMenuItem '2' $UiContract.actions.kvOffload $kvState
        Write-UiMenuItem '3' $UiContract.actions.cacheTypeK "текущее: $($options.cacheTypeK)"
        Write-UiMenuItem '4' $UiContract.actions.cacheTypeV "текущее: $($options.cacheTypeV)"
        Write-UiMenuItem '5' $UiContract.actions.autoFitMemory $fitState
        Write-UiMenuItem '6' $UiContract.actions.autoFitGoal "текущее: $($options.fitTarget) MiB"
        Write-UiMenuItem '7' $UiContract.actions.minimumFitContext "текущее: $($options.fitContext) токенов"
        Write-UiMenuItem '8' $UiContract.actions.parallelSlots "текущее: $($options.parallel)"
        Write-UiMenuItem '9' $UiContract.actions.jinjaTemplates $jinjaState
        Write-UiMenuItem '10' $UiContract.actions.flashAttention "текущее: $($options.flashAttention)"
        Write-UiMenuItem '11' $UiContract.actions.metrics $metricsState
        Write-UiMenuItem '0' $UiContract.actions.back -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери параметр'
        if ($choice -eq '0' -or -not $choice) { return }
        $setting = switch ($choice) {
            '1' { 'GpuLayers' } '2' { 'KvOffload' } '3' { 'CacheTypeK' } '4' { 'CacheTypeV' }
            '5' { 'Fit' } '6' { 'FitTarget' } '7' { 'FitContext' } '8' { 'Parallel' }
            '9' { 'Jinja' } '10' { 'FlashAttention' } '11' { 'Metrics' }
            default { $null }
        }
        if (-not $setting) { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow; continue }
        $prompt = switch ($setting) {
            'GpuLayers' { 'Значение: auto, all или число (Enter — отмена)' }
            { $_ -in @('KvOffload','Fit','Jinja','Metrics') } { 'Значение: on или off (Enter — отмена)' }
            { $_ -in @('CacheTypeK','CacheTypeV') } { 'Тип кэша (Enter — отмена)' }
            { $_ -in @('FitTarget','FitContext','Parallel') } { 'Положительное целое число (Enter — отмена)' }
            'FlashAttention' { 'Значение: auto, on или off (Enter — отмена)' }
        }
        Write-Host ''
        if ($setting -in @('CacheTypeK','CacheTypeV')) {
            Write-Host '  Допустимо: f32, f16, bf16, f8_e4m3, q8_0, q4_0, q4_1.' -ForegroundColor Gray
            Write-Host '             iq4_nl, q5_0, q5_1.' -ForegroundColor Gray
        }
        $value = Read-UiChoice $prompt
        if (-not $value) { continue }
        & (Join-Path $PSScriptRoot 'actions\models\update-model-server-settings.ps1') -ProjectRoot $ProjectRoot -ModelId $model.id -Setting $setting -Value $value
        Write-Host ''
        [void](Read-UiChoice 'Нажми Enter, чтобы вернуться к параметрам')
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
        Write-UiSection $UiContract.homeSections.models
        Write-UiMenuItem '1' $UiContract.actions.addModel
        Write-UiMenuItem '2' $UiContract.actions.startModel
        Write-UiMenuItem '3' $UiContract.actions.modelsAndProfiles
        Write-UiSection $UiContract.homeSections.system
        Write-UiMenuItem '4' $UiContract.actions.manageEngineBuilds
        Write-UiMenuItem '5' $UiContract.actions.manageIntegrations
        Write-UiMenuItem '6' $UiContract.actions.manageAppUpdates
        Write-UiMenuItem '0' $UiContract.actions.exit -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        try {
            switch ($choice) {
                '1' { & (Join-Path $PSScriptRoot 'actions\models\register-model.ps1') -ProjectRoot $ProjectRoot }
                '2' { $model = Read-ModelSelection; if ($model) { & (Join-Path $PSScriptRoot 'actions\models\start-model.ps1') -ProjectRoot $ProjectRoot -ModelId $model.id } }
                '3' { Show-ModelManager }
                '4' { Show-EngineManager }
                '5' { Show-IntegrationManager }
                '6' { Show-AppUpdateManager }
                '0' { return }
                default { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow }
            }
        } catch {
            Write-Host ''
            Write-Host '  [error] ' -NoNewline -ForegroundColor Red
            Write-Host $_.Exception.Message -ForegroundColor Red
        }
        if ($script:ExitAfterAppUpdate) { return }
        Write-Host ''
        [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
    }
} finally {
    if ($updateCheckJob) {
        Stop-Job -Job $updateCheckJob -ErrorAction SilentlyContinue
        Remove-Job -Job $updateCheckJob -Force -ErrorAction SilentlyContinue
    }
}
