param([string]$Tag = 'b13707')

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$EnginesRoot = Join-Path $ProjectRoot 'engines'
$TemporaryRoot = Join-Path $env:TEMP "local-ai-engines-$Tag"
$CudaArchive = Join-Path $TemporaryRoot "llama-$Tag-bin-win-cuda-13.5-x64.zip"
$CudaRuntimeArchive = Join-Path $TemporaryRoot "cudart-llama-bin-win-cuda-13.5-x64.zip"
$VulkanArchive = Join-Path $TemporaryRoot "llama-$Tag-bin-win-vulkan-x64.zip"
$ReleaseRoot = "https://github.com/ggml-org/llama.cpp/releases/download/$Tag"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
New-Item -ItemType Directory -Path $TemporaryRoot -Force | Out-Null
New-Item -ItemType Directory -Path $EnginesRoot -Force | Out-Null

Write-Host "Скачиваю официальные движки llama.cpp ($Tag) с GitHub Releases..." -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $CudaArchive)) {
    Invoke-WebRequest -Uri "$ReleaseRoot/llama-$Tag-bin-win-cuda-13.5-x64.zip" -OutFile $CudaArchive
}
if (-not (Test-Path -LiteralPath $CudaRuntimeArchive)) {
    Invoke-WebRequest -Uri "$ReleaseRoot/cudart-llama-bin-win-cuda-13.5-x64.zip" -OutFile $CudaRuntimeArchive
}
if (-not (Test-Path -LiteralPath $VulkanArchive)) {
    Invoke-WebRequest -Uri "$ReleaseRoot/llama-$Tag-bin-win-vulkan-x64.zip" -OutFile $VulkanArchive
}

$CudaStage = Join-Path $TemporaryRoot 'CUDA'
$VulkanStage = Join-Path $TemporaryRoot 'Vulkan'
New-Item -ItemType Directory -Path $CudaStage,$VulkanStage -Force | Out-Null
Expand-Archive -LiteralPath $CudaArchive -DestinationPath $CudaStage -Force
Expand-Archive -LiteralPath $CudaRuntimeArchive -DestinationPath $CudaStage -Force
Expand-Archive -LiteralPath $VulkanArchive -DestinationPath $VulkanStage -Force

foreach ($stage in @($CudaStage,$VulkanStage)) {
    if (-not (Test-Path -LiteralPath (Join-Path $stage 'llama-server.exe') -PathType Leaf)) {
        throw "The downloaded engine is incomplete: $stage"
    }
}

foreach ($engine in @('CUDA','Vulkan')) {
    $stage = Join-Path $TemporaryRoot $engine
    $destination = Join-Path $EnginesRoot $engine
    if (Test-Path -LiteralPath $destination) {
        $backupRoot = Join-Path $ProjectRoot '.engine-backups'
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
        $backup = Join-Path $backupRoot "$engine-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Move-Item -LiteralPath $destination -Destination $backup
        Write-Host "Предыдущий $engine сохранён: $backup" -ForegroundColor DarkGray
    }
    Move-Item -LiteralPath $stage -Destination $destination
}

$versionPath = Join-Path $EnginesRoot 'version.json'
$version = [pscustomobject]@{
    source = 'ggml-org/llama.cpp'
    tag = $Tag
    installedAt = (Get-Date).ToString('o')
}
[IO.File]::WriteAllText($versionPath,(ConvertTo-Json -InputObject $version -Depth 5),[Text.UTF8Encoding]::new($false))
Write-Host "Движки CUDA и Vulkan установлены в $EnginesRoot" -ForegroundColor Green
