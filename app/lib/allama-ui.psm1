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
    Write-Host ''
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
    Write-Host ($indent + '> ') -NoNewline -ForegroundColor ([string]$Contract.tones.accent.terminal)
    Write-Host ("[{0}] " -f $Key) -NoNewline -ForegroundColor $(if ($Muted) { 'DarkGray' } else { [string]$Contract.tones.action.terminal })
    Write-Host $Label -NoNewline -ForegroundColor $labelColor
    if ($Hint) { Write-Host ("  $Hint") -ForegroundColor ([string]$Contract.tones.separator.terminal) }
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
    Write-Host $Text -ForegroundColor ([string]$Contract.tones.text.terminal)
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
    Write-Host ($indent + [string]$notice.marker + ' ' + $text) -ForegroundColor ([string]$toneProperty.Value.terminal)
}

function Write-AllamaUiPrompt {
    param([Parameter(Mandatory = $true)][object]$Contract)
    Write-Host ((Get-AllamaUiIndent -Contract $Contract) + '> ') -NoNewline -ForegroundColor ([string]$Contract.tones.accent.terminal)
}

Export-ModuleMember -Function Get-AllamaUiContract, Get-AllamaUiSeparator, Write-AllamaUiBrandHeader, Write-AllamaUiSection, Write-AllamaUiMenuItem, Write-AllamaUiStatus, Write-AllamaUiNotice, Write-AllamaUiPrompt
