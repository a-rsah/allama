$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Import-Module (Join-Path $PSScriptRoot 'lib\local-ai-state.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot

function Get-Registry { Read-LocalAIRegistry -Paths $Paths }

function Get-RegisteredModels {
    $registry = Get-Registry
    return @($registry.models | Sort-Object displayName)
}

function Write-UiSection {
    param([Parameter(Mandatory = $true)][string]$Title)
    Write-Host ''
    Write-Host '  > ' -NoNewline -ForegroundColor Cyan
    Write-Host $Title.ToUpperInvariant() -ForegroundColor Cyan
    Write-Host '  ------------------------------------------------------------' -ForegroundColor DarkGray
}

function Write-UiMenuItem {
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$Label,
        [string]$Hint,
        [switch]$Muted
    )
    $labelColor = if ($Muted) { 'Gray' } else { 'White' }
    Write-Host '  > ' -NoNewline -ForegroundColor Cyan
    Write-Host ("[{0}] " -f $Key) -NoNewline -ForegroundColor $(if ($Muted) { 'DarkGray' } else { 'Yellow' })
    Write-Host $Label -NoNewline -ForegroundColor $labelColor
    if ($Hint) { Write-Host ("  $Hint") -ForegroundColor DarkGray }
    else { Write-Host '' }
}

function Read-UiChoice {
    param([string]$Prompt = 'Выбери пункт (Enter — назад)')
    Write-Host '  > ' -NoNewline -ForegroundColor Cyan
    return Read-Host $Prompt
}

function Read-ModelSelection {
    $models = @(Get-RegisteredModels)
    if ($models.Count -eq 0) {
        Write-Host ''
        Write-UiSection 'Модели'
        Write-Host '  [!] Моделей пока нет.' -ForegroundColor Yellow
        Write-Host '      Выбери [1], чтобы добавить существующий GGUF с диска.' -ForegroundColor Gray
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
    Write-Host '  +----------------------------------------------------------+' -ForegroundColor DarkCyan
    Write-Host '  | LOCAL AI LAUNCHER                                        |' -ForegroundColor Cyan
    Write-Host '  | GGUF  /  llama.cpp  /  OpenCode                          |' -ForegroundColor Gray
    Write-Host '  +----------------------------------------------------------+' -ForegroundColor DarkCyan
    Write-Host ''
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
    elseif (-not $engineReady) { Write-UiStatus -State 'warn' -Text ("Модели: {0} из {1} с доступными файлами; движок не готов" -f $availableModels.Count,$models.Count) }
    elseif ($availableModels.Count -eq $models.Count) { Write-UiStatus -State 'ok' -Text ("Модели: {0} готовы к запуску" -f $availableModels.Count) }
    else { Write-UiStatus -State 'warn' -Text ("Модели: {0} из {1} готовы; у остальных недоступны файлы GGUF" -f $availableModels.Count,$models.Count) }
    $connector = $registry.connectors.PSObject.Properties['opencode'].Value
    if (-not $connector.enabled) { Write-UiStatus -State 'off' -Text 'OpenCode: синхронизация выключена' }
    elseif ($connector.status -ceq 'synced') { Write-UiStatus -State 'ok' -Text 'OpenCode: синхронизирован' }
    elseif ($connector.status -ceq 'needs-sync') {
        Write-UiStatus -State 'warn' -Text 'OpenCode: нужна синхронизация'
        if ($connector.lastError) { Write-Host ("       Причина: {0}" -f $connector.lastError) -ForegroundColor DarkGray }
    }
    else { Write-UiStatus -State 'info' -Text 'OpenCode: ещё не синхронизирован' }
}

function Write-UiStatus {
    param([string]$State,[string]$Text)
    $marker = switch ($State) {
        'ok' { '[ok]'; 'Green' }
        'warn' { '[!]'; 'Yellow' }
        'off' { '[off]'; 'DarkGray' }
        default { '[..]'; 'Cyan' }
    }
    Write-Host ("  {0} " -f $marker[0]) -NoNewline -ForegroundColor $marker[1]
    Write-Host $Text -ForegroundColor Gray
}

function Get-EngineState {
    $registry = Get-Registry
    if (-not $registry.engineCatalog.checkedAt -or @($registry.engineCatalog.variants).Count -eq 0) {
        try { & (Join-Path $PSScriptRoot 'actions\refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot; $registry = Get-Registry }
        catch {
            Write-Host ''
            Write-Host '  [!] Не удалось загрузить каталог сборок; показаны сохранённые данные.' -ForegroundColor Yellow
            Write-Host "      $($_.Exception.Message)" -ForegroundColor DarkGray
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

function Show-EngineManager {
    while ($true) {
        $registry = Get-EngineState
        Clear-Host
        Write-Host '  +-- СБОРКИ ДВИЖКА ----------------------------------------+' -ForegroundColor DarkCyan
        if ($registry.engineCatalog.stableTag) {
            Write-Host "  Стабильный релиз : $($registry.engineCatalog.stableTag)" -ForegroundColor Gray
            Write-Host "  Бинарная сборка  : $($registry.engineCatalog.buildTag)" -ForegroundColor Gray
        } else { Write-Host '  [!] Каталог ещё не загружен.' -ForegroundColor Yellow }
        if ($registry.engineCatalog.checkedAt) { Write-Host "  Обновлён         : $($registry.engineCatalog.checkedAt)" -ForegroundColor DarkGray }
        Write-Host ''
        $installed = @($registry.engineBuilds.installed)
        if ($installed.Count -eq 0) { Write-Host '  [!] Установленных сборок пока нет.' -ForegroundColor Yellow }
        else {
            foreach ($build in $installed) {
                $isSelected = $build.variantId -ceq $registry.engineBuilds.selectedVariantId
                $marker = if ($isSelected) { '[выбрана]' } else { '[установлена]' }
                Write-Host ("  {0,-12} " -f $marker) -NoNewline -ForegroundColor $(if ($isSelected) { 'Green' } else { 'DarkGray' })
                Write-Host "$($build.displayName)  $($build.stableTag)" -ForegroundColor White
            }
        }
        Write-UiSection 'Действия'
        Write-UiMenuItem '1' 'Обновить каталог релизов'
        Write-UiMenuItem '2' 'Установить или обновить сборку'
        Write-UiMenuItem '3' 'Обновить все установленные сборки'
        Write-UiMenuItem '4' 'Выбрать установленную сборку'
        Write-UiMenuItem '5' 'Показать устройства для выбранной сборки'
        Write-UiMenuItem '0' 'Назад' -Muted
        Write-Host ''
        $choice = Read-UiChoice 'Выбери действие'
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'actions\refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot }
            '2' {
                $variants = @($registry.engineCatalog.variants)
                if ($variants.Count -eq 0) {
                    Write-Host ''
                    Write-Host '  [!] Список сборок пуст.' -ForegroundColor Yellow
                    Write-Host '      Обнови каталог релизов, затем повтори выбор.' -ForegroundColor Gray
                    continue
                }
                $variant = Read-EngineVariant -Variants $variants -Prompt 'Номер сборки для установки (Enter — назад)'
                if ($variant -and $variant.installable) { & (Join-Path $PSScriptRoot 'actions\add-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $variant.variantId }
            }
            '3' { & (Join-Path $PSScriptRoot 'actions\update-engine-build.ps1') -ProjectRoot $ProjectRoot -All }
            '4' {
                $installed = @($registry.engineBuilds.installed)
                if ($installed.Count -eq 0) {
                    Write-Host ''
                    Write-Host '  [!] Нет установленных сборок.' -ForegroundColor Yellow
                    Write-Host '      Установи сборку, затем выбери её.' -ForegroundColor Gray
                    continue
                }
                for ($i = 0; $i -lt $installed.Count; $i++) {
                    Write-Host ("  [{0}] " -f ($i + 1)) -NoNewline -ForegroundColor Yellow
                    Write-Host $installed[$i].displayName -NoNewline -ForegroundColor White
                    Write-Host ("  $($installed[$i].stableTag)") -ForegroundColor Gray
                }
                Write-Host ''
                $answer = Read-UiChoice 'Номер сборки (Enter — назад)'
                if (-not $answer) { continue }
                $number = 0
                if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $installed.Count) { throw 'Такой установленной сборки нет.' }
                & (Join-Path $PSScriptRoot 'actions\select-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $installed[$number - 1].variantId
            }
            '5' {
                $selectedBuild = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $registry.engineBuilds.selectedVariantId }) | Select-Object -First 1
                if (-not $selectedBuild) {
                    Write-Host ''
                    Write-Host '  [!] Сборка не выбрана.' -ForegroundColor Yellow
                    Write-Host '      Установи сборку и выбери её в меню движка.' -ForegroundColor Gray
                    continue
                }
                $server = Join-Path (Join-Path $Paths.Engines $selectedBuild.relativePath) 'llama-server.exe'
                $deviceCheck = Invoke-LocalAIExecutable -FilePath $server -Arguments @('--list-devices')
                if ($deviceCheck.ExitCode -ne 0) { throw "Проверка устройств завершилась с кодом $($deviceCheck.ExitCode)." }
                $deviceCheck.Output | ForEach-Object { Write-Host ('  ' + $_) -ForegroundColor Gray }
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
    $model = Read-ModelSelection
    if (-not $model) { return }
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
        if (-not $model) { return }
        Clear-Host
        Write-UiSection ("Профиль: {0}" -f $model.displayName)
        $primaryFile = [IO.Path]::GetFileName([string]$model.primaryPath)
        $missingFiles = @($model.files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
        $fileState = if ($missingFiles -eq 0) { 'доступен' } else { 'не найден' }
        Write-Host ("  GGUF      : {0} [{1}]" -f $primaryFile,$fileState) -ForegroundColor Gray
        Write-Host ("  API alias : {0}  ·  порт: {1}" -f $model.apiAlias,$model.port) -ForegroundColor Gray
        Write-Host ("  Вывод     : {0} токенов  ·  reasoning: {1}" -f $model.outputLimit,$model.reasoning) -ForegroundColor Gray
        Write-Host ''
        Write-UiMenuItem '1' 'Имя модели' $model.displayName
        Write-UiMenuItem '2' 'API alias' $model.apiAlias
        Write-UiMenuItem '3' 'Порт' ([string]$model.port)
        Write-UiMenuItem '4' 'Лимит вывода' ("{0} токенов" -f $model.outputLimit)
        Write-UiMenuItem '5' 'Reasoning' $model.reasoning
        Write-UiMenuItem '6' 'Путь к GGUF' $primaryFile
        Write-UiMenuItem '0' 'Назад' -Muted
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
                & (Join-Path $PSScriptRoot 'actions\update-model.ps1') @update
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
    $model = Read-ModelSelection
    if (-not $model) { return }
    while ($true) {
        $model = @((Get-RegisteredModels) | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
        $options = Get-LocalAIServerOptions -Model $model
        Clear-Host
        Write-UiSection ("Параметры llama-server: {0}" -f $model.displayName)
        Write-Host '  Enter у параметра возвращает в главное меню.' -ForegroundColor DarkGray
        Write-UiMenuItem '1' 'GPU layers' "текущее: $($options.gpuLayers); auto зависит от сборки"
        $kvState = if ($options.kvOffload) { 'включён' } else { 'выключен' }
        $fitState = if ($options.fit) { 'включён' } else { 'выключен' }
        $jinjaState = if ($options.jinja) { 'включены' } else { 'выключены' }
        $metricsState = if ($options.metrics) { 'включены' } else { 'выключены' }
        Write-UiMenuItem '2' 'KV offload' $kvState
        Write-UiMenuItem '3' 'Тип K-кэша' "текущее: $($options.cacheTypeK)"
        Write-UiMenuItem '4' 'Тип V-кэша' "текущее: $($options.cacheTypeV)"
        Write-UiMenuItem '5' 'Автоподбор памяти (fit)' $fitState
        Write-UiMenuItem '6' 'Цель автоподбора' "текущее: $($options.fitTarget) MiB"
        Write-UiMenuItem '7' 'Минимум контекста для fit' "текущее: $($options.fitContext) токенов"
        Write-UiMenuItem '8' 'Параллельные слоты' "текущее: $($options.parallel)"
        Write-UiMenuItem '9' 'Jinja шаблоны' $jinjaState
        Write-UiMenuItem '10' 'Flash attention' "текущее: $($options.flashAttention)"
        Write-UiMenuItem '11' 'Метрики' $metricsState
        Write-UiMenuItem '0' 'Назад' -Muted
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
        & (Join-Path $PSScriptRoot 'actions\update-model-server-settings.ps1') -ProjectRoot $ProjectRoot -ModelId $model.id -Setting $setting -Value $value
        Write-Host ''
        [void](Read-UiChoice 'Нажми Enter, чтобы вернуться к параметрам')
    }
}

while ($true) {
    Show-Overview
    Write-UiSection 'Модели'
    Write-UiMenuItem '1' 'Добавить GGUF с диска' 'зарегистрировать файл модели'
    Write-UiMenuItem '2' 'Запустить модель' 'поднять локальный API-сервер'
    Write-UiMenuItem '3' 'Настроить профиль модели'
    Write-UiMenuItem '4' 'Удалить профиль' 'файлы GGUF останутся на диске'
    Write-UiSection 'Движок'
    Write-UiMenuItem '5' 'Управлять сборками llama.cpp'
    Write-UiSection 'Интеграции'
    Write-UiMenuItem '6' 'Синхронизировать приложения' 'OpenCode'
    Write-UiSection 'Параметры'
    Write-UiMenuItem '7' 'Настроить llama-server' 'параметры выбранной модели'
    Write-UiSection 'Сеанс'
    Write-UiMenuItem '0' 'Выход' -Muted
    Write-Host ''
    $choice = Read-UiChoice 'Выбери действие'
    try {
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'actions\register-model.ps1') -ProjectRoot $ProjectRoot }
            '2' { $model = Read-ModelSelection; if ($model) { & (Join-Path $PSScriptRoot 'actions\start-model.ps1') -ProjectRoot $ProjectRoot -ModelId $model.id } }
            '3' { Update-ModelProfile }
            '4' { & (Join-Path $PSScriptRoot 'actions\remove-model.ps1') -ProjectRoot $ProjectRoot }
            '7' { Update-ModelServerSettings }
            '5' { Show-EngineManager }
            '6' { & (Join-Path $PSScriptRoot 'actions\sync-connectors.ps1') -ProjectRoot $ProjectRoot }
            '0' { return }
            default { Write-Host '  [!] Выбери пункт из меню.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host ''
        Write-Host '  [error] ' -NoNewline -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
    Write-Host ''
    [void](Read-UiChoice 'Нажми Enter, чтобы продолжить')
}
