param([switch]$Check)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
foreach ($module in 'allama-download','allama-server-console','allama-ui','allama-screens') {
    Import-Module (Join-Path $root "app\lib\$module.psm1") -Force
}
$contract = Get-AllamaUiContract -ProjectRoot $root
$scenarios = & (Join-Path $root 'tests\fixtures\ui-scenarios.ps1') -Version $contract.version
$destination = Join-Path $root 'docs\ui-preview\screens.js'

function Get-Frame {
    param([scriptblock]$Render)
    # Write-Host writes structured HostInformationMessage records on both supported hosts.
    foreach ($record in @(& $Render 6>&1)) {
        if ($record -isnot [System.Management.Automation.InformationRecord]) { throw "Unexpected pipeline output: $record" }
        $data = $record.MessageData
        $text = ([string]$data.Message).TrimStart([char]13)
        $color = if ($text) { [string]$data.ForegroundColor } else { 'Gray' }
        if (-not $data.NoNewLine) { $text += "`n" }
        if ($text) { ,@($color,$text) }
    }
}

function Write-ExampleProgress {
    param([string]$Name)
    $color = Get-AllamaUiToneColor -Contract $contract -Tone $contract.progress.tone
    Write-Host (Format-AllamaInlineProgress -Action 'Загрузка' -Name $Name -Processed 82MB -Total 82MB -Width 79) -ForegroundColor $color
    Write-Host (Format-AllamaInlineProgress -Action 'Распаковка' -Name $Name -Processed 43MB -Total 120MB -Width 79) -ForegroundColor $color
}

function Write-ExampleLaunch {
    param($Model, $Build, $Options, $Web)
    Write-AllamaLaunchScreen $Model $Build $Options
    $state = New-AllamaServerConsoleState
    Write-AllamaServerStartup $state $contract
    $record = @{ Stream = 'stderr'; Text = '0.00.916.819 W srv server: no API key is set, CORS allows all origins' }
    foreach ($event in (Add-AllamaServerLogRecord $state $record)) {
        Write-AllamaServerConsoleEvent $state $contract $event
    }
    Write-AllamaServerReady $state $contract 32768
    Write-AllamaWebUiStatus $state $contract $Web "http://127.0.0.1:$($Model.port)/"
    $slot = [pscustomobject]@{ id = 0; id_task = 42; is_processing = $true; n_prompt_tokens = 100; n_decoded = 128 }
    foreach ($event in (Update-AllamaServerConsoleSlots $state @($slot))) {
        Write-AllamaServerConsoleEvent $state $contract $event
    }
}

function Get-ScenarioFrames {
    param($Scenario)
    $frames = [ordered]@{}
    $models = $Scenario.models
    $builds = $Scenario.builds
    $active = $builds.installed | Where-Object { $_.variantId -ceq $builds.selectedVariantId } | Select-Object -First 1
    $frames.home = @(Get-Frame { Write-AllamaHomeScreen $models $active ([bool]$active) $Scenario.connectors $Scenario.preferences })
    $frames.models = @(Get-Frame { Write-AllamaModelsScreen $models })
    $frames.registration = @(Get-Frame { Write-AllamaRegistrationScreen 'Qwen2.5' })
    if ($models.Count) {
        $model = $models[0]
        $frames.profile = @(Get-Frame { Write-AllamaProfileScreen $model })
        $frames.profileSettings = @(Get-Frame { Write-AllamaProfileScreen $model -Edit })
        $frames.serverSettings = @(Get-Frame { Write-AllamaServerSettingsScreen $model $Scenario.options })
        $frames.removal = @(Get-Frame { Write-AllamaRemovalConfirmation $model })
        if ($active -and $model.available) {
            $frames.serverConsole = @(Get-Frame { Write-ExampleLaunch $model $active $Scenario.options $Scenario.web })
        }
    }
    $frames.engine = @(Get-Frame { Write-AllamaEngineScreen $Scenario.catalog $builds })
    $frames.engineVariants = @(Get-Frame { Write-AllamaVariantsScreen $Scenario.catalog $builds })
    if (@($Scenario.catalog.variants | Where-Object { $_.installable }).Count) {
        $frames['engineVariants/downloadProgress'] = @(Get-Frame { Write-ExampleProgress 'llama-b13368-bin-win-cpu-x64.zip' })
    }
    if ($builds.installed.Count) {
        $build = $builds.installed[0]
        $frames.installed = @(Get-Frame { Write-AllamaInstalledScreen $builds })
        $frames.installedBuild = @(Get-Frame { Write-AllamaBuildScreen $build ($build.variantId -ceq $builds.selectedVariantId) })
    }
    $frames.integrations = @(Get-Frame { Write-AllamaIntegrationsScreen $Scenario.connectors })
    if (@(Get-AllamaIntegrationActions $Scenario.connectors) -contains 'repairOpenCodeProvider') {
        $frames.repair = @(Get-Frame { Write-AllamaRepairConfirmation })
    }
    $frames.updates = @(Get-Frame { Write-AllamaUpdatesScreen $Scenario.preferences })
    $version = Get-AllamaAvailableVersion $Scenario.preferences
    if ($version) {
        $frames.installUpdate = @(Get-Frame { Write-AllamaUpdateConfirmation $version })
        $frames['installUpdate/downloadProgress'] = @(Get-Frame { Write-ExampleProgress "allama-$version-windows-x64.zip" })
    }
    return $frames
}

$previousCulture = [Threading.Thread]::CurrentThread.CurrentCulture
try {
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
    $entries = foreach ($id in $scenarios.Keys) {
        $scenario = $scenarios[$id]
        $frames = Get-ScenarioFrames $scenario
        $rows = foreach ($key in $frames.Keys) {
            $json = ConvertTo-Json -InputObject $frames[$key] -Depth 6 -Compress
            # Windows PowerShell escapes HTML punctuation. Keep the same bytes across hosts.
            $json = $json.Replace('\u003e','>').Replace('\u003c','<').Replace('\u0027',"'").Replace('\u0026','&')
            '      "{0}": {1}' -f $key,$json
        }
        '  "{0}": {{"label": "{1}", "frames": {{' -f $id,$scenario.label
        $rows -join ",`n"
        '  }}' + $(if ($id -ne @($scenarios.Keys)[-1]) { ',' } else { '' })
    }
    $source = "// Generated by tools/export-ui-preview.ps1`nwindow.allamaPreview = {`n" + ($entries -join "`n") + "`n};`n"
} finally {
    [Threading.Thread]::CurrentThread.CurrentCulture = $previousCulture
}
if ($Check) {
    $actual = [IO.File]::ReadAllText($destination).Replace("`r`n","`n")
    if ($actual -cne $source) { throw 'Предпросмотр устарел. Выполни .\tools\export-ui-preview.ps1 и добавь screens.js к изменениям.' }
} else {
    [IO.File]::WriteAllText($destination,$source,[Text.UTF8Encoding]::new($false))
}
