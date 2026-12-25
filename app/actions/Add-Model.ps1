param([string]$SourcePath)

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

if (-not $SourcePath) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Title = 'Выбери GGUF-файл модели'
        $picker.Filter = 'GGUF model (*.gguf)|*.gguf|All files (*.*)|*.*'
        $picker.Multiselect = $false
        if ($picker.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $SourcePath = $picker.FileName
        }
    } catch {
        $SourcePath = Read-Host 'Укажи полный путь к GGUF-файлу'
    }
}

if (-not $SourcePath) { throw 'Файл модели не выбран.' }
$SourcePath = (Resolve-Path -LiteralPath $SourcePath).Path
if ([IO.Path]::GetExtension($SourcePath) -ine '.gguf') {
    throw 'Поддерживаются только файлы с расширением .gguf.'
}
$header = New-Object byte[] 4
$stream = [IO.File]::OpenRead($SourcePath)
try { $bytesRead = $stream.Read($header, 0, 4) } finally { $stream.Dispose() }
if ($bytesRead -ne 4 -or [Text.Encoding]::ASCII.GetString($header) -cne 'GGUF') {
    throw 'Файл имеет расширение .gguf, но в нём не найден заголовок GGUF.'
}

$sourceBase = [IO.Path]::GetFileNameWithoutExtension($SourcePath)
$split = [regex]::Match($sourceBase, '^(?<prefix>.+)-(?<part>\d{5})-of-(?<count>\d{5})$')
$sourceFiles = @()
if ($split.Success) {
    $count = [int]$split.Groups['count'].Value
    $pattern = '^' + [regex]::Escape($split.Groups['prefix'].Value) + '-\d{5}-of-' + $split.Groups['count'].Value + '\.gguf$'
    $sourceFiles = @(Get-ChildItem -LiteralPath (Split-Path -Parent $SourcePath) -File | Where-Object { $_.Name -match $pattern } | Sort-Object Name)
    if ($sourceFiles.Count -ne $count) {
        throw "GGUF-файл выглядит частью набора из $count сегментов, но рядом найдено только $($sourceFiles.Count)."
    }
} else {
    $sourceFiles = @(Get-Item -LiteralPath $SourcePath)
}

$baseForDefaults = [IO.Path]::GetFileNameWithoutExtension($sourceFiles[0].Name)
$baseForDefaults = [regex]::Replace($baseForDefaults, '-\d{5}-of-\d{5}$', '')
$quantMatch = [regex]::Match($baseForDefaults, '(?i)(IQ\d(?:_[A-Z0-9]+)*|Q\d(?:_[A-Z0-9]+)*|BF16|F16|F32|F8(?:_[A-Z0-9]+)*)$')
$quantDefault = if ($quantMatch.Success) { $quantMatch.Value.ToUpperInvariant() } else { '' }
$withoutQuant = if ($quantMatch.Success) { $baseForDefaults.Substring(0, $quantMatch.Index).TrimEnd('-', '_', ' ') } else { $baseForDefaults }
$parameterMatch = [regex]::Match($withoutQuant, '(?i)(\d+(?:\.\d+)?[BM])')
$parameterDefault = if ($parameterMatch.Success) { $parameterMatch.Value.ToUpperInvariant() } else { '' }
$familyDefault = if ($parameterMatch.Success) { $withoutQuant.Substring(0, $parameterMatch.Index).TrimEnd('-', '_', ' ') } else { $withoutQuant }

$family = Read-Host "Название модели и версии [$familyDefault]"
if (-not $family) { $family = $familyDefault }
$parameterCount = Read-Host "Количество параметров [$parameterDefault]"
if (-not $parameterCount) { $parameterCount = $parameterDefault }
$quantization = Read-Host "Квантование [$quantDefault]"
if (-not $quantization) { $quantization = $quantDefault }
if (-not $family -or -not $parameterCount -or -not $quantization) {
    throw 'Не удалось определить имя, количество параметров и квантование; укажи их в запросах.'
}

$id = "$family-$parameterCount-$quantization".ToLowerInvariant()
$id = [regex]::Replace($id, '[^a-z0-9._-]+', '-')
$id = [regex]::Replace($id, '-{2,}', '-').Trim([char[]]@('-', '.'))
if (-not $id) { throw 'Не удалось получить безопасный ID модели из введённых значений.' }
$displayName = "$family $parameterCount ($quantization)"
$apiAlias = $id
$registryPath = Join-Path $ProjectRoot 'models\registry.json'
$registry = if (Test-Path -LiteralPath $registryPath) { Get-Content -LiteralPath $registryPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{ schemaVersion = 1; models = @() } }
$existing = @($registry.models | Where-Object { $_.id -ceq $id }) | Select-Object -First 1
if ($existing) {
    $replace = Read-Host "Модель '$id' уже зарегистрирована. Обновить её запись и файлы? Введи Y для подтверждения"
    if ($replace -notmatch '^(?i)y$') { Write-Host 'Добавление отменено.'; exit 0 }
}
$highestPort = if (@($registry.models | Where-Object { $_.port }).Count -gt 0) { [int](($registry.models | Measure-Object -Property port -Maximum).Maximum) } else { 9931 }
$port = if ($existing -and $existing.port) { [int]$existing.port } else { [Math]::Max(9932, $highestPort + 1) }

$modelsDirectory = Join-Path $ProjectRoot 'models'
New-Item -ItemType Directory -Path $modelsDirectory -Force | Out-Null
foreach ($sourceFile in $sourceFiles) {
    $destination = Join-Path $modelsDirectory $sourceFile.Name
    $sameFile = [IO.Path]::GetFullPath($sourceFile.FullName) -ieq [IO.Path]::GetFullPath($destination)
    if ($sameFile) { continue }
    if (Test-Path -LiteralPath $destination) {
        if (-not $existing) { throw "Destination already exists and is not registered: $destination" }
        $backup = "$destination.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $destination -Destination $backup
        Write-Host "Старая копия сохранена: $backup"
    }
    Copy-Item -LiteralPath $sourceFile.FullName -Destination $destination -Force
}

$modelEntry = [pscustomobject]@{
    id = $id
    family = $family
    parameterCount = $parameterCount
    quantization = $quantization
    displayName = $displayName
    file = $sourceFiles[0].Name
    files = @($sourceFiles | ForEach-Object { $_.Name })
    apiAlias = $apiAlias
    port = $port
    outputLimit = 8192
    reasoning = 'auto'
    modalities = @('text')
}
$registry.models = @($registry.models | Where-Object { $_.id -cne $id }) + @($modelEntry)
Write-Utf8NoBom -Path $registryPath -Content (ConvertTo-Json -InputObject $registry -Depth 100)

$connectorDirectory = Join-Path $ProjectRoot 'connectors\opencode'
$templatePath = Join-Path $connectorDirectory 'opencode.json'
$template = Get-Content -LiteralPath $templatePath -Raw | ConvertFrom-Json
$localProvider = $template.providers.local
if (-not $localProvider.models) {
    Add-Member -InputObject $localProvider -MemberType NoteProperty -Name 'models' -Value ([pscustomobject]@{})
}
$modelConfig = [pscustomobject]@{
    modelID = $apiAlias
    name = $displayName
    settings = [pscustomobject]@{ baseURL = "http://127.0.0.1:$port/v1" }
    limit = [pscustomobject]@{ context = 4096; output = 4096 }
    capabilities = [pscustomobject]@{ tools = $true; input = @('text'); output = @('text') }
}
if ($localProvider.models.PSObject.Properties[$id]) {
    $localProvider.models.$id = $modelConfig
} else {
    Add-Member -InputObject $localProvider.models -MemberType NoteProperty -Name $id -Value $modelConfig
}
if (-not $template.model) { $template.model = "local/$id" }
Write-Utf8NoBom -Path $templatePath -Content (ConvertTo-Json -InputObject $template -Depth 100)

$launcherDirectory = Join-Path (Join-Path $ProjectRoot 'launchers') $id
New-Item -ItemType Directory -Path $launcherDirectory -Force | Out-Null
@"
@echo off
chcp 65001 >nul
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0$id.ps1"
exit /b %ERRORLEVEL%
"@ | ForEach-Object { Write-Utf8NoBom -Path (Join-Path $launcherDirectory "$id.cmd") -Content $_ }
@"
`$ErrorActionPreference = 'Stop'
`$runner = Join-Path (Split-Path -Parent `$PSScriptRoot) 'Start-Model.ps1'
& `$runner -ModelId '$id'
exit `$LASTEXITCODE
"@ | ForEach-Object { Write-Utf8NoBom -Path (Join-Path $launcherDirectory "$id.ps1") -Content $_ }

$documentationPath = Join-Path $ProjectRoot 'docs\models.md'
$rows = @('# Каталог моделей', '', '| Модель | GGUF-файл | API alias | Порт |', '| --- | --- | --- | ---: |')
foreach ($registeredModel in @($registry.models | Sort-Object displayName)) {
    $rows += "| $($registeredModel.displayName) | ``$($registeredModel.file)`` | ``$($registeredModel.apiAlias)`` | $($registeredModel.port) |"
}
$rows += @('', 'Размер контекста выбирается автоматически по свободной VRAM при запуске. Движок оставляет около 1 ГиБ запаса. Этот каталог формируется добавлятором из `models/registry.json`.')
Write-Utf8NoBom -Path $documentationPath -Content ($rows -join "`r`n")

$installerPath = Join-Path $connectorDirectory 'Install-OpenCode.ps1'
if (Test-Path -LiteralPath $installerPath -PathType Leaf) {
    & $installerPath
}

Write-Host "Модель добавлена: $displayName"
Write-Host "Файл: $(Join-Path $modelsDirectory $modelEntry.file)"
Write-Host "Лаунчер: $(Join-Path $launcherDirectory "$id.cmd")"
