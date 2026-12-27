function Get-AllamaUiContract {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $contractPath = Join-Path $ProjectRoot 'app\ui\allama-ui-contract.js'
    if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
        throw "Allama UI contract is missing: $contractPath"
    }
    $source = Get-Content -LiteralPath $contractPath -Encoding UTF8 -Raw
    $match = [regex]::Match($source,'(?s)^\s*window\.allamaUiContract\s*=\s*(\{.*\})\s*;\s*$')
    if (-not $match.Success) { throw 'Allama UI contract must be a JSON-compatible window.allamaUiContract assignment.' }
    try { return (ConvertFrom-Json -InputObject $match.Groups[1].Value -ErrorAction Stop) }
    catch { throw "Allama UI contract is invalid JSON: $($_.Exception.Message)" }
}

function Get-AllamaUiIndent {
    param([Parameter(Mandatory = $true)][object]$Contract)
    return (' ' * [int]$Contract.layout.indent)
}

function Get-AllamaUiSeparator {
    param([Parameter(Mandatory = $true)][object]$Contract)
    return (Get-AllamaUiIndent -Contract $Contract) + ([string]$Contract.layout.separatorCharacter * [int]$Contract.layout.separatorWidth)
}

function Format-AllamaUiText {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Text)
    $formatted = $Text.Trim()
    return [regex]::Replace($formatted,'(?<!\.)\.$','')
}

function Get-AllamaUiToneColor {
    param([Parameter(Mandatory = $true)][object]$Contract,[Parameter(Mandatory = $true)][string]$Tone)
    $toneProperty = $Contract.tones.PSObject.Properties[$Tone]
    if (-not $toneProperty) { throw "UI tone '$Tone' is missing from the shared contract." }
    return [string]$toneProperty.Value.terminal
}

function Write-AllamaUiText {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Contract,[Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,[string]$Tone = 'text')
    Write-Host ((Get-AllamaUiIndent -Contract $Contract) + (Format-AllamaUiText -Text $Text)) -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone $Tone)
}

function Write-AllamaUiDetail {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Contract,[Parameter(Mandatory = $true)][string]$Label,[Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value)
    $width = [Math]::Max(1,[int]$Contract.layout.detailLabelWidth)
    $labelText = Format-AllamaUiText -Text $Label
    $valueText = $Value
    Write-Host ((Get-AllamaUiIndent -Contract $Contract) + $labelText.PadRight($width) + ' : ' + $valueText) -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'text')
}

function Write-AllamaUiListItem {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Contract,[string]$Index,[Parameter(Mandatory = $true)][string]$Label,[Parameter(Mandatory = $true)][string]$State,[switch]$Selectable)
    $stateProperty = $Contract.listStates.PSObject.Properties[$State]
    if (-not $stateProperty) { throw "UI list state '$State' is missing from the shared contract." }
    $stateDefinition = $stateProperty.Value
    $prefix = Get-AllamaUiIndent -Contract $Contract
    if ($Selectable) {
        if (-not $Index) { throw 'Selectable rows require an index.' }
        $prefix += [string]$Contract.layout.promptMarker + ' '
    }
    Write-Host $prefix -NoNewline -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'accent')
    if ($Selectable) { Write-Host ("[{0}] " -f $Index) -NoNewline -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'action') }
    Write-Host $Label -NoNewline -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'active')
    Write-Host ("  {0}" -f (Format-AllamaUiText -Text ([string]$stateDefinition.label))) -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone ([string]$stateDefinition.tone))
}

function Write-AllamaUiBrandHeader {
    param([Parameter(Mandatory = $true)][object]$Contract)
    $indent = Get-AllamaUiIndent -Contract $Contract
    $accent = [string]$Contract.tones.accent.terminal
    $separatorTone = [string]$Contract.tones.separator.terminal
    Write-Host ($indent + $Contract.brand + $Contract.brandVersionSeparator + $Contract.version) -ForegroundColor $accent
    Write-Host (Get-AllamaUiSeparator -Contract $Contract) -ForegroundColor $separatorTone
}

function Write-AllamaUiSection {
    param(
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$Title
    )
    $indent = Get-AllamaUiIndent -Contract $Contract
    Write-Host ($indent + $Title.ToUpperInvariant()) -ForegroundColor ([string]$Contract.tones.accent.terminal)
    Write-Host (Get-AllamaUiSeparator -Contract $Contract) -ForegroundColor ([string]$Contract.tones.separator.terminal)
}

function Write-AllamaUiMenuItem {
    param(
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$Label,
        [string]$Hint,
        [switch]$Muted
    )
    $indent = Get-AllamaUiIndent -Contract $Contract
    $labelColor = if ($Muted) { [string]$Contract.tones.muted.terminal } else { [string]$Contract.tones.active.terminal }
    Write-Host ($indent + [string]$Contract.layout.promptMarker + ' ') -NoNewline -ForegroundColor ([string]$Contract.tones.accent.terminal)
    Write-Host ("[{0}] " -f $Key) -NoNewline -ForegroundColor $(if ($Muted) { Get-AllamaUiToneColor -Contract $Contract -Tone 'separator' } else { Get-AllamaUiToneColor -Contract $Contract -Tone 'action' })
    Write-Host (Format-AllamaUiText -Text $Label) -NoNewline -ForegroundColor $labelColor
    if ($Hint) { Write-Host ("  {0}" -f $Hint) -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'separator') }
    else { Write-Host '' }
}

function Write-AllamaUiStatus {
    param(
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][ValidateSet('ok','warn','off','info','error')][string]$State,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $statusProperty = $Contract.statuses.PSObject.Properties[$State]
    if (-not $statusProperty) { throw "UI status '$State' is missing from the shared contract." }
    $toneProperty = $Contract.tones.PSObject.Properties[[string]$statusProperty.Value.tone]
    if (-not $toneProperty) { throw "UI status '$State' references an unknown tone." }
    Write-Host ((Get-AllamaUiIndent -Contract $Contract) + [string]$statusProperty.Value.marker + ' ') -NoNewline -ForegroundColor ([string]$toneProperty.Value.terminal)
    Write-Host (Format-AllamaUiText -Text $Text) -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'text')
}

function Write-AllamaUiNotice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$Name,
        [hashtable]$Values = @{}
    )
    $noticeProperty = $Contract.notices.PSObject.Properties[$Name]
    if (-not $noticeProperty) { throw "UI notice '$Name' is missing from the shared contract." }
    $notice = $noticeProperty.Value
    $text = [regex]::Replace([string]$notice.template,'\{([a-zA-Z][a-zA-Z0-9]*)\}',{
        param($match)
        $key = $match.Groups[1].Value
        if (-not $Values.ContainsKey($key)) { throw "UI notice '$Name' requires value '$key'." }
        return [string]$Values[$key]
    })
    $indent = Get-AllamaUiIndent -Contract $Contract
    $toneProperty = $Contract.tones.PSObject.Properties[[string]$notice.tone]
    if (-not $toneProperty) { throw "UI notice '$Name' references an unknown tone." }
    Write-Host ($indent + [string]$notice.marker + ' ' + (Format-AllamaUiText -Text $text)) -ForegroundColor ([string]$toneProperty.Value.terminal)
}

function Write-AllamaUiPrompt {
    param([Parameter(Mandatory = $true)][object]$Contract,[string]$Text)
    Write-Host ((Get-AllamaUiIndent -Contract $Contract) + [string]$Contract.layout.promptMarker + ' ') -NoNewline -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'accent')
    if ($Text) { Write-Host ((Format-AllamaUiText -Text $Text) + ' ') -NoNewline -ForegroundColor (Get-AllamaUiToneColor -Contract $Contract -Tone 'text') }
}

function Read-AllamaMenuChoice {
    param([Parameter(Mandatory = $true)]$Contract,[Parameter(Mandatory = $true)][int]$Maximum)
    while ($true) {
        $answer = Read-Host
        if ($null -eq $answer) { throw 'Поток ввода закрыт.' }
        $number = 0
        if ($answer -cmatch '^(0|[1-9][0-9]*)$' -and [int]::TryParse($answer,[ref]$number) -and $number -le $Maximum) { return $answer }
        if ($answer) { Write-AllamaUiStatus -Contract $Contract -State 'warn' -Text 'Выбери номер из меню' }
        Write-AllamaUiPrompt -Contract $Contract -Text 'Введи номер'
    }
}

Export-ModuleMember -Function Read-AllamaMenuChoice, Get-AllamaUiContract, Get-AllamaUiSeparator, Format-AllamaUiText, Get-AllamaUiToneColor, Write-AllamaUiText, Write-AllamaUiDetail, Write-AllamaUiListItem, Write-AllamaUiBrandHeader, Write-AllamaUiSection, Write-AllamaUiMenuItem, Write-AllamaUiStatus, Write-AllamaUiNotice, Write-AllamaUiPrompt
