$ErrorActionPreference = 'Stop'
$sourceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "ASSERTION FAILED: $Message" }
}

function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    if ($Actual -cne $Expected) { throw "ASSERTION FAILED: $Message. Expected '$Expected', got '$Actual'." }
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Message)
    $didThrow = $false
    try { & $Action } catch { $didThrow = $true }
    Assert-True $didThrow $Message
}

$scriptFiles = @(
    Get-ChildItem (Join-Path $sourceRoot 'app') -Recurse -File -Include *.ps1,*.psm1
    Get-ChildItem (Join-Path $sourceRoot 'connectors') -Recurse -File -Include *.ps1,*.psm1
    Get-Item (Join-Path $sourceRoot 'new-portable-release.ps1')
    Get-Item (Join-Path $sourceRoot 'tests\run-contract-tests.ps1')
)
foreach ($scriptFile in $scriptFiles) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName,[ref]$tokens,[ref]$parseErrors) | Out-Null
    Assert-True ($parseErrors.Count -eq 0) "PowerShell parses $($scriptFile.Name)"
}

$jsonFiles = @(
    Get-ChildItem (Join-Path $sourceRoot 'app') -Recurse -File -Filter *.json
    Get-ChildItem (Join-Path $sourceRoot 'connectors') -Recurse -File -Filter *.json
)
foreach ($jsonFile in $jsonFiles) {
    $null = Get-Content -LiteralPath $jsonFile.FullName -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('local-ai-contract-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
try {
    $archivePath = Join-Path $testRoot 'portable.zip'
    & (Join-Path $sourceRoot 'new-portable-release.ps1') -ProjectRoot $sourceRoot -OutputPath $archivePath
    $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
    try { $entries = @($archive.Entries | ForEach-Object { $_.FullName.Replace('\','/') }) }
    finally { $archive.Dispose() }

    Assert-True ($entries -contains 'start.cmd') 'Launcher is at ZIP root'
    Assert-True ($entries -contains 'app/start-local-ai.ps1') 'Application entrypoint is packaged'
    Assert-True ($entries -contains 'app/lib/local-ai-state.psm1') 'State module is packaged'
    Assert-True ($entries -contains 'connectors/opencode/connector.json') 'Connector manifest is packaged'
    $forbiddenEntries = @($entries | Where-Object { $_ -match '(^|/)(README\.md|docs|tests|data|engines|models|\.git)(/|$)|\.gguf($|\.)' })
    Assert-True ($forbiddenEntries.Count -eq 0) 'Documentation, tests, local data, and models are excluded'
    $unexpectedEntries = @($entries | Where-Object { $_ -notmatch '^(start\.cmd|app/|connectors/)' })
    Assert-True ($unexpectedEntries.Count -eq 0) 'Archive has no enclosing directory or unrelated files'

    $hash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $sidecar = Get-Content -LiteralPath "$archivePath.sha256" -Raw -Encoding UTF8
    Assert-True ($sidecar.StartsWith($hash)) 'SHA-256 sidecar matches the archive'

    $portableRoot = Join-Path $testRoot 'extracted app with spaces'
    [IO.Compression.ZipFile]::ExtractToDirectory($archivePath,$portableRoot)
    Import-Module (Join-Path $portableRoot 'app\lib\local-ai-state.psm1') -Force
    $paths = Initialize-LocalAIState -ProjectRoot $portableRoot
    $portablePrefix = [IO.Path]::GetFullPath($portableRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    Assert-True ([IO.Path]::GetFullPath($paths.Registry).StartsWith($portablePrefix,[StringComparison]::OrdinalIgnoreCase)) 'Registry is beside the extracted application'
    Assert-True (Test-Path -LiteralPath $paths.Staging -PathType Container) 'Engine staging is created inside the application'
    Assert-True (Test-Path -LiteralPath $paths.Engines -PathType Container) 'Engine directory is created inside the application'

    $registry = Read-LocalAIRegistry -Paths $paths
    Assert-Equal $registry.schemaVersion 1 'Fresh registry uses schema version 1'
    Assert-Equal $registry.preferences.defaultOutputLimit 8192 'Fresh registry has the default output limit'
    Assert-Equal $registry.preferences.defaultReasoning 'auto' 'Fresh registry has automatic reasoning by default'
    $nativeEcho = Invoke-LocalAIExecutable -FilePath $env:ComSpec -Arguments @('/c','echo contract')
    Assert-Equal $nativeEcho.ExitCode 0 'Native executable helper returns a successful exit code'
    Assert-True ($nativeEcho.Output -contains 'contract') 'Native executable helper captures stdout'
    $nativeFailure = Invoke-LocalAIExecutable -FilePath $env:ComSpec -Arguments @('/c','exit 7')
    Assert-Equal $nativeFailure.ExitCode 7 'Native executable helper preserves a failure exit code'
    Assert-Throws { Assert-LocalAIRegistry -Registry ([pscustomobject]@{ schemaVersion = 0 }) } 'Unsupported registry schema is rejected without migration'
    $badSelection = ConvertFrom-Json (ConvertTo-Json $registry -Depth 100)
    $badSelection.engineBuilds.selectedVariantId = 'win-x64-cpu'
    Assert-Throws { Assert-LocalAIRegistry -Registry $badSelection } 'A selected but uninstalled engine is rejected'

    Import-Module (Join-Path $portableRoot 'app\lib\local-ai-engine-catalog.psm1') -Force
    $engineModule = Get-Module local-ai-engine-catalog
    $stableReleaseFixture = [pscustomobject]@{
        tag_name = 'v9.8.7'; prerelease = $false; draft = $false
        assets = @([pscustomobject]@{ name = 'nightly-tag.txt'; digest = ('sha256:' + ('a' * 64)); browser_download_url = 'https://fixture.invalid/nightly-tag.txt'; size = 6 })
    }
    $buildReleaseFixture = [pscustomobject]@{
        tag_name = 'b12345'
        assets = @(
            [pscustomobject]@{ name = 'llama-b12345-bin-win-cpu-x64.zip'; digest = ('sha256:' + ('b' * 64)); browser_download_url = 'https://fixture.invalid/cpu.zip'; size = 100 }
            [pscustomobject]@{ name = 'llama-b12345-bin-win-cuda-12.4-x64.zip'; digest = ('sha256:' + ('c' * 64)); browser_download_url = 'https://fixture.invalid/cuda.zip'; size = 200 }
            [pscustomobject]@{ name = 'cudart-llama-bin-win-cuda-12.4-x64.zip'; digest = ('sha256:' + ('d' * 64)); browser_download_url = 'https://fixture.invalid/cudart.zip'; size = 50 }
            [pscustomobject]@{ name = 'llama-b12345-bin-win-vulkan-x64.zip'; digest = $null; browser_download_url = 'https://fixture.invalid/vulkan.zip'; size = 300 }
        )
    }
    $catalog = & $engineModule {
        param($StagingDirectory,$StableRelease,$BuildRelease)
        function Get-GitHubRelease {
            param([string]$Uri)
            if ($Uri -ceq 'https://api.github.com/repos/ggml-org/llama.cpp/releases/latest') { return $StableRelease }
            if ($Uri -ceq "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$($BuildRelease.tag_name)") { return $BuildRelease }
            throw "Unexpected release URL: $Uri"
        }
        function Save-VerifiedAsset {
            param($Asset,[string]$DestinationDirectory)
            New-Item -ItemType Directory -Path $DestinationDirectory -Force | Out-Null
            $path = Join-Path $DestinationDirectory $Asset.name
            [IO.File]::WriteAllText($path,'b12345',[Text.UTF8Encoding]::new($false))
            return $path
        }
        Get-LLamaLatestCatalog -StagingDirectory $StagingDirectory
    } $paths.Staging $stableReleaseFixture $buildReleaseFixture
    Assert-Equal $catalog.stableTag 'v9.8.7' 'Catalog records the stable version tag'
    Assert-Equal $catalog.buildTag 'b12345' 'Catalog resolves the build tag linked by the stable release'
    Assert-Equal $catalog.variants.Count 3 'Catalog shows all matching Windows x64 variants'
    $cudaVariant = @($catalog.variants | Where-Object { $_.variantId -ceq 'win-x64-cuda-12.4' }) | Select-Object -First 1
    Assert-Equal $cudaVariant.assets.Count 2 'CUDA runtime archive is grouped with its engine variant'
    $vulkanVariant = @($catalog.variants | Where-Object { $_.variantId -ceq 'win-x64-vulkan' }) | Select-Object -First 1
    Assert-True (-not $vulkanVariant.installable) 'Variant without a digest stays visible but cannot be installed'
    $prereleaseFixture = ConvertFrom-Json (ConvertTo-Json $stableReleaseFixture -Depth 20)
    $prereleaseFixture.prerelease = $true
    Assert-Throws {
        & $engineModule {
            param($StagingDirectory,$StableRelease,$BuildRelease)
            function Get-GitHubRelease { param([string]$Uri) return $StableRelease }
            Get-LLamaLatestCatalog -StagingDirectory $StagingDirectory
        } $paths.Staging $prereleaseFixture $buildReleaseFixture
    } 'Prerelease catalog is rejected'

    $fixtureRoot = Join-Path $testRoot 'model files with spaces'
    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
    foreach ($segmentName in @('split-00001-of-00002.gguf','split-00002-of-00002.gguf')) {
        [IO.File]::WriteAllBytes((Join-Path $fixtureRoot $segmentName),[byte[]](0x47,0x47,0x55,0x46,0x01,0x02))
    }
    $segments = @(Get-GGUFSegmentSet -SourcePath (Join-Path $fixtureRoot 'split-00002-of-00002.gguf'))
    Assert-Equal $segments.Count 2 'Complete split GGUF set is discovered from any segment'
    Assert-Equal ([IO.Path]::GetFileName($segments[0].FullName)) 'split-00001-of-00002.gguf' 'Split GGUF segments are ordered'
    [IO.File]::WriteAllBytes((Join-Path $fixtureRoot 'gap-00001-of-00003.gguf'),[byte[]](0x47,0x47,0x55,0x46))
    [IO.File]::WriteAllBytes((Join-Path $fixtureRoot 'gap-00003-of-00003.gguf'),[byte[]](0x47,0x47,0x55,0x46))
    Assert-Throws { Get-GGUFSegmentSet -SourcePath (Join-Path $fixtureRoot 'gap-00001-of-00003.gguf') } 'Incomplete split GGUF set is rejected'

    $registry.connectors.opencode.enabled = $false
    Write-LocalAIRegistry -Paths $paths -Registry $registry
    $modelPath = Join-Path $fixtureRoot 'single-model.gguf'
    [IO.File]::WriteAllBytes($modelPath,[byte[]](0x47,0x47,0x55,0x46,0x01,0x02))
    & (Join-Path $portableRoot 'app\actions\register-model.ps1') -ProjectRoot $portableRoot -SourcePath $modelPath -Family 'Contract' -ParameterCount '7B' -Quantization 'Q4_K_M'
    $registry = Read-LocalAIRegistry -Paths $paths
    $model = @($registry.models | Where-Object { $_.family -ceq 'Contract' }) | Select-Object -First 1
    Assert-True ($null -ne $model) 'Registration stores a model profile'
    Assert-Equal $model.id 'contract-7b-q4_k_m' 'New model ID is readable and based on model details'
    Assert-Equal $model.files[0] ([IO.Path]::GetFullPath($modelPath)) 'Registration stores the external absolute GGUF path'
    Assert-True (Test-Path -LiteralPath $modelPath) 'Registration leaves the source model in place'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $portableRoot 'models'))) 'Registration does not create an app-local models directory'

    & (Join-Path $portableRoot 'app\actions\register-model.ps1') -ProjectRoot $portableRoot -SourcePath (Join-Path $fixtureRoot 'split-00002-of-00002.gguf') -Family 'Split' -ParameterCount '3B' -Quantization 'Q5_K_M'
    $registry = Read-LocalAIRegistry -Paths $paths
    $splitModel = @($registry.models | Where-Object { $_.family -ceq 'Split' }) | Select-Object -First 1
    Assert-Equal $splitModel.files.Count 2 'Registration stores every split GGUF segment'
    Assert-Equal ([IO.Path]::GetFileName($splitModel.primaryPath)) 'split-00001-of-00002.gguf' 'Registration uses the first split segment as primary'
    & (Join-Path $portableRoot 'app\actions\remove-model.ps1') -ProjectRoot $portableRoot -ModelId $splitModel.id -Confirm
    Assert-True (Test-Path -LiteralPath (Join-Path $fixtureRoot 'split-00001-of-00002.gguf')) 'Removing a profile keeps split GGUF files on disk'
    Assert-True (Test-Path -LiteralPath (Join-Path $fixtureRoot 'split-00002-of-00002.gguf')) 'Removing a profile keeps every GGUF segment on disk'

    & (Join-Path $portableRoot 'app\actions\update-model.ps1') -ProjectRoot $portableRoot -ModelId $model.id -DisplayName 'Contract renamed' -OutputLimit 4096 -Reasoning off
    $registry = Read-LocalAIRegistry -Paths $paths
    $model = @($registry.models | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
    Assert-Equal $model.displayName 'Contract renamed' 'Model display name update is saved'
    Assert-Equal $model.outputLimit 4096 'Model output limit update is saved'
    Assert-Equal $model.reasoning 'off' 'Model reasoning update is saved'
    $registeredCount = $registry.models.Count
    Assert-Throws { & (Join-Path $portableRoot 'app\actions\update-model.ps1') -ProjectRoot $portableRoot -ModelId $model.id -PrimaryPath (Join-Path $fixtureRoot 'missing.gguf') } 'A model cannot be rebound to a missing file'
    $afterRejectedUpdate = Read-LocalAIRegistry -Paths $paths
    Assert-Equal (@($afterRejectedUpdate.models).Count) $registeredCount 'Rejected model path update leaves the registry unchanged'

    $configPath = Join-Path $testRoot 'OpenCode config with spaces\opencode.json'
    $config = [pscustomobject]@{
        '$schema' = 'https://opencode.ai/config.json'
        model = 'remote/keep-default'
        permission = [pscustomobject]@{ shell = 'ask' }
        providers = [pscustomobject]@{
            localai = [pscustomobject]@{
                name = 'Local AI'; package = '@opencode/ai/providers/openai-compatible'
                settings = [pscustomobject]@{ baseURL = 'http://127.0.0.1:9932/v1'; preserved = 'yes' }
                models = [pscustomobject]@{
                    'old-managed' = [pscustomobject]@{ modelID = 'old-managed' }
                    'manual-model' = [pscustomobject]@{ modelID = 'manual-model' }
                }
            }
            remote = [pscustomobject]@{ models = [pscustomobject]@{ 'same-alias' = [pscustomobject]@{ modelID = $model.apiAlias; limit = [pscustomobject]@{ context = 777 } } } }
        }
    }
    Write-LocalAIJsonAtomic -Path $configPath -Value $config
    $registry.connectors.opencode.enabled = $true
    $registry.connectors.opencode.managedModelIds = @('old-managed')
    Write-LocalAIRegistry -Paths $paths -Registry $registry
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.localai.models.PSObject.Properties['old-managed']) 'Stale owned OpenCode entry is removed'
    Assert-True ($null -ne $config.providers.localai.models.PSObject.Properties['manual-model']) 'Unmanaged OpenCode entry is preserved'
    Assert-True ($null -ne $config.providers.local.models.PSObject.Properties[$model.id]) 'Registered model is projected to OpenCode'
    Assert-Equal $config.providers.local.name 'Local' 'OpenCode provider has a short readable name'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.name 'Contract renamed' 'OpenCode model name remains human readable after profile edits'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.modelID $model.id 'OpenCode API alias matches the readable model ID'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.limit.output 4096 'OpenCode projection uses the model output limit'
    Assert-Equal $config.providers.localai.settings.preserved 'yes' 'Existing provider settings are preserved'
    Assert-Equal $config.providers.remote.models.'same-alias'.limit.context 777 'Other provider alias collision is not changed'
    Assert-Equal $config.model 'remote/keep-default' 'User default model is preserved'
    $backupDirectory = Join-Path $paths.Backups 'opencode'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 1 'OpenCode config backup is inside portable data'
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 1 'Idempotent connector sync does not create another backup'

    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode-context.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath -ModelId $model.id -ContextSize 3072 -OutputLimit 2048
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.limit.context 3072 'Runtime context updates the matching model'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.limit.output 2048 'Runtime output limit updates the matching model'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 2 'Context update backs up external config inside portable data'

    $registry = Read-LocalAIRegistry -Paths $paths
    $registry.models = @()
    Write-LocalAIRegistry -Paths $paths -Registry $registry
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.local.models.PSObject.Properties[$model.id]) 'Removed profile is removed from OpenCode'
    Assert-True ($null -ne $config.providers.localai.models.PSObject.Properties['manual-model']) 'Unmanaged OpenCode entry remains after cleanup'

    [IO.File]::WriteAllText($configPath,'',[Text.UTF8Encoding]::new($false))
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-Equal $config.providers.local.name 'Local' 'An empty OpenCode config is restored to the launcher default structure'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 4 'An invalid OpenCode config is backed up before recovery'

    $registeredCount = @(Read-LocalAIRegistry -Paths $paths).models.Count
    $badModelPath = Join-Path $fixtureRoot 'not-gguf.gguf'
    [IO.File]::WriteAllBytes($badModelPath,[byte[]](0x00,0x01,0x02,0x03))
    Assert-Throws { & (Join-Path $portableRoot 'app\actions\register-model.ps1') -ProjectRoot $portableRoot -SourcePath $badModelPath -Family 'Bad' -ParameterCount '1B' -Quantization 'Q4' } 'Invalid GGUF header is rejected'
    $afterRejectedRegistration = Read-LocalAIRegistry -Paths $paths
    Assert-Equal (@($afterRejectedRegistration.models).Count) $registeredCount 'Rejected model does not alter the registry'

    Write-Host 'PASS: syntax, JSON, fresh state, schema rejection, GGUF paths/splits, model actions, OpenCode ownership and backups, flat ZIP, and checksum.' -ForegroundColor Green
} finally {
    $resolvedTestRoot = [IO.Path]::GetFullPath($testRoot)
    $systemTempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedTestRoot.StartsWith($systemTempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to remove a test directory outside the system temp root: $resolvedTestRoot" }
    if (Test-Path -LiteralPath $resolvedTestRoot) { Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force }
}
