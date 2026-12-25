$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Import-Module (Join-Path $PSScriptRoot 'lib\local-ai-state.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot

function Get-Registry { Read-LocalAIRegistry -Paths $Paths }

function Get-RegisteredModels {
    $registry = Get-Registry
    return @($registry.models | Sort-Object displayName)
}

function Read-ModelSelection {
    $models = @(Get-RegisteredModels)
    if ($models.Count -eq 0) { Write-Host 'Список моделей пуст. Сначала добавь GGUF с диска.' -ForegroundColor Yellow; return $null }
    for ($i = 0; $i -lt $models.Count; $i++) {
        $status = if (@($models[$i].files | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count -eq 0) { '' } else { ' · путь недоступен' }
        Write-Host ('  {0,2}. {1}{2}' -f ($i + 1),$models[$i].displayName,$status) -ForegroundColor $(if ($status) { 'Yellow' } else { 'White' })
    }
    $answer = Read-Host 'Номер модели (Enter — отмена)'
    if (-not $answer) { return $null }
    $number = 0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $models.Count) { throw 'Такой модели в списке нет.' }
    return $models[$number - 1]
}

function Show-Overview {
    $registry = Get-Registry
    Clear-Host
    Write-Host '  LOCAL AI LAUNCHER' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  Модели: ' -NoNewline -ForegroundColor Gray
    Write-Host $registry.models.Count -NoNewline -ForegroundColor White
    Write-Host '    Сборка: ' -NoNewline -ForegroundColor Gray
    $selected = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $registry.engineBuilds.selectedVariantId }) | Select-Object -First 1
    Write-Host $(if ($selected) { $selected.displayName } else { 'не выбрана' }) -ForegroundColor $(if ($selected) { 'Green' } else { 'Yellow' })
    Write-Host ''
}

function Get-EngineState {
    $registry = Get-Registry
    if (-not $registry.engineCatalog.checkedAt -or @($registry.engineCatalog.variants).Count -eq 0) {
        try { & (Join-Path $PSScriptRoot 'actions\refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot; $registry = Get-Registry }
        catch { Write-Warning "Не удалось получить каталог сборок. Будут показаны сохранённые данные. $($_.Exception.Message)" }
    }
    return $registry
}

function Read-EngineVariant {
    param([Parameter(Mandatory = $true)][object[]]$Variants,[string]$Prompt = 'Номер варианта (Enter — отмена)')
    for ($i = 0; $i -lt $Variants.Count; $i++) {
        $variant = $Variants[$i]
        $installed = @((Get-Registry).engineBuilds.installed | Where-Object { $_.variantId -ceq $variant.variantId }) | Select-Object -First 1
        $label = if ($installed) { " · установлен $($installed.stableTag)" } else { '' }
        if (-not $variant.installable) { $label += " · недоступен: $($variant.unavailableReason)" }
        Write-Host ('  {0,2}. {1}{2}' -f ($i + 1),$variant.displayName,$label)
    }
    $answer = Read-Host $Prompt
    if (-not $answer) { return $null }
    $number = 0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $Variants.Count) { throw 'Такого варианта нет.' }
    return $Variants[$number - 1]
}

function Show-EngineManager {
    while ($true) {
        $registry = Get-EngineState
        Clear-Host
        Write-Host '  СБОРКИ LLAMA.CPP' -ForegroundColor DarkGray
        if ($registry.engineCatalog.stableTag) {
            Write-Host "  Последний стабильный релиз: $($registry.engineCatalog.stableTag) · binary build $($registry.engineCatalog.buildTag)" -ForegroundColor Gray
        } else { Write-Host '  Каталог пока не загружен.' -ForegroundColor Yellow }
        if ($registry.engineCatalog.checkedAt) { Write-Host "  Проверено: $($registry.engineCatalog.checkedAt)" -ForegroundColor DarkGray }
        Write-Host ''
        $installed = @($registry.engineBuilds.installed)
        if ($installed.Count -eq 0) { Write-Host '  Установленных сборок пока нет.' -ForegroundColor Yellow }
        else {
            foreach ($build in $installed) {
                $marker = if ($build.variantId -ceq $registry.engineBuilds.selectedVariantId) { ' · выбрана' } else { '' }
                Write-Host "  $($build.displayName) · $($build.stableTag)$marker" -ForegroundColor White
            }
        }
        Write-Host ''
        Write-Host '   1  Обновить список вариантов' -ForegroundColor White
        Write-Host '   2  Добавить или обновить сборку' -ForegroundColor White
        Write-Host '   3  Обновить все установленные сборки' -ForegroundColor White
        Write-Host '   4  Выбрать установленную сборку' -ForegroundColor White
        Write-Host '   5  Показать устройства выбранной сборки' -ForegroundColor White
        Write-Host '   0  Назад' -ForegroundColor Gray
        $choice = Read-Host '  Выбор'
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'actions\refresh-engine-catalog.ps1') -ProjectRoot $ProjectRoot }
            '2' {
                $variants = @($registry.engineCatalog.variants)
                if ($variants.Count -eq 0) { Write-Host 'Сначала обнови список вариантов.' -ForegroundColor Yellow; continue }
                $variant = Read-EngineVariant -Variants $variants -Prompt 'Номер сборки для установки (Enter — отмена)'
                if ($variant -and $variant.installable) { & (Join-Path $PSScriptRoot 'actions\add-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $variant.variantId }
            }
            '3' { & (Join-Path $PSScriptRoot 'actions\update-engine-build.ps1') -ProjectRoot $ProjectRoot -All }
            '4' {
                $installed = @($registry.engineBuilds.installed)
                if ($installed.Count -eq 0) { Write-Host 'Сначала установи сборку.' -ForegroundColor Yellow; continue }
                for ($i = 0; $i -lt $installed.Count; $i++) { Write-Host ('  {0,2}. {1} · {2}' -f ($i + 1),$installed[$i].displayName,$installed[$i].stableTag) }
                $answer = Read-Host 'Номер сборки (Enter — отмена)'
                if (-not $answer) { continue }
                $number = 0
                if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $installed.Count) { throw 'Такой установленной сборки нет.' }
                & (Join-Path $PSScriptRoot 'actions\select-engine-build.ps1') -ProjectRoot $ProjectRoot -VariantId $installed[$number - 1].variantId
            }
            '5' {
                $selectedBuild = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $registry.engineBuilds.selectedVariantId }) | Select-Object -First 1
                if (-not $selectedBuild) { Write-Host 'Сначала установи и выбери сборку.' -ForegroundColor Yellow; continue }
                $server = Join-Path (Join-Path $Paths.Engines $selectedBuild.relativePath) 'llama-server.exe'
                $deviceCheck = Invoke-LocalAIExecutable -FilePath $server -Arguments @('--list-devices')
                if ($deviceCheck.ExitCode -ne 0) { throw "Проверка устройств завершилась с кодом $($deviceCheck.ExitCode)." }
                $deviceCheck.Output | ForEach-Object { Write-Host ('  ' + $_) -ForegroundColor Gray }
            }
            '0' { return }
            default { Write-Host 'Выбери пункт из меню.' -ForegroundColor Yellow }
        }
        if ($choice -ne '0') { [void](Read-Host 'Нажми Enter, чтобы продолжить') }
    }
}

function Update-ModelProfile {
    $model = Read-ModelSelection
    if (-not $model) { return }
    Write-Host "`n  Профиль: $($model.displayName)" -ForegroundColor Cyan
    Write-Host '  Enter оставляет значение без изменений.' -ForegroundColor DarkGray
    $name = Read-Host "Отображаемое имя [$($model.displayName)]"
    $output = Read-Host "Лимит вывода [$($model.outputLimit)]"
    $reasoning = Read-Host "Reasoning: auto / on / off [$($model.reasoning)]"
    $path = Read-Host 'Новый путь к GGUF (для перемещённой модели, Enter — оставить)'
    $update = @{ ModelId = $model.id; ProjectRoot = $ProjectRoot }
    if ($name) { $update.DisplayName = $name }
    if ($output) {
        $value = 0
        if ([int]::TryParse($output,[ref]$value) -and $value -gt 0) { $update.OutputLimit = $value }
        else { Write-Host 'Лимит оставлен без изменений: нужно положительное целое число.' -ForegroundColor Yellow }
    }
    if ($reasoning -match '^(?i:auto|on|off)$') { $update.Reasoning = $reasoning.ToLowerInvariant() }
    elseif ($reasoning) { Write-Host 'Reasoning оставлен без изменений.' -ForegroundColor Yellow }
    if ($path) { $update.PrimaryPath = $path }
    if ($update.Count -gt 2) { & (Join-Path $PSScriptRoot 'actions\update-model.ps1') @update }
    else { Write-Host 'Изменений нет.' -ForegroundColor DarkGray }
}

while ($true) {
    Show-Overview
    Write-Host '  МОДЕЛИ' -ForegroundColor DarkGray
    Write-Host '   1  Добавить GGUF с диска' -ForegroundColor White
    Write-Host '   2  Запустить модель' -ForegroundColor White
    Write-Host '   3  Настроить модель' -ForegroundColor White
    Write-Host '   4  Удалить модель из списка' -ForegroundColor White
    Write-Host ''
    Write-Host '  ДВИЖОК' -ForegroundColor DarkGray
    Write-Host '   5  Управление сборками llama.cpp' -ForegroundColor White
    Write-Host ''
    Write-Host '  ИНТЕГРАЦИИ' -ForegroundColor DarkGray
    Write-Host '   6  Синхронизировать коннекторы' -ForegroundColor White
    Write-Host ''
    Write-Host '   0  Выход' -ForegroundColor Gray
    $choice = Read-Host '  Выбор'
    try {
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'actions\register-model.ps1') -ProjectRoot $ProjectRoot }
            '2' { $model = Read-ModelSelection; if ($model) { & (Join-Path $PSScriptRoot 'actions\start-model.ps1') -ProjectRoot $ProjectRoot -ModelId $model.id } }
            '3' { Update-ModelProfile }
            '4' { & (Join-Path $PSScriptRoot 'actions\remove-model.ps1') -ProjectRoot $ProjectRoot }
            '5' { Show-EngineManager }
            '6' { & (Join-Path $PSScriptRoot 'actions\sync-connectors.ps1') -ProjectRoot $ProjectRoot }
            '0' { return }
            default { Write-Host 'Выбери пункт из меню.' -ForegroundColor Yellow }
        }
    } catch { Write-Host "`n  Ошибка: $($_.Exception.Message)" -ForegroundColor Red }
    Write-Host ''
    [void](Read-Host 'Нажми Enter, чтобы продолжить')
}
