param(
    [string]$ArchivePath = (Join-Path (Join-Path (Join-Path $PSScriptRoot '..\release') 'publish') 'LocalAI-Launcher-v0.2.0.zip')
)

$ErrorActionPreference = 'Stop'
$archiveFullPath = (Resolve-Path -LiteralPath $ArchivePath -ErrorAction Stop).Path
Add-Type -AssemblyName System.IO.Compression.FileSystem
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('local-ai-live-engine-' + [guid]::NewGuid().ToString('N'))
$portableRoot = Join-Path $testRoot 'portable app with spaces'
New-Item -ItemType Directory -Path $portableRoot -Force | Out-Null
try {
    [IO.Compression.ZipFile]::ExtractToDirectory($archiveFullPath,$portableRoot)
    & (Join-Path $portableRoot 'app\actions\refresh-engine-catalog.ps1') -ProjectRoot $portableRoot
    Import-Module (Join-Path $portableRoot 'app\lib\local-ai-state.psm1') -Force
    $paths = Initialize-LocalAIState -ProjectRoot $portableRoot
    $registry = Read-LocalAIRegistry -Paths $paths
    $cpuVariant = @($registry.engineCatalog.variants | Where-Object { $_.variantId -ceq 'win-x64-cpu' }) | Select-Object -First 1
    if (-not $cpuVariant -or -not $cpuVariant.installable) { throw 'Official CPU variant is missing or not installable in the latest stable catalog.' }

    & (Join-Path $portableRoot 'app\actions\add-engine-build.ps1') -ProjectRoot $portableRoot -VariantId $cpuVariant.variantId
    $registry = Read-LocalAIRegistry -Paths $paths
    $installedCpu = @($registry.engineBuilds.installed | Where-Object { $_.variantId -ceq 'win-x64-cpu' }) | Select-Object -First 1
    if (-not $installedCpu) { throw 'CPU variant was not recorded as installed.' }
    $serverPath = Join-Path (Join-Path $paths.Engines $installedCpu.relativePath) 'llama-server.exe'
    if (-not (Test-Path -LiteralPath $serverPath -PathType Leaf)) { throw 'Installed CPU build has no llama-server.exe.' }

    $versionCheck = Invoke-LocalAIExecutable -FilePath $serverPath -Arguments @('--version')
    if ($versionCheck.ExitCode -ne 0) { throw "Installed CPU binary --version failed with exit code $($versionCheck.ExitCode)." }
    $deviceCheck = Invoke-LocalAIExecutable -FilePath $serverPath -Arguments @('--list-devices')
    if ($deviceCheck.ExitCode -ne 0) { throw "Installed CPU binary --list-devices failed with exit code $($deviceCheck.ExitCode)." }
    Write-Output "PASS: stable $($installedCpu.stableTag), binary build $($installedCpu.buildTag), CPU install, --version, and --list-devices."
    $versionCheck.Output | ForEach-Object { Write-Output $_ }
    $deviceCheck.Output | ForEach-Object { Write-Output $_ }
} finally {
    $resolvedTestRoot = [IO.Path]::GetFullPath($testRoot)
    $systemTempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedTestRoot.StartsWith($systemTempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to remove a live-test directory outside the system temp root: $resolvedTestRoot" }
    if (Test-Path -LiteralPath $resolvedTestRoot) { Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force }
}
