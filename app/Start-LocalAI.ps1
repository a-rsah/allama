$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$StateModule = Join-Path $PSScriptRoot 'lib\LocalAI.State.psm1'
Import-Module $StateModule -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot

function Get-AppSettings {
    return Read-LocalAISettings -Paths $Paths
}

function Get-RegisteredModels {
    $registry = Read-LocalAIRegistry -Paths $Paths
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

function Invoke-AddModel {
    & (Join-Path $PSScriptRoot 'actions\Add-Model.ps1')
}

function Invoke-LaunchModel {
    $model = Read-ModelSelection
    if (-not $model) { return }
    Write-Host "`n  Запуск $($model.displayName)..." -ForegroundColor Cyan
    & (Join-Path $PSScriptRoot 'actions\Start-Model.ps1') -ModelId $model.id
}

function Invoke-ConfigureModel {
    $model = Read-ModelSelection
    if (-not $model) { return }
    Write-Host "`n  Настройка: $($model.displayName)" -ForegroundColor Cyan
    Write-Host '  Оставь поле пустым, чтобы сохранить текущее значение.' -ForegroundColor DarkGray
    $name = Read-Host "  Подпись [$($model.displayName)]"
    $output = Read-Host "  Максимальный вывод в токенах [$($model.outputLimit)]"
    $reasoning = Read-Host "  Reasoning: auto / on / off [$($model.reasoning)]"
    $update = @{ ModelId = $model.id }
    if ($name) { $update.DisplayName = $name }
    if ($output) {
        $value = 0
        if ([int]::TryParse($output, [ref]$value) -and $value -gt 0) { $update.OutputLimit = $value }
        else { Write-Host '  Лимит вывода не изменён: введено некорректное число.' -ForegroundColor Yellow }
    }
    if ($reasoning -match '^(?i:auto|on|off)$') { $update.Reasoning = $reasoning.ToLowerInvariant() }
    elseif ($reasoning) { Write-Host '  Режим reasoning не изменён: допустимы auto, on, off.' -ForegroundColor Yellow }
    & (Join-Path $PSScriptRoot 'actions\Update-Model.ps1') @update
}

function Set-EnginePreference {
    Write-Host '  Выбери предпочтительный движок:' -ForegroundColor Cyan
    Write-Host '    1. Авто (CUDA для NVIDIA, иначе Vulkan)'
    Write-Host '    2. CUDA'
    Write-Host '    3. Vulkan'
    $choice = Read-Host '  Выбор'
    $preference = switch ($choice) { '1' { 'Auto' } '2' { 'CUDA' } '3' { 'Vulkan' } default { $null } }
    if (-not $preference) { Write-Host '  Настройка не изменена.' -ForegroundColor Yellow; return }
    Write-LocalAISettings -Paths $Paths -Settings ([pscustomobject]@{ enginePreference = $preference })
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
    Write-Host '   8  Удалить модель из списка' -ForegroundColor White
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
            '8' { & (Join-Path $PSScriptRoot 'actions\Remove-Model.ps1') }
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
