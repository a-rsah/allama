param(
    [string]$SourcePath,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$OpenCodeConfigPath = (Join-Path (Join-Path $HOME '.config\opencode') 'opencode.json'),
    [string]$Family,
    [string]$ParameterCount,
    [string]$Quantization,
    [switch]$ReplaceExisting
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'app\lib\LocalAI.State.psm1') -Force
$Paths = Initialize-LocalAIState -ProjectRoot $ProjectRoot

if (-not $SourcePath) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Title = 'Выбери GGUF-файл модели'
        $picker.Filter = 'GGUF model (*.gguf)|*.gguf|All files (*.*)|*.*'
        $picker.Multiselect = $false
        if ($picker.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $SourcePath = $picker.FileName }
    } catch {
        $SourcePath = Read-Host 'Укажи полный путь к GGUF-файлу'
    }
}
if (-not $SourcePath) { throw 'Файл модели не выбран.' }
$SourcePath = (Resolve-Path -LiteralPath $SourcePath).Path
if ([IO.Path]::GetExtension($SourcePath) -ine '.gguf') { throw 'Поддерживаются только файлы с расширением .gguf.' }
$header = New-Object byte[] 4
$stream = [IO.File]::OpenRead($SourcePath)
try { $bytesRead = $stream.Read($header, 0, 4) } finally { $stream.Dispose() }
if ($bytesRead -ne 4 -or [Text.Encoding]::ASCII.GetString($header) -cne 'GGUF') {
    throw 'Файл имеет расширение .gguf, но в нём не найден заголовок GGUF.'
}

$sourceFiles = @(Get-GGUFSegmentSet -SourcePath $SourcePath)

$baseForDefaults = [IO.Path]::GetFileNameWithoutExtension($sourceFiles[0].Name)
$baseForDefaults = [regex]::Replace($baseForDefaults, '-\d{5}-of-\d{5}$', '')
$quantMatch = [regex]::Match($baseForDefaults, '(?i)(IQ\d(?:_[A-Z0-9]+)*|Q\d(?:_[A-Z0-9]+)*|BF16|F16|F32|F8(?:_[A-Z0-9]+)*)$')
$quantDefault = if ($quantMatch.Success) { $quantMatch.Value.ToUpperInvariant() } else { '' }
$withoutQuant = if ($quantMatch.Success) { $baseForDefaults.Substring(0, $quantMatch.Index).TrimEnd('-', '_', ' ') } else { $baseForDefaults }
$parameterMatch = [regex]::Match($withoutQuant, '(?i)(\d+(?:\.\d+)?[BM])')
$parameterDefault = if ($parameterMatch.Success) { $parameterMatch.Value.ToUpperInvariant() } else { '' }
$familyDefault = if ($parameterMatch.Success) { $withoutQuant.Substring(0, $parameterMatch.Index).TrimEnd('-', '_', ' ') } else { $withoutQuant }
if (-not $Family) { $Family = Read-Host "Название модели и версии [$familyDefault]" }
if (-not $Family) { $Family = $familyDefault }
if (-not $ParameterCount) { $ParameterCount = Read-Host "Количество параметров [$parameterDefault]" }
if (-not $ParameterCount) { $ParameterCount = $parameterDefault }
if (-not $Quantization) { $Quantization = Read-Host "Квантование [$quantDefault]" }
if (-not $Quantization) { $Quantization = $quantDefault }
if (-not $Family) { throw 'Model family name cannot be empty.' }
$family = $Family.Trim()
$parameterCount = $ParameterCount.Trim().ToUpperInvariant()
$quantization = $Quantization.Trim().ToUpperInvariant()
if ($parameterCount -notmatch '^[\p{L}\p{N}][\p{L}\p{N}._+-]{0,23}$') { throw "Invalid model parameter count: $ParameterCount" }
if ($quantization -notmatch '^[\p{L}\p{N}][\p{L}\p{N}._+-]{0,31}$') { throw "Invalid model quantization: $Quantization" }
if (-not $family -or -not $parameterCount -or -not $quantization) { throw 'Не удалось определить имя, количество параметров и квантование; укажи их в запросах.' }

$identity = "$($family.ToLowerInvariant())|$parameterCount|$quantization"
$id = $identity.ToLowerInvariant()
$id = [regex]::Replace($id, '[^a-z0-9._-]+', '-')
$id = [regex]::Replace($id, '-{2,}', '-').Trim([char[]]@('-', '.'))
if (-not $id) { $id = 'model' }
$hashAlgorithm = [Security.Cryptography.SHA256]::Create()
try { $identityHash = [BitConverter]::ToString($hashAlgorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($identity))).Replace('-', '').Substring(0, 10).ToLowerInvariant() }
finally { $hashAlgorithm.Dispose() }
$id = "$id-$identityHash"
$displayName = "$family $parameterCount ($quantization)"
$registry = Read-LocalAIRegistry -Paths $Paths
$existing = @($registry.models | Where-Object { $_.id -ceq $id }) | Select-Object -First 1
if ($existing) {
    if (-not $ReplaceExisting) {
        $replace = Read-Host "Модель '$id' уже зарегистрирована. Обновить её запись и файлы? Введи Y для подтверждения"
        if ($replace -notmatch '^(?i)y$') { Write-Host 'Добавление отменено.'; return }
    }
}
$usedPorts = @($registry.models | Where-Object { $_.id -cne $id -and $_.port } | ForEach-Object { [int]$_.port })
$port = if ($existing -and $existing.port) { [int]$existing.port } else { $candidate = 9932; while ($candidate -in $usedPorts) { $candidate++ }; $candidate }
if ($port -lt 1024 -or $port -gt 65535) { throw "Invalid or exhausted local model port: $port" }
$modelEntry = [pscustomobject]@{
    id = $id; family = $family; parameterCount = $parameterCount; quantization = $quantization
    displayName = $displayName; file = $sourceFiles[0].Name
    files = @($sourceFiles | ForEach-Object { $_.Name }); apiAlias = $id; port = $port
    outputLimit = if ($existing -and $existing.outputLimit) { [int]$existing.outputLimit } else { 8192 }
    reasoning = if ($existing -and $existing.reasoning) { [string]$existing.reasoning } else { 'auto' }
    modalities = if ($existing -and $existing.modalities) { @($existing.modalities) } else { @('text') }
}

$modelsDirectory = Join-Path $ProjectRoot 'models'
New-Item -ItemType Directory -Path $modelsDirectory -Force | Out-Null
$otherModelFiles = @($registry.models | Where-Object { $_.id -cne $id } | ForEach-Object { @($_.files) + @($_.file) } | Where-Object { $_ } | Sort-Object -Unique)
$existingModelFiles = if ($existing) { @(@($existing.files) + @($existing.file) | Where-Object { $_ } | Sort-Object -Unique) } else { @() }
foreach ($sourceFile in $sourceFiles) {
    if ($sourceFile.Name -in $otherModelFiles) { throw "GGUF file is already used by another registered model: $($sourceFile.Name)" }
    $destination = Join-Path $modelsDirectory $sourceFile.Name
    if ((Test-Path -LiteralPath $destination) -and [IO.Path]::GetFullPath($SourcePath) -ine [IO.Path]::GetFullPath($destination)) {
        if ($sourceFile.Name -notin $existingModelFiles) { throw "Destination already exists and is not part of this model: $destination" }
    }
}

$stageDirectory = Join-Path $Paths.Data (Join-Path 'staging' ("model-$id-$([guid]::NewGuid().ToString('N'))"))
$backupDirectory = Join-Path $Paths.Data (Join-Path 'backups\models' (Join-Path $id ("$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')-$([guid]::NewGuid().ToString('N'))")))
New-Item -ItemType Directory -Path $stageDirectory -Force | Out-Null
$movedOldFiles = @()
$installedFiles = @()
try {
    foreach ($sourceFile in $sourceFiles) {
        Copy-Item -LiteralPath $sourceFile.FullName -Destination (Join-Path $stageDirectory $sourceFile.Name)
    }
    $oldFiles = @()
    if ($existing) { $oldFiles = @(@($existing.files) + @($existing.file) | Where-Object { $_ } | Sort-Object -Unique) }
    $oldFiles = @($oldFiles | Where-Object { $_ -notin $otherModelFiles })
    foreach ($oldFile in $oldFiles) {
        $oldPath = Join-Path $modelsDirectory $oldFile
        if (Test-Path -LiteralPath $oldPath -PathType Leaf) {
            New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
            Move-Item -LiteralPath $oldPath -Destination (Join-Path $backupDirectory $oldFile)
            $movedOldFiles += $oldFile
        }
    }
    foreach ($sourceFile in $sourceFiles) {
        $destination = Join-Path $modelsDirectory $sourceFile.Name
        Move-Item -LiteralPath (Join-Path $stageDirectory $sourceFile.Name) -Destination $destination
        $installedFiles += $sourceFile.Name
    }
    $registry.models = @($registry.models | Where-Object { $_.id -cne $id }) + @($modelEntry)
    Write-LocalAIRegistry -Paths $Paths -Registry $registry
} catch {
    foreach ($installedFile in $installedFiles) {
        Remove-Item -LiteralPath (Join-Path $modelsDirectory $installedFile) -Force -ErrorAction SilentlyContinue
    }
    foreach ($oldFile in $movedOldFiles) {
        $backupPath = Join-Path $backupDirectory $oldFile
        if (Test-Path -LiteralPath $backupPath) { Move-Item -LiteralPath $backupPath -Destination (Join-Path $modelsDirectory $oldFile) -Force }
    }
    throw
} finally {
    if (Test-Path -LiteralPath $stageDirectory) { Remove-Item -LiteralPath $stageDirectory -Recurse -Force -ErrorAction SilentlyContinue }
}

try {
    & (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path 'connectors\opencode\Install-OpenCode.ps1') -ProjectRoot $ProjectRoot -ConfigPath $OpenCodeConfigPath
} catch {
    throw "Model '$displayName' was saved locally, but OpenCode sync failed. Choose 'Обновить коннектор OpenCode' to retry. $($_.Exception.Message)"
}
Write-Host "Модель добавлена: $displayName"
Write-Host "Файл: $(Join-Path $modelsDirectory $modelEntry.file)"
