param(
    [Parameter(Mandatory = $true)][string]$ProjectRoot,
    [switch]$ApplyStagedUpdate,
    [string]$PayloadRoot,
    [string]$ArchivePath,
    [string]$DestinationPath,
    [string]$Version,
    [int]$ParentProcessId = 0,
    [long]$ParentStartedAtTicks = 0,
    [switch]$SkipRestart,
    [switch]$ValidateArchiveOnly
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Test-PathInside {
    param([string]$Root,[string]$Path)
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $pathFull = [IO.Path]::GetFullPath($Path)
    return $pathFull.StartsWith($rootFull,[StringComparison]::OrdinalIgnoreCase)
}

function Get-UpdateArchiveEntries {
    param([string]$ArchivePath)
    $archive = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        $entries = @()
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $totalLength = [long]0
        foreach ($entry in $archive.Entries) {
            if ([string]::IsNullOrWhiteSpace($entry.FullName)) { throw 'Архив содержит небезопасный путь.' }
            $entryName = $entry.FullName.Replace('\','/')
            $isDirectory = $entryName.EndsWith('/')
            $relativePath = $entryName.TrimEnd('/')
            if (-not $relativePath) { continue }
            $parts = @($relativePath.Split('/'))
            if (@($parts | Where-Object { $_ -in @('','.','..') -or $_ -match '[:<>"|?*]' }).Count -gt 0) { throw "Недопустимый путь в архиве: $entryName" }
            if ($relativePath -notmatch '^(start\.cmd|app/[A-Za-z0-9._/-]+|connectors/[A-Za-z0-9._/-]+)$') { throw "Архив содержит файл вне portable-приложения: $relativePath" }
            if (-not $seen.Add($relativePath)) { throw "Повторяющийся путь в архиве: $relativePath" }
            $fileType = ($entry.ExternalAttributes -shr 16) -band 0xF000
            if ($fileType -eq 0xA000) { throw "Символические ссылки в обновлении не поддерживаются: $relativePath" }
            if ($isDirectory) { continue }
            $totalLength += $entry.Length
            if ($totalLength -gt 268435456) { throw 'Распакованный архив превышает допустимый размер 256 MiB.' }
            $entries += [pscustomobject]@{ EntryName = $entry.FullName; RelativePath = $relativePath }
        }
        foreach ($requiredPath in @('start.cmd','app/start-allama.ps1','app/actions/updates/check-app-updates.ps1','app/actions/updates/install-app-update.ps1','app/lib/allama-state.psm1','app/lib/allama-ui.psm1','app/lib/allama-screens.psm1','app/ui/allama-ui-contract.js')) {
            if (-not $seen.Contains($requiredPath)) { throw "В архиве отсутствует обязательный файл: $requiredPath" }
        }
        return $entries
    } finally { $archive.Dispose() }
}

function Expand-ValidatedUpdateArchive {
    param([string]$ArchivePath,[string]$Destination)
    $entries = @(Get-UpdateArchiveEntries -ArchivePath $ArchivePath)
    if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Recurse -Force }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    $archiveName = [IO.Path]::GetFileName($ArchivePath)
    $totalBytes = [long]0
    foreach ($item in $entries) { $totalBytes += [long]$archive.GetEntry($item.EntryName).Length }
    $processedBytes = [long]0
    $lastProgressAt = Get-Date
    $lastPercent = -1
    $buffer = New-Object byte[] 65536
    try {
        Write-AllamaInlineProgress -Action 'Распаковка' -Name $archiveName -Processed 0 -Total $totalBytes
        foreach ($item in $entries) {
            $targetPath = Join-Path $Destination ($item.RelativePath.Replace('/',[IO.Path]::DirectorySeparatorChar))
            if (-not (Test-PathInside -Root $Destination -Path $targetPath)) { throw "Путь обновления выходит за каталог staging: $($item.RelativePath)" }
            $targetDirectory = Split-Path -Parent $targetPath
            New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
            $inputStream = $archive.GetEntry($item.EntryName).Open()
            try {
                $outputStream = [IO.File]::Open($targetPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try {
                    while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                        $outputStream.Write($buffer,0,$read)
                        $processedBytes += $read
                        $now = Get-Date
                        $percent = if ($totalBytes -gt 0) { [int][Math]::Floor(100 * $processedBytes / $totalBytes) } else { -1 }
                        if ($percent -ne $lastPercent -or ($now - $lastProgressAt).TotalMilliseconds -ge 250) {
                            Write-AllamaInlineProgress -Action 'Распаковка' -Name $archiveName -Processed $processedBytes -Total $totalBytes
                            $lastProgressAt = $now
                            $lastPercent = $percent
                        }
                    }
                } finally { $outputStream.Dispose() }
            } finally { $inputStream.Dispose() }
        }
        Write-AllamaInlineProgress -Action 'Распаковка' -Name $archiveName -Processed $processedBytes -Total $totalBytes
        try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { }
    } catch {
        try { if (-not [Console]::IsOutputRedirected) { [Console]::WriteLine() } } catch { }
        throw
    } finally { $archive.Dispose() }
    return $entries.Count
}

function Write-UpdateResult {
    param([string]$Root,[string]$State,[string]$TargetVersion,[string]$Message)
    $resultPath = Join-Path $Root 'data\staging\app-update-result.json'
    $result = [pscustomobject]@{ state = $State; version = $TargetVersion; message = $Message; completedAt = [DateTimeOffset]::UtcNow.ToString('o') }
    [IO.File]::WriteAllText($resultPath,(ConvertTo-Json -InputObject $result -Depth 5),[Text.UTF8Encoding]::new($false))
}

function Invoke-StagedUpdate {
    param([string]$Root,[string]$Payload,[string]$TargetVersion,[int]$WaitProcessId,[long]$WaitStartedAtTicks)
    while ($WaitProcessId -gt 0) {
        try {
            $parent = Get-Process -Id $WaitProcessId -ErrorAction Stop
            if ($WaitStartedAtTicks -gt 0 -and $parent.StartTime.ToUniversalTime().Ticks -ne $WaitStartedAtTicks) { break }
            Start-Sleep -Milliseconds 250
        } catch { break }
    }

    $stagingRoot = Join-Path $Root 'data\staging'
    if (-not (Test-PathInside -Root $stagingRoot -Path $Payload)) { throw 'Каталог распаковки обновления находится вне data/staging.' }
    $items = @(Get-ChildItem -LiteralPath $Payload -Recurse -File)
    if ($items.Count -eq 0) { throw 'Каталог распаковки обновления пуст.' }
    $stamp = [DateTimeOffset]::Now.ToString('yyyyMMdd-HHmmss-fff')
    $backupRoot = Join-Path (Join-Path $Root 'data\backups\app-updates') ("{0}-{1}" -f $TargetVersion,$stamp)
    $backupFilesRoot = Join-Path $backupRoot 'files'
    $registryPath = Join-Path $Root 'data\registry.json'
    $registryBackupPath = Join-Path $backupRoot 'registry.json'
    New-Item -ItemType Directory -Path $backupFilesRoot -Force | Out-Null
    if (Test-Path -LiteralPath $registryPath -PathType Leaf) { Copy-Item -LiteralPath $registryPath -Destination $registryBackupPath }

    $changes = @()
    foreach ($file in $items) {
        $payloadPrefix = [IO.Path]::GetFullPath($Payload).TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        $relativePath = $file.FullName.Substring($payloadPrefix.Length).Replace('\','/')
        if ($relativePath -notmatch '^(start\.cmd|app/[A-Za-z0-9._/-]+|connectors/[A-Za-z0-9._/-]+)$') { throw "Недопустимый путь в распакованном обновлении: $relativePath" }
        $destination = Join-Path $Root ($relativePath.Replace('/',[IO.Path]::DirectorySeparatorChar))
        if (-not (Test-PathInside -Root $Root -Path $destination)) { throw "Путь обновления выходит за каталог Allama: $relativePath" }
        $backupPath = Join-Path $backupFilesRoot ($relativePath.Replace('/',[IO.Path]::DirectorySeparatorChar))
        $destinationExists = Test-Path -LiteralPath $destination
        if ($destinationExists -and -not (Test-Path -LiteralPath $destination -PathType Leaf)) { throw "Путь файла обновления занят каталогом: $relativePath" }
        $existed = $destinationExists
        if ($existed) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $backupPath) -Force | Out-Null
            Copy-Item -LiteralPath $destination -Destination $backupPath
        }
        $changes += [pscustomobject]@{ RelativePath = $relativePath; Destination = $destination; BackupPath = $backupPath; Existed = $existed; Applied = $false }
    }

    try {
        foreach ($change in $changes) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $change.Destination) -Force | Out-Null
            $temporaryPath = "$($change.Destination).allama-update-$([guid]::NewGuid().ToString('N'))"
            Copy-Item -LiteralPath (Join-Path $Payload ($change.RelativePath.Replace('/',[IO.Path]::DirectorySeparatorChar))) -Destination $temporaryPath
            Move-Item -LiteralPath $temporaryPath -Destination $change.Destination -Force
            $change.Applied = $true
        }
        Write-UpdateResult -Root $Root -State 'installed' -TargetVersion $TargetVersion -Message ("Обновление Allama до версии {0} установлено." -f $TargetVersion)
    } catch {
        $applyError = $_.Exception.Message
        for ($index = $changes.Count - 1; $index -ge 0; $index--) {
            $change = $changes[$index]
            if (-not $change.Applied) { continue }
            if ($change.Existed -and (Test-Path -LiteralPath $change.BackupPath -PathType Leaf)) {
                Copy-Item -LiteralPath $change.BackupPath -Destination $change.Destination -Force
            } elseif (Test-Path -LiteralPath $change.Destination -PathType Leaf) {
                Remove-Item -LiteralPath $change.Destination -Force
            }
        }
        Write-UpdateResult -Root $Root -State 'failed' -TargetVersion $TargetVersion -Message ("Обновление не применено; прежние файлы восстановлены. {0}" -f $applyError)
    }

    $updateWorkRoot = Split-Path -Parent $Payload
    if (Test-PathInside -Root $stagingRoot -Path $updateWorkRoot) {
        try { Remove-Item -LiteralPath $updateWorkRoot -Recurse -Force -ErrorAction Stop } catch { }
    }
    if ($SkipRestart) { return }
    try { Start-Process -FilePath (Join-Path $Root 'start.cmd') -WorkingDirectory $Root } catch {
        Write-UpdateResult -Root $Root -State 'failed' -TargetVersion $TargetVersion -Message ("Файлы обработаны, но не удалось перезапустить Allama: {0}" -f $_.Exception.Message)
        throw
    }
}

$ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot)
if ($ValidateArchiveOnly) {
    if ($DestinationPath) {
        Import-Module (Join-Path $ProjectRoot 'app\lib\allama-download.psm1') -Force
        $validatedCount = Expand-ValidatedUpdateArchive -ArchivePath $ArchivePath -Destination $DestinationPath
    }
    else { $validatedCount = @(Get-UpdateArchiveEntries -ArchivePath $ArchivePath).Count }
    Write-Output $validatedCount
    return
}
if ($ApplyStagedUpdate) {
    try { Invoke-StagedUpdate -Root $ProjectRoot -Payload $PayloadRoot -TargetVersion $Version -WaitProcessId $ParentProcessId -WaitStartedAtTicks $ParentStartedAtTicks }
    catch {
        Write-UpdateResult -Root $ProjectRoot -State 'failed' -TargetVersion $Version -Message ("Обновление не применено: {0}" -f $_.Exception.Message)
        if (-not $SkipRestart) { Start-Process -FilePath (Join-Path $ProjectRoot 'start.cmd') -WorkingDirectory $ProjectRoot }
    }
    return
}

Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-download.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$paths = Get-AllamaPaths -ProjectRoot $ProjectRoot
$checkResult = & (Join-Path $ProjectRoot 'app\actions\updates\check-app-updates.ps1') -ProjectRoot $ProjectRoot -ForceCheck
if ($checkResult.Status -ne 'available') { throw 'Новая стабильная версия не найдена. Сначала проверь обновления.' }
$targetVersion = [string]$checkResult.AvailableVersion
if ($targetVersion -notmatch '^\d+\.\d+\.\d+$') { throw "Недопустимая версия обновления: $targetVersion" }
$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/a-rsah/allama/releases/latest' -Method Get -Headers @{ Accept = 'application/vnd.github+json'; 'User-Agent' = 'Allama-App-Updater' } -TimeoutSec 15 -ErrorAction Stop
$expectedTag = "v$targetVersion"
if ([string]$release.tag_name -cne $expectedTag -or $release.draft -or $release.prerelease) { throw 'Стабильный релиз изменился во время загрузки. Повтори проверку.' }
$archiveName = "allama-$targetVersion-windows-x64.zip"
$checksumName = "$archiveName.sha256"
$archiveAsset = @($release.assets | Where-Object { $_.name -ceq $archiveName }) | Select-Object -First 1
$checksumAsset = @($release.assets | Where-Object { $_.name -ceq $checksumName }) | Select-Object -First 1
if (-not $archiveAsset -or -not $checksumAsset) { throw "В релизе $expectedTag нет portable ZIP и SHA-256 sidecar." }
if ([long]$archiveAsset.size -le 0 -or [long]$archiveAsset.size -gt 268435456 -or [long]$checksumAsset.size -le 0 -or [long]$checksumAsset.size -gt 4096) { throw 'Размер файлов обновления выходит за допустимые пределы.' }
foreach ($asset in @($archiveAsset,$checksumAsset)) {
    $uri = [Uri][string]$asset.browser_download_url
    if ($uri.Scheme -cne 'https' -or $uri.Host -cne 'github.com' -or $uri.AbsolutePath -notlike "/a-rsah/allama/releases/download/$expectedTag/*") { throw 'GitHub вернул недопустимую ссылку на файл обновления.' }
}

$updateRoot = Join-Path $paths.Staging ("app-update-{0}" -f $targetVersion)
$archivePath = Join-Path $updateRoot $archiveName
$checksumPath = Join-Path $updateRoot $checksumName
$payloadPath = Join-Path $updateRoot 'payload'
if (Test-Path -LiteralPath $updateRoot) { Remove-Item -LiteralPath $updateRoot -Recurse -Force }
New-Item -ItemType Directory -Path $updateRoot -Force | Out-Null
try {
    Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text ("Скачиваю Allama {0}" -f $targetVersion)
    [void](Save-AllamaDownload -Uri ([uri][string]$archiveAsset.browser_download_url) -DestinationPath $archivePath -Name $archiveName -ExpectedBytes ([long]$archiveAsset.size) -TimeoutSeconds 120 -ShowProgress)
    Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Получаю SHA-256 sidecar'
    [void](Save-AllamaDownload -Uri ([uri][string]$checksumAsset.browser_download_url) -DestinationPath $checksumPath -Name $checksumName -ExpectedBytes ([long]$checksumAsset.size) -TimeoutSeconds 30)
    if ((Get-Item -LiteralPath $archivePath).Length -ne [long]$archiveAsset.size) { throw 'Размер portable-архива не совпадает с GitHub release metadata.' }
    $checksumText = Get-Content -LiteralPath $checksumPath -Raw -Encoding UTF8
    $checksumMatch = [regex]::Match($checksumText,'(?im)^\s*([0-9a-f]{64})\s+\*?' + [regex]::Escape($archiveName) + '\s*$')
    if (-not $checksumMatch.Success) { throw 'SHA-256 sidecar имеет неподдерживаемый формат.' }
    $actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -cne $checksumMatch.Groups[1].Value.ToLowerInvariant()) { throw 'SHA-256 portable-архива не совпадает с релизом.' }
    $fileCount = Expand-ValidatedUpdateArchive -ArchivePath $archivePath -Destination $payloadPath
} catch {
    throw "Не удалось подготовить обновление Allama: $($_.Exception.Message)"
}

$parentStartTicks = (Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks
$scriptLiteral = $PSCommandPath.Replace("'","''")
$rootLiteral = $ProjectRoot.Replace("'","''")
$payloadLiteral = $payloadPath.Replace("'","''")
$versionLiteral = $targetVersion.Replace("'","''")
$childCommand = "& '$scriptLiteral' -ProjectRoot '$rootLiteral' -ApplyStagedUpdate -PayloadRoot '$payloadLiteral' -Version '$versionLiteral' -ParentProcessId $PID -ParentStartedAtTicks $parentStartTicks"
$encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childCommand))
Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$encodedCommand) | Out-Null
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text ("Обновление {0} подготовлено · Allama закроется и запустится снова" -f $targetVersion)
