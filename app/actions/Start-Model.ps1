param(
    [Parameter(Mandatory = $true)]
    [string]$ModelId
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Import-Module (Join-Path $ProjectRoot 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$Registry = Read-LocalAIRegistry -Paths $Paths
$Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
if (-not $Model) {
    throw "Model ID '$ModelId' was not found in the local model registry."
}

$ModelsRoot = [IO.Path]::GetFullPath((Join-Path $ProjectRoot 'models'))
if ([IO.Path]::GetFileName([string]$Model.file) -cne [string]$Model.file) {
    throw "Model registry file must be a file name inside models/: $($Model.file)"
}
$ModelPath = Join-Path $ModelsRoot $Model.file
if (-not (Test-Path -LiteralPath $ModelPath -PathType Leaf)) {
    throw "GGUF file was not found: $ModelPath"
}

try {
    $VideoAdapters = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.Name } | Select-Object -ExpandProperty Name)
} catch {
    $VideoAdapters = @()
}

$EngineSettings = Read-LocalAISettings -Paths $Paths
$EnginePreference = $EngineSettings.enginePreference

if ($EnginePreference -eq 'CUDA') {
    $Backend = 'CUDA'
    $Device = 'CUDA0'
} elseif ($EnginePreference -eq 'Vulkan') {
    $Backend = 'Vulkan'
    $Device = 'Vulkan0'
} elseif (($VideoAdapters -join ' ') -match '(?i)NVIDIA') {
    $Backend = 'CUDA'
    $Device = 'CUDA0'
} else {
    $Backend = 'Vulkan'
    $Device = 'Vulkan0'
}

$EngineDirectory = Join-Path $ProjectRoot (Join-Path 'engines' $Backend)
$Server = Join-Path $EngineDirectory 'llama-server.exe'
if (-not (Test-Path -LiteralPath $Server -PathType Leaf)) {
    throw "The selected $Backend engine is missing: $Server"
}

$DeviceOutput = & $Server --list-devices 2>&1
$DeviceAvailable = $LASTEXITCODE -eq 0 -and (($DeviceOutput -join "`n") -match "(?im)^\s*$Device\b")
if (-not $DeviceAvailable -and $Backend -eq 'CUDA' -and $EnginePreference -eq 'Auto') {
    $VulkanServer = Join-Path $ProjectRoot 'engines\Vulkan\llama-server.exe'
    if (Test-Path -LiteralPath $VulkanServer -PathType Leaf) {
        $VulkanDevices = & $VulkanServer --list-devices 2>&1
        if ($LASTEXITCODE -eq 0 -and (($VulkanDevices -join "`n") -match '(?im)^\s*Vulkan0\b')) {
            $Backend = 'Vulkan'
            $Device = 'Vulkan0'
            $Server = $VulkanServer
            $DeviceAvailable = $true
            Write-Host 'CUDA-устройство недоступно; переключаюсь на Vulkan.'
        }
    }
}
if (-not $DeviceAvailable) {
    throw "Выбранный движок не обнаружил GPU $Device. Проверь драйвер и файлы движка."
}

$Port = if ($Model.port) { [int]$Model.port } else { 9932 }
$ExistingListener = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
if ($ExistingListener) {
    $OwnerIds = ($ExistingListener.OwningProcess | Sort-Object -Unique) -join ', '
    throw "Port $Port is already in use by process $OwnerIds. Stop that server first."
}
$Reasoning = if ($Model.reasoning) { $Model.reasoning } else { 'auto' }

$Arguments = @(
    '-m', $ModelPath,
    '--alias', $Model.apiAlias,
    '--device', $Device,
    '--n-gpu-layers', 'all',
    '--kv-offload',
    '--cache-type-k', 'q8_0',
    '--cache-type-v', 'q8_0',
    '--fit', 'on',
    '--fit-target', '1024',
    '--fit-ctx', '4096',
    '--parallel', '1',
    '--jinja',
    '--reasoning', $Reasoning,
    '--flash-attn', 'auto',
    '--metrics',
    '--host', '127.0.0.1',
    '--port', "$Port"
)

Write-Host "Model: $($Model.displayName)"
Write-Host "Engine: $Backend ($Device)"
Write-Host 'Context: automatic, largest size that fits while leaving 1 GiB free'
Write-Host 'Model layers and KV cache: GPU'
Write-Host "API: http://127.0.0.1:$Port/v1"

$ArgumentLine = ($Arguments | ForEach-Object {
    if ($_ -match '[\s"]') { '"' + $_.Replace('"', '\"') + '"' } else { $_ }
}) -join ' '

$ServerProcess = Start-Process -FilePath $Server -ArgumentList $ArgumentLine -NoNewWindow -PassThru
try {
    $Properties = $null
    for ($Attempt = 0; $Attempt -lt 120; $Attempt++) {
        if ($ServerProcess.HasExited) {
            throw "llama-server exited during startup with code $($ServerProcess.ExitCode)."
        }
        try {
            $Properties = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/props" -TimeoutSec 2
            if ($Properties.default_generation_settings.n_ctx -gt 0) { break }
        } catch {
            Start-Sleep -Seconds 1
        }
    }

    if (-not $Properties -or $Properties.default_generation_settings.n_ctx -le 0) {
        throw 'llama-server did not report its fitted context at /props.'
    }

    $ActualContext = [int]$Properties.default_generation_settings.n_ctx
    Write-Host "llama.cpp fitted context: $ActualContext tokens"
    $ContextSync = Join-Path $ProjectRoot 'connectors\opencode\Sync-OpenCodeContext.ps1'
    if (Test-Path -LiteralPath $ContextSync -PathType Leaf) {
        & $ContextSync -ModelId $Model.id -ContextSize $ActualContext -OutputLimit ([Math]::Min([int]$Model.outputLimit, $ActualContext))
    }

    $ServerProcess.WaitForExit()
    exit $ServerProcess.ExitCode
} finally {
    if ($ServerProcess -and -not $ServerProcess.HasExited) {
        Stop-Process -Id $ServerProcess.Id -Force -ErrorAction SilentlyContinue
        $ServerProcess.WaitForExit()
    }
}
