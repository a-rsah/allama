$ErrorActionPreference = 'Stop'
$SourceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

foreach ($scriptFile in @(Get-ChildItem (Join-Path $SourceRoot 'app') -Recurse -File -Include *.ps1,*.psm1) + @(Get-ChildItem (Join-Path $SourceRoot 'connectors') -Recurse -File -Include *.ps1,*.psm1)) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName,[ref]$tokens,[ref]$parseErrors) | Out-Null
    if ($parseErrors.Count -gt 0) { throw "PowerShell syntax error in $($scriptFile.FullName): $($parseErrors[0])" }
}
$tokens = $null
$parseErrors = $null
[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $SourceRoot 'New-PortableRelease.ps1'),[ref]$tokens,[ref]$parseErrors) | Out-Null
if ($parseErrors.Count -gt 0) { throw "PowerShell syntax error in New-PortableRelease.ps1: $($parseErrors[0])" }
foreach ($jsonFile in @(Get-ChildItem (Join-Path $SourceRoot 'app') -Recurse -File -Filter *.json) + @(Get-ChildItem (Join-Path $SourceRoot 'connectors') -Recurse -File -Filter *.json) + @(Get-ChildItem (Join-Path $SourceRoot 'models') -Recurse -File -Filter *.json)) {
    $null = Get-Content -LiteralPath $jsonFile.FullName -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
}

function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    if ($Actual -cne $Expected) { throw "ASSERTION FAILED: $Message. Expected '$Expected', got '$Actual'." }
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "ASSERTION FAILED: $Message." }
}

$sourceSeedPaths = @(
    (Join-Path $SourceRoot 'models\registry.json'),
    (Join-Path $SourceRoot 'app\settings.json'),
    (Join-Path $SourceRoot 'connectors\opencode\opencode.json')
)
$sourceSeedHashes = @($sourceSeedPaths | ForEach-Object { (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash })

$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("local ai launcher contract-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $releaseZip = Join-Path $testRoot 'portable candidate.zip'
    & (Join-Path $SourceRoot 'New-PortableRelease.ps1') -ProjectRoot $SourceRoot -OutputPath $releaseZip
    $releaseHash = (Get-FileHash -LiteralPath $releaseZip -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksumLine = Get-Content -LiteralPath "$releaseZip.sha256" -Raw -Encoding UTF8
    Assert-True ($checksumLine.StartsWith($releaseHash)) 'Portable package has a matching SHA-256 sidecar'
    $archive = [IO.Compression.ZipFile]::OpenRead($releaseZip)
    try { $entries = @($archive.Entries | ForEach-Object { $_.FullName.Replace('\','/') }) } finally { $archive.Dispose() }
    Assert-True ([bool]($entries -contains 'start.cmd')) 'Portable package places the launcher at the archive root'
    Assert-True ([bool]($entries -contains 'app/lib/LocalAI.State.psm1')) 'Portable package places state logic under the app directory'
    Assert-True (-not (@($entries | Where-Object { $_ -match '(^|/)(README\.md|docs)(/|$)' }).Count -gt 0)) 'Portable package excludes README and docs'
    Assert-True (-not (@($entries | Where-Object { $_ -notmatch '^(start\.cmd|app/|connectors/|models/)' }).Count -gt 0)) 'Portable package has no extra enclosing directory'
    Assert-True (-not (@($entries | Where-Object { $_ -match '(^|/)(data|engines|tests|\.git)(/|$)|\.gguf($|\.)' }).Count -gt 0)) 'Portable package excludes local state, engines, tests, and GGUF files'
    $portableExtraction = Join-Path $testRoot 'Extracted portable app with spaces'
    [IO.Compression.ZipFile]::ExtractToDirectory($releaseZip,$portableExtraction)
    $ProjectRoot = $portableExtraction
    Import-Module (Join-Path $ProjectRoot 'app\lib\LocalAI.State.psm1') -Force
    $startCmd = Get-Content -LiteralPath (Join-Path $ProjectRoot 'start.cmd') -Raw
    Assert-True ($startCmd.Contains('"%~dp0app\Start-LocalAI.ps1"')) 'Portable launcher resolves its entrypoint relative to its own directory'

    $legacyModels = Join-Path $ProjectRoot 'models'
    $legacyApp = Join-Path $ProjectRoot 'app'
    $legacyConnector = Join-Path $ProjectRoot 'connectors\opencode'
    $legacyRegistry = [pscustomobject]@{
        schemaVersion = 1
        models = @([pscustomobject]@{
            id = 'alpha-model'; family = 'Alpha'; parameterCount = '7B'; quantization = 'Q4_K_M'
            displayName = 'Alpha 7B (Q4_K_M)'; file = 'alpha.gguf'; files = @('alpha.gguf')
            apiAlias = 'shared-alias'; port = 9932; outputLimit = 8192; reasoning = 'auto'; modalities = @('text')
        })
    }
    [IO.File]::WriteAllText((Join-Path $legacyModels 'registry.json'),(ConvertTo-Json $legacyRegistry -Depth 20),[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $legacyApp 'settings.json'),'{"enginePreference":"Vulkan"}',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $legacyConnector 'opencode.json'),'{"$schema":"https://opencode.ai/config.json","providers":{"local":{"name":"Local","package":"@opencode/ai/providers/openai-compatible","settings":{"baseURL":"http://127.0.0.1:9932/v1"},"models":{"old-alpha":{"modelID":"old-alpha"}}}}}',[Text.UTF8Encoding]::new($false))

    $paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot
    $portableRootPrefix = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    Assert-True ([IO.Path]::GetFullPath($paths.Registry).StartsWith($portableRootPrefix,[StringComparison]::OrdinalIgnoreCase)) 'Portable registry is rooted beside the extracted application'
    Assert-True ([IO.Path]::GetFullPath($paths.Settings).StartsWith($portableRootPrefix,[StringComparison]::OrdinalIgnoreCase)) 'Portable settings are rooted beside the extracted application'
    $registry = Read-LocalAIRegistry -Paths $paths
    Assert-Equal $registry.models.Count 1 'Legacy model registry migrates once'
    Assert-Equal (Read-LocalAISettings -Paths $paths).enginePreference 'Vulkan' 'Legacy engine preference migrates'
    Assert-Equal (Get-Content -LiteralPath $paths.OpenCodeState -Encoding UTF8 -Raw | ConvertFrom-Json).managedModelIds[0] 'old-alpha' 'Legacy connector ownership migrates for stale cleanup'
    $sentinel = [IO.File]::ReadAllText($paths.Registry)
    [IO.File]::WriteAllText((Join-Path $legacyModels 'registry.json'),'{"schemaVersion":1,"models":[]}',[Text.UTF8Encoding]::new($false))
    Initialize-LocalAIState -ProjectRoot $ProjectRoot | Out-Null
    Assert-Equal ([IO.File]::ReadAllText($paths.Registry)) $sentinel 'Migration does not overwrite active local state'

    $segmentDirectory = Join-Path $testRoot 'segments'
    New-Item -ItemType Directory -Path $segmentDirectory -Force | Out-Null
    foreach ($segmentName in @('split-00001-of-00002.gguf','split-00002-of-00002.gguf')) {
        [IO.File]::WriteAllText((Join-Path $segmentDirectory $segmentName),'fixture',[Text.UTF8Encoding]::new($false))
    }
    Assert-Equal (@(Get-GGUFSegmentSet -SourcePath (Join-Path $segmentDirectory 'split-00002-of-00002.gguf')).Count) 2 'Complete consecutive GGUF split is accepted'
    foreach ($segmentName in @('gap-00001-of-00003.gguf','gap-00003-of-00003.gguf')) {
        [IO.File]::WriteAllText((Join-Path $segmentDirectory $segmentName),'fixture',[Text.UTF8Encoding]::new($false))
    }
    $gapRejected = $false
    try { $null = Get-GGUFSegmentSet -SourcePath (Join-Path $segmentDirectory 'gap-00001-of-00003.gguf') } catch { $gapRejected = $true }
    Assert-True $gapRejected 'Missing GGUF split index is rejected'

    $portableModelSource = Join-Path $testRoot 'source files with spaces'
    New-Item -ItemType Directory -Path $portableModelSource -Force | Out-Null
    $modelSourcePath = Join-Path $portableModelSource 'custom model.gguf'
    [IO.File]::WriteAllBytes($modelSourcePath,[byte[]](0x47,0x47,0x55,0x46,0x01,0x02))
    $portableConfigPath = Join-Path $testRoot 'portable user config\opencode.json'
    $addModelAction = Join-Path $ProjectRoot 'app\actions\Add-Model.ps1'
    & $addModelAction -OpenCodeConfigPath $portableConfigPath -SourcePath $modelSourcePath -Family 'Beta' -ParameterCount '3B' -Quantization 'Q4_K_M'
    $registry = Read-LocalAIRegistry -Paths $paths
    $betaModel = @($registry.models | Where-Object { $_.family -ceq 'Beta' }) | Select-Object -First 1
    Assert-True ($null -ne $betaModel) 'Portable add-model action registers the new profile'
    Assert-True (Test-Path -LiteralPath (Join-Path $ProjectRoot (Join-Path 'models' $betaModel.file))) 'Portable add-model action copies the GGUF under the app root'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $ProjectRoot 'launchers') $betaModel.id))) 'Adding a model does not create per-model launcher wrappers'

    $futureModelSource = Join-Path $portableModelSource 'future model.gguf'
    [IO.File]::WriteAllBytes($futureModelSource,[byte[]](0x47,0x47,0x55,0x46,0x03,0x04))
    & $addModelAction -OpenCodeConfigPath $portableConfigPath -SourcePath $futureModelSource -Family 'NextGen' -ParameterCount '1T' -Quantization 'MXFP4'
    $registry = Read-LocalAIRegistry -Paths $paths
    $futureModel = @($registry.models | Where-Object { $_.family -ceq 'NextGen' }) | Select-Object -First 1
    Assert-True ($null -ne $futureModel) 'New model sizes and quantization labels are accepted'
    & (Join-Path $ProjectRoot 'app\actions\Remove-Model.ps1') -OpenCodeConfigPath $portableConfigPath -ModelId $futureModel.id -Confirm

    $updateModelAction = Join-Path $ProjectRoot 'app\actions\Update-Model.ps1'
    & $updateModelAction -OpenCodeConfigPath $portableConfigPath -ModelId $betaModel.id -DisplayName 'Beta portable' -OutputLimit 4096 -Reasoning off
    $registry = Read-LocalAIRegistry -Paths $paths
    $betaModel = @($registry.models | Where-Object { $_.id -ceq $betaModel.id }) | Select-Object -First 1
    Assert-Equal $betaModel.displayName 'Beta portable' 'Model update action persists display name'
    Assert-Equal $betaModel.outputLimit 4096 'Model update action persists output limit'
    Assert-Equal $betaModel.reasoning 'off' 'Model update action persists reasoning mode'

    $localConfig = [pscustomobject]@{
        '$schema' = 'https://opencode.ai/config.json'
        model = 'remote/keep-me'
        permission = [pscustomobject]@{ shell = 'ask' }
        providers = [pscustomobject]@{
            local = [pscustomobject]@{
                name = 'Local'; package = '@opencode/ai/providers/openai-compatible'
                settings = [pscustomobject]@{ baseURL = 'http://127.0.0.1:8800/v1'; preserved = 'yes' }
                models = [pscustomobject]@{
                    'removed-model' = [pscustomobject]@{ modelID = 'removed-model'; name = 'Old app model' }
                    'manual-model' = [pscustomobject]@{ modelID = 'manual-model'; name = 'Keep manual model' }
                }
            }
            remote = [pscustomobject]@{
                models = [pscustomobject]@{ 'same-alias' = [pscustomobject]@{ modelID = 'shared-alias'; limit = [pscustomobject]@{ context = 777 } } }
            }
        }
    }
    $configPath = Join-Path $testRoot 'opencode\opencode.json'
    Write-LocalAIJsonAtomic -Path $configPath -Value $localConfig
    Write-LocalAIJsonAtomic -Path $paths.OpenCodeState -Value ([pscustomobject]@{ schemaVersion = 1; managedModelIds = @('alpha-model',$betaModel.id,'removed-model') })
    $installer = Join-Path $ProjectRoot 'connectors\opencode\Install-OpenCode.ps1'
    & $installer -ProjectRoot $ProjectRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.local.models.PSObject.Properties['removed-model']) 'Stale owned OpenCode model is removed'
    Assert-True ($null -ne $config.providers.local.models.PSObject.Properties['alpha-model']) 'Canonical model is projected to OpenCode'
    Assert-True ($null -ne $config.providers.local.models.PSObject.Properties['manual-model']) 'Unmanaged local model is preserved'
    Assert-Equal $config.providers.local.models.'alpha-model'.limit.output 8192 'Output limit comes from canonical profile'
    Assert-Equal $config.providers.local.settings.baseURL 'http://127.0.0.1:8800/v1' 'Existing provider settings are preserved'
    Assert-Equal $config.providers.local.models.'alpha-model'.settings.baseURL 'http://127.0.0.1:9932/v1' 'Managed model has its own generated endpoint'
    Assert-Equal $config.providers.remote.models.'same-alias'.limit.context 777 'Other provider alias collision is not changed'
    Assert-Equal $config.permission.shell 'ask' 'Unrelated OpenCode settings are preserved'
    Assert-Equal $config.model 'remote/keep-me' 'Existing default OpenCode model is preserved'
    & $installer -ProjectRoot $ProjectRoot -ConfigPath $configPath
    $backupCount = @(Get-ChildItem -LiteralPath (Split-Path -Parent $configPath) -File -Filter 'opencode.json.backup.*').Count
    Assert-Equal $backupCount 2 'Repeated same-session syncs use distinct backup names'

    $contextSync = Join-Path $ProjectRoot 'connectors\opencode\Sync-OpenCodeContext.ps1'
    & $contextSync -ProjectRoot $ProjectRoot -ConfigPath $configPath -ModelId 'alpha-model' -ContextSize 6144 -OutputLimit 4096
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-Equal $config.providers.local.models.'alpha-model'.limit.context 6144 'Runtime context updates the matching local model'
    Assert-Equal $config.providers.local.models.'alpha-model'.limit.output 4096 'Runtime output is capped to actual context'
    Assert-Equal $config.providers.remote.models.'same-alias'.limit.context 777 'Runtime sync ignores alias collisions in other providers'

    $removeModelAction = Join-Path $ProjectRoot 'app\actions\Remove-Model.ps1'
    & $removeModelAction -ProjectRoot $ProjectRoot -OpenCodeConfigPath $configPath -ModelId $betaModel.id -Confirm
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.local.models.PSObject.Properties[$betaModel.id]) 'Removed model is removed from OpenCode'
    Assert-True (Test-Path -LiteralPath (Join-Path $ProjectRoot (Join-Path 'models' $betaModel.file))) 'Removing a profile keeps its GGUF file on disk'
    $alphaModel = @((Read-LocalAIRegistry -Paths $paths).models | Where-Object { $_.id -ceq 'alpha-model' }) | Select-Object -First 1
    & $removeModelAction -ProjectRoot $ProjectRoot -OpenCodeConfigPath $configPath -ModelId $alphaModel.id -Confirm
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.local.models.PSObject.Properties['alpha-model']) 'Last removed model is removed from OpenCode'
    Assert-True ($null -ne $config.providers.local.models.PSObject.Properties['manual-model']) 'Unmanaged model survives stale model cleanup'
    Assert-Equal $config.model 'remote/keep-me' 'Removing a local model preserves an unrelated default'
    $sourceSeedHashesAfter = @($sourceSeedPaths | ForEach-Object { (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash })
    Assert-Equal ($sourceSeedHashesAfter -join ',') ($sourceSeedHashes -join ',') 'Portable workflow leaves source checkout seed files untouched'

    Write-Host 'PASS: PowerShell/JSON syntax, state migration, GGUF segment validation, connector projection, idempotent cleanup, and scoped context synchronization.' -ForegroundColor Green
} finally {
    $resolvedTemp = [IO.Path]::GetFullPath($testRoot)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedTemp.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to remove test path outside temp root: $resolvedTemp" }
    if (Test-Path -LiteralPath $resolvedTemp) { Remove-Item -LiteralPath $resolvedTemp -Recurse -Force }
}
