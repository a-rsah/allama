param(
    [string]$ConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json')
)

$ErrorActionPreference = 'Stop'
$templatePath = Join-Path $PSScriptRoot 'opencode.json'
function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}
if (-not (Test-Path -LiteralPath $templatePath -PathType Leaf)) {
    throw "Config template not found: $templatePath"
}

$template = Get-Content -LiteralPath $templatePath -Raw | ConvertFrom-Json

function Set-ObjectProperty {
    param($Object, [string]$Name, $Value)

    if ($Object.PSObject.Properties[$Name]) {
        $Object.$Name = $Value
    } else {
        Add-Member -InputObject $Object -MemberType NoteProperty -Name $Name -Value $Value
    }
}

function Merge-ObjectProperties {
    param($Target, $Source)

    foreach ($property in $Source.PSObject.Properties) {
        Set-ObjectProperty -Object $Target -Name $property.Name -Value $property.Value
    }
}

$configDirectory = Split-Path -Parent $ConfigPath
if (-not (Test-Path -LiteralPath $configDirectory -PathType Container)) {
    New-Item -ItemType Directory -Path $configDirectory -Force | Out-Null
}

if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    $config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json

    if (-not $config.providers) {
        Set-ObjectProperty -Object $config -Name 'providers' -Value ([pscustomobject]@{})
    }

    foreach ($providerProperty in $template.providers.PSObject.Properties) {
        $providerId = $providerProperty.Name
        $templateProvider = $providerProperty.Value
        $providerPropertyInConfig = $config.providers.PSObject.Properties[$providerId]

        if (-not $providerPropertyInConfig) {
            Set-ObjectProperty -Object $config.providers -Name $providerId -Value $templateProvider
            continue
        }

        $provider = $providerPropertyInConfig.Value
        foreach ($providerField in $templateProvider.PSObject.Properties) {
            if ($providerField.Name -eq 'models') {
                if (-not $provider.models) {
                    Set-ObjectProperty -Object $provider -Name 'models' -Value ([pscustomobject]@{})
                }
                Merge-ObjectProperties -Target $provider.models -Source $providerField.Value
            } elseif ($providerField.Name -eq 'settings') {
                if (-not $provider.settings) {
                    Set-ObjectProperty -Object $provider -Name 'settings' -Value ([pscustomobject]@{})
                }
                Merge-ObjectProperties -Target $provider.settings -Source $providerField.Value
            } else {
                Set-ObjectProperty -Object $provider -Name $providerField.Name -Value $providerField.Value
            }
        }
    }

    if (-not $config.model -and $template.model) {
        Set-ObjectProperty -Object $config -Name 'model' -Value $template.model
    }
    if (-not $config.'$schema' -and $template.'$schema') {
        Set-ObjectProperty -Object $config -Name '$schema' -Value $template.'$schema'
    }

    $configText = ConvertTo-Json -InputObject $config -Depth 100
} else {
    $configText = ConvertTo-Json -InputObject $template -Depth 100
}

# Parse the merged result before writing it, then preserve the previous file.
$null = $configText | ConvertFrom-Json
if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupPath = "$ConfigPath.backup.$timestamp"
    Copy-Item -LiteralPath $ConfigPath -Destination $backupPath
    Write-Host "Резервная копия: $backupPath"
}

Write-Utf8NoBom -Path $ConfigPath -Content $configText
Write-Host "Конфигурация OpenCode обновлена: $ConfigPath"
