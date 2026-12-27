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

        $records.Add([pscustomobject]@{ Stream = [string]$stream.Name; Text = [string]$line })
        $stream.Task = $stream.Reader.ReadLineAsync()
    }
    return $records.ToArray()
}

Export-ModuleMember -Function New-AllamaProcessOutputStreams, Read-AllamaProcessOutput
