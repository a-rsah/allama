param(
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path,
    [string]$OutputPath = (Join-Path (Join-Path $PSScriptRoot '..') 'release\Allama.zip')
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot)
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
$ReleaseFiles = @(
    'start.cmd',
    'app/start-allama.ps1',
    'app/actions/models/register-model.ps1',
    'app/actions/models/remove-model.ps1',
    'app/actions/models/start-model.ps1',
    'app/actions/models/update-model.ps1',
    'app/actions/models/update-model-server-settings.ps1',
    'app/actions/engines/refresh-engine-catalog.ps1',
    'app/actions/engines/add-engine-build.ps1',
    'app/actions/engines/update-engine-build.ps1',
    'app/actions/engines/select-engine-build.ps1',
    'app/actions/connectors/sync-connectors.ps1',
    'app/actions/updates/check-app-updates.ps1',
    'app/actions/updates/install-app-update.ps1',
    'app/lib/allama-state.psm1',
    'app/lib/allama-download.psm1',
    'app/lib/allama-engine-catalog.psm1',
    'app/lib/allama-process-output.psm1',
    'app/lib/allama-server-console.psm1',
    'app/lib/allama-ui.psm1',
    'app/lib/allama-screens.psm1',
    'app/ui/allama-ui-contract.js',
    'connectors/opencode/connector.json',
    'connectors/opencode/sync-opencode.ps1',
    'connectors/opencode/sync-opencode-context.ps1',
    'connectors/opencode/opencode.json'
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

$stageRoot = Join-Path ([IO.Path]::GetTempPath()) ("allama-release-stage-" + [guid]::NewGuid().ToString('N'))
$portableRoot = Join-Path $stageRoot 'payload'
$stagedArchive = Join-Path $stageRoot 'Allama.zip'
New-Item -ItemType Directory -Path $portableRoot -Force | Out-Null
try {
    foreach ($relativePath in $ReleaseFiles) {
        $sourcePath = Join-Path $ProjectRoot $relativePath
        $destinationPath = Join-Path $portableRoot $relativePath
        $destinationDirectory = Split-Path -Parent $destinationPath
        New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
        Copy-Item -LiteralPath $sourcePath -Destination $destinationPath
    }
    # Archive the payload contents so start.cmd and app/ appear at the ZIP root.
    Compress-Archive -Path (Join-Path $portableRoot '*') -DestinationPath $stagedArchive -CompressionLevel Optimal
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
