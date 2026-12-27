Import-Module (Join-Path $PSScriptRoot 'allama-ui.psm1') -Force
$script:AllamaUiContract = Get-AllamaUiContract -ProjectRoot (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Format-AllamaByteCount {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N1} GiB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MiB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KiB' -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Format-AllamaInlineProgress {
    param([string]$Action,[string]$Name,[long]$Processed,[long]$Total,[int]$Width)
    $contract = $script:AllamaUiContract
    $progress = $contract.progress
    $prefix = (' ' * [int]$contract.layout.indent) + $contract.layout.promptMarker + " $Action "
    $bytes = Format-AllamaByteCount -Bytes $Processed
    $fraction = if ($Total -gt 0) { [Math]::Min(1.0, $Processed / [double]$Total) } else { 0 }
    $percent = if ($Total -gt 0) { '{0,3}%  ' -f [Math]::Floor(100 * $fraction) } else { '' }
    $suffix = " $percent$bytes"
    $minimum = [int]$progress.minimumBarWidth
    $room = $Width - $prefix.Length - $suffix.Length - 3
    if ($room -lt $minimum) {
        $compact = ($percent + $bytes).Trim()
        return $compact.Substring(0,[Math]::Min($compact.Length,[Math]::Max(0,$Width)))
    }
    $limit = [Math]::Min(26,$room - $minimum)
    if ($limit -lt 6) { $Name = '' }
    elseif ($Name.Length -gt $limit) {
        $head = [int][Math]::Floor(($limit - 1) / 2)
        $Name = $Name.Substring(0,$head) + '…' + $Name.Substring($Name.Length - ($limit - 1 - $head))
    }
    $widthLimit = [Math]::Min([int]$progress.maximumBarWidth, $room - $Name.Length)
    $size = [Math]::Max($minimum,[Math]::Min([int]$progress.preferredBarWidth, $widthLimit))
    $filled = if ($Total -gt 0) { [int][Math]::Floor($size * $fraction) } else { [int][Math]::Floor($Processed / 65536) % $size }
    $bar = ([string]$progress.filledCharacter * $filled) + ([string]$progress.emptyCharacter * ($size - $filled))
    return "$prefix$Name [$bar]$suffix"
}

function Write-AllamaInlineProgress {
    [CmdletBinding()]
    param([string]$Action,[string]$Name,[long]$Processed,[long]$Total)
    try {
        if ([Console]::IsOutputRedirected) { return }
        $width = [Console]::WindowWidth - 1
        if ($width -le 0) { return }
        $line = Format-AllamaInlineProgress @PSBoundParameters -Width $width
        $tone = $script:AllamaUiContract.progress.tone
        $color = Get-AllamaUiToneColor -Contract $script:AllamaUiContract -Tone $tone
        $previousColor = [Console]::ForegroundColor
        try {
            [Console]::ForegroundColor = [ConsoleColor]$color
            [Console]::Write("`r" + $line.PadRight($width))
        } finally { [Console]::ForegroundColor = $previousColor }
    } catch [System.IO.IOException] { }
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

Export-ModuleMember -Function Format-AllamaInlineProgress, Save-AllamaDownload, Write-AllamaInlineProgress
