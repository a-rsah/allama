Set-StrictMode -Version Latest

function Get-GitHubRelease {
    param([Parameter(Mandatory = $true)][string]$Uri)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    return Invoke-RestMethod -Uri $Uri -Headers @{ 'User-Agent' = 'LocalAI-Launcher'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 60
}

function Get-AssetSha256 {
    param([Parameter(Mandatory = $true)]$Asset)
    if ([string]$Asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { return $Matches[1].ToLowerInvariant() }
    return $null
}

function Get-LLamaLatestCatalog {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$StagingDirectory)

    $stableRelease = Get-GitHubRelease -Uri 'https://api.github.com/repos/ggml-org/llama.cpp/releases/latest'
    if ($stableRelease.prerelease -or $stableRelease.draft -or [string]$stableRelease.tag_name -notmatch '^v\d+\.\d+\.\d+$') {
        throw 'GitHub did not return a stable llama.cpp version release.'
    }
    $nightlyAsset = @($stableRelease.assets | Where-Object { $_.name -ceq 'nightly-tag.txt' }) | Select-Object -First 1
    if (-not $nightlyAsset) { throw "Stable release $($stableRelease.tag_name) does not identify its binary build tag." }
    $nightlyDigest = Get-AssetSha256 -Asset $nightlyAsset
    if (-not $nightlyDigest) { throw 'Stable release nightly-tag.txt has no SHA-256 digest.' }
    $tagStage = Join-Path $StagingDirectory ('catalog-' + [guid]::NewGuid().ToString('N'))
    try {
        $tagPath = Save-VerifiedAsset -Asset ([pscustomobject]@{
            name = [string]$nightlyAsset.name
            url = [string]$nightlyAsset.browser_download_url
            sha256 = $nightlyDigest
            size = [long]$nightlyAsset.size
        }) -DestinationDirectory $tagStage
        $buildTag = (Get-Content -LiteralPath $tagPath -Encoding UTF8 -Raw).Trim()
    } finally {
        if (Test-Path -LiteralPath $tagStage) { Remove-Item -LiteralPath $tagStage -Recurse -Force -ErrorAction SilentlyContinue }
    }
    if ($buildTag -notmatch '^b\d+$') { throw "Stable release has an invalid binary build tag: $buildTag" }

    $buildRelease = Get-GitHubRelease -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$buildTag"
    if ([string]$buildRelease.tag_name -cne $buildTag) { throw "GitHub returned an unexpected binary build tag for $buildTag." }
    $escapedBuildTag = [regex]::Escape($buildTag)
    $mainAssets = @($buildRelease.assets | Where-Object { $_.name -match "^llama-$escapedBuildTag-bin-win-(?<variant>.+)-x64\.zip$" })
    if ($mainAssets.Count -eq 0) { throw "No Windows x64 llama.cpp assets were found for stable release $($stableRelease.tag_name) ($buildTag)." }

    $variants = @()
    foreach ($asset in $mainAssets) {
        $match = [regex]::Match($asset.name,"^llama-$escapedBuildTag-bin-win-(?<variant>.+)-x64\.zip$")
        $variantKey = $match.Groups['variant'].Value.ToLowerInvariant()
        $mainDigest = Get-AssetSha256 -Asset $asset
        $assets = @([pscustomobject]@{
            name = [string]$asset.name
            url = [string]$asset.browser_download_url
            sha256 = $mainDigest
            size = [long]$asset.size
        })
        $available = $true
        $reason = $null
        if (-not $mainDigest) { $available = $false; $reason = 'У релиза нет SHA-256 для основного архива.' }

        if ($variantKey -match '^cuda-(?<version>\d+(?:\.\d+)*)$') {
            $runtimeName = "cudart-llama-bin-win-cuda-$($Matches.version)-x64.zip"
            $runtimeAsset = @($buildRelease.assets | Where-Object { $_.name -ceq $runtimeName }) | Select-Object -First 1
            if (-not $runtimeAsset) {
                $available = $false
                $reason = "Не найден runtime-архив $runtimeName."
            } else {
                $runtimeDigest = Get-AssetSha256 -Asset $runtimeAsset
                if (-not $runtimeDigest) { $available = $false; $reason = "У runtime-архива $runtimeName нет SHA-256." }
                $assets += [pscustomobject]@{
                    name = [string]$runtimeAsset.name
                    url = [string]$runtimeAsset.browser_download_url
                    sha256 = $runtimeDigest
                    size = [long]$runtimeAsset.size
                }
            }
        }

        $displayVariant = switch -Regex ($variantKey) {
            '^cpu$' { 'CPU'; break }
            '^cuda-' { 'CUDA ' + $variantKey.Substring(5); break }
            '^openvino-' { 'OpenVINO ' + $variantKey.Substring(9); break }
            '^rocm-' { 'ROCm ' + $variantKey.Substring(5); break }
            '^sycl$' { 'SYCL'; break }
            '^vulkan$' { 'Vulkan'; break }
            default { $variantKey }
        }
        $variants += [pscustomobject]@{
            variantId = "win-x64-$variantKey"
            displayName = "Windows x64 · $displayVariant"
            backend = ($variantKey -split '-')[0]
            variant = $variantKey
            stableTag = [string]$stableRelease.tag_name
            buildTag = $buildTag
            installable = $available
            unavailableReason = $reason
            assets = @($assets)
        }
    }
    return [pscustomobject]@{
        stableTag = [string]$stableRelease.tag_name
        buildTag = $buildTag
        checkedAt = (Get-Date).ToString('o')
        variants = @($variants | Sort-Object displayName)
    }
}

function Save-VerifiedAsset {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Asset,[Parameter(Mandatory = $true)][string]$DestinationDirectory)

    if (-not $Asset.sha256 -or [string]$Asset.sha256 -notmatch '^[0-9a-f]{64}$') { throw "Asset '$($Asset.name)' has no usable SHA-256." }
    New-Item -ItemType Directory -Path $DestinationDirectory -Force | Out-Null
    $destination = Join-Path $DestinationDirectory ([IO.Path]::GetFileName([string]$Asset.name))
    $temporary = "$destination.download.$([guid]::NewGuid().ToString('N'))"
    try {
        Invoke-WebRequest -Uri ([string]$Asset.url) -OutFile $temporary -TimeoutSec 1800
        $actual = (Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -cne [string]$Asset.sha256) { throw "SHA-256 mismatch for '$($Asset.name)'. Expected $($Asset.sha256), got $actual." }
        Move-Item -LiteralPath $temporary -Destination $destination -Force
        return $destination
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
    }
}

Export-ModuleMember -Function Get-LLamaLatestCatalog,Save-VerifiedAsset
