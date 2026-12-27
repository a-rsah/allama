Import-Module (Join-Path $PSScriptRoot 'allama-ui.psm1') -Force
$script:AllamaUiContract = Get-AllamaUiContract -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Format-AllamaByteCount {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N1} GiB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MiB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KiB' -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Write-AllamaInlineProgress {
    [CmdletBinding()]
    param([string]$Action,[string]$Name,[long]$Processed,[long]$Total)
    try {
        if ([Console]::IsOutputRedirected) { return }
        $width = [Math]::Max(48,[Console]::WindowWidth - 1)
        $byteText = Format-AllamaByteCount -Bytes $Processed
        $percentText = if ($Total -gt 0) { '{0,3}%' -f [Math]::Min(100,[Math]::Floor(100 * $Processed / $Total)) } else { '     ' }
        $visibleName = [string]$Name
        if ($visibleName.Length -gt 26) { $visibleName = $visibleName.Substring(0,11) + '...' + $visibleName.Substring($visibleName.Length - 12) }
        $promptMarker = [string]$script:AllamaUiContract.layout.promptMarker
        $prefix = "  $promptMarker $Action $visibleName "
        $suffix = " $percentText  $byteText"
        $minimumBarWidth = [int]$script:AllamaUiContract.progress.minimumBarWidth
        $maximumBarWidth = [int]$script:AllamaUiContract.progress.maximumBarWidth
        $preferredBarWidth = [int]$script:AllamaUiContract.progress.preferredBarWidth
        $barWidth = [Math]::Max($minimumBarWidth,[Math]::Min($preferredBarWidth,[Math]::Min($maximumBarWidth,$width - $prefix.Length - $suffix.Length - 4)))
        if ($Total -gt 0) { $filled = [int][Math]::Floor($barWidth * [Math]::Min(1.0,($Processed / [double]$Total))) }
        else { $filled = [int](($Processed / 65536) % $barWidth) }
        $filledCharacter = [string]$script:AllamaUiContract.progress.filledCharacter
        $emptyCharacter = [string]$script:AllamaUiContract.progress.emptyCharacter
        $bar = ($filledCharacter * $filled) + ($emptyCharacter * ($barWidth - $filled))
        $line = "$prefix[$bar]$suffix"
        if ($line.Length -ge $width) { $line = $line.Substring(0,$width - 1) }
        $tone = [string]$script:AllamaUiContract.progress.tone
        $toneProperty = $script:AllamaUiContract.tones.PSObject.Properties[$tone]
        if (-not $toneProperty) { throw "Progress tone '$tone' is missing from the shared UI contract." }
        $progressColor = [ConsoleColor]([string]$toneProperty.Value.terminal)
        $previousColor = [Console]::ForegroundColor
        try {
            [Console]::ForegroundColor = $progressColor
            [Console]::Write("`r" + $line.PadRight($width))
        } finally { [Console]::ForegroundColor = $previousColor }
    } catch { }
}

function Save-AllamaDownload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][uri]$Uri,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [Parameter(Mandatory = $true)][string]$Name,
        [long]$ExpectedBytes = 0,
        [int]$TimeoutSeconds = 1800,
        [switch]$ShowProgress
    )

    if ($Uri.Scheme -cne 'https') { throw 'Allama downloads require HTTPS.' }
    $destination = [IO.Path]::GetFullPath($DestinationPath)
    $directory = Split-Path -Parent $destination
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $partialPath = "$destination.download.$([guid]::NewGuid().ToString('N'))"
    $request = [Net.HttpWebRequest]::Create($Uri)
    $request.Method = 'GET'
    $request.UserAgent = 'Allama'
    $request.Timeout = [Math]::Min([int]::MaxValue,[Math]::Max(1,$TimeoutSeconds) * 1000)
    $request.ReadWriteTimeout = $request.Timeout
    $response = $null
    $inputStream = $null
    $outputStream = $null
    $downloadCompleted = $false
    try {
        $response = $request.GetResponse()
        if ($response.ResponseUri.Scheme -cne 'https') { throw 'Allama download redirected to a non-HTTPS URL.' }
        $totalBytes = if ($ExpectedBytes -gt 0) { $ExpectedBytes } else { [long]$response.ContentLength }
        $inputStream = $response.GetResponseStream()
        $outputStream = [IO.File]::Open($partialPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        $buffer = New-Object byte[] 65536
        $downloadedBytes = [long]0
        $lastProgressAt = Get-Date
        $lastPercent = -1
        if ($ShowProgress) { Write-AllamaInlineProgress -Action 'Загрузка' -Name $Name -Processed 0 -Total $totalBytes }
        while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
            $outputStream.Write($buffer,0,$read)
            $downloadedBytes += $read
            if ($ShowProgress) {
                $now = Get-Date
                $percent = if ($totalBytes -gt 0) { [int][Math]::Floor(100 * $downloadedBytes / $totalBytes) } else { -1 }
                if ($percent -ne $lastPercent -or ($now - $lastProgressAt).TotalMilliseconds -ge 250) {
                    Write-AllamaInlineProgress -Action 'Загрузка' -Name $Name -Processed $downloadedBytes -Total $totalBytes
                    $lastProgressAt = $now
                    $lastPercent = $percent
                }
            }
        }
        $outputStream.Flush()
        if ($ExpectedBytes -gt 0 -and $downloadedBytes -ne $ExpectedBytes) { throw "Downloaded size mismatch for '$Name'. Expected $ExpectedBytes bytes, got $downloadedBytes." }
        $downloadCompleted = $true
        if ($ShowProgress) {
            Write-AllamaInlineProgress -Action 'Загрузка' -Name $Name -Processed $downloadedBytes -Total $totalBytes
            try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { }
        }
    } catch {
        if ($ShowProgress) { try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { } }
        throw
    } finally {
        if ($outputStream) { $outputStream.Dispose() }
        if ($inputStream) { $inputStream.Dispose() }
        if ($response) { $response.Dispose() }
        if (-not $downloadCompleted -and (Test-Path -LiteralPath $partialPath)) { Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue }
    }
    try { Move-Item -LiteralPath $partialPath -Destination $destination -Force }
    catch {
        if (Test-Path -LiteralPath $partialPath) { Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue }
        throw
    }
    return $downloadedBytes
}

Export-ModuleMember -Function Save-AllamaDownload, Write-AllamaInlineProgress
