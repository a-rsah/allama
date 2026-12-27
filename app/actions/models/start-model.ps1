param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-process-output.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
if (-not $Model) { throw "Модель $ModelId не зарегистрирована." }
foreach ($file in @($Model.files)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Файл модели недоступен: $file. Исправь путь в настройках модели." }
}

$variantId = [string]$Registry.engineBuilds.selectedVariantId
if (-not $variantId) { throw 'Сборка llama.cpp не выбрана. Открой управление движками, установи и выбери вариант.' }
$Build = @($Registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $variantId }) | Select-Object -First 1
if (-not $Build) { throw "Выбранная сборка $variantId не установлена." }
$Server = Join-Path (Join-Path $Paths.Engines $Build.relativePath) 'llama-server.exe'
if (-not (Test-Path -LiteralPath $Server -PathType Leaf)) { throw "Не найден llama-server.exe: $Server" }

$Port = [int]$Model.port
$ExistingListener = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
if ($ExistingListener) {
    $OwnerIds = ($ExistingListener.OwningProcess | Sort-Object -Unique) -join ', '
    throw "Порт $Port уже занят процессом $OwnerIds. Останови его и повтори запуск."
}
$ServerOptions = Get-AllamaServerOptions -Model $Model
$Arguments = New-AllamaServerArguments -Model $Model -Backend $Build.backend
Write-Host ''
Write-Host '  +-- ЗАПУСК МОДЕЛИ ----------------------------------------+' -ForegroundColor DarkCyan
Write-Host "  Модель   : $($Model.displayName)" -ForegroundColor White
Write-Host "  Сборка   : $($Build.displayName) · $($Build.stableTag) (build $($Build.buildTag))" -ForegroundColor Gray
if ($ServerOptions.fit) { Write-Host ("  Контекст : авто, минимум {0} токенов" -f $ServerOptions.fitContext) -ForegroundColor Gray }
else { Write-Host '  Контекст : fit выключен, значение задаёт движок и модель' -ForegroundColor Gray }
Write-Host "  API      : http://127.0.0.1:$Port/v1" -ForegroundColor Cyan
$fitState = if ($ServerOptions.fit) { 'вкл' } else { 'выкл' }
$kvState = if ($ServerOptions.kvOffload) { 'вкл' } else { 'выкл' }
Write-Host ("  GPU layers: {0} · fit {1} · KV offload {2}" -f $ServerOptions.gpuLayers,$fitState,$kvState) -ForegroundColor DarkGray

$ArgumentLine = ($Arguments | ForEach-Object {
    if ($_ -match '[\s"]') { '"' + $_.Replace('"','\"') + '"' } else { $_ }
}) -join ' '
$StartInfo = New-Object Diagnostics.ProcessStartInfo
$StartInfo.FileName = $Server
$StartInfo.Arguments = $ArgumentLine
$StartInfo.WorkingDirectory = Split-Path -Parent $Server
$StartInfo.UseShellExecute = $false
$StartInfo.CreateNoWindow = $false
$StartInfo.RedirectStandardOutput = $true
$StartInfo.RedirectStandardError = $true
$ServerProcess = New-Object Diagnostics.Process
$ServerProcess.StartInfo = $StartInfo
try {
    if (-not $ServerProcess.Start()) { throw 'Не удалось запустить llama-server.' }
    $streams = New-AllamaProcessOutputStreams -Process $ServerProcess
    $Properties = $null
    $serverReady = $false
    for ($Attempt = 0; $Attempt -lt 120; $Attempt++) {
        if ($ServerProcess.HasExited) { throw "llama-server завершился при запуске с кодом $($ServerProcess.ExitCode)." }
        $deadline = [DateTime]::UtcNow.AddSeconds(1)
        while ([DateTime]::UtcNow -lt $deadline) {
            foreach ($record in @(Read-AllamaProcessOutput -Streams $streams)) {
                $tone = [string]$UiContract.tones.PSObject.Properties[$record.Tone].Value.terminal
                Write-Host ('  ' + $record.Marker + ' ' + $record.Text) -ForegroundColor $tone
            }
            try {
                $Properties = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/props" -TimeoutSec 1
                if ($Properties.default_generation_settings.n_ctx -gt 0) { $serverReady = $true; break }
            } catch { Start-Sleep -Milliseconds 150 }
            if ($serverReady) { break }
        }
        if ($serverReady) { break }
    }
    if (-not $serverReady) { throw 'llama-server не сообщил подобранный контекст через /props.' }
    $ActualContext = [int]$Properties.default_generation_settings.n_ctx
    Write-Host "  [ok] Сервер готов. Контекст: $ActualContext токенов." -ForegroundColor Green
    & (Join-Path $ProjectRoot 'app\actions\connectors\sync-connectors.ps1') -Mode Context -ProjectRoot $ProjectRoot -ModelId $Model.id -ContextSize $ActualContext -OutputLimit ([Math]::Min([int]$Model.outputLimit,$ActualContext))
    while (-not $ServerProcess.HasExited -or @($streams | Where-Object { -not $_.Eof }).Count -gt 0) {
        foreach ($record in @(Read-AllamaProcessOutput -Streams $streams)) {
            $tone = [string]$UiContract.tones.PSObject.Properties[$record.Tone].Value.terminal
            Write-Host ('  ' + $record.Marker + ' ' + $record.Text) -ForegroundColor $tone
        }
        if (-not $ServerProcess.HasExited -or @($streams | Where-Object { -not $_.Eof }).Count -gt 0) { Start-Sleep -Milliseconds 30 }
    }
    exit $ServerProcess.ExitCode
} finally {
    if ($ServerProcess -and -not $ServerProcess.HasExited) {
        Stop-Process -Id $ServerProcess.Id -Force -ErrorAction SilentlyContinue
        $ServerProcess.WaitForExit()
    }
    if ($ServerProcess) { $ServerProcess.Dispose() }
}
