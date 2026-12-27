Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'allama-ui.psm1') -Force
$script:UiContract = Get-AllamaUiContract -ProjectRoot ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..')))

function Get-GitHubRelease {
    param([Parameter(Mandatory = $true)][string]$Uri)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    return Invoke-RestMethod -Uri $Uri -Headers @{ 'User-Agent' = 'Allama'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 60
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

function Format-AllamaByteCount {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N1} GiB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MiB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KiB' -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Write-AllamaInlineDownloadProgress {
    param([string]$Name,[long]$Downloaded,[long]$Total)
    try {
        if ([Console]::IsOutputRedirected) { return }
        $width = [Math]::Max(48,[Console]::WindowWidth - 1)
        $byteText = Format-AllamaByteCount -Bytes $Downloaded
        $percentText = if ($Total -gt 0) { '{0,3}%' -f [Math]::Min(100,[Math]::Floor(100 * $Downloaded / $Total)) } else { '     ' }
        $visibleName = [string]$Name
        if ($visibleName.Length -gt 26) { $visibleName = $visibleName.Substring(0,11) + '...' + $visibleName.Substring($visibleName.Length - 12) }
        $prefix = "  > Загрузка $visibleName "
        $suffix = " $percentText  $byteText"
        $barWidth = [Math]::Max(8,[Math]::Min(22,$width - $prefix.Length - $suffix.Length - 4))
        if ($Total -gt 0) { $filled = [int][Math]::Floor($barWidth * [Math]::Min(1.0,($Downloaded / [double]$Total))) }
        else { $filled = [int](($Downloaded / 65536) % $barWidth) }
        $bar = ('#' * $filled) + ('-' * ($barWidth - $filled))
        $line = "$prefix[$bar]$suffix"
        if ($line.Length -ge $width) { $line = $line.Substring(0,$width - 1) }
        $previousColor = [Console]::ForegroundColor
        try {
            [Console]::ForegroundColor = [ConsoleColor]::Cyan
            [Console]::Write("`r" + $line.PadRight($width))
        } finally { [Console]::ForegroundColor = $previousColor }
    } catch { }
}

function Expand-AllamaArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][string]$DestinationDirectory
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    $archiveName = [IO.Path]::GetFileName($ArchivePath)
    $destinationRoot = [IO.Path]::GetFullPath($DestinationDirectory).TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $totalBytes = [long]0
    foreach ($entry in $archive.Entries) { $totalBytes += [long]$entry.Length }
    $extractedBytes = [long]0
    try {
        Write-AllamaInlineExtractProgress -Name $archiveName -Extracted 0 -Total $totalBytes
        $lastProgressAt = Get-Date
        $lastPercent = -1
        $buffer = New-Object byte[] 65536
        foreach ($entry in $archive.Entries) {
            $relativePath = $entry.FullName.Replace('/',[IO.Path]::DirectorySeparatorChar).Replace('\',[IO.Path]::DirectorySeparatorChar)
            if (-not $relativePath) { continue }
            $targetPath = [IO.Path]::GetFullPath((Join-Path $DestinationDirectory $relativePath))
            if (-not $targetPath.StartsWith($destinationRoot,[StringComparison]::OrdinalIgnoreCase)) {
                throw "Archive entry escapes the extraction directory: $($entry.FullName)"
            }
            if ($entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\')) {
                New-Item -ItemType Directory -Path $targetPath -Force | Out-Null
                continue
            }
            $parentPath = Split-Path -Parent $targetPath
            if (-not (Test-Path -LiteralPath $parentPath -PathType Container)) { New-Item -ItemType Directory -Path $parentPath -Force | Out-Null }
            $inputStream = $null
            $outputStream = $null
            try {
                $inputStream = $entry.Open()
                $outputStream = [IO.File]::Open($targetPath,[IO.FileMode]::Create,[IO.FileAccess]::Write,[IO.FileShare]::None)
                while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $outputStream.Write($buffer,0,$read)
                    $extractedBytes += $read
                    $now = Get-Date
                    $percent = if ($totalBytes -gt 0) { [int][Math]::Floor(100 * $extractedBytes / $totalBytes) } else { -1 }
                    if ($percent -ne $lastPercent -or ($now - $lastProgressAt).TotalMilliseconds -ge 250) {
                        Write-AllamaInlineExtractProgress -Name $archiveName -Extracted $extractedBytes -Total $totalBytes
                        $lastProgressAt = $now
                        $lastPercent = $percent
                    }
                }
            } finally {
                if ($outputStream) { $outputStream.Dispose() }
                if ($inputStream) { $inputStream.Dispose() }
            }
        }
        Write-AllamaInlineExtractProgress -Name $archiveName -Extracted $extractedBytes -Total $totalBytes
        try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { }
    } catch {
        try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { }
        throw
    } finally { $archive.Dispose() }
}

function Write-AllamaInlineExtractProgress {
    param([string]$Name,[long]$Extracted,[long]$Total)
    try {
        if ([Console]::IsOutputRedirected) { return }
        $width = [Math]::Max(48,[Console]::WindowWidth - 1)
        $byteText = Format-AllamaByteCount -Bytes $Extracted
        $percentText = if ($Total -gt 0) { '{0,3}%' -f [Math]::Min(100,[Math]::Floor(100 * $Extracted / $Total)) } else { '     ' }
        $visibleName = [string]$Name
        if ($visibleName.Length -gt 26) { $visibleName = $visibleName.Substring(0,11) + '...' + $visibleName.Substring($visibleName.Length - 12) }
        $prefix = "  > Распаковка $visibleName "
        $suffix = " $percentText  $byteText"
        $barWidth = [Math]::Max(8,[Math]::Min(22,$width - $prefix.Length - $suffix.Length - 4))
        if ($Total -gt 0) { $filled = [int][Math]::Floor($barWidth * [Math]::Min(1.0,($Extracted / [double]$Total))) }
        else { $filled = [int](($Extracted / 65536) % $barWidth) }
        $bar = ('#' * $filled) + ('-' * ($barWidth - $filled))
        $line = "$prefix[$bar]$suffix"
        if ($line.Length -ge $width) { $line = $line.Substring(0,$width - 1) }
        $previousColor = [Console]::ForegroundColor
        try {
            [Console]::ForegroundColor = [ConsoleColor]::Cyan
            [Console]::Write("`r" + $line.PadRight($width))
        } finally { [Console]::ForegroundColor = $previousColor }
    } catch { }
}

function Save-VerifiedAsset {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Asset,[Parameter(Mandatory = $true)][string]$DestinationDirectory)

    if (-not $Asset.sha256 -or [string]$Asset.sha256 -notmatch '^[0-9a-f]{64}$') { throw "Asset '$($Asset.name)' has no usable SHA-256." }
    New-Item -ItemType Directory -Path $DestinationDirectory -Force | Out-Null
    $destination = Join-Path $DestinationDirectory ([IO.Path]::GetFileName([string]$Asset.name))
    $temporary = "$destination.download.$([guid]::NewGuid().ToString('N'))"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $request = [Net.HttpWebRequest]::Create([uri][string]$Asset.url)
        $request.Method = 'GET'
        $request.UserAgent = 'Allama'
        $request.Timeout = 1800000
        $request.ReadWriteTimeout = 1800000
        $response = $null
        $inputStream = $null
        $outputStream = $null
        try {
            $response = $request.GetResponse()
            $totalBytes = [long]$response.ContentLength
            $inputStream = $response.GetResponseStream()
            $outputStream = [IO.File]::Open($temporary,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            $buffer = New-Object byte[] 65536
            $downloadedBytes = [long]0
            Write-AllamaInlineDownloadProgress -Name ([IO.Path]::GetFileName([string]$Asset.name)) -Downloaded 0 -Total $totalBytes
            $lastProgressAt = Get-Date
            $lastPercent = -1
            while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                $outputStream.Write($buffer,0,$read)
                $downloadedBytes += $read
                $now = Get-Date
                $percent = if ($totalBytes -gt 0) { [int][Math]::Floor(100 * $downloadedBytes / $totalBytes) } else { -1 }
                if ($percent -ne $lastPercent -or ($now - $lastProgressAt).TotalMilliseconds -ge 250) {
                    Write-AllamaInlineDownloadProgress -Name ([IO.Path]::GetFileName([string]$Asset.name)) -Downloaded $downloadedBytes -Total $totalBytes
                    $lastProgressAt = $now
                    $lastPercent = $percent
                }
            }
            $outputStream.Flush()
            Write-AllamaInlineDownloadProgress -Name ([IO.Path]::GetFileName([string]$Asset.name)) -Downloaded $downloadedBytes -Total $totalBytes
            Write-Host ''
        } finally {
            if ($outputStream) { $outputStream.Dispose() }
            if ($inputStream) { $inputStream.Dispose() }
            if ($response) { $response.Dispose() }
        }
        $actual = (Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -cne [string]$Asset.sha256) { throw "SHA-256 mismatch for '$($Asset.name)'. Expected $($Asset.sha256), got $actual." }
        Write-AllamaUiStatus -Contract $script:UiContract -State 'ok' -Text "SHA-256 подтверждён: $([IO.Path]::GetFileName([string]$Asset.name))"
        Move-Item -LiteralPath $temporary -Destination $destination -Force
        return $destination
    } catch {
        try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { }
        throw
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
    }
}

Export-ModuleMember -Function Get-LLamaLatestCatalog,Save-VerifiedAsset,Expand-AllamaArchive
