function New-AllamaProcessOutputStreams {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][Diagnostics.Process]$Process)

    return @(
        [pscustomobject]@{ Name = 'stdout'; Reader = $Process.StandardOutput; Task = $Process.StandardOutput.ReadLineAsync(); Eof = $false },
        [pscustomobject]@{ Name = 'stderr'; Reader = $Process.StandardError; Task = $Process.StandardError.ReadLineAsync(); Eof = $false }
    )
}

function Read-AllamaProcessOutput {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object[]]$Streams)

    $records = New-Object 'System.Collections.Generic.List[object]'
    foreach ($stream in $Streams) {
        if (-not $stream.Task.IsCompleted) { continue }
        $line = $stream.Task.Result
        if ($null -eq $line) { $stream.Eof = $true; continue }

        $tone = 'muted'
        $marker = '[i]'
        if ($line -match '(?i)(?:^|\s)(?:E|ERROR|FATAL)(?:\s|:|$)') { $tone = 'error'; $marker = '[x]' }
        elseif ($line -match '(?i)(?:^|\s)(?:W|WARN|WARNING)(?:\s|:|$)') { $tone = 'warning'; $marker = '[!]'}
        elseif ($line -match '(?i)(?:^|\s)(?:I|INFO)(?:\s|:|$)') { $tone = 'text' }

        $records.Add([pscustomobject]@{ Stream = [string]$stream.Name; Text = [string]$line; Marker = $marker; Tone = $tone })
        $stream.Task = $stream.Reader.ReadLineAsync()
    }
    return $records.ToArray()
}

Export-ModuleMember -Function New-AllamaProcessOutputStreams, Read-AllamaProcessOutput
