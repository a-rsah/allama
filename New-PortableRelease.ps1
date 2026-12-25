param(
    [string]$ProjectRoot = (Resolve-Path $PSScriptRoot).Path,
    [string]$OutputPath = (Join-Path $PSScriptRoot 'release\LocalAI-Launcher.zip')
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot)
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
$ReleaseFiles = @(
    'start.cmd',
    'README.md',
    'app/Start-LocalAI.ps1',
    'app/settings.json',
    'app/actions/Add-Model.ps1',
    'app/actions/Install-Engines.ps1',
    'app/actions/Remove-Model.ps1',
    'app/actions/Start-Model.ps1',
    'app/actions/Update-Model.ps1',
    'app/lib/LocalAI.State.psm1',
    'connectors/opencode/Install-OpenCode.ps1',
    'connectors/opencode/Sync-OpenCodeContext.ps1',
    'connectors/opencode/opencode.json',
    'docs/usage.md',
    'docs/architecture.md',
    'docs/models.md',
    'models/registry.json'
)

foreach ($relativePath in $ReleaseFiles) {
    $sourcePath = Join-Path $ProjectRoot $relativePath
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) { throw "Required portable release file is missing: $relativePath" }
}
$outputDirectory = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
}
$checksumPath = "$OutputPath.sha256"
if ((Test-Path -LiteralPath $OutputPath) -or (Test-Path -LiteralPath $checksumPath)) { throw "Release archive or checksum already exists; choose a new output path: $OutputPath" }

$stageRoot = Join-Path ([IO.Path]::GetTempPath()) ("local-ai-release-stage-" + [guid]::NewGuid().ToString('N'))
$portableRoot = Join-Path $stageRoot 'Local AI Launcher'
$stagedArchive = Join-Path $stageRoot 'LocalAI-Launcher.zip'
New-Item -ItemType Directory -Path $portableRoot -Force | Out-Null
try {
    foreach ($relativePath in $ReleaseFiles) {
        $sourcePath = Join-Path $ProjectRoot $relativePath
        $destinationPath = Join-Path $portableRoot $relativePath
        $destinationDirectory = Split-Path -Parent $destinationPath
        New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
        Copy-Item -LiteralPath $sourcePath -Destination $destinationPath
    }
    Compress-Archive -Path $portableRoot -DestinationPath $stagedArchive -CompressionLevel Optimal
    if (Test-Path -LiteralPath $OutputPath) { throw "Release archive appeared during packaging; choose another output path: $OutputPath" }
    Move-Item -LiteralPath $stagedArchive -Destination $OutputPath
    $archiveHash = (Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksumTemporaryPath = "$checksumPath.tmp.$PID.$([guid]::NewGuid().ToString('N'))"
    try {
        [IO.File]::WriteAllText($checksumTemporaryPath,"$archiveHash *$([IO.Path]::GetFileName($OutputPath))`r`n",[Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $checksumTemporaryPath -Destination $checksumPath
    } finally {
        if (Test-Path -LiteralPath $checksumTemporaryPath) { Remove-Item -LiteralPath $checksumTemporaryPath -Force -ErrorAction SilentlyContinue }
    }
    Write-Host "Portable release created: $OutputPath"
} catch {
    throw
} finally {
    $resolvedStage = [IO.Path]::GetFullPath($stageRoot)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedStage.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to remove stage outside temp root: $resolvedStage" }
    if (Test-Path -LiteralPath $resolvedStage) { Remove-Item -LiteralPath $resolvedStage -Recurse -Force }
}
