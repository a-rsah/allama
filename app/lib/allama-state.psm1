Set-StrictMode -Version Latest

function Get-AllamaPaths {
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

function New-AllamaRegistry {
    return [pscustomobject]@{
        schemaVersion = 2
        engineCatalog = [pscustomobject]@{ stableTag = $null; buildTag = $null; checkedAt = $null; variants = @() }
        engineBuilds = [pscustomobject]@{ selectedVariantId = $null; installed = @() }
        models = @()
        connectors = [pscustomobject]@{
            opencode = [pscustomobject]@{ enabled = $true; managedModelIds = @(); status = 'not-synced'; lastSyncedAt = $null; lastError = $null }
        }
        preferences = [pscustomobject]@{ defaultOutputLimit = 8192; defaultReasoning = 'auto'; maximumContext = 4096; autoCheckUpdates = $true; updateCheckCheckedAt = $null; updateCheckLastError = $null; updateAvailableVersion = $null; updateReleaseUrl = $null }
    }
}

function New-AllamaServerOptions {
    return [pscustomobject]@{
        gpuLayers = 'auto'
        kvOffload = $true
        cacheTypeK = 'q8_0'
        cacheTypeV = 'q8_0'
        fit = $true
        fitTarget = 1024
        fitContext = 4096
        parallel = 1
        jinja = $true
        flashAttention = 'auto'
        metrics = $false
    }
}

function Get-AllamaServerOptions {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Model)

    $saved = $Model.PSObject.Properties['serverOptions']
    if (-not $saved -or $null -eq $saved.Value -or $saved.Value -isnot [pscustomobject]) { throw "Model '$($Model.id)' has no serverOptions object." }
    return $saved.Value
}

function New-AllamaServerArguments {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Model,[Parameter(Mandatory = $true)][string]$Backend)

    $options = Get-AllamaServerOptions -Model $Model
    $gpuLayers = if ($options.gpuLayers -ceq 'auto') { if ($Backend -ceq 'cpu') { '0' } else { 'all' } } else { [string]$options.gpuLayers }
    if ($Backend -ceq 'cpu' -and ($gpuLayers -ceq 'all' -or [int]$gpuLayers -gt 0)) { throw 'Для CPU-сборки GPU layers должны быть auto или 0.' }
    $arguments = @('-m',[string]$Model.primaryPath,'--alias',[string]$Model.apiAlias,'--n-gpu-layers',$gpuLayers)
    $arguments += if ($options.kvOffload) { '--kv-offload' } else { '--no-kv-offload' }
    $arguments += @('--cache-type-k',[string]$options.cacheTypeK,'--cache-type-v',[string]$options.cacheTypeV)
    $arguments += @('--fit',$(if ($options.fit) { 'on' } else { 'off' }))
    $arguments += @('--fit-target',[string]$options.fitTarget,'--fit-ctx',[string]$options.fitContext)
    $arguments += @('--parallel',[string]$options.parallel)
    $arguments += if ($options.jinja) { '--jinja' } else { '--no-jinja' }
    $arguments += @('--reasoning',[string]$Model.reasoning,'--flash-attn',[string]$options.flashAttention)
    if ($options.metrics) { $arguments += '--metrics' }
    $arguments += @('--host','127.0.0.1','--port',[string]$Model.port)
    $arguments += @('--log-verbosity','2')
    return $arguments
}

function Test-AllamaWritableDirectory {
    param([Parameter(Mandatory = $true)][string]$Path)

    $probePath = Join-Path $Path ('.allama-write-check-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($probePath,'',[Text.UTF8Encoding]::new($false))
        Remove-Item -LiteralPath $probePath -Force
    } catch {
        if (Test-Path -LiteralPath $probePath) { Remove-Item -LiteralPath $probePath -Force -ErrorAction SilentlyContinue }
        throw "Portable application directory must be writable: $Path. $($_.Exception.Message)"
    }
}

function ConvertTo-AllamaJson {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Value,[int]$Depth = 100)

    $compactJson = ConvertTo-Json -InputObject $Value -Depth $Depth -Compress
    $builder = New-Object Text.StringBuilder
    $indent = 0
    $insideString = $false
    $escaped = $false

    for ($index = 0; $index -lt $compactJson.Length; $index++) {
        $character = $compactJson[$index]
        if ($insideString) {
            [void]$builder.Append($character)
            if ($escaped) { $escaped = $false }
            elseif ($character -ceq '\') { $escaped = $true }
            elseif ($character -ceq '"') { $insideString = $false }
            continue
        }

        switch -CaseSensitive ($character) {
            '"' {
                $insideString = $true
                [void]$builder.Append($character)
                break
            }
            '{' {
                [void]$builder.Append($character)
                $indent++
                if ($compactJson[$index + 1] -cne '}') {
                    [void]$builder.Append("`n")
                    [void]$builder.Append((' ' * ($indent * 2)))
                }
                break
            }
            '[' {
                [void]$builder.Append($character)
                $indent++
                if ($compactJson[$index + 1] -cne ']') {
                    [void]$builder.Append("`n")
                    [void]$builder.Append((' ' * ($indent * 2)))
                }
                break
            }
            '}' {
                if ($compactJson[$index - 1] -cne '{') {
                    $indent--
                    [void]$builder.Append("`n")
                    [void]$builder.Append((' ' * ($indent * 2)))
                } else { $indent-- }
                [void]$builder.Append($character)
                break
            }
            ']' {
                if ($compactJson[$index - 1] -cne '[') {
                    $indent--
                    [void]$builder.Append("`n")
                    [void]$builder.Append((' ' * ($indent * 2)))
                } else { $indent-- }
                [void]$builder.Append($character)
                break
            }
            ',' {
                [void]$builder.Append($character)
                [void]$builder.Append("`n")
                [void]$builder.Append((' ' * ($indent * 2)))
                break
            }
            ':' { [void]$builder.Append(': '); break }
            default { [void]$builder.Append($character) }
        }
    }
    return $builder.ToString()
}

function Initialize-AllamaState {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $paths = Get-AllamaPaths -ProjectRoot $ProjectRoot
    if (-not (Test-Path -LiteralPath $paths.Root -PathType Container)) { throw "Application directory does not exist: $($paths.Root)" }
    Test-AllamaWritableDirectory -Path $paths.Root
    New-Item -ItemType Directory -Path $paths.Data,$paths.Staging,$paths.Engines -Force | Out-Null
    if (-not (Test-Path -LiteralPath $paths.Registry -PathType Leaf)) {
        Write-AllamaJsonAtomic -Path $paths.Registry -Value (New-AllamaRegistry)
    }
    $registry = Read-AllamaRegistry -Paths $paths
    $existingJson = Get-Content -LiteralPath $paths.Registry -Encoding UTF8 -Raw
    $formattedJson = ConvertTo-AllamaJson -Value $registry
    if ($existingJson -cne $formattedJson) {
        Write-AllamaJsonAtomic -Path $paths.Registry -Value $registry
    }
    return $paths
}

function Write-AllamaJsonAtomic {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path,[Parameter(Mandatory = $true)]$Value)

    $directory = Split-Path -Parent $Path
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $temporaryPath = Join-Path $directory ('.' + [IO.Path]::GetFileName($Path) + '.tmp.' + [guid]::NewGuid().ToString('N'))
    $replacementBackupPath = Join-Path $directory ('.' + [IO.Path]::GetFileName($Path) + '.replace-backup.' + [guid]::NewGuid().ToString('N'))
    try {
        $json = ConvertTo-AllamaJson -Value $Value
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

function Invoke-AllamaExecutable {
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

function Assert-AllamaRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Registry)

    if ($Registry.schemaVersion -ne 2) { throw "Версия схемы реестра $($Registry.schemaVersion) не поддерживается. Ожидается версия 2; состояние создаётся с нуля без миграции." }
    if ($null -eq $Registry.engineCatalog -or $null -eq $Registry.engineBuilds -or $null -eq $Registry.models -or $null -eq $Registry.connectors) {
        throw 'Registry is missing a required top-level section.'
    }
    if ($Registry.preferences.defaultReasoning -notin @('auto','on','off')) { throw 'Registry has an invalid default reasoning mode.' }
    $defaultOutput = 0
    if (-not [int]::TryParse([string]$Registry.preferences.defaultOutputLimit,[ref]$defaultOutput) -or $defaultOutput -lt 1) { throw 'Registry has an invalid default output limit.' }
    $maximumContext = 0
    if (-not [int]::TryParse([string]$Registry.preferences.maximumContext,[ref]$maximumContext) -or $maximumContext -lt 1) { throw 'Registry has an invalid maximum context.' }
    $autoCheckUpdatesProperty = $Registry.preferences.PSObject.Properties['autoCheckUpdates']
    if ($autoCheckUpdatesProperty -and $autoCheckUpdatesProperty.Value -isnot [bool]) { throw 'Registry has an invalid automatic update check preference.' }
    $updateCheckedAtProperty = $Registry.preferences.PSObject.Properties['updateCheckCheckedAt']
    if ($updateCheckedAtProperty -and $updateCheckedAtProperty.Value) {
        $parsedUpdateCheckedAt = [DateTimeOffset]::MinValue
        if (-not [DateTimeOffset]::TryParse([string]$updateCheckedAtProperty.Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$parsedUpdateCheckedAt)) { throw 'Registry has an invalid application update check timestamp.' }
    }
    $updateVersionProperty = $Registry.preferences.PSObject.Properties['updateAvailableVersion']
    if ($updateVersionProperty -and $updateVersionProperty.Value -and [string]$updateVersionProperty.Value -notmatch '^\d+\.\d+\.\d+$') { throw 'Registry has an invalid available application version.' }
    $updateUrlProperty = $Registry.preferences.PSObject.Properties['updateReleaseUrl']
    if ($updateUrlProperty -and $updateUrlProperty.Value -and [string]$updateUrlProperty.Value -notmatch '^https://github\.com/a-rsah/allama/releases/tag/v\d+\.\d+\.\d+$') { throw 'Registry has an invalid application release URL.' }

    $modelIds = @{}
    $apiAliases = @{}
    $ports = @{}
    foreach ($model in @($Registry.models)) {
        if ([string]$model.id -notmatch '^[a-z0-9][a-z0-9._-]*$') { throw "Invalid model ID: $($model.id)" }
        if ($modelIds.ContainsKey([string]$model.id)) { throw "Duplicate model ID: $($model.id)" }
        $modelIds[[string]$model.id] = $true
        if ([string]::IsNullOrWhiteSpace([string]$model.displayName)) { throw "Model '$($model.id)' has no display name." }
        if ([string]::IsNullOrWhiteSpace([string]$model.apiAlias)) { throw "Model '$($model.id)' has no API alias." }
        if ([string]$model.apiAlias -notmatch '^[a-z0-9][a-z0-9._-]{0,127}$') { throw "Model '$($model.id)' has an invalid API alias." }
        if ($apiAliases.ContainsKey([string]$model.apiAlias)) { throw "Duplicate API alias: $($model.apiAlias)" }
        $apiAliases[[string]$model.apiAlias] = $true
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
        $serverOptionsProperty = $model.PSObject.Properties['serverOptions']
        if (-not $serverOptionsProperty -or $null -eq $serverOptionsProperty.Value -or $serverOptionsProperty.Value -isnot [pscustomobject]) { throw "Model '$($model.id)' requires a serverOptions JSON object." }
        if ($serverOptionsProperty) {
            $serverOptions = $serverOptionsProperty.Value
            if ([string]$serverOptions.gpuLayers -notmatch '^(?i:auto|all|\d{1,4})$') { throw "Model '$($model.id)' has an invalid GPU layer setting." }
            foreach ($cacheTypeName in @('cacheTypeK','cacheTypeV')) {
                if ([string]$serverOptions.$cacheTypeName -notmatch '^(?i:f32|f16|bf16|f8_e4m3|q8_0|q4_0|q4_1|iq4_nl|q5_0|q5_1)$') { throw "Model '$($model.id)' has an invalid $cacheTypeName setting." }
            }
            foreach ($booleanName in @('kvOffload','fit','jinja','metrics')) {
                if ($serverOptions.$booleanName -isnot [bool]) { throw "Model '$($model.id)' has an invalid $booleanName setting." }
            }
            foreach ($numberName in @('fitTarget','fitContext','parallel')) {
                $number = 0
                if (-not [int]::TryParse([string]$serverOptions.$numberName,[ref]$number) -or $number -lt 1 -or $number -gt 1048576) { throw "Model '$($model.id)' has an invalid $numberName setting." }
            }
            if ([string]$serverOptions.flashAttention -notmatch '^(?i:auto|on|off)$') { throw "Model '$($model.id)' has an invalid flashAttention setting." }
        }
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
        if ([string]$build.variantId -notmatch '^win-x64-[a-z0-9][a-z0-9._-]*$') { throw "Invalid installed engine variant ID: $($build.variantId)" }
        if ($installedIds.ContainsKey([string]$build.variantId)) { throw "Duplicate installed engine variant: $($build.variantId)" }
        $installedIds[[string]$build.variantId] = $true
        if ([string]$build.relativePath -cne [string]$build.variantId) { throw "Invalid installed engine path: $($build.relativePath)" }
    }
    if ($Registry.engineBuilds.selectedVariantId -and -not $installedIds.ContainsKey([string]$Registry.engineBuilds.selectedVariantId)) {
        throw 'Selected engine variant is not installed.'
    }
}

function Read-AllamaRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths)

    if (-not (Test-Path -LiteralPath $Paths.Registry -PathType Leaf)) { throw "Application registry does not exist: $($Paths.Registry)" }
    try { $registry = Get-Content -LiteralPath $Paths.Registry -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "Application registry is invalid JSON: $($Paths.Registry). $($_.Exception.Message)" }
    Assert-AllamaRegistry -Registry $registry
    return $registry
}

function Write-AllamaRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Paths,[Parameter(Mandatory = $true)]$Registry)

    Assert-AllamaRegistry -Registry $Registry
    Write-AllamaJsonAtomic -Path $Paths.Registry -Value $Registry
}

function Assert-GGUFHeader {
    param([Parameter(Mandatory = $true)][string]$Path)

    $header = New-Object byte[] 4
    $stream = [IO.File]::OpenRead($Path)
    try { $bytesRead = $stream.Read($header,0,$header.Length) } finally { $stream.Dispose() }
    if ($bytesRead -ne 4 -or [Text.Encoding]::ASCII.GetString($header) -cne 'GGUF') { throw "Файл не содержит заголовок GGUF: $Path" }
}

function Get-GGUFSegmentSet {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$SourcePath)

    $resolvedPath = (Resolve-Path -LiteralPath $SourcePath -ErrorAction Stop).Path
    if ([IO.Path]::GetExtension($resolvedPath) -ine '.gguf') { throw 'Supported model files must use the .gguf extension.' }
    $source = Get-Item -LiteralPath $resolvedPath
    $baseName = [IO.Path]::GetFileNameWithoutExtension($source.Name)
    $split = [regex]::Match($baseName,'^(?<prefix>.+)-(?<part>\d{5})-of-(?<count>\d{5})$')
    if (-not $split.Success) { Assert-GGUFHeader -Path $resolvedPath; return @($source) }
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
    foreach ($file in $files) { Assert-GGUFHeader -Path $file.FullName }
    return $files
}

Export-ModuleMember -Function Get-AllamaPaths,New-AllamaRegistry,New-AllamaServerOptions,Get-AllamaServerOptions,New-AllamaServerArguments,ConvertTo-AllamaJson,Initialize-AllamaState,Read-AllamaRegistry,Write-AllamaRegistry,Write-AllamaJsonAtomic,Invoke-AllamaExecutable,Get-GGUFSegmentSet,Assert-AllamaRegistry
