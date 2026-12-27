Import-Module (Join-Path $PSScriptRoot 'allama-ui.psm1') -Force

function New-AllamaServerConsoleState {
    return [pscustomobject]@{
        Slots = @{}
        LastProgressText = ''
        ProgressLineLength = 0
        ProgressVisible = $false
        LastProgressAt = [DateTime]::MinValue
        ActivityStarted = $false
    }
}

function ConvertFrom-AllamaServerLogRecord {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Record)

    $line = [string]$Record.Text
    $match = [regex]::Match($line,'^(?<timestamp>\d+(?:\.\d+){3})\s+(?<level>[A-Z])\s+(?<component>[A-Za-z0-9_-]+):?\s+(?<message>.*)$')
    if (-not $match.Success) {
        return [pscustomobject]@{ Kind = 'raw'; Level = 'info'; Component = ''; Timestamp = ''; Message = $line; Stream = [string]$Record.Stream }
    }

    $levelCode = $match.Groups['level'].Value
    $level = switch ($levelCode) {
        { $_ -in @('E','F') } { 'error'; break }
        'W' { 'warning'; break }
        'I' { 'info'; break }
        { $_ -in @('D','T') } { 'debug'; break }
        default { 'info' }
    }
    $component = $match.Groups['component'].Value
    $message = $match.Groups['message'].Value
    $tokenMatch = [regex]::Match($message,"control-looking token:\s*(?<id>\d+)\s+'(?<token>.*?)' was not control-type")
    if ($level -eq 'warning' -and $tokenMatch.Success) {
        return [pscustomobject]@{
            Kind = 'tokenizer-warning'; Level = $level; Component = $component
            Timestamp = $match.Groups['timestamp'].Value; Message = $message; Stream = [string]$Record.Stream
            TokenId = [int]$tokenMatch.Groups['id'].Value; Token = $tokenMatch.Groups['token'].Value; DetailType = 'control-looking'
        }
    }
    $eogMatch = [regex]::Match($message,"'(?<token>.*?)' is a normal token here, removing it from EOG list")
    if ($level -eq 'warning' -and $eogMatch.Success) {
        return [pscustomobject]@{
            Kind = 'tokenizer-warning'; Level = $level; Component = $component
            Timestamp = $match.Groups['timestamp'].Value; Message = $message; Stream = [string]$Record.Stream
            TokenId = $null; Token = $eogMatch.Groups['token'].Value; DetailType = 'eog-removal'
        }
    }

    $kind = if ($level -eq 'error') { 'error' } elseif ($level -eq 'warning') { 'warning' } elseif ($level -eq 'info') { 'info' } else { 'diagnostic' }
    return [pscustomobject]@{
        Kind = $kind; Level = $level; Component = $component
        Timestamp = $match.Groups['timestamp'].Value; Message = $message; Stream = [string]$Record.Stream
    }
}

function Add-AllamaServerLogRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)]$Record
    )

    $event = ConvertFrom-AllamaServerLogRecord -Record $Record
    if ($event.Kind -eq 'tokenizer-warning') { return @() }
    if ($event.Kind -eq 'info' -or $event.Kind -eq 'diagnostic') { return @() }
    if ($event.Kind -eq 'raw') {
        return @([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = $event.Message })
    }

    if ($event.Kind -eq 'warning' -and $event.Message -match '(?i)no API key is set.*CORS allows all origins') {
        return @([pscustomobject]@{ Kind = 'line'; Status = 'warn'; Text = 'API-ключ не задан · CORS открыт для всех источников' })
    }
    $status = if ($event.Kind -eq 'error') { 'error' } else { 'warn' }
    $prefix = if ($event.Component) { "$($event.Component): " } else { '' }
    return @([pscustomobject]@{ Kind = 'line'; Status = $status; Text = ($prefix + $event.Message) })
}

function ConvertFrom-AllamaServerSlots {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object[]]$Slots)

    $snapshots = New-Object 'System.Collections.Generic.List[object]'
    foreach ($slot in $Slots) {
        $idProperty = $slot.PSObject.Properties['id']
        if (-not $idProperty) { continue }
        $taskIdProperty = $slot.PSObject.Properties['id_task']
        $nextToken = $slot.next_token
        if ($nextToken -is [array] -or $nextToken -is [System.Collections.IList]) { $nextToken = @($nextToken) | Select-Object -First 1 }
        $decoded = 0
        $decodedProperty = $slot.PSObject.Properties['n_decoded']
        if ($decodedProperty) { $decoded = [int]$decodedProperty.Value }
        elseif ($nextToken -and $nextToken.PSObject.Properties['n_decoded']) { $decoded = [int]$nextToken.n_decoded }
        $snapshots.Add([pscustomobject]@{
            SlotId = [int]$idProperty.Value
            TaskId = if ($taskIdProperty) { [string]$taskIdProperty.Value } else { '' }
            HasTask = [bool]$taskIdProperty
            IsProcessing = [bool]$slot.is_processing
            PromptTokens = [int]$slot.n_prompt_tokens
            PromptProcessed = [int]$slot.n_prompt_tokens_processed
            PromptCached = [int]$slot.n_prompt_tokens_cache
            GeneratedTokens = $decoded
        })
    }
    return $snapshots.ToArray()
}

function Test-AllamaServerWebUiResponse {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][int]$StatusCode,[string]$ContentType)
    return ($StatusCode -ge 200 -and $StatusCode -lt 300 -and $ContentType -match '(?i)^text/html(?:\s*;|$)')
}

function Get-AllamaServerWebUiStatus {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][uri]$Uri,[int]$TimeoutMilliseconds = 1500)
    $request = [Net.HttpWebRequest]::Create($Uri)
    $request.Method = 'GET'
    $request.Timeout = [Math]::Max(250,$TimeoutMilliseconds)
    $request.ReadWriteTimeout = $request.Timeout
    $request.AllowAutoRedirect = $true
    $request.KeepAlive = $false
    $response = $null
    $failedResponse = $null
    try {
        $response = [Net.HttpWebResponse]$request.GetResponse()
        $statusCode = [int]$response.StatusCode
        $available = Test-AllamaServerWebUiResponse -StatusCode $statusCode -ContentType ([string]$response.ContentType)
        return [pscustomobject]@{
            State = if ($available) { 'available' } elseif ($statusCode -eq 404) { 'missing' } else { 'unknown' }
            Available = $available
            StatusCode = $statusCode
            Uri = [string]$Uri
        }
    } catch [Net.WebException] {
        $failedResponse = $_.Exception.Response -as [Net.HttpWebResponse]
        $statusCode = if ($failedResponse) { [int]$failedResponse.StatusCode } else { 0 }
        $contentType = if ($failedResponse) { [string]$failedResponse.ContentType } else { '' }
        $available = Test-AllamaServerWebUiResponse -StatusCode $statusCode -ContentType $contentType
        return [pscustomobject]@{
            State = if ($available) { 'available' } elseif ($statusCode -eq 404) { 'missing' } else { 'unknown' }
            Available = $available
            StatusCode = $statusCode
            Uri = [string]$Uri
        }
    } catch {
        return [pscustomobject]@{ State = 'unknown'; Available = $false; StatusCode = 0; Uri = [string]$Uri }
    } finally {
        if ($response) { $response.Dispose() }
        if ($failedResponse) { $failedResponse.Dispose() }
    }
}

function Update-AllamaServerConsoleSlots {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][object[]]$Slots,
        [DateTime]$Now = [DateTime]::UtcNow
    )

    $completed = New-Object 'System.Collections.Generic.List[object]'
    $active = @{}
    $progressParts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($snapshot in @(ConvertFrom-AllamaServerSlots -Slots $Slots)) {
        $key = [string]$snapshot.SlotId
        $previous = $State.Slots[$key]
        if (-not $snapshot.IsProcessing) {
            if ($previous) {
                $finalTokens = if ($snapshot.HasTask -and $snapshot.TaskId -ceq $previous.TaskId) { $snapshot.GeneratedTokens } else { $previous.GeneratedTokens }
                $promptTokens = if ($snapshot.PromptTokens -gt 0) { $snapshot.PromptTokens } else { $previous.PromptTokens }
                $suffix = if ($previous.Rate -gt 0 -and $finalTokens -ge 10) { ' · сред. {0} ток/с' -f ([Math]::Round($previous.Rate,1)) } else { '' }
                $completed.Add([pscustomobject]@{ Kind = 'line'; Status = 'ok'; Text = ('Запрос #{0} завершён · вход {1} · ответ {2} ток.{3}' -f $previous.TaskId,$promptTokens,$finalTokens,$suffix) })
            }
            continue
        }

        if ($previous -and $snapshot.HasTask -and $snapshot.TaskId -cne $previous.TaskId) {
            $completed.Add([pscustomobject]@{ Kind = 'line'; Status = 'ok'; Text = ('Запрос #{0} завершён · вход {1} · ответ {2} ток.' -f $previous.TaskId,$previous.PromptTokens,$previous.GeneratedTokens) })
            $previous = $null
        }
        $generationStartedAt = if ($previous -and $previous.GenerationStartedAt) { [DateTime]$previous.GenerationStartedAt } else { $null }
        $generationStartTokens = if ($previous) { [int]$previous.GenerationStartTokens } else { 0 }
        if ($snapshot.GeneratedTokens -gt 0 -and -not $generationStartedAt) {
            $generationStartedAt = $Now
            $generationStartTokens = $snapshot.GeneratedTokens
        }
        $rate = 0.0
        if ($generationStartedAt) {
            $elapsed = ($Now - $generationStartedAt).TotalSeconds
            $generatedSinceStart = $snapshot.GeneratedTokens - $generationStartTokens
            if ($elapsed -ge 1 -and $generatedSinceStart -ge 10) { $rate = $generatedSinceStart / $elapsed }
        }

        $current = [pscustomobject]@{
            SlotId = $snapshot.SlotId; TaskId = $snapshot.TaskId; PromptTokens = $snapshot.PromptTokens
            PromptProcessed = $snapshot.PromptProcessed; PromptCached = $snapshot.PromptCached
            GeneratedTokens = $snapshot.GeneratedTokens; Rate = $rate
            GenerationStartedAt = $generationStartedAt; GenerationStartTokens = $generationStartTokens
        }
        $active[$key] = $current
        if ($snapshot.GeneratedTokens -gt 0) {
            $rateText = if ($rate -gt 0) { ' · сред. {0} ток/с' -f ([Math]::Round($rate,1)) } else { '' }
            $progressParts.Add(('Запрос #{0} · {1} ток.{2}' -f $snapshot.TaskId,$snapshot.GeneratedTokens,$rateText))
        } else {
            $progressParts.Add(('Запрос #{0} · обработка входа {1}/{2} ток.' -f $snapshot.TaskId,($snapshot.PromptProcessed + $snapshot.PromptCached),$snapshot.PromptTokens))
        }
    }

    $State.Slots = $active
    $events = New-Object 'System.Collections.Generic.List[object]'
    foreach ($event in $completed) { $events.Add($event) }
    if ($progressParts.Count -gt 0) {
        $progressText = $progressParts -join '  |  '
        if ($progressText -cne $State.LastProgressText -and ($Now - $State.LastProgressAt).TotalMilliseconds -ge 400) {
            $events.Add([pscustomobject]@{ Kind = 'progress'; Status = 'info'; Text = $progressText })
            $State.LastProgressText = $progressText
            $State.LastProgressAt = $Now
        }
    } else { $State.LastProgressText = '' }
    return $events.ToArray()
}

function Write-AllamaServerConsoleEvent {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$State,[Parameter(Mandatory = $true)]$Contract,[Parameter(Mandatory = $true)]$Event)

    $statusName = if ($Event.PSObject.Properties['Status']) { [string]$Event.Status } else { 'info' }
    $statusProperty = $Contract.statuses.PSObject.Properties[$statusName]
    if (-not $statusProperty) { throw "Server console event references unknown UI status '$statusName'." }
    $toneProperty = $Contract.tones.PSObject.Properties[[string]$statusProperty.Value.tone]
    if (-not $toneProperty) { throw "UI status '$statusName' references an unknown tone." }
    $marker = [string]$statusProperty.Value.marker
    $tone = [string]$toneProperty.Value.terminal
    $line = (' ' * [int]$Contract.layout.indent) + $marker + ' ' + (Format-AllamaUiText -Text ([string]$Event.Text))
    $isRequestActivity = $Event.Kind -ceq 'progress' -or ($Event.Kind -ceq 'line' -and [string]$Event.Text -match '^Запрос #')
    if ($isRequestActivity -and -not $State.ActivityStarted) {
        Complete-AllamaServerConsoleProgress -State $State
        Write-Host ''
        $State.ActivityStarted = $true
    }
    if ($Event.Kind -eq 'progress') {
        $padding = [Math]::Max(0,[int]$State.ProgressLineLength - $line.Length)
        Write-Host -NoNewline ("`r" + $line + (' ' * $padding)) -ForegroundColor $tone
        $State.ProgressVisible = $true
        $State.ProgressLineLength = $line.Length
        return
    }
    Complete-AllamaServerConsoleProgress -State $State
    Write-Host $line -ForegroundColor $tone
}

function Complete-AllamaServerConsoleProgress {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$State)
    if ($State.ProgressVisible) { Write-Host ''; $State.ProgressVisible = $false; $State.ProgressLineLength = 0 }
}

function Write-AllamaServerStartup {
    param($State, $Contract)
    Write-AllamaServerConsoleEvent -State $State -Contract $Contract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Запускаю сервер, загружаю модель и подбираю контекст…' })
}

function Write-AllamaServerReady {
    param($State, $Contract, [int]$ActualContext)
    Write-AllamaServerConsoleEvent -State $State -Contract $Contract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'ok'; Text = "Модель готова · контекст $ActualContext токенов" })
}

function Write-AllamaWebUiStatus {
    param($State, $Contract, $WebUiStatus, [uri]$WebUiUri)
    if ($webUiStatus.Available) {
        Write-AllamaServerConsoleEvent -State $State -Contract $Contract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = "Веб-чат · $webUiUri" })
    } elseif ($webUiStatus.State -ceq 'missing') {
        Write-AllamaServerConsoleEvent -State $State -Contract $Contract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Веб-чат не включён в эту сборку движка' })
    } else {
        Write-AllamaServerConsoleEvent -State $State -Contract $Contract -Event ([pscustomobject]@{ Kind = 'line'; Status = 'info'; Text = 'Не удалось проверить встроенный веб-чат; API продолжает работать' })
    }
}

Export-ModuleMember -Function Write-AllamaServerStartup, Write-AllamaServerReady, Write-AllamaWebUiStatus, New-AllamaServerConsoleState, ConvertFrom-AllamaServerLogRecord, Add-AllamaServerLogRecord, ConvertFrom-AllamaServerSlots, Test-AllamaServerWebUiResponse, Get-AllamaServerWebUiStatus, Update-AllamaServerConsoleSlots, Write-AllamaServerConsoleEvent, Complete-AllamaServerConsoleProgress
