param(
    [Parameter(Mandatory = $true)]
    [string]$ApiAlias,
    [Parameter(Mandatory = $true)]
    [int]$ContextSize,
    [Parameter(Mandatory = $true)]
    [int]$OutputLimit,
    [string]$ConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json')
)

$ErrorActionPreference = 'Stop'
function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}
function Set-ObjectProperty {
    param($Object, [string]$Name, $Value)
    if ($Object.PSObject.Properties[$Name]) {
        $Object.$Name = $Value
    } else {
        Add-Member -InputObject $Object -MemberType NoteProperty -Name $Name -Value $Value
    }
}

if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    Write-Warning "OpenCode config was not found; context limit was not synced: $ConfigPath"
    exit 0
}

$Config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
$Updated = 0
foreach ($Provider in $Config.providers.PSObject.Properties) {
    if (-not $Provider.Value.models) { continue }
    foreach ($ModelProperty in $Provider.Value.models.PSObject.Properties) {
        if ($ModelProperty.Value.modelID -cne $ApiAlias) { continue }
        if (-not $ModelProperty.Value.limit) {
            Add-Member -InputObject $ModelProperty.Value -MemberType NoteProperty -Name 'limit' -Value ([pscustomobject]@{})
        }
        Set-ObjectProperty -Object $ModelProperty.Value.limit -Name 'context' -Value $ContextSize
        Set-ObjectProperty -Object $ModelProperty.Value.limit -Name 'output' -Value $OutputLimit
        $Updated++
    }
}

if ($Updated -eq 0) {
    Write-Warning "OpenCode has no model with API alias '$ApiAlias'; context limit was not synced."
    exit 0
}

$TemporaryPath = "$ConfigPath.tmp.$PID"
$ConfigText = ConvertTo-Json -InputObject $Config -Depth 100
$null = $ConfigText | ConvertFrom-Json
Write-Utf8NoBom -Path $TemporaryPath -Content $ConfigText
Move-Item -LiteralPath $TemporaryPath -Destination $ConfigPath -Force
Write-Host "OpenCode context limit updated: $ContextSize tokens for $ApiAlias"
