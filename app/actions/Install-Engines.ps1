param([string]$Tag = 'b13707')

$ErrorActionPreference = 'Stop'
if ($Tag -notmatch '^[A-Za-z0-9._-]+$') { throw "Invalid llama.cpp release tag: $Tag" }
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Import-Module (Join-Path $ProjectRoot 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
$EnginesRoot = Join-Path $ProjectRoot 'engines'
$TemporaryRoot = Join-Path $env:TEMP "local-ai-engines-$Tag"
$CudaArchiveName = "llama-$Tag-bin-win-cuda-13.5-x64.zip"
$CudaRuntimeName = "cudart-llama-bin-win-cuda-13.5-x64.zip"
$VulkanArchiveName = "llama-$Tag-bin-win-vulkan-x64.zip"
$CudaArchive = Join-Path $TemporaryRoot $CudaArchiveName
$CudaRuntimeArchive = Join-Path $TemporaryRoot $CudaRuntimeName
$VulkanArchive = Join-Path $TemporaryRoot $VulkanArchiveName
$ReleaseRoot = "https://github.com/ggml-org/llama.cpp/releases/download/$Tag"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
New-Item -ItemType Directory -Path $TemporaryRoot,$EnginesRoot -Force | Out-Null
$Release = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$Tag" -Headers @{ 'User-Agent' = 'LocalAI-Launcher' } -TimeoutSec 60

function Get-ReleaseAssetDigest {
    param([string]$Name)
    $asset = @($Release.assets | Where-Object { $_.name -ceq $Name }) | Select-Object -First 1
    if (-not $asset -or [string]$asset.digest -notmatch '^sha256:[0-9a-fA-F]{64}$') {
        throw "GitHub release '$Tag' does not expose a SHA-256 digest for '$Name'."
    }
    return ([string]$asset.digest).Substring(7).ToLowerInvariant()
}

function Get-VerifiedArchive {
    param([string]$Name,[string]$Path)
    $expectedHash = Get-ReleaseAssetDigest -Name $Name
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $actualHash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualHash -eq $expectedHash) { return }
        Remove-Item -LiteralPath $Path -Force
    }
    $downloadPath = "$Path.download.$PID.$([guid]::NewGuid().ToString('N'))"
    try {
        Invoke-WebRequest -Uri "$ReleaseRoot/$Name" -OutFile $downloadPath -TimeoutSec 1800
        $actualHash = (Get-FileHash -LiteralPath $downloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualHash -ne $expectedHash) { throw "SHA-256 mismatch for '$Name'. Expected $expectedHash, got $actualHash." }
        Move-Item -LiteralPath $downloadPath -Destination $Path
    } finally {
        if (Test-Path -LiteralPath $downloadPath) { Remove-Item -LiteralPath $downloadPath -Force -ErrorAction SilentlyContinue }
    }
}

Write-Host "Скачиваю официальные движки llama.cpp ($Tag) с GitHub Releases..." -ForegroundColor Cyan
Get-VerifiedArchive -Name $CudaArchiveName -Path $CudaArchive
Get-VerifiedArchive -Name $CudaRuntimeName -Path $CudaRuntimeArchive
Get-VerifiedArchive -Name $VulkanArchiveName -Path $VulkanArchive

$CudaStage = Join-Path $TemporaryRoot 'CUDA'
$VulkanStage = Join-Path $TemporaryRoot 'Vulkan'
foreach ($stage in @($CudaStage,$VulkanStage)) {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
New-Item -ItemType Directory -Path $CudaStage,$VulkanStage -Force | Out-Null
Expand-Archive -LiteralPath $CudaArchive -DestinationPath $CudaStage -Force
Expand-Archive -LiteralPath $CudaRuntimeArchive -DestinationPath $CudaStage -Force
Expand-Archive -LiteralPath $VulkanArchive -DestinationPath $VulkanStage -Force
foreach ($stage in @($CudaStage,$VulkanStage)) {
    if (-not (Test-Path -LiteralPath (Join-Path $stage 'llama-server.exe') -PathType Leaf)) {
        throw "The downloaded engine is incomplete: $stage"
    }
}

$backupRoot = Join-Path $Paths.Data (Join-Path 'backups\engines' ("$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')-$([guid]::NewGuid().ToString('N'))"))
$movedEngines = @()
$installedEngines = @()
try {
    foreach ($engine in @('CUDA','Vulkan')) {
        $stage = Join-Path $TemporaryRoot $engine
        $destination = Join-Path $EnginesRoot $engine
        if (Test-Path -LiteralPath $destination) {
            $backup = Join-Path $backupRoot $engine
            New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
            Move-Item -LiteralPath $destination -Destination $backup
            $movedEngines += [pscustomobject]@{ Name = $engine; Backup = $backup }
            Write-Host "Предыдущий $engine сохранён: $backup" -ForegroundColor DarkGray
        }
        Move-Item -LiteralPath $stage -Destination $destination
        $installedEngines += $engine
    }
    $version = [pscustomobject]@{ source = 'ggml-org/llama.cpp'; tag = $Tag; installedAt = (Get-Date).ToString('o') }
    Write-LocalAIJsonAtomic -Path (Join-Path $EnginesRoot 'version.json') -Value $version
} catch {
    foreach ($engine in $installedEngines) {
        Remove-Item -LiteralPath (Join-Path $EnginesRoot $engine) -Recurse -Force -ErrorAction SilentlyContinue
    }
    foreach ($previous in $movedEngines) {
        if (Test-Path -LiteralPath $previous.Backup) {
            Move-Item -LiteralPath $previous.Backup -Destination (Join-Path $EnginesRoot $previous.Name) -Force
        }
    }
    throw
}

Write-Host "Движки CUDA и Vulkan установлены в $EnginesRoot" -ForegroundColor Green
