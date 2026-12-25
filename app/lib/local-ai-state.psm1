Set-StrictMode -Version Latest

function Get-LocalAIPaths {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $root = [IO.Path]::GetFullPath($ProjectRoot)
    return [pscustomobject]@{
        Root = $root
        Data = Join-Path $root 'data'
        Registry = Join-Path $root 'data\registry.json'
        Staging = Join-Path $root 'data\staging'
        Backups = Join-Path $root 'data\backups'
        Engines = Join-Path $root 'engines'
    }
}

function New-LocalAIRegistry {
    return [pscustomobject]@{
        schemaVersion = 1
        engineCatalog = [pscustomobject]@{ stableTag = $null; buildTag = $null; checkedAt = $null; variants = @() }
        engineBuilds = [pscustomobject]@{ selectedVariantId = $null; installed = @() }
        models = @()
        connectors = [pscustomobject]@{
            opencode = [pscustomobject]@{ enabled = $true; managedModelIds = @(); status = 'not-synced'; lastSyncedAt = $null; lastError = $null }
        }
        preferences = [pscustomobject]@{ defaultOutputLimit = 8192; defaultReasoning = 'auto'; maximumContext = 4096 }
    }
}

function Test-LocalAIWritableDirectory {
    param([Parameter(Mandatory = $true)][string]$Path)

    $probePath = Join-Path $Path ('.local-ai-write-check-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($probePath,'',[Text.UTF8Encoding]::new($false))
        Remove-Item -LiteralPath $probePath -Force
    } catch {
        if (Test-Path -LiteralPath $probePath) { Remove-Item -LiteralPath $probePath -Force -ErrorAction SilentlyContinue }
        throw "Portable application directory must be writable: $Path. $($_.Exception.Message)"
    }
}

function Initialize-LocalAIState {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $paths = Get-LocalAIPaths -ProjectRoot $ProjectRoot
    if (-not (Test-Path -LiteralPath $paths.Root -PathType Container)) { throw "Application directory does not exist: $($paths.Root)" }
    Test-LocalAIWritableDirectory -Path $paths.Root
    New-Item -ItemType Directory -Path $paths.Data,$paths.Staging,$paths.Engines -Force | Out-Null
    if (-not (Test-Path -LiteralPath $paths.Registry -PathType Leaf)) {
        Write-LocalAIJsonAtomic -Path $paths.Registry -Value (New-LocalAIRegistry)
    }
    $null = Read-LocalAIRegistry -Paths $paths
    return $paths
}

function Write-LocalAIJsonAtomic {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path,[Parameter(Mandatory = $true)]$Value)

    $directory = Split-Path -Parent $Path
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $temporaryPath = Join-Path $directory ('.' + [IO.Path]::GetFileName($Path) + '.tmp.' + [guid]::NewGuid().ToString('N'))
    $replacementBackupPath = Join-Path $directory ('.' + [IO.Path]::GetFileName($Path) + '.replace-backup.' + [guid]::NewGuid().ToString('N'))
    try {
        $json = ConvertTo-Json -InputObject $Value -Depth 100
        $null = $json | ConvertFrom-Json -ErrorAction Stop
        [IO.File]::WriteAllText($temporaryPath,$json,[Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            [IO.File]::Replace($temporaryPath,$Path,$replacementBackupPath)
            if (Test-Path -LiteralPath $replacementBackupPath) { Remove-Item -LiteralPath $replacementBackupPath -Force }
        }
        else { [IO.File]::Move($temporaryPath,$Path) }
    } finally {
        if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $replacementBackupPath) { Remove-Item -LiteralPath $replacementBackupPath -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-LocalAIExecutable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = $Arguments -join ' '
    $startInfo.WorkingDirectory = Split-Path -Parent $FilePath
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) { throw "Could not start executable: $FilePath" }
        $standardOutput = $process.StandardOutput.ReadToEnd()
        $standardError = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        return [pscustomobject]@{
            ExitCode = [int]$process.ExitCode
            Output = @((($standardOutput + "`n" + $standardError) -split '\r?\n') | Where-Object { $_ -ne '' })
        }
    } finally { $process.Dispose() }
}

function Assert-LocalAIRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Registry)

    if ($Registry.schemaVersion -ne 1) { throw "Unsupported registry schema version: $($Registry.schemaVersion)" }
    if ($null -eq $Registry.engineCatalog -or $null -eq $Registry.engineBuilds -or $null -eq $Registry.models -or $null -eq $Registry.connectors) {
        throw 'Registry is missing a required top-level section.'
    }
    if ($Registry.preferences.defaultReasoning -notin @('auto','on','off')) { throw 'Registry has an invalid default reasoning mode.' }
    $defaultOutput = 0
    if (-not [int]::TryParse([string]$Registry.preferences.defaultOutputLimit,[ref]$defaultOutput) -or $defaultOutput -lt 1) { throw 'Registry has an invalid default output limit.' }
    $maximumContext = 0
    if (-not [int]::TryParse([string]$Registry.preferences.maximumContext,[ref]$maximumContext) -or $maximumContext -lt 1) { throw 'Registry has an invalid maximum context.' }

    $modelIds = @{}
    $ports = @{}
    foreach ($model in @($Registry.models)) {
        if ([string]$model.id -notmatch '^[a-z0-9][a-z0-9._-]*$') { throw "Invalid model ID: $($model.id)" }
        if ($modelIds.ContainsKey([string]$model.id)) { throw "Duplicate model ID: $($model.id)" }
        $modelIds[[string]$model.id] = $true
        if ([string]::IsNullOrWhiteSpace([string]$model.displayName)) { throw "Model '$($model.id)' has no display name." }
        if ([string]::IsNullOrWhiteSpace([string]$model.apiAlias)) { throw "Model '$($model.id)' has no API alias." }
        $port = 0
        if (-not [int]::TryParse([string]$model.port,[ref]$port) -or $port -lt 1024 -or $port -gt 65535) { throw "Model '$($model.id)' has an invalid local port." }
        if ($ports.ContainsKey([string]$port)) { throw "Duplicate local model port: $port" }
        $ports[[string]$port] = $true
        if ($model.reasoning -notin @('auto','on','off')) { throw "Model '$($model.id)' has an invalid reasoning mode." }
        $output = 0
        if (-not [int]::TryParse([string]$model.outputLimit,[ref]$output) -or $output -lt 1) { throw "Model '$($model.id)' has an invalid output limit." }
        $files = @($model.files | ForEach-Object { [string]$_ })
        if ($files.Count -eq 0) { throw "Model '$($model.id)' must contain at least one GGUF path." }
        foreach ($file in $files) {
            if (-not [IO.Path]::IsPathRooted($file) -or [IO.Path]::GetExtension($file) -ine '.gguf') { throw "Model '$($model.id)' contains an invalid absolute GGUF path: $file" }
        }
        if ([string]$model.primaryPath -notin $files) { throw "Model '$($model.id)' primary path is absent from its file list." }
    }

    $variantIds = @{}
    foreach ($variant in @($Registry.engineCatalog.variants)) {
        if ([string]$variant.variantId -notmatch '^win-x64-[a-z0-9][a-z0-9._-]*$') { throw "Invalid engine variant ID: $($variant.variantId)" }
        if ($variantIds.ContainsKey([string]$variant.variantId)) { throw "Duplicate engine variant ID: $($variant.variantId)" }
        $variantIds[[string]$variant.variantId] = $true
        if (-not $variant.assets -or @($variant.assets).Count -lt 1) { throw "Engine variant '$($variant.variantId)' has no assets." }
    }

    $installedIds = @{}
    foreach ($build in @($Registry.engineBuilds.installed)) {
        if ([string]::IsNullOrWhiteSpace([string]$build.variantId)) { throw 'Installed engine has no variant ID.' }
        if ($installedIds.ContainsKey([string]$build.variantId)) { throw "Duplicate installed engine variant: $($build.variantId)" }
        $installedIds[[string]$build.variantId] = $true
        if ([IO.Path]::GetFileName([string]$build.relativePath) -cne [string]$build.relativePath) { throw "Invalid installed engine path: $($build.relativePath)" }
    }
    if ($Registry.engineBuilds.selectedVariantId -and -not $installedIds.ContainsKey([string]$Registry.engineBuilds.selectedVariantId)) {
        throw 'Selected engine variant is not installed.'
    }
}

function Read-LocalAIRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths)

    if (-not (Test-Path -LiteralPath $Paths.Registry -PathType Leaf)) { throw "Application registry does not exist: $($Paths.Registry)" }
    try { $registry = Get-Content -LiteralPath $Paths.Registry -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "Application registry is invalid JSON: $($Paths.Registry). $($_.Exception.Message)" }
    Assert-LocalAIRegistry -Registry $registry
    return $registry
}

function Write-LocalAIRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths,[Parameter(Mandatory = $true)]$Registry)

    Assert-LocalAIRegistry -Registry $Registry
    Write-LocalAIJsonAtomic -Path $Paths.Registry -Value $Registry
}

function Get-GGUFSegmentSet {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$SourcePath)

    $resolvedPath = (Resolve-Path -LiteralPath $SourcePath -ErrorAction Stop).Path
    if ([IO.Path]::GetExtension($resolvedPath) -ine '.gguf') { throw 'Supported model files must use the .gguf extension.' }
    $source = Get-Item -LiteralPath $resolvedPath
    $baseName = [IO.Path]::GetFileNameWithoutExtension($source.Name)
    $split = [regex]::Match($baseName,'^(?<prefix>.+)-(?<part>\d{5})-of-(?<count>\d{5})$')
    if (-not $split.Success) { return @($source) }
    $count = [int]$split.Groups['count'].Value
    if ($count -lt 1) { throw 'GGUF split count must be greater than zero.' }
    $pattern = '^' + [regex]::Escape($split.Groups['prefix'].Value) + '-(?<part>\d{5})-of-' + $split.Groups['count'].Value + '\.gguf$'
    $files = @(Get-ChildItem -LiteralPath $source.DirectoryName -File | Where-Object { $_.Name -match $pattern } | Sort-Object Name)
    $parts = @($files | ForEach-Object { [int]([regex]::Match($_.Name,$pattern).Groups['part'].Value) })
    $expectedParts = @(1..$count)
    if ($files.Count -ne $count -or (($parts -join ',') -cne ($expectedParts -join ','))) {
        throw "GGUF split must contain every segment from 00001-of-$('{0:D5}' -f $count) through $('{0:D5}' -f $count)."
    }
    if ($resolvedPath -notin @($files.FullName)) { throw 'Selected GGUF file does not belong to the discovered segment set.' }
    return $files
}

Export-ModuleMember -Function Get-LocalAIPaths,New-LocalAIRegistry,Initialize-LocalAIState,Read-LocalAIRegistry,Write-LocalAIRegistry,Write-LocalAIJsonAtomic,Invoke-LocalAIExecutable,Get-GGUFSegmentSet,Assert-LocalAIRegistry
