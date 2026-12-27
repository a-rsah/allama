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
    Get-Item (Join-Path $sourceRoot 'tools/new-portable-release.ps1')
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
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('allama-contract-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
try {
    $archivePath = Join-Path $testRoot 'portable.zip'
    & (Join-Path $sourceRoot 'tools/new-portable-release.ps1') -ProjectRoot $sourceRoot -OutputPath $archivePath
    $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
    try { $entries = @($archive.Entries | ForEach-Object { $_.FullName.Replace('\','/') }) }
    finally { $archive.Dispose() }

    Assert-True ($entries -contains 'start.cmd') 'Allama is at ZIP root'
    Assert-True ($entries -contains 'app/start-allama.ps1') 'Application entrypoint is packaged'
    Assert-True ($entries -contains 'app/lib/allama-state.psm1') 'State module is packaged'
    Assert-True ($entries -contains 'app/lib/allama-download.psm1') 'Shared custom download progress module is packaged'
    Assert-True ($entries -contains 'app/lib/allama-ui.psm1') 'UI contract reader is packaged'
    Assert-True ($entries -contains 'app/lib/allama-process-output.psm1') 'Server output reader is packaged'
    Assert-True ($entries -contains 'app/lib/allama-server-console.psm1') 'Server log parser and console presenter are packaged'
    Assert-True ($entries -contains 'app/ui/allama-ui-contract.js') 'Shared UI contract is packaged'
    Assert-True ($entries -contains 'app/actions/models/update-model-server-settings.ps1') 'Server settings editor is packaged'
    $startModelSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'app\actions\models\start-model.ps1') -Encoding UTF8 -Raw
    Assert-True ($startModelSource.Contains('Clear-Host') -and $startModelSource.Contains('Write-AllamaUiSection -Contract $UiContract -Title $UiContract.screens.serverConsole.title') -and $startModelSource -notmatch '\+-- ЗАПУСК МОДЕЛИ') 'Model launch clears the previous screen and uses the shared section renderer without corner glyphs'
    Assert-True ($entries -contains 'app/actions/updates/check-app-updates.ps1') 'Application update checker is packaged'
    Assert-True ($entries -contains 'app/actions/updates/install-app-update.ps1') 'One-click application updater is packaged'
    $updateSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'app\actions\updates\install-app-update.ps1') -Encoding UTF8 -Raw
    Assert-True ($updateSource.Contains('Save-AllamaDownload') -and $updateSource.Contains("Write-AllamaInlineProgress -Action 'Распаковка'")) 'Updater uses custom download and extraction progress'
    Assert-True ($updateSource -notmatch '\bInvoke-WebRequest\b|\bWrite-Progress\b') 'Updater does not invoke PowerShell default progress UI'
    Assert-True ($entries -contains 'connectors/opencode/connector.json') 'Connector manifest is packaged'
    $forbiddenEntries = @($entries | Where-Object { $_ -match '(^|/)(README\.md|docs|tests|data|\.git)(/|$)|^(engines|models)(/|$)|\.gguf($|\.)' })
    Assert-True ($forbiddenEntries.Count -eq 0) 'Checkout docs, tests, and root data, engine, and model folders are excluded'
    $unexpectedEntries = @($entries | Where-Object { $_ -notmatch '^(start\.cmd|app/|connectors/)' })
    Assert-True ($unexpectedEntries.Count -eq 0) 'Archive has no enclosing directory or unrelated files'

    $hash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $sidecar = Get-Content -LiteralPath "$archivePath.sha256" -Raw -Encoding UTF8
    Assert-True ($sidecar.StartsWith($hash)) 'SHA-256 sidecar matches the archive'
    $validatedPayloadPath = Join-Path $testRoot 'validated update payload'
    $validatedUpdateEntries = & (Join-Path $sourceRoot 'app\actions\updates\install-app-update.ps1') -ProjectRoot $sourceRoot -ArchivePath $archivePath -DestinationPath $validatedPayloadPath -ValidateArchiveOnly
    Assert-True ([int]$validatedUpdateEntries -gt 0) 'Application updater accepts the generated flat portable archive'
    Assert-True (Test-Path -LiteralPath (Join-Path $validatedPayloadPath 'app\actions\updates\install-app-update.ps1') -PathType Leaf) 'Application updater extracts validated release entries into app-local staging'
    $unsafeArchivePath = Join-Path $testRoot 'unsafe-update.zip'
    $unsafeArchive = [IO.Compression.ZipFile]::Open($unsafeArchivePath,[IO.Compression.ZipArchiveMode]::Create)
    try { [void]$unsafeArchive.CreateEntry('../escape.txt') } finally { $unsafeArchive.Dispose() }
    Assert-Throws { & (Join-Path $sourceRoot 'app\actions\updates\install-app-update.ps1') -ProjectRoot $sourceRoot -ArchivePath $unsafeArchivePath -ValidateArchiveOnly } 'Application updater rejects archive path traversal'

    $updateTargetRoot = Join-Path $testRoot 'update target with spaces'
    $updatePayload = Join-Path $updateTargetRoot 'data\staging\app-update-1.1.0\payload'
    New-Item -ItemType Directory -Path (Join-Path $updatePayload 'app') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $updateTargetRoot 'data') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $updateTargetRoot 'app') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $updateTargetRoot 'engines\cpu') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $updateTargetRoot 'start.cmd'),'old launcher',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $updateTargetRoot 'app\start-allama.ps1'),'old app',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $updateTargetRoot 'data\registry.json'),'user registry',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $updateTargetRoot 'engines\cpu\llama-server.exe'),'engine',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $updatePayload 'start.cmd'),'new launcher',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $updatePayload 'app\start-allama.ps1'),'new app',[Text.UTF8Encoding]::new($false))
    & (Join-Path $sourceRoot 'app\actions\updates\install-app-update.ps1') -ProjectRoot $updateTargetRoot -ApplyStagedUpdate -PayloadRoot $updatePayload -Version '1.1.0' -SkipRestart
    Assert-Equal (Get-Content -LiteralPath (Join-Path $updateTargetRoot 'start.cmd') -Raw) 'new launcher' 'Application updater replaces portable launcher files'
    Assert-Equal (Get-Content -LiteralPath (Join-Path $updateTargetRoot 'data\registry.json') -Raw) 'user registry' 'Application updater preserves the user registry'
    Assert-Equal (Get-Content -LiteralPath (Join-Path $updateTargetRoot 'engines\cpu\llama-server.exe') -Raw) 'engine' 'Application updater leaves installed engine builds untouched'
    $updateBackup = Get-ChildItem -LiteralPath (Join-Path $updateTargetRoot 'data\backups\app-updates') -Directory | Select-Object -First 1
    Assert-True (Test-Path -LiteralPath (Join-Path $updateBackup.FullName 'registry.json')) 'Application updater backs up the registry before replacing runtime files'
    Assert-Equal (Get-Content -LiteralPath (Join-Path $updateBackup.FullName 'files\app\start-allama.ps1') -Raw) 'old app' 'Application updater backs up replaced runtime files'

    $portableRoot = Join-Path $testRoot 'extracted app with spaces'
    [IO.Compression.ZipFile]::ExtractToDirectory($archivePath,$portableRoot)
    Import-Module (Join-Path $portableRoot 'app\lib\allama-state.psm1') -Force
    Import-Module (Join-Path $portableRoot 'app\lib\allama-ui.psm1') -Force
    $uiContract = Get-AllamaUiContract -ProjectRoot $portableRoot
    Assert-Equal $uiContract.version '1.3.2' 'Application version comes from the shared UI contract'
    Assert-Equal $uiContract.screens.models.title 'МОДЕЛИ' 'Shared UI contract defines screen headings'
    Assert-Equal $uiContract.screens.installedBuild.parentScreen 'installed' 'Installed build actions are nested below the installed build list'
    Assert-Equal $uiContract.actions.updateEngineBuild 'Обновить сборку' 'Shared UI contract defines per-build update action'
    Assert-Equal $uiContract.actions.activateEngineBuild 'Сделать активной' 'Shared UI contract defines per-build activation action'
    Assert-True (-not $uiContract.actions.PSObject.Properties['selectActiveEngine']) 'Legacy bulk selection action is removed from the installed build list'
    Assert-Equal $uiContract.layout.detailLabelWidth 10 'Shared UI contract aligns detail labels'
    Assert-Equal $uiContract.layout.promptMarker '>' 'Shared UI contract defines the prompt marker'
    Assert-Equal $uiContract.progress.filledCharacter '#' 'Shared UI contract defines the filled progress character'
    Assert-Equal $uiContract.progress.preferredBarWidth 20 'Shared UI contract defines the standard progress bar width'
    Assert-Equal $uiContract.listStates.available.label 'доступна' 'Shared UI contract defines list state labels'
    Assert-Equal $uiContract.homeStatusStates.modelsEmpty 'warn' 'An empty model registry is an attention state on the home screen'
    Assert-Equal $uiContract.homeStatusStates.connectorsPending 'warn' 'Pending connector sync is an attention state on the home screen'
    Assert-Equal (Format-AllamaUiText 'Модели пока нет.') 'Модели пока нет' 'Shared text formatter removes terminal full stops'
    Assert-Equal $uiContract.actions.addModel 'Добавить модель' 'Shared UI contract defines common screen actions'
    $terminalUiSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'app\lib\allama-ui.psm1') -Encoding UTF8 -Raw
    Assert-True ($terminalUiSource.Contains('if ($Selectable)') -and $terminalUiSource.Contains("[string]`$Contract.layout.promptMarker + ' '")) 'Selectable list rows use the shared prompt marker while informational rows do not'
    Assert-Equal $uiContract.actions.manageEngineBuilds 'Движок' 'Shared UI contract uses the concise engine menu label'
    Assert-Equal $uiContract.actions.manageIntegrations 'Интеграции' 'Home menu uses the label for the integrations screen'
    Assert-Equal $uiContract.actions.repairOpenCodeProvider 'Восстановить интеграцию OpenCode' 'Shared UI contract defines the connector-specific repair action'
    $startSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'app\start-allama.ps1') -Encoding UTF8 -Raw
    Assert-True ($startSource.Contains('$UiContract.homeStatusStates.modelsEmpty') -and $startSource.Contains('$UiContract.homeStatusStates.connectorsPending')) 'Runtime home summary uses semantic status mappings from the shared UI contract'
    Assert-True ($startSource -notmatch "Write-UiDetail -Label 'API alias'.*models\[\$i\]") 'Model list omits API alias and port details'
    Assert-True ($startSource -notmatch 'if \(\$models\.Count -gt 0\) \{ Write-Host' ) 'Model list rows lead directly into Back without an inserted blank row'
    Assert-True ($startSource.Contains('function Show-InstalledEngineBuild') -and $startSource.Contains('Show-InstalledEngineBuild -VariantId')) 'Runtime opens a per-build action screen from the installed list'
    Assert-True ($startSource.Contains('$UiContract.actions.updateInstalledEngines') -and $startSource.Contains('$UiContract.actions.updateEngineBuild') -and $startSource.Contains('$UiContract.actions.activateEngineBuild') -and $startSource.Contains('($i + 2)')) 'Runtime keeps bulk update at [1] and selectable build rows starting at [2]'
    $runtimeStatusFiles = @(Get-ChildItem -LiteralPath (Join-Path $sourceRoot 'app') -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1') }) + @(Get-ChildItem -LiteralPath (Join-Path $sourceRoot 'connectors') -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1') })
    foreach ($runtimeStatusFile in $runtimeStatusFiles) {
        $runtimeStatusSource = Get-Content -LiteralPath $runtimeStatusFile.FullName -Encoding UTF8 -Raw
        Assert-True ($runtimeStatusSource -notmatch '\[(?:ok|!|i|x)\]') ("Runtime status symbols are centralized in the UI contract: {0}" -f $runtimeStatusFile.Name)
    }
    $startupCheckStart = $startSource.IndexOf('$startupRegistry = Get-Registry')
    $startupCheckEnd = $startSource.IndexOf('while ($true)',[Math]::Max(0,$startupCheckStart),[StringComparison]::Ordinal)
    Assert-True ($startupCheckStart -ge 0 -and $startupCheckEnd -gt $startupCheckStart) 'Automatic update check is part of startup before the home loop'
    $startupCheckBlock = $startSource.Substring($startupCheckStart,$startupCheckEnd - $startupCheckStart)
    Assert-True ($startupCheckBlock.Contains("Name 'autoCheckUpdates'")) 'Startup update checking respects the automatic check preference'
    Assert-True ($startupCheckBlock.Contains('check-app-updates.ps1') -and $startupCheckBlock.Contains('-ForceCheck)')) 'Startup always performs a fresh automatic check when enabled'
    Assert-True ($startSource.Contains('Start-Sleep -Seconds 600')) 'Background update checker waits ten minutes between checks while the application is open'
    Assert-True ($startSource.Contains("Start-Job -Name 'Allama-AppUpdateCheck'")) 'Periodic update checks run independently of interactive menu input'
    Assert-True ($startSource.Contains('Stop-Job -Job $updateCheckJob')) 'Periodic update checker is stopped when the application exits'
    Assert-True ($startSource.Contains('Get-ConnectorStates -Registry $registry')) 'Home and integrations screens read connector state through the generic connector list'
    Assert-True ($startSource -notmatch "connectors\.PSObject\.Properties\['opencode'\]") 'Home and integrations screens do not hardcode a single connector registry entry'
    Assert-Equal $uiContract.actions.manageAppUpdates 'Обновление' 'Shared UI contract defines application update settings'
    Assert-Equal $uiContract.actions.installAppUpdate 'Скачать и установить обновление' 'Shared UI contract defines the in-app update action'
    Assert-Equal $uiContract.screens.updates.navigationLabel $uiContract.actions.manageAppUpdates 'Preview uses the actual update menu label'
    Assert-Equal $uiContract.screens.serverConsole.navigationLabel 'Консоль модели' 'Preview includes the real model startup console'
    Assert-Equal $uiContract.screens.serverSettings.navigationLabel $uiContract.actions.serverSettings 'Preview navigation includes server settings'
    Assert-Equal $uiContract.screens.profileSettings.navigationLabel $uiContract.actions.editProfile 'Preview navigation includes profile editing'
    Assert-True (-not $uiContract.screens.PSObject.Properties['modelSelection']) 'Preview omits the unreachable legacy model-selection screen'
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$uiContract.screens.engineVariants.navigationLabel)) 'Preview navigation includes engine variant selection'
    Assert-Equal $uiContract.screens.models.navigationLabel $uiContract.actions.modelsAndProfiles 'Preview uses the actual models menu label'
    Assert-Equal $uiContract.screens.engine.navigationLabel $uiContract.actions.manageEngineBuilds 'Preview uses the actual engine menu label'
    Assert-Equal $uiContract.screens.downloadProgress.navigationLabel 'Прогресс скачивания' 'Preview includes the shared download progress component'
    Assert-Equal (@($uiContract.screens.downloadProgress.parentScreens) -join ',') 'engine,updates' 'Preview shows shared download progress under both callers'
    Assert-Equal $uiContract.notices.updateAvailable.marker $uiContract.statuses.info.marker 'Update notice uses the shared info symbol'
    Assert-Equal $uiContract.notices.updateAvailable.tone 'muted' 'Shared UI contract defines the update notice tone'
    Assert-Equal $uiContract.statuses.ok.marker '✓' 'Shared UI contract uses a checkmark for success'
    Assert-Equal $uiContract.statuses.warn.marker '⚠' 'Shared UI contract uses a warning symbol instead of a text label'
    Assert-Equal $uiContract.statuses.warn.tone 'warning' 'Shared UI contract defines the warning status tone'
    Assert-Equal $uiContract.statuses.info.marker '●' 'Shared UI contract uses a symbol for informational status'
    Assert-Equal $uiContract.statuses.error.marker '×' 'Shared UI contract defines the error symbol'
    Assert-True ([string]$uiContract.notices.updateAvailable.template -match '\{version\}') 'Shared UI contract defines the version placeholder for update notices'
    $previewFixtures = Get-Content -LiteralPath (Join-Path $sourceRoot 'tests\fixtures\ui-scenarios.js') -Encoding UTF8 -Raw
    Assert-True ($previewFixtures.Contains('fresh: {') -and $previewFixtures -match "updateAvailable:\s*'\d+\.\d+\.\d+'") 'First-run preview scenario includes a sample update notice'
    Assert-True ($previewFixtures.Contains('window.allamaServerConsolePreview')) 'Model console design preview uses dedicated sample events'
    Assert-True ($previewFixtures.Contains("serverWebUiState: 'available'") -and $previewFixtures.Contains("serverWebUiState: 'missing'") ) 'Model console preview includes available and missing web UI states'
    Assert-Equal (Get-AllamaUiSeparator -Contract $uiContract) ('  ' + ('-' * 60)) 'Shared layout tokens determine separator width and indentation'
    Assert-True (Test-Path -LiteralPath (Join-Path $sourceRoot 'tests\fixtures\ui-scenarios.js') -PathType Leaf) 'Preview scenarios are kept in test fixtures'
    Assert-True (Test-Path -LiteralPath (Join-Path $sourceRoot 'docs\ui-preview\ui-renderer.js') -PathType Leaf) 'Preview uses its shared design-system renderer'
    $previewRendererSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'docs\ui-preview\ui-renderer.js') -Encoding UTF8 -Raw
    Assert-True ($previewRendererSource.Contains('menuItem(contract, key, label') -and $previewRendererSource.Contains('contract.layout.promptMarker') -and $previewRendererSource.Contains('listItem(contract, index, label, stateName, selectable = false)') -and $previewRendererSource.Contains('detail(contract, label, value)') -and $previewRendererSource.Contains('progressBar(contract, action, name, fraction, detail)')) 'Preview implements the shared menu, list, detail, and progress components'
    $previewSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'docs\ui-preview\preview.js') -Encoding UTF8 -Raw
    Assert-True ($previewSource.Contains('contract.homeStatusStates.modelsEmpty') -and $previewSource.Contains('contract.homeStatusStates.connectorsPending')) 'Preview home summary uses semantic status mappings from the shared UI contract'
    Assert-True ($previewSource.Contains("screen === 'installedBuild'") -and $previewSource.Contains('contract.actions.updateEngineBuild') -and $previewSource.Contains('contract.actions.activateEngineBuild')) 'Preview includes the nested installed build action screen'
    Assert-True ($previewSource -notmatch "if \(fixture\.models\.length\) rows\.push\(''\)") 'Model preview rows lead directly into Back without an inserted blank row'
    Assert-True ($previewSource.Contains('contract.actions.installAppUpdate')) 'Update preview exposes the in-app installation action'
    Assert-True ($previewSource.Contains('contract.screens.serverConsole.title') -and $previewSource.Contains("uiRenderer.detail(contract, 'Веб-чат', webUiLine)") -and $previewSource.Contains('uiRenderer.progressBar(')) 'Preview uses the shared launch title, web UI detail, and progress renderer'
    Assert-True ($previewSource -notmatch 'fixture\.catalog\}\s*·\s*build\s*\$\{fixture\.buildTag\}') 'Engine variant preview does not repeat the binary build tag'
    $downloadSource = Get-Content -LiteralPath (Join-Path $sourceRoot 'app\lib\allama-download.psm1') -Encoding UTF8 -Raw
    Assert-True ($downloadSource.Contains('$script:AllamaUiContract.progress') -and -not $downloadSource.Contains('[ConsoleColor]::Cyan') -and -not $downloadSource.Contains("'#' *")) 'Terminal progress reads bar characters and tone from the shared UI contract'
    $paths = Initialize-AllamaState -ProjectRoot $portableRoot
    $portablePrefix = [IO.Path]::GetFullPath($portableRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    Assert-True ([IO.Path]::GetFullPath($paths.Registry).StartsWith($portablePrefix,[StringComparison]::OrdinalIgnoreCase)) 'Registry is beside the extracted application'
    Assert-True (Test-Path -LiteralPath $paths.Staging -PathType Container) 'Engine staging is created inside the application'
    Assert-True (Test-Path -LiteralPath $paths.Engines -PathType Container) 'Engine directory is created inside the application'

    $registry = Read-AllamaRegistry -Paths $paths
    Assert-Equal $registry.schemaVersion 2 'Fresh registry uses schema version 2'
    Assert-Equal $registry.preferences.defaultOutputLimit 8192 'Fresh registry has the default output limit'
    Assert-Equal $registry.preferences.defaultReasoning 'auto' 'Fresh registry has automatic reasoning by default'
    Assert-Equal $registry.preferences.autoCheckUpdates $true 'Fresh registry enables automatic application update checks'
    $formattedFixture = ConvertTo-AllamaJson -Value ([pscustomobject]@{ top = [pscustomobject]@{ inner = 1 } })
    $expectedFormattedFixture = @('{','  "top": {','    "inner": 1','  }','}') -join "`n"
    Assert-Equal $formattedFixture $expectedFormattedFixture 'JSON formatter uses stable two-space indentation in both PowerShell versions'
    $escapedFixture = ConvertTo-AllamaJson -Value ([pscustomobject]@{ text = 'quote " and slash \ plus } ]'; empty = @() })
    $null = $escapedFixture | ConvertFrom-Json -ErrorAction Stop
    Assert-True ($escapedFixture.Contains('  "empty": []')) 'JSON formatter keeps empty arrays compact'
    Assert-True ($escapedFixture.Contains('quote \" and slash \\ plus } ]')) 'JSON formatter preserves braces and escapes inside strings'
    [IO.File]::WriteAllText($paths.Registry,(ConvertTo-Json -InputObject $registry -Depth 100),[Text.UTF8Encoding]::new($false))
    $null = Initialize-AllamaState -ProjectRoot $portableRoot
    $normalizedRegistryJson = Get-Content -LiteralPath $paths.Registry -Encoding UTF8 -Raw
    Assert-True ($normalizedRegistryJson.Contains("`n  `"schemaVersion`": 2,")) 'Existing registry is normalized to two-space JSON formatting'
    Assert-True (-not $normalizedRegistryJson.Contains('"schemaVersion":  1')) 'Registry JSON has no spaced value alignment'

    $mockRegistry = Read-AllamaRegistry -Paths $paths
    $mockRegistry.preferences.updateCheckCheckedAt = ([DateTimeOffset]::UtcNow.AddMinutes(-9)).ToString('o')
    $mockRegistry.preferences.updateCheckLastError = $null
    $mockRegistry.preferences.updateAvailableVersion = $null
    $mockRegistry.preferences.updateReleaseUrl = $null
    Write-AllamaRegistry -Paths $paths -Registry $mockRegistry
    $global:updateCheckMockCalls = 0
    function global:Invoke-RestMethod {
        [CmdletBinding()]
        param([string]$Uri,[string]$Method,[hashtable]$Headers,[int]$TimeoutSec)
        $global:updateCheckMockCalls++
        return [pscustomobject]@{ draft = $false; prerelease = $false; tag_name = 'v1.4.0'; html_url = 'https://github.com/a-rsah/allama/releases/tag/v1.4.0' }
    }
    try {
        $recentCheck = & (Join-Path $portableRoot 'app\actions\updates\check-app-updates.ps1') -ProjectRoot $portableRoot
        Assert-True $recentCheck.Cached 'Automatic update checker reuses a result younger than 10 minutes'
        Assert-Equal $global:updateCheckMockCalls 0 'Update checker makes no network request inside the 10-minute window'
        $mockRegistry = Read-AllamaRegistry -Paths $paths
        $mockRegistry.preferences.updateCheckCheckedAt = ([DateTimeOffset]::UtcNow.AddMinutes(-11)).ToString('o')
        Write-AllamaRegistry -Paths $paths -Registry $mockRegistry
        $expiredCheck = & (Join-Path $portableRoot 'app\actions\updates\check-app-updates.ps1') -ProjectRoot $portableRoot
        Assert-Equal $global:updateCheckMockCalls 1 'Automatic update check reaches GitHub after 10 minutes'
        Assert-Equal $expiredCheck.Status 'available' 'Update checker reports a mocked newer stable release'
        $forcedCheck = & (Join-Path $portableRoot 'app\actions\updates\check-app-updates.ps1') -ProjectRoot $portableRoot -ForceCheck
        Assert-Equal $global:updateCheckMockCalls 2 'Manual forced update check bypasses the 10-minute cache'
    } finally { Remove-Item Function:\global:Invoke-RestMethod -ErrorAction SilentlyContinue }

    $nativeEcho = Invoke-AllamaExecutable -FilePath $env:ComSpec -Arguments @('/c','echo contract')
    Assert-Equal $nativeEcho.ExitCode 0 'Native executable helper returns a successful exit code'
    Assert-True ($nativeEcho.Output -contains 'contract') 'Native executable helper captures stdout'
    $nativeFailure = Invoke-AllamaExecutable -FilePath $env:ComSpec -Arguments @('/c','exit 7')
    Assert-Equal $nativeFailure.ExitCode 7 'Native executable helper preserves a failure exit code'

    Import-Module (Join-Path $portableRoot 'app\lib\allama-process-output.psm1') -Force
    $outputFixturePath = Join-Path $testRoot 'server-output-fixture.ps1'
    $outputFixture = @(
        'for ($index = 0; $index -lt 500; $index++) {',
        '    [Console]::Out.WriteLine("I srv stdout-fixture-$index")',
        '    [Console]::Error.WriteLine("W srv stderr-fixture-$index")',
        '}',
        '[Console]::Out.WriteLine("I srv fixture-info")',
        '[Console]::Error.WriteLine("W srv fixture-warning")',
        '[Console]::Error.WriteLine("E srv fixture-error")',
        '[Console]::Out.Flush()',
        '[Console]::Error.Flush()'
    ) -join "`n"
    [IO.File]::WriteAllText($outputFixturePath,$outputFixture,[Text.UTF8Encoding]::new($true))
    $hostExecutable = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $outputStartInfo = New-Object Diagnostics.ProcessStartInfo
    $outputStartInfo.FileName = $hostExecutable
    $outputStartInfo.Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $outputFixturePath + '"'
    $outputStartInfo.UseShellExecute = $false
    $outputStartInfo.CreateNoWindow = $true
    $outputStartInfo.RedirectStandardOutput = $true
    $outputStartInfo.RedirectStandardError = $true
    $outputProcess = New-Object Diagnostics.Process
    $outputProcess.StartInfo = $outputStartInfo
    $outputRecords = New-Object 'System.Collections.Generic.List[object]'
    try {
        Assert-True $outputProcess.Start() 'Synthetic engine output process starts'
        $outputStreams = New-AllamaProcessOutputStreams -Process $outputProcess
        $outputDeadline = [DateTime]::UtcNow.AddSeconds(30)
        while (-not $outputProcess.HasExited -or @($outputStreams | Where-Object { -not $_.Eof }).Count -gt 0) {
            foreach ($record in @(Read-AllamaProcessOutput -Streams $outputStreams)) { $outputRecords.Add($record) }
            if ([DateTime]::UtcNow -gt $outputDeadline) { throw 'Synthetic engine output process timed out while both pipes were being read.' }
            if (-not $outputProcess.HasExited -or @($outputStreams | Where-Object { -not $_.Eof }).Count -gt 0) { Start-Sleep -Milliseconds 1 }
        }
        Assert-Equal $outputProcess.ExitCode 0 'Synthetic engine output process exits successfully'
    } finally {
        if ($outputProcess -and -not $outputProcess.HasExited) { $outputProcess.Kill(); $outputProcess.WaitForExit() }
        if ($outputProcess) { $outputProcess.Dispose() }
    }
    Assert-Equal $outputRecords.Count 1003 'Output reader drains both streams without dropping lines or blocking on full pipes'
    Assert-Equal @($outputRecords | Where-Object { $_.Stream -ceq 'stdout' }).Count 501 'Output reader captures stdout lines'
    Assert-Equal @($outputRecords | Where-Object { $_.Stream -ceq 'stderr' }).Count 502 'Output reader captures stderr lines'
    $infoRecord = @($outputRecords | Where-Object { $_.Text -ceq 'I srv fixture-info' })[0]
    $warningRecord = @($outputRecords | Where-Object { $_.Text -ceq 'W srv fixture-warning' })[0]
    $errorRecord = @($outputRecords | Where-Object { $_.Text -ceq 'E srv fixture-error' })[0]
    Assert-Equal $infoRecord.Text 'I srv fixture-info' 'Process output reader preserves original stdout text'
    Assert-Equal $warningRecord.Text 'W srv fixture-warning' 'Process output reader preserves original warning text'
    Assert-Equal $errorRecord.Text 'E srv fixture-error' 'Process output reader preserves original error text'
    Assert-Equal $errorRecord.Stream 'stderr' 'Output records preserve their source stream'

    Import-Module (Join-Path $portableRoot 'app\lib\allama-server-console.psm1') -Force
    $consoleState = New-AllamaServerConsoleState
    $infoLog = ConvertFrom-AllamaServerLogRecord -Record ([pscustomobject]@{ Stream = 'stdout'; Text = '0.00.123.578 I slot print_timing: n_gen = 100, tg = 15.84 t/s' })
    Assert-Equal $infoLog.Kind 'info' 'Server log parser recognizes structured info records'
    Assert-Equal $infoLog.Component 'slot' 'Server log parser preserves the component name'
    $securityEvent = @(Add-AllamaServerLogRecord -State $consoleState -Record ([pscustomobject]@{ Stream = 'stderr'; Text = '0.00.124.273 W srv server_setup: security: no API key is set and CORS allows all origins' }))
    Assert-Equal $securityEvent.Count 1 'Server log parser emits a server warning'
    Assert-Equal $securityEvent[0].Status 'warn' 'Server warning references the shared warning status'
    Assert-Equal $securityEvent[0].Text 'API-ключ не задан · CORS открыт для всех источников' 'Known server security warning is localized and compacted'
    Assert-True (-not $securityEvent[0].Text.Contains('github.com')) 'Known server warning omits raw upstream help URL noise'
    $warningStatus = $uiContract.statuses.PSObject.Properties[[string]$securityEvent[0].Status].Value
    Assert-Equal $warningStatus.marker '⚠' 'Model console warning resolves to the shared warning icon'
    $renderedWarning = @(Write-AllamaServerConsoleEvent -State $consoleState -Contract $uiContract -Event $securityEvent[0] 6>&1)
    Assert-True ([string]$renderedWarning[0].MessageData -match '⚠ API-ключ не задан') 'Terminal presenter renders the shared warning symbol and localized message together'
    $errorEvent = @(Add-AllamaServerLogRecord -State $consoleState -Record ([pscustomobject]@{ Stream = 'stderr'; Text = '0.01.124.273 E srv server: failed to load model' }))
    Assert-Equal $errorEvent[0].Status 'error' 'Server error references the shared error status'
    $tokenizerEvents = @()
    foreach ($warningLine in @(
        '0.00.916.819 W load: control-looking token:     50 ''<|tool_response>'' was not control-type; this is probably a bug in the model. its type will be overridden',
        '0.00.916.820 W load: control-looking token:    212 ''</s>'' was not control-type; this is probably a bug in the model. its type will be overridden',
        '0.00.946.872 W load: ''</s>'' is a normal token here, removing it from EOG list'
    )) {
        $tokenizerEvents += @(Add-AllamaServerLogRecord -State $consoleState -Record ([pscustomobject]@{ Stream = 'stderr'; Text = $warningLine }))
    }
    Assert-Equal @($tokenizerEvents).Count 0 'Known tokenizer compatibility warnings stay out of the model console'
    $slotBaseTime = [DateTime]::UtcNow
    $slotStart = ConvertFrom-Json '[{"id":0,"id_task":11,"is_processing":true,"n_prompt_tokens":100,"n_prompt_tokens_processed":100,"n_prompt_tokens_cache":0,"next_token":[{"n_decoded":0}]}]'
    $slotProgress = ConvertFrom-Json '[{"id":0,"id_task":11,"is_processing":true,"n_prompt_tokens":100,"n_prompt_tokens_processed":100,"n_prompt_tokens_cache":0,"next_token":[{"n_decoded":10}]}]'
    $slotProgressLater = ConvertFrom-Json '[{"id":0,"id_task":11,"is_processing":true,"n_prompt_tokens":100,"n_prompt_tokens_processed":100,"n_prompt_tokens_cache":0,"next_token":[{"n_decoded":30}]}]'
    $slotProgressSmoothed = ConvertFrom-Json '[{"id":0,"id_task":11,"is_processing":true,"n_prompt_tokens":100,"n_prompt_tokens_processed":100,"n_prompt_tokens_cache":0,"next_token":[{"n_decoded":40}]}]'
    $slotFinished = ConvertFrom-Json '[{"id":0,"id_task":11,"is_processing":false,"n_prompt_tokens":100,"n_prompt_tokens_processed":100,"n_prompt_tokens_cache":0,"next_token":[{"n_decoded":41}]}]'
    $slotEvents = @(Update-AllamaServerConsoleSlots -State $consoleState -Slots $slotStart -Now $slotBaseTime)
    Assert-Equal $slotEvents[0].Kind 'progress' 'Slot snapshot renders one progress event'
    Assert-True ($slotEvents[0].Text.Contains('обработка входа')) 'Slot snapshot identifies prompt processing'
    $slotEvents = @(Update-AllamaServerConsoleSlots -State $consoleState -Slots $slotProgress -Now $slotBaseTime.AddSeconds(1))
    Assert-True ($slotEvents[0].Text.Contains('10 ток.') -and -not $slotEvents[0].Text.Contains('ток/с')) 'Slot progress avoids presenting a short initial sample as a stable speed'
    $slotEvents = @(Update-AllamaServerConsoleSlots -State $consoleState -Slots $slotProgressLater -Now $slotBaseTime.AddSeconds(2))
    Assert-True ($slotEvents[0].Text.Contains('30 ток.') -and $slotEvents[0].Text.Contains('сред. 20 ток/с')) 'Slot progress calculates average throughput over the whole generation interval'
    $slotEvents = @(Update-AllamaServerConsoleSlots -State $consoleState -Slots $slotProgressSmoothed -Now $slotBaseTime.AddSeconds(3))
    Assert-True $slotEvents[0].Text.Contains('сред. 15 ток/с') 'Slot throughput remains cumulative instead of jumping to the last polling interval'
    $slotEvents = @(Update-AllamaServerConsoleSlots -State $consoleState -Slots $slotFinished -Now $slotBaseTime.AddSeconds(4))
    Assert-Equal $slotEvents[0].Status 'ok' 'Completed slot renders a completion summary through shared status tokens'
    Assert-True ($slotEvents[0].Text.Contains('ответ 41 ток.') -and $slotEvents[0].Text.Contains('сред. 15 ток/с')) 'Completion summary uses the final decoded-token count and average rate'
    $modernSlot = ConvertFrom-Json '[{"id":1,"id_task":12,"is_processing":true,"n_decoded":23}]'
    $modernSnapshot = @(ConvertFrom-AllamaServerSlots -Slots $modernSlot)
    Assert-Equal $modernSnapshot[0].GeneratedTokens 23 'Slot parser accepts the documented top-level n_decoded field'
    Assert-True (Test-AllamaServerWebUiResponse -StatusCode 200 -ContentType 'text/html; charset=utf-8') 'Web UI detection recognizes an HTML root page'
    Assert-True (-not (Test-AllamaServerWebUiResponse -StatusCode 404 -ContentType 'application/json')) 'Web UI detection does not treat the API root 404 as a browser page'
    $unreachableWebUi = Get-AllamaServerWebUiStatus -Uri ([uri]'http://127.0.0.1:1/') -TimeoutMilliseconds 500
    Assert-Equal $unreachableWebUi.State 'unknown' 'Web UI probe failure is distinct from a missing web UI'

    Assert-Throws { Assert-AllamaRegistry -Registry ([pscustomobject]@{ schemaVersion = 0 }) } 'Unsupported registry schema is rejected without migration'
    $previousSchema = ConvertFrom-Json (ConvertTo-AllamaJson -Value $registry)
    $previousSchema.schemaVersion = 1
    Assert-Throws { Assert-AllamaRegistry -Registry $previousSchema } 'Previous schema version is rejected without migration'
    $olderPreferences = ConvertFrom-Json (ConvertTo-AllamaJson -Value $registry)
    $olderPreferences.preferences.PSObject.Properties.Remove('autoCheckUpdates')
    $olderPreferences.preferences.PSObject.Properties.Remove('updateCheckCheckedAt')
    $olderPreferences.preferences.PSObject.Properties.Remove('updateAvailableVersion')
    $olderPreferences.preferences.PSObject.Properties.Remove('updateReleaseUrl')
    Assert-AllamaRegistry -Registry $olderPreferences
    $badSelection = ConvertFrom-Json (ConvertTo-Json $registry -Depth 100)
    $badSelection.engineBuilds.selectedVariantId = 'win-x64-cpu'
    Assert-Throws { Assert-AllamaRegistry -Registry $badSelection } 'A selected but uninstalled engine is rejected'
    foreach ($unsafePath in @('..','other-build','..\outside')) {
        $badBuild = ConvertFrom-Json (ConvertTo-AllamaJson -Value $registry)
        $badBuild.engineBuilds.installed = @([pscustomobject]@{ variantId = 'win-x64-cpu'; relativePath = $unsafePath })
        Assert-Throws { Assert-AllamaRegistry -Registry $badBuild } "Installed engine path '$unsafePath' cannot escape or redirect the variant directory"
    }

    Import-Module (Join-Path $portableRoot 'app\lib\allama-engine-catalog.psm1') -Force
    $engineModule = Get-Module allama-engine-catalog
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
    [IO.File]::WriteAllBytes((Join-Path $fixtureRoot 'broken-00001-of-00002.gguf'),[byte[]](0x47,0x47,0x55,0x46))
    [IO.File]::WriteAllBytes((Join-Path $fixtureRoot 'broken-00002-of-00002.gguf'),[byte[]](0x00,0x01,0x02,0x03))
    Assert-Throws { Get-GGUFSegmentSet -SourcePath (Join-Path $fixtureRoot 'broken-00001-of-00002.gguf') } 'A split GGUF with an invalid later segment is rejected'

    $registry.connectors.opencode.enabled = $false
    Write-AllamaRegistry -Paths $paths -Registry $registry
    $modelPath = Join-Path $fixtureRoot 'single-model.gguf'
    [IO.File]::WriteAllBytes($modelPath,[byte[]](0x47,0x47,0x55,0x46,0x01,0x02))
    & (Join-Path $portableRoot 'app\actions\models\register-model.ps1') -ProjectRoot $portableRoot -SourcePath $modelPath -Family 'Contract' -ParameterCount '7B' -Quantization 'Q4_K_M'
    $registry = Read-AllamaRegistry -Paths $paths
    $model = @($registry.models | Where-Object { $_.family -ceq 'Contract' }) | Select-Object -First 1
    Assert-True ($null -ne $model) 'Registration stores a model profile'
    Assert-Equal $model.id 'contract-7b-q4_k_m' 'New model ID is readable and based on model details'
    Assert-Equal $model.files[0] ([IO.Path]::GetFullPath($modelPath)) 'Registration stores the external absolute GGUF path'
    Assert-Equal $model.serverOptions.gpuLayers 'auto' 'New profiles use automatic GPU layer selection by default'
    Assert-True $model.serverOptions.kvOffload 'KV offload is enabled by default'
    Assert-Equal $model.serverOptions.cacheTypeK 'q8_0' 'K cache defaults to q8_0'
    Assert-Equal $model.serverOptions.cacheTypeV 'q8_0' 'V cache defaults to q8_0'
    Assert-True $model.serverOptions.fit 'Automatic fit is enabled by default'
    Assert-True (-not $model.serverOptions.metrics) 'Metrics are opt-in by default'
    Assert-Equal $model.serverOptions.parallel 1 'Parallel slots default to one'
    $profileWithoutOptions = ConvertFrom-Json (ConvertTo-AllamaJson -Value $registry)
    $missingOptionsModelPath = [IO.Path]::GetFullPath((Join-Path $testRoot 'missing-options.gguf'))
    $profileWithoutOptions.models = @([pscustomobject]@{
        id = 'broken-model'; displayName = 'Broken'; apiAlias = 'broken'; port = 9932; reasoning = 'auto'
        primaryPath = $missingOptionsModelPath; files = @($missingOptionsModelPath); outputLimit = 8192
    })
    Assert-Throws { Assert-AllamaRegistry -Registry $profileWithoutOptions } 'Profiles without required serverOptions are rejected instead of migrated'
    $cpuArgs = @(New-AllamaServerArguments -Model $model -Backend 'cpu')
    Assert-Equal $cpuArgs[($cpuArgs.IndexOf('--n-gpu-layers') + 1)] '0' 'Auto GPU layers resolve to zero on CPU'
    Assert-True ($cpuArgs -contains 'on') 'Default server arguments enable automatic fit'
    Assert-True ($cpuArgs -contains '--kv-offload') 'Default server arguments include enabled KV offload'
    Assert-True ($cpuArgs -contains '--jinja') 'Default server arguments include Jinja'
    Assert-True (-not ($cpuArgs -contains '--metrics')) 'Metrics are not enabled by default'
    Assert-Equal $cpuArgs[([Array]::IndexOf($cpuArgs,'--log-verbosity') + 1)] '2' 'Default server logging keeps warnings and errors while suppressing info noise'
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting KvOffload -Value off
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting Fit -Value off
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting Metrics -Value on
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting Jinja -Value off
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting CacheTypeK -Value q4_0
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting FlashAttention -Value off
    & (Join-Path $portableRoot 'app\actions\models\update-model-server-settings.ps1') -ProjectRoot $portableRoot -ModelId $model.id -Setting Parallel -Value 2
    $registry = Read-AllamaRegistry -Paths $paths
    $model = @($registry.models | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
    $customArgs = @(New-AllamaServerArguments -Model $model -Backend 'cpu')
    Assert-Equal $customArgs[([Array]::IndexOf($customArgs,'--fit') + 1)] 'off' 'Disabled fit is explicitly passed to the server'
    Assert-True ($customArgs -contains '--no-kv-offload') 'Disabled KV offload is explicitly passed to the server'
    Assert-True ($customArgs -contains '--metrics') 'Metrics can be enabled in the profile'
    Assert-True ($customArgs -contains '--no-jinja') 'Disabled Jinja is explicitly passed to the server'
    Assert-Equal $customArgs[([Array]::IndexOf($customArgs,'--cache-type-k') + 1)] 'q4_0' 'Custom K cache type is passed to the server'
    Assert-Equal $customArgs[([Array]::IndexOf($customArgs,'--flash-attn') + 1)] 'off' 'Custom flash attention mode is passed to the server'
    Assert-Equal $customArgs[([Array]::IndexOf($customArgs,'--parallel') + 1)] '2' 'Custom parallel slot count is passed to the server'
    Assert-Throws { New-AllamaServerArguments -Model $model -Backend 'cpu' | Out-Null; $model.serverOptions.gpuLayers = 'all'; New-AllamaServerArguments -Model $model -Backend 'cpu' | Out-Null } 'GPU-only layer settings are rejected for CPU builds'
    Assert-True (Test-Path -LiteralPath $modelPath) 'Registration leaves the source model in place'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $portableRoot 'models'))) 'Registration does not create an app-local models directory'

    & (Join-Path $portableRoot 'app\actions\models\register-model.ps1') -ProjectRoot $portableRoot -SourcePath (Join-Path $fixtureRoot 'split-00002-of-00002.gguf') -Family 'Split' -ParameterCount '3B' -Quantization 'Q5_K_M'
    $registry = Read-AllamaRegistry -Paths $paths
    $splitModel = @($registry.models | Where-Object { $_.family -ceq 'Split' }) | Select-Object -First 1
    Assert-Equal $splitModel.files.Count 2 'Registration stores every split GGUF segment'
    Assert-Equal ([IO.Path]::GetFileName($splitModel.primaryPath)) 'split-00001-of-00002.gguf' 'Registration uses the first split segment as primary'
    & (Join-Path $portableRoot 'app\actions\models\remove-model.ps1') -ProjectRoot $portableRoot -ModelId $splitModel.id -Confirm
    Assert-True (Test-Path -LiteralPath (Join-Path $fixtureRoot 'split-00001-of-00002.gguf')) 'Removing a profile keeps split GGUF files on disk'
    Assert-True (Test-Path -LiteralPath (Join-Path $fixtureRoot 'split-00002-of-00002.gguf')) 'Removing a profile keeps every GGUF segment on disk'

    & (Join-Path $portableRoot 'app\actions\models\update-model.ps1') -ProjectRoot $portableRoot -ModelId $model.id -DisplayName 'Contract renamed' -OutputLimit 4096 -Reasoning off
    $registry = Read-AllamaRegistry -Paths $paths
    $model = @($registry.models | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
    Assert-Equal $model.displayName 'Contract renamed' 'Model display name update is saved'
    Assert-Equal $model.outputLimit 4096 'Model output limit update is saved'
    Assert-Equal $model.reasoning 'off' 'Model reasoning update is saved'
    & (Join-Path $portableRoot 'app\actions\models\update-model.ps1') -ProjectRoot $portableRoot -ModelId $model.id -ApiAlias 'contract-local' -Port 9942
    $registry = Read-AllamaRegistry -Paths $paths
    $model = @($registry.models | Where-Object { $_.id -ceq $model.id }) | Select-Object -First 1
    Assert-Equal $model.apiAlias 'contract-local' 'API alias can be configured'
    Assert-Equal $model.port 9942 'Server port can be configured'
    $registeredCount = $registry.models.Count
    Assert-Throws { & (Join-Path $portableRoot 'app\actions\models\update-model.ps1') -ProjectRoot $portableRoot -ModelId $model.id -PrimaryPath (Join-Path $fixtureRoot 'missing.gguf') } 'A model cannot be rebound to a missing file'
    $afterRejectedUpdate = Read-AllamaRegistry -Paths $paths
    Assert-Equal (@($afterRejectedUpdate.models).Count) $registeredCount 'Rejected model path update leaves the registry unchanged'
    $badModelPath = Join-Path $fixtureRoot 'not-gguf.gguf'
    [IO.File]::WriteAllBytes($badModelPath,[byte[]](0x00,0x01,0x02,0x03))
    Assert-Throws { & (Join-Path $portableRoot 'app\actions\models\update-model.ps1') -ProjectRoot $portableRoot -ModelId $model.id -PrimaryPath $badModelPath } 'A model cannot be rebound to a file without a GGUF header'
    Assert-Equal (@((Read-AllamaRegistry -Paths $paths).models)[0].primaryPath) $model.primaryPath 'Rejected rebind preserves the previous GGUF path'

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
    Write-AllamaJsonAtomic -Path $configPath -Value $config
    $registry.connectors.opencode.enabled = $true
    $registry.connectors.opencode.managedModelIds = @('old-managed')
    Write-AllamaRegistry -Paths $paths -Registry $registry
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.localai.models.PSObject.Properties['old-managed']) 'Stale owned OpenCode entry is removed'
    Assert-True ($null -ne $config.providers.localai.models.PSObject.Properties['manual-model']) 'Unmanaged OpenCode entry is preserved'
    Assert-True ($null -ne $config.providers.local.models.PSObject.Properties[$model.id]) 'Registered model is projected to OpenCode'
    Assert-Equal $config.providers.local.name 'Local' 'OpenCode provider has a short readable name'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.name 'Contract renamed' 'OpenCode model name remains human readable after profile edits'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.modelID 'contract-local' 'OpenCode preserves the configured API alias'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.limit.output 4096 'OpenCode projection uses the model output limit'
    Assert-Equal $config.providers.localai.settings.preserved 'yes' 'Existing provider settings are preserved'
    Assert-Equal $config.providers.remote.models.'same-alias'.limit.context 777 'Other provider alias collision is not changed'
    Assert-Equal $config.model 'remote/keep-default' 'User default model is preserved'
    $backupDirectory = Join-Path $paths.Backups 'opencode'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 1 'OpenCode config backup is inside portable data'
    $config.providers.local.package = '@user/custom-provider'
    Add-Member -InputObject $config.providers.local -MemberType NoteProperty -Name customSetting -Value 'preserve-in-backup'
    Write-AllamaJsonAtomic -Path $configPath -Value $config
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath -RepairLocalProvider
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-Equal $config.providers.local.package '@opencode/ai/providers/openai-compatible' 'Repair restores the Allama OpenCode provider package'
    Assert-True ($null -eq $config.providers.local.PSObject.Properties['customSetting']) 'Repair replaces custom fields in the local provider'
    Assert-True ($null -ne $config.providers.local.models.PSObject.Properties[$model.id]) 'Repair restores the registered model in the local provider'
    Assert-True ($null -ne $config.providers.remote.models.PSObject.Properties['same-alias']) 'Repair preserves other OpenCode providers'
    Assert-Equal $config.model 'remote/keep-default' 'Repair preserves the user default model'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 2 'Repair backs up the old local provider before replacing it'
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 2 'Idempotent connector sync does not create another backup'

    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode-context.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath -ModelId $model.id -ContextSize 3072 -OutputLimit 2048
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.limit.context 3072 'Runtime context updates the matching model'
    Assert-Equal $config.providers.local.models.PSObject.Properties[$model.id].Value.limit.output 2048 'Runtime output limit updates the matching model'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 3 'Context update backs up external config inside portable data'

    $registry = Read-AllamaRegistry -Paths $paths
    $registry.models = @()
    Write-AllamaRegistry -Paths $paths -Registry $registry
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-True ($null -eq $config.providers.local.models.PSObject.Properties[$model.id]) 'Removed profile is removed from OpenCode'
    Assert-True ($null -ne $config.providers.localai.models.PSObject.Properties['manual-model']) 'Unmanaged OpenCode entry remains after cleanup'

    [IO.File]::WriteAllText($configPath,'',[Text.UTF8Encoding]::new($false))
    & (Join-Path $portableRoot 'connectors\opencode\sync-opencode.ps1') -ProjectRoot $portableRoot -ConfigPath $configPath
    $config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Assert-Equal $config.providers.local.name 'Local' 'An empty OpenCode config is restored to the Allama default structure'
    Assert-Equal @(Get-ChildItem -LiteralPath $backupDirectory -File).Count 5 'An invalid OpenCode config is backed up before recovery'

    $registeredCount = @(Read-AllamaRegistry -Paths $paths).models.Count
    Assert-Throws { & (Join-Path $portableRoot 'app\actions\models\register-model.ps1') -ProjectRoot $portableRoot -SourcePath $badModelPath -Family 'Bad' -ParameterCount '1B' -Quantization 'Q4' } 'Invalid GGUF header is rejected'
    $afterRejectedRegistration = Read-AllamaRegistry -Paths $paths
    Assert-Equal (@($afterRejectedRegistration.models).Count) $registeredCount 'Rejected model does not alter the registry'

    Write-Host 'PASS: syntax, JSON, process stdout/stderr capture and formatting, schema rejection, GGUF/model actions, connector ownership/backups, safe app-update archive and apply, flat ZIP, and checksum.' -ForegroundColor Green
} finally {
    $resolvedTestRoot = [IO.Path]::GetFullPath($testRoot)
    $systemTempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if (-not $resolvedTestRoot.StartsWith($systemTempRoot,[StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to remove a test directory outside the system temp root: $resolvedTestRoot" }
    if (Test-Path -LiteralPath $resolvedTestRoot) { Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force }
}
