param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-process-output.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-server-console.psm1') -Force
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
Clear-Host
Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.serverConsole.title
Write-AllamaUiDetail -Contract $UiContract -Label 'Модель' -Value $Model.displayName
Write-AllamaUiDetail -Contract $UiContract -Label 'Сборка' -Value ("{0} · {1} (build {2})" -f $Build.displayName,$Build.stableTag,$Build.buildTag)
if ($ServerOptions.fit) { Write-AllamaUiDetail -Contract $UiContract -Label 'Контекст' -Value ("авто, минимум {0} токенов" -f $ServerOptions.fitContext) }
else { Write-AllamaUiDetail -Contract $UiContract -Label 'Контекст' -Value 'fit выключен, значение задаёт движок и модель' }
Write-AllamaUiDetail -Contract $UiContract -Label 'API' -Value ("http://127.0.0.1:{0}/v1" -f $Port)
$fitState = if ($ServerOptions.fit) { 'вкл' } else { 'выкл' }
$kvState = if ($ServerOptions.kvOffload) { 'вкл' } else { 'выкл' }
Write-AllamaUiDetail -Contract $UiContract -Label 'GPU layers' -Value ("{0} · fit {1} · KV offload {2}" -f $ServerOptions.gpuLayers,$fitState,$kvState)

function Write-AllamaCapturedServerLine {
    param([Parameter(Mandatory = $true)]$State,[Parameter(Mandatory = $true)]$Contract,[Parameter(Mandatory = $true)]$Record,[switch]$DeferTokenizerWarnings)
    foreach ($event in @(Add-AllamaServerLogRecord -State $State -Record $Record -DeferTokenizerWarnings:$DeferTokenizerWarnings)) {
        Write-AllamaServerConsoleEvent -State $State -Contract $Contract -Event $event
    }
}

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
$ConsoleState = New-AllamaServerConsoleState
Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Запускаю сервер, загружаю модель и подбираю контекст...' })
$serverProcessStarted = $false
try {
    if (-not $ServerProcess.Start()) { throw 'Не удалось запустить llama-server.' }
    $serverProcessStarted = $true
    $streams = New-AllamaProcessOutputStreams -Process $ServerProcess
    $Properties = $null
    $serverReady = $false
    for ($Attempt = 0; $Attempt -lt 120; $Attempt++) {
        if ($ServerProcess.HasExited) {
            while (@($streams | Where-Object { -not $_.Eof }).Count -gt 0) {
                foreach ($record in @(Read-AllamaProcessOutput -Streams $streams)) {
                    Write-AllamaCapturedServerLine -State $ConsoleState -Contract $UiContract -Record $record -DeferTokenizerWarnings
                }
                Start-Sleep -Milliseconds 30
            }
            foreach ($event in @(Complete-AllamaServerTokenizerWarnings -State $ConsoleState)) {
                Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event $event
            }
            throw "llama-server завершился при запуске с кодом $($ServerProcess.ExitCode)."
        }
        $deadline = [DateTime]::UtcNow.AddSeconds(1)
        while ([DateTime]::UtcNow -lt $deadline) {
            foreach ($record in @(Read-AllamaProcessOutput -Streams $streams)) {
                Write-AllamaCapturedServerLine -State $ConsoleState -Contract $UiContract -Record $record -DeferTokenizerWarnings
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
    foreach ($event in @(Complete-AllamaServerTokenizerWarnings -State $ConsoleState)) {
        Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event $event
    }
    $ActualContext = [int]$Properties.default_generation_settings.n_ctx
    Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'ok'; Text = "Модель готова · контекст $ActualContext токенов" })
    Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = "Сервер работает · ожидаю запросы · 127.0.0.1:$Port" })
    $webUiUri = [uri]("http://127.0.0.1:{0}/" -f $Port)
    $webUiStatus = Get-AllamaServerWebUiStatus -Uri $webUiUri
    if ($webUiStatus.Available) {
        Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = "Веб-чат · $webUiUri" })
    } elseif ($webUiStatus.State -ceq 'missing') {
        Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Веб-чат не включён в эту сборку движка' })
    } else {
        Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Не удалось проверить встроенный веб-чат; API продолжает работать' })
    }
    & (Join-Path $ProjectRoot 'app\actions\connectors\sync-connectors.ps1') -Mode Context -ProjectRoot $ProjectRoot -ModelId $Model.id -ContextSize $ActualContext -OutputLimit ([Math]::Min([int]$Model.outputLimit,$ActualContext))
    $nextSlotsPoll = [DateTime]::MinValue
    $slotPollFailures = 0
    $slotPollNoticeShown = $false
    while (-not $ServerProcess.HasExited -or @($streams | Where-Object { -not $_.Eof }).Count -gt 0) {
        foreach ($record in @(Read-AllamaProcessOutput -Streams $streams)) {
            Write-AllamaCapturedServerLine -State $ConsoleState -Contract $UiContract -Record $record
        }
        if (-not $ServerProcess.HasExited -and [DateTime]::UtcNow -ge $nextSlotsPoll) {
            $slotSnapshot = $null
            $slotRequestFailed = $false
            try {
                $slotSnapshot = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/slots" -TimeoutSec 1
            } catch {
                $slotRequestFailed = $true
            }
            if ($slotRequestFailed) {
                $slotPollFailures++
                if ($slotPollFailures -ge 3 -and -not $slotPollNoticeShown) {
                    $slotPollNoticeShown = $true
                    Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Не удалось прочитать состояние запросов через /slots; сервер продолжает работать' })
                }
            } else {
                $slotPollFailures = 0
                foreach ($event in @(Update-AllamaServerConsoleSlots -State $ConsoleState -Slots @($slotSnapshot) -Now ([DateTime]::UtcNow))) {
                    Write-AllamaServerConsoleEvent -State $ConsoleState -Contract $UiContract -Event $event
                }
            }
            $nextSlotsPoll = [DateTime]::UtcNow.AddMilliseconds(500)
        }
        if (-not $ServerProcess.HasExited -or @($streams | Where-Object { -not $_.Eof }).Count -gt 0) { Start-Sleep -Milliseconds 30 }
    }
    Complete-AllamaServerConsoleProgress -State $ConsoleState
    exit $ServerProcess.ExitCode
} finally {
    Complete-AllamaServerConsoleProgress -State $ConsoleState
    if ($serverProcessStarted -and -not $ServerProcess.HasExited) {
        Stop-Process -Id $ServerProcess.Id -Force -ErrorAction SilentlyContinue
        $ServerProcess.WaitForExit()
    }
    if ($ServerProcess) { $ServerProcess.Dispose() }
}
