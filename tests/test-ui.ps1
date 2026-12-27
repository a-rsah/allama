param($ProjectRoot, $PortableRoot)

& (Join-Path $ProjectRoot 'tools\export-ui-preview.ps1') -Check
Import-Module (Join-Path $PortableRoot 'app\lib\allama-download.psm1') -Force
Import-Module (Join-Path $PortableRoot 'app\lib\allama-screens.psm1') -Force

$source = Get-Content (Join-Path $ProjectRoot 'docs\ui-preview\screens.js') -Raw -Encoding UTF8
$data = ConvertFrom-Json ($source.Substring($source.IndexOf('{')).Trim().TrimEnd(';'))
function Get-FrameText {
    param($Frame)
    return ($Frame | ForEach-Object { $_[1] }) -join ''
}

$colors = @{}
foreach ($tone in $uiContract.tones.PSObject.Properties.Value) {
    if ($colors.ContainsKey($tone.terminal)) {
        Assert-Equal $tone.previewColor $colors[$tone.terminal] 'Same console colors have the same browser color'
    }
    $colors[$tone.terminal] = $tone.previewColor
}
$covered = @{}
foreach ($scenario in $data.PSObject.Properties.Value) {
    foreach ($frame in $scenario.frames.PSObject.Properties) {
        $key = $frame.Name
        $id = ($key -split '/')[-1]
        $screen = $uiContract.screens.$id
        Assert-True ([bool]$screen) "Known screen $key"
        $covered[$key] = $true
        if ($id -ne 'home') {
            $parent = if ($screen.parentScreens) { ($key -split '/')[0] } else { $screen.parentScreen }
            Assert-True ([bool]$scenario.frames.$parent) "Reachable parent of $key"
        }
        foreach ($span in $frame.Value) { Assert-True ($colors.ContainsKey($span[0])) "Known color on $key" }
        $body = Get-FrameText $frame.Value
        $numbers = @([regex]::Matches($body,'(?m)^  > \[(\d+)\]') | ForEach-Object { [int]$_.Groups[1].Value })
        if ($numbers.Count) {
            Assert-Equal $numbers[-1] 0 "Last menu item on $key"
            for ($i = 0; $i -lt $numbers.Count - 1; $i++) {
                Assert-Equal $numbers[$i] ($i + 1) "Continuous numbering on $key"
            }
            Assert-True ($body -match '\n\n  > [^\n]+ $' -and $body -notmatch 'Enter') "Menu prompt on $key"
        }
    }
}
foreach ($screen in $uiContract.screens.PSObject.Properties) {
    if ($screen.Value.parentScreens) {
        foreach ($parent in $screen.Value.parentScreens) {
            Assert-True $covered["$parent/$($screen.Name)"] "Covered path from $parent"
        }
    } else { Assert-True $covered[$screen.Name] "Covered screen $($screen.Name)" }
}

Assert-True ((Get-FrameText $data.offline.frames.integrations) -notmatch '\[1\]') 'No sync action with all connectors off'
$cached = @(Write-AllamaUpdatesScreen -Preferences @{ updateAvailableVersion = '99.0.0'; updateCheckLastError = 'offline' } 6>&1)
$cachedText = ($cached | ForEach-Object { [string]$_.MessageData }) -join ''
Assert-True ($cachedText -match '99.0.0.*offline') 'Cached update does not hide a failed check'
$ready = $data.ready.frames
Assert-True ((Get-FrameText $data.fresh.frames.home) -match '⚠ Модели:.*\n  ⚠ Движок:.*\n  ⚠ Коннекторы:') 'First-run summary'
Assert-True (-not $data.fresh.frames.profile -and -not $data.fresh.frames.installed) 'No phantom details'
Assert-True ((Get-FrameText $ready.models) -match "доступна\n  > \[0\]" -and (Get-FrameText $ready.models) -notmatch 'API alias') 'Compact model list'
Assert-True ((Get-FrameText $ready.profileSettings) -match 'mistral-local · порт 9933') 'Profile uses the selected alias and port'
Assert-True ((Get-FrameText $ready.serverConsole) -match 'Веб-чат · http://127.0.0.1:9933/') 'Chat uses the selected port'
Assert-True ((Get-FrameText $data.offline.frames.serverConsole) -match 'Веб-чат не включён') 'Missing chat'
Assert-True (-not $data.issues.frames.serverConsole -and -not $data.issues.frames.installUpdate) 'No successful launch with missing GGUF or update after failed check'
Assert-True ((Get-FrameText $ready.engineVariants) -match '\n  Windows x64 · HIP  недоступна\n  Причина') 'Unavailable variants are informational'
Assert-True ((Get-FrameText $ready.installedBuild) -match '\[2\] Показать устройства' -and (Get-FrameText $data.offline.frames.installedBuild) -match '\[2\] Сделать активной') 'Build actions follow selection'
Assert-True (-not (Get-AllamaAvailableVersion @{updateAvailableVersion='1.0.2'})) 'An older release is not an update'
Assert-Equal (Format-AllamaUiText 'Ожидание...') 'Ожидание...' 'Ellipsis survives formatting'
$detail = @(Write-AllamaUiDetail -Contract $uiContract -Label 'Alias' -Value 'a.' 6>&1)
Assert-Equal ([string]$detail[0].MessageData) '  Alias      : a.' 'Values preserve punctuation'
foreach ($width in 8,30,40,52,79,120) {
    foreach ($total in -1,0,10,100) {
        $line = Format-AllamaInlineProgress -Name ('a' * 100) -Action 'Распаковка' -Processed 50 -Total $total -Width $width
        Assert-True ($line.Length -le $width) "Inline width $width"
        if ($total -le 0) { Assert-True ($line -notmatch '%') 'No fictitious percentage' }
        if ($total -eq 10) { Assert-True ($line -match '100%') 'Progress capped at 100%' }
    }
}

# Drive the packaged entrypoint with deterministic input in a separate runspace.
$session = [powershell]::Create()
try {
    [void]$session.AddScript({
        param($Root)
        $ErrorActionPreference = 'Stop'
        Import-Module (Join-Path $Root 'app\lib\allama-state.psm1')
        $paths = Initialize-AllamaState -ProjectRoot $Root
        $registry = Read-AllamaRegistry -Paths $paths
        $initial = Read-AllamaRegistry -Paths $paths
        $registry.connectors.opencode.enabled = $false
        $registry.preferences.autoCheckUpdates = $false
        $registry.engineCatalog.checkedAt = [DateTimeOffset]::UtcNow.ToString('o')
        $registry.engineCatalog.variants = @([pscustomobject]@{ variantId = 'win-x64-cpu'; assets = @('cpu.zip'); displayName = 'CPU'; installable = $false; unavailableReason = 'Нет SHA-256' })
        Write-AllamaRegistry -Paths $paths -Registry $registry
        $file = Join-Path $paths.Staging 'test.gguf'
        [IO.File]::WriteAllBytes($file,[byte[]](0x47,0x47,0x55,0x46,1,2))
        & (Join-Path $Root 'app\actions\models\register-model.ps1') -ProjectRoot $Root -SourcePath $file -Family 'Fixture' -ParameterCount '7B' -Quantization 'Q4_K_M'
        $global:answers = [Collections.Queue]::new()
        foreach ($answer in @(
            '1','','99','2',               # Empty and invalid input keep the list open.
            '2','','1','','3','9999','','0', # Cancel one field, then save another.
            '3','11','on','','0',          # Two-digit setting.
            '4','','','0','0',             # Cancel deletion, back twice.
            '2','1','','1','0','0',        # No selectable variants.
            '3','0','4','2','','0','0'
        )) { $global:answers.Enqueue($answer) }
        function global:Read-Host { return $global:answers.Dequeue() }
        function global:Clear-Host {}
        function global:Start-Job {}
        & (Join-Path $Root 'app\start-allama.ps1')
        if ($global:answers.Count) { throw 'Input left over' }
        $saved = Read-AllamaRegistry -Paths $paths
        if ($saved.models.Count -ne 1 -or $saved.models[0].port -ne 9999 -or -not $saved.models[0].serverOptions.metrics) {
            throw 'Menu did not persist the expected fields'
        }
        Write-AllamaRegistry -Paths $paths -Registry $initial
        Remove-Item -LiteralPath $file
    }).AddArgument($PortableRoot)
    $null = $session.Invoke()
    if ($session.HadErrors) { throw ($session.Streams.Error -join ' ') }
    $output = ($session.Streams.Information | ForEach-Object { [string]$_.MessageData }) -join ''
    Assert-Equal ([regex]::Matches($output,'ALLAMA · версия').Count) 5 '0 returns immediately and empty input stays in place'
    Assert-Equal ([regex]::Matches($output,'Нажми Enter').Count) 4 'Only operation results require acknowledgement'
    Assert-True ($output -match 'Выбери номер из меню.*ИНТЕГРАЦИИ.*ОБНОВЛЕНИЕ.*Нет доступного обновления') 'Invalid choice and unavailable operation give feedback'
} finally { $session.Dispose() }
