param(
    [Parameter(Mandatory = $true)][string]$VariantId,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-engine-catalog.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$Variant = @($Registry.engineCatalog.variants | Where-Object { $_.variantId -ceq $VariantId }) | Select-Object -First 1
if (-not $Variant) { throw "Сборка $VariantId отсутствует в каталоге. Сначала обнови каталог вариантов." }
if (-not $Variant.installable) { throw "Сборка недоступна: $($Variant.unavailableReason)" }

$serverProcesses = @(Get-CimInstance Win32_Process -Filter "Name='llama-server.exe'" -ErrorAction Stop)
$variantDirectory = Join-Path $Paths.Engines $VariantId
$variantRoot = [IO.Path]::GetFullPath($variantDirectory).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
foreach ($process in $serverProcesses) {
    $executablePath = [string]$process.ExecutablePath
    if (-not $executablePath) { throw 'Не удалось проверить запущенный llama-server.exe. Останови серверы перед установкой или обновлением сборки.' }
    if ([IO.Path]::GetFullPath($executablePath).StartsWith($variantRoot,[StringComparison]::OrdinalIgnoreCase)) {
        throw "Сборка $VariantId сейчас используется запущенной моделью. Останови её и повтори обновление."
    }
}

$operationId = [guid]::NewGuid().ToString('N')
$stageRoot = Join-Path $Paths.Staging ("engine-$VariantId-$operationId")
$downloadRoot = Join-Path $stageRoot 'downloads'
$payloadRoot = Join-Path $stageRoot 'payload'
$destination = Join-Path $Paths.Engines $VariantId
$backupPath = $null
$installedNewBuild = $false
New-Item -ItemType Directory -Path $downloadRoot,$payloadRoot -Force | Out-Null
try {
    Write-Host ''
    Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text "Загружаю и проверяю файлы сборки: $($Variant.displayName)"
    foreach ($asset in @($Variant.assets)) {
        Save-VerifiedAsset -Asset $asset -DestinationDirectory $downloadRoot | Out-Null
    }
    Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text 'Распаковываю и проверяю llama-server.exe'
    foreach ($asset in @($Variant.assets)) {
        Expand-AllamaArchive -ArchivePath (Join-Path $downloadRoot $asset.name) -DestinationDirectory $payloadRoot
    }
    $server = Join-Path $payloadRoot 'llama-server.exe'
    if (-not (Test-Path -LiteralPath $server -PathType Leaf)) { throw "В архиве $VariantId не найден llama-server.exe в корне." }
    $versionCheck = Invoke-AllamaExecutable -FilePath $server -Arguments @('--version')
    if ($versionCheck.ExitCode -ne 0) { throw "Не удалось проверить llama-server.exe для ${VariantId}: $($versionCheck.Output -join ' ')" }

    $oldBuild = @($Registry.engineBuilds.installed | Where-Object { $_.variantId -ceq $VariantId }) | Select-Object -First 1
    if ($oldBuild -and $oldBuild.stableTag -ceq $Variant.stableTag -and $oldBuild.buildTag -ceq $Variant.buildTag) {
        Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Сборка уже актуальна: $($Variant.stableTag)"
        return
    }
    if (Test-Path -LiteralPath $destination) {
        $backupName = "{0}-{1}-{2}" -f $VariantId,(Get-Date -Format 'yyyyMMdd-HHmmss-fff'),[guid]::NewGuid().ToString('N')
        $backupPath = Join-Path (Join-Path $Paths.Backups 'engines') $backupName
        New-Item -ItemType Directory -Path (Split-Path -Parent $backupPath) -Force | Out-Null
        Move-Item -LiteralPath $destination -Destination $backupPath
    }
    try {
        Move-Item -LiteralPath $payloadRoot -Destination $destination
        $installedNewBuild = $true
        $installed = @($Registry.engineBuilds.installed | Where-Object { $_.variantId -cne $VariantId })
        $Registry.engineBuilds.installed = @($installed) + @([pscustomobject]@{
            variantId = $VariantId
            displayName = [string]$Variant.displayName
            backend = [string]$Variant.backend
            variant = [string]$Variant.variant
            stableTag = [string]$Variant.stableTag
            buildTag = [string]$Variant.buildTag
            relativePath = $VariantId
            installedAt = (Get-Date).ToString('o')
            assets = @($Variant.assets | ForEach-Object { [pscustomobject]@{ name = $_.name; sha256 = $_.sha256; size = $_.size } })
        })
        Write-AllamaRegistry -Paths $Paths -Registry $Registry
    } catch {
        if ($installedNewBuild -and (Test-Path -LiteralPath $destination)) { Remove-Item -LiteralPath $destination -Recurse -Force -ErrorAction SilentlyContinue }
        if ($backupPath -and (Test-Path -LiteralPath $backupPath)) { Move-Item -LiteralPath $backupPath -Destination $destination -Force }
        throw
    }
    if ($backupPath) {
        Write-AllamaUiStatus -Contract $UiContract -State 'info' -Text "Предыдущая сборка сохранена: $backupPath"
        $engineBackupRoot = [IO.Path]::GetFullPath((Join-Path $Paths.Backups 'engines')).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        $oldBackups = @(Get-ChildItem -LiteralPath (Split-Path -Parent $backupPath) -Directory -Filter "$VariantId-*" | Where-Object { $_.FullName -ine $backupPath })
        foreach ($oldBackup in $oldBackups) {
            $resolvedBackup = [IO.Path]::GetFullPath($oldBackup.FullName)
            if (-not $resolvedBackup.StartsWith($engineBackupRoot,[StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to remove engine backup outside the app backup directory: $resolvedBackup" }
            Remove-Item -LiteralPath $resolvedBackup -Recurse -Force
        }
    }
    Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Установлена сборка: $($Variant.displayName), $($Variant.stableTag) (build $($Variant.buildTag))"
} finally {
    if (Test-Path -LiteralPath $stageRoot) { Remove-Item -LiteralPath $stageRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
