$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$RegistryPath = Join-Path $ProjectRoot 'models\registry.json'
$SettingsPath = Join-Path $PSScriptRoot 'settings.json'

function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

function Get-AppSettings {
    if (Test-Path -LiteralPath $SettingsPath) {
        return (Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json)
    }
    return [pscustomobject]@{ enginePreference = 'Auto' }
}

function Get-RegisteredModels {
    if (-not (Test-Path -LiteralPath $RegistryPath)) {
        return @()
    }
    $registry = Get-Content -LiteralPath $RegistryPath -Raw | ConvertFrom-Json
    return @($registry.models | Sort-Object displayName)
}

function Show-Overview {
    Clear-Host
    $models = @(Get-RegisteredModels)
    $settings = Get-AppSettings
    Write-Host '  СИСТЕМА' -ForegroundColor DarkGray
    Write-Host '  Моделей: ' -NoNewline -ForegroundColor Gray
    Write-Host $models.Count -NoNewline -ForegroundColor Green
    Write-Host '    Движок: ' -NoNewline -ForegroundColor Gray
    Write-Host $settings.enginePreference -ForegroundColor Cyan
    Write-Host ''
}

function Read-ModelSelection {
    $models = @(Get-RegisteredModels)
    if ($models.Count -eq 0) {
        Write-Host '  В реестре пока нет моделей.' -ForegroundColor Yellow
        return $null
    }
    for ($i = 0; $i -lt $models.Count; $i++) {
        Write-Host ('  {0,2}. ' -f ($i + 1)) -NoNewline -ForegroundColor DarkCyan
        Write-Host $models[$i].displayName -NoNewline -ForegroundColor White
        Write-Host ('  ·  порт {0}' -f $models[$i].port) -ForegroundColor DarkGray
    }
    $answer = Read-Host '  Номер модели (Enter — отмена)'
    if (-not $answer) { return $null }
    $number = 0
    if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $models.Count) {
        Write-Host '  Такой модели в списке нет.' -ForegroundColor Red
        return $null
    }
    return $models[$number - 1]
}

function Update-ModelDocumentation {
    $models = @(Get-RegisteredModels)
    $rows = @('# Каталог моделей', '', '| Модель | GGUF-файл | API alias | Порт |', '| --- | --- | --- | ---: |')
    foreach ($model in $models) {
        $rows += "| $($model.displayName) | ``$($model.file)`` | ``$($model.apiAlias)`` | $($model.port) |"
    }
    $rows += @('', 'Размер контекста выбирается автоматически при запуске с запасом около 1 ГиБ VRAM. Каталог формируется из `models/registry.json`.')
    Write-Utf8NoBom -Path (Join-Path $ProjectRoot 'docs\models.md') -Content ($rows -join "`r`n")
}

function Invoke-AddModel {
    & (Join-Path $PSScriptRoot 'actions\Add-Model.ps1')
}

function Invoke-LaunchModel {
    $model = Read-ModelSelection
    if (-not $model) { return }
    Write-Host "`n  Запуск $($model.displayName)..." -ForegroundColor Cyan
    & (Join-Path $ProjectRoot 'launchers\Start-Model.ps1') -ModelId $model.id
}

function Invoke-ConfigureModel {
    $model = Read-ModelSelection
    if (-not $model) { return }
    Write-Host "`n  Настройка: $($model.displayName)" -ForegroundColor Cyan
    Write-Host '  Оставь поле пустым, чтобы сохранить текущее значение.' -ForegroundColor DarkGray
    $name = Read-Host "  Подпись [$($model.displayName)]"
    $output = Read-Host "  Максимальный вывод в токенах [$($model.outputLimit)]"
    $reasoning = Read-Host "  Reasoning: auto / on / off [$($model.reasoning)]"
    if ($name) { $model.displayName = $name }
    if ($output) {
        $value = 0
        if ([int]::TryParse($output, [ref]$value) -and $value -gt 0) { $model.outputLimit = $value }
        else { Write-Host '  Лимит вывода не изменён: введено некорректное число.' -ForegroundColor Yellow }
    }
    if ($reasoning -match '^(?i:auto|on|off)$') { $model.reasoning = $reasoning.ToLowerInvariant() }

    $registry = Get-Content -LiteralPath $RegistryPath -Raw | ConvertFrom-Json
    $registry.models = @($registry.models | ForEach-Object { if ($_.id -ceq $model.id) { $model } else { $_ } })
    Write-Utf8NoBom -Path $RegistryPath -Content (ConvertTo-Json -InputObject $registry -Depth 100)

    $templatePath = Join-Path $ProjectRoot 'connectors\opencode\opencode.json'
    $template = Get-Content -LiteralPath $templatePath -Raw | ConvertFrom-Json
    $templateModel = $template.providers.local.models.PSObject.Properties[$model.id].Value
    $templateModel.name = $model.displayName
    $templateModel.limit.output = [int]$model.outputLimit
    Write-Utf8NoBom -Path $templatePath -Content (ConvertTo-Json -InputObject $template -Depth 100)
    Update-ModelDocumentation
    & (Join-Path $ProjectRoot 'connectors\opencode\Install-OpenCode.ps1')
}

function Set-EnginePreference {
    Write-Host '  Выбери предпочтительный движок:' -ForegroundColor Cyan
    Write-Host '    1. Авто (CUDA для NVIDIA, иначе Vulkan)'
    Write-Host '    2. CUDA'
    Write-Host '    3. Vulkan'
    $choice = Read-Host '  Выбор'
    $preference = switch ($choice) { '1' { 'Auto' } '2' { 'CUDA' } '3' { 'Vulkan' } default { $null } }
    if (-not $preference) { Write-Host '  Настройка не изменена.' -ForegroundColor Yellow; return }
    Write-Utf8NoBom -Path $SettingsPath -Content (ConvertTo-Json -InputObject ([pscustomobject]@{ enginePreference = $preference }) -Depth 5)
    Write-Host "  Предпочтительный движок: $preference" -ForegroundColor Green
}

function Update-OpenCodeConnector {
    & (Join-Path $ProjectRoot 'connectors\opencode\Install-OpenCode.ps1')
}

function Install-Engines {
    & (Join-Path $PSScriptRoot 'actions\Install-Engines.ps1')
}

function Show-EngineStatus {
    foreach ($engine in @('CUDA', 'Vulkan')) {
        $server = Join-Path $ProjectRoot (Join-Path 'engines' (Join-Path $engine 'llama-server.exe'))
        Write-Host "  $engine" -NoNewline -ForegroundColor Cyan
        if (-not (Test-Path -LiteralPath $server)) {
            Write-Host '  · файлы движка отсутствуют' -ForegroundColor Red
            continue
        }
        $devices = & $server --list-devices 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host ''
            $devices | ForEach-Object { Write-Host ('    ' + $_) -ForegroundColor Gray }
        } else {
            Write-Host '  · устройство не обнаружено' -ForegroundColor Yellow
        }
    }
}

while ($true) {
    Show-Overview
    Write-Host '  МОДЕЛИ' -ForegroundColor DarkGray
    Write-Host '   1  Добавить GGUF-модель' -ForegroundColor White
    Write-Host '   2  Запустить модель' -ForegroundColor White
    Write-Host '   3  Настроить модель' -ForegroundColor White
    Write-Host ''
    Write-Host '  СИСТЕМА' -ForegroundColor DarkGray
    Write-Host '   4  Выбрать движок инференса' -ForegroundColor White
    Write-Host '   5  Обновить коннектор OpenCode' -ForegroundColor White
    Write-Host '   6  Установить / обновить движки' -ForegroundColor White
    Write-Host '   7  Проверить доступные GPU-движки' -ForegroundColor White
    Write-Host ''
    Write-Host '   0  Выход' -ForegroundColor Gray
    Write-Host ''
    $choice = Read-Host '  Выбор'
    try {
        switch ($choice) {
            '1' { Invoke-AddModel }
            '2' { Invoke-LaunchModel }
            '3' { Invoke-ConfigureModel }
            '4' { Set-EnginePreference }
            '5' { Update-OpenCodeConnector }
            '6' { Install-Engines }
            '7' { Show-EngineStatus }
            '0' { return }
            default { Write-Host '  Выбери пункт из меню.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host "`n  Ошибка: $($_.Exception.Message)" -ForegroundColor Red
    }
    Write-Host ''
    [void](Read-Host '  Нажми Enter, чтобы продолжить')
}
