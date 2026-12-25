Set-StrictMode -Version Latest

function Get-LocalAIPaths {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $root = [IO.Path]::GetFullPath($ProjectRoot)
    return [pscustomobject]@{
        Root = $root
        Data = Join-Path $root 'data'
        Registry = Join-Path $root 'data\models\registry.json'
        Settings = Join-Path $root 'data\settings.json'
        OpenCodeState = Join-Path $root 'data\connectors\opencode.json'
    }
}

function Write-LocalAIJsonAtomic {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value
    )

    $directory = Split-Path -Parent $Path
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $temporaryPath = "$Path.tmp.$PID.$([guid]::NewGuid().ToString('N'))"
    try {
        $json = ConvertTo-Json -InputObject $Value -Depth 100
        $null = $json | ConvertFrom-Json -ErrorAction Stop
        [IO.File]::WriteAllText($temporaryPath, $json, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $temporaryPath -Destination $Path -Force
    } finally {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-GGUFSegmentSet {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$SourcePath)

    $resolvedPath = (Resolve-Path -LiteralPath $SourcePath -ErrorAction Stop).Path
    if ([IO.Path]::GetExtension($resolvedPath) -ine '.gguf') { throw 'Supported model files must use the .gguf extension.' }
    $source = Get-Item -LiteralPath $resolvedPath
    $baseName = [IO.Path]::GetFileNameWithoutExtension($source.Name)
    $split = [regex]::Match($baseName, '^(?<prefix>.+)-(?<part>\d{5})-of-(?<count>\d{5})$')
    if (-not $split.Success) { return $source }

    $count = [int]$split.Groups['count'].Value
    if ($count -lt 1) { throw 'GGUF split count must be greater than zero.' }
    $pattern = '^' + [regex]::Escape($split.Groups['prefix'].Value) + '-(?<part>\d{5})-of-' + $split.Groups['count'].Value + '\.gguf$'
    $files = @(Get-ChildItem -LiteralPath $source.DirectoryName -File | Where-Object { $_.Name -match $pattern } | Sort-Object Name)
    $parts = @($files | ForEach-Object { [int]([regex]::Match($_.Name, $pattern).Groups['part'].Value) })
    $expectedParts = @(1..$count)
    if ($files.Count -ne $count -or (($parts -join ',') -cne ($expectedParts -join ','))) {
        throw "GGUF split must contain every segment from 00001-of-$('{0:D5}' -f $count) through $('{0:D5}' -f $count)."
    }
    if ($resolvedPath -notin @($files.FullName)) { throw 'Selected GGUF file does not belong to the discovered segment set.' }
    return $files
}

function Initialize-LocalAIState {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $paths = Get-LocalAIPaths -ProjectRoot $ProjectRoot
    New-Item -ItemType Directory -Path (Split-Path -Parent $paths.Registry),(Split-Path -Parent $paths.OpenCodeState) -Force | Out-Null

    if (-not (Test-Path -LiteralPath $paths.Registry -PathType Leaf)) {
        $legacyRegistry = Join-Path $paths.Root 'models\registry.json'
        if (Test-Path -LiteralPath $legacyRegistry -PathType Leaf) {
            Copy-Item -LiteralPath $legacyRegistry -Destination $paths.Registry
        } else {
            Write-LocalAIJsonAtomic -Path $paths.Registry -Value ([pscustomobject]@{ schemaVersion = 1; models = @() })
        }
    }
    if (-not (Test-Path -LiteralPath $paths.Settings -PathType Leaf)) {
        $legacySettings = Join-Path $paths.Root 'app\settings.json'
        if (Test-Path -LiteralPath $legacySettings -PathType Leaf) {
            Copy-Item -LiteralPath $legacySettings -Destination $paths.Settings
        } else {
            Write-LocalAIJsonAtomic -Path $paths.Settings -Value ([pscustomobject]@{ enginePreference = 'Auto' })
        }
    }
    if (-not (Test-Path -LiteralPath $paths.OpenCodeState -PathType Leaf)) {
        $legacyManagedIds = @()
        $legacyTemplatePath = Join-Path $paths.Root 'connectors\opencode\opencode.json'
        if (Test-Path -LiteralPath $legacyTemplatePath -PathType Leaf) {
            $legacyTemplate = Get-Content -LiteralPath $legacyTemplatePath -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
            if ($legacyTemplate.providers.local.models) {
                $legacyManagedIds = @($legacyTemplate.providers.local.models.PSObject.Properties | ForEach-Object { $_.Name })
            }
        }
        Write-LocalAIJsonAtomic -Path $paths.OpenCodeState -Value ([pscustomobject]@{ schemaVersion = 1; managedModelIds = $legacyManagedIds })
    }
    return $paths
}

function Read-LocalAIRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths)

    $registry = Get-Content -LiteralPath $Paths.Registry -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
    if ($registry.schemaVersion -ne 1 -or $null -eq $registry.models) {
        throw "Unsupported or invalid Local AI model registry: $($Paths.Registry)"
    }
    Assert-LocalAIRegistry -Registry $registry
    return $registry
}

function Assert-LocalAIRegistry {
    param([Parameter(Mandatory = $true)]$Registry)

    $ids = @{}
    $ports = @{}
    foreach ($model in @($Registry.models)) {
        if ([string]$model.id -notmatch '^[a-z0-9][a-z0-9._-]*$') { throw "Invalid model ID in registry: $($model.id)" }
        if ($ids.ContainsKey([string]$model.id)) { throw "Duplicate model ID in registry: $($model.id)" }
        $ids[[string]$model.id] = $true
        if ([string]::IsNullOrWhiteSpace([string]$model.apiAlias)) { throw "Model '$($model.id)' has no API alias." }
        $port = 0
        if (-not [int]::TryParse([string]$model.port, [ref]$port) -or $port -lt 1024 -or $port -gt 65535) {
            throw "Model '$($model.id)' has an invalid local port: $($model.port)"
        }
        if ($ports.ContainsKey([string]$port)) { throw "Duplicate local model port in registry: $port" }
        $ports[[string]$port] = $true
        if ([IO.Path]::GetFileName([string]$model.file) -cne [string]$model.file -or [string]::IsNullOrWhiteSpace([string]$model.file) -or [IO.Path]::GetExtension([string]$model.file) -ine '.gguf') {
            throw "Model '$($model.id)' must reference a file name inside models/."
        }
        $files = @($model.files | ForEach-Object { [string]$_ })
        if ($files.Count -eq 0) { $files = @([string]$model.file) }
        if ([string]$model.file -notin $files) { throw "Model '$($model.id)' primary file is absent from its files list." }
        foreach ($file in @($model.files)) {
            if ([IO.Path]::GetFileName([string]$file) -cne [string]$file -or [IO.Path]::GetExtension([string]$file) -ine '.gguf') {
                throw "Model '$($model.id)' contains an invalid GGUF file name: $file"
            }
        }
        $outputLimit = 0
        if (-not [int]::TryParse([string]$model.outputLimit, [ref]$outputLimit) -or $outputLimit -lt 1) {
            throw "Model '$($model.id)' has an invalid output limit."
        }
    }
}

function Write-LocalAIRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths,[Parameter(Mandatory = $true)]$Registry)

    if ($Registry.schemaVersion -ne 1 -or $null -eq $Registry.models) {
        throw 'Model registry must contain schemaVersion 1 and a models array.'
    }
    Assert-LocalAIRegistry -Registry $Registry
    Write-LocalAIJsonAtomic -Path $Paths.Registry -Value $Registry
}

function Read-LocalAISettings {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths)

    $settings = Get-Content -LiteralPath $Paths.Settings -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
    if ($settings.enginePreference -notin @('Auto', 'CUDA', 'Vulkan')) {
        throw "Invalid enginePreference in $($Paths.Settings)"
    }
    return $settings
}

function Write-LocalAISettings {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths,[Parameter(Mandatory = $true)]$Settings)

    if ($Settings.enginePreference -notin @('Auto', 'CUDA', 'Vulkan')) {
        throw "Invalid engine preference: $($Settings.enginePreference)"
    }
    Write-LocalAIJsonAtomic -Path $Paths.Settings -Value $Settings
}

Export-ModuleMember -Function Get-LocalAIPaths,Get-GGUFSegmentSet,Initialize-LocalAIState,Read-LocalAIRegistry,Write-LocalAIRegistry,Read-LocalAISettings,Write-LocalAISettings,Write-LocalAIJsonAtomic
