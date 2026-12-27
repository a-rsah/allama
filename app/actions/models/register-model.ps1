param(
    [string]$SourcePath,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$Family,
    [string]$ParameterCount,
    [string]$Quantization,
    [switch]$ReplaceExisting
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
if (-not $SourcePath) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Title = 'Выбери существующий GGUF-файл'
        $picker.Filter = 'GGUF model (*.gguf)|*.gguf|All files (*.*)|*.*'
        if ($picker.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $SourcePath = $picker.FileName }
    } catch {
        Write-Host ''
        Write-AllamaUiPrompt -Contract $UiContract -Text 'Полный путь к GGUF-файлу'
        $SourcePath = Read-Host
    }
}
if (-not $SourcePath) { throw 'Файл модели не выбран.' }
$SourcePath = (Resolve-Path -LiteralPath $SourcePath -ErrorAction Stop).Path
$sourceFiles = @(Get-GGUFSegmentSet -SourcePath $SourcePath | Sort-Object Name)
$primaryPath = [IO.Path]::GetFullPath($sourceFiles[0].FullName)

$baseName = [IO.Path]::GetFileNameWithoutExtension($sourceFiles[0].Name)
$baseName = [regex]::Replace($baseName,'-\d{5}-of-\d{5}$','')
$quantMatch = [regex]::Match($baseName,'(?i)(IQ\d(?:_[A-Z0-9]+)*|Q\d(?:_[A-Z0-9]+)*|BF16|F16|F32|F8(?:_[A-Z0-9]+)*)$')
$quantDefault = if ($quantMatch.Success) { $quantMatch.Value.ToUpperInvariant() } else { '' }
$withoutQuant = if ($quantMatch.Success) { $baseName.Substring(0,$quantMatch.Index).TrimEnd('-','_',' ') } else { $baseName }
$parameterMatch = [regex]::Match($withoutQuant,'(?i)(\d+(?:\.\d+)?[BM])')
$parameterDefault = if ($parameterMatch.Success) { $parameterMatch.Value.ToUpperInvariant() } else { '' }
$familyDefault = if ($parameterMatch.Success) { $withoutQuant.Substring(0,$parameterMatch.Index).TrimEnd('-','_',' ') } else { $withoutQuant }
function Read-ModelField {
    param([Parameter(Mandatory = $true)][string]$Label,[string]$DefaultValue)
    $prompt = if ($DefaultValue) { "$Label (Enter = $DefaultValue)" } else { "$Label (значение не распознано, введи вручную)" }
    Write-AllamaUiPrompt -Contract $UiContract -Text $prompt
    return Read-Host
}
if (-not $Family) {
    Write-Host ''
    Write-AllamaUiText -Contract $UiContract -Text 'Параметры ниже распознаны по имени файла' -Tone 'muted'
    Write-AllamaUiText -Contract $UiContract -Text 'Нажми Enter, чтобы принять значение, или введи своё' -Tone 'separator'
    $Family = Read-ModelField -Label 'Семейство' -DefaultValue $familyDefault
}
if (-not $Family) { $Family = $familyDefault }
if (-not $ParameterCount) { $ParameterCount = Read-ModelField -Label 'Параметры' -DefaultValue $parameterDefault }
if (-not $ParameterCount) { $ParameterCount = $parameterDefault }
if (-not $Quantization) { $Quantization = Read-ModelField -Label 'Квантование' -DefaultValue $quantDefault }
if (-not $Quantization) { $Quantization = $quantDefault }
if (-not $Family -or -not $ParameterCount -or -not $Quantization) { throw 'Укажи имя, количество параметров и квантование модели.' }
$Family = $Family.Trim()
$ParameterCount = $ParameterCount.Trim().ToUpperInvariant()
$Quantization = $Quantization.Trim().ToUpperInvariant()
if ($ParameterCount -notmatch '^[\p{L}\p{N}][\p{L}\p{N}._+-]{0,23}$') { throw 'Некорректное количество параметров модели.' }
if ($Quantization -notmatch '^[\p{L}\p{N}][\p{L}\p{N}._+-]{0,31}$') { throw 'Некорректное обозначение квантования.' }

$Registry = Read-AllamaRegistry -Paths $Paths
$hashAlgorithm = [Security.Cryptography.SHA256]::Create()
try { $identityHash = [BitConverter]::ToString($hashAlgorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($primaryPath))).Replace('-','').Substring(0,8).ToLowerInvariant() }
finally { $hashAlgorithm.Dispose() }
$slug = [regex]::Replace($Family.ToLowerInvariant(),'[^a-z0-9._-]+','-').Trim('-')
if (-not $slug) { $slug = 'model' }
$parameterSlug = [regex]::Replace($ParameterCount.ToLowerInvariant(),'[^a-z0-9._-]+','-').Trim('-')
$quantizationSlug = [regex]::Replace($Quantization.ToLowerInvariant(),'[^a-z0-9._-]+','-').Trim('-')
if (-not $parameterSlug) { $parameterSlug = 'unknown' }
if (-not $quantizationSlug) { $quantizationSlug = 'unknown' }
$modelId = "$slug-$parameterSlug-$quantizationSlug"
$existing = @($Registry.models | Where-Object { [string]$_.primaryPath -eq $primaryPath }) | Select-Object -First 1
$idOwner = @($Registry.models | Where-Object { $_.id -ceq $modelId -and [string]$_.primaryPath -ne $primaryPath }) | Select-Object -First 1
if ($idOwner) { $modelId = "$modelId-$identityHash" }
$baseModelId = $modelId
$collisionIndex = 2
while (@($Registry.models | Where-Object { $_.id -ceq $modelId -and [string]$_.primaryPath -ne $primaryPath }).Count -gt 0) {
    $modelId = "$baseModelId-$collisionIndex"
    $collisionIndex++
}
if ($existing -and -not $ReplaceExisting) {
    Write-Host ''
    Write-AllamaUiStatus -Contract $UiContract -State 'warn' -Text "Модель '$($existing.displayName)' уже зарегистрирована."
    Write-AllamaUiText -Contract $UiContract -Text 'Повторная регистрация обновит её профиль' -Tone 'muted'
    Write-AllamaUiPrompt -Contract $UiContract -Text 'Обновить профиль? Y (Enter — отмена)'
    $answer = Read-Host
    if ($answer -notmatch '^(?i)y$') { Write-AllamaUiStatus -Contract $UiContract -State 'off' -Text 'Регистрация отменена'; return }
}
$usedPorts = @($Registry.models | Where-Object { $_.id -cne $modelId } | ForEach-Object { [int]$_.port })
$port = if ($existing) { [int]$existing.port } else { $candidate = 9932; while ($candidate -in $usedPorts) { $candidate++ }; $candidate }
if ($port -gt 65535) { throw 'Не осталось доступных локальных портов для модели.' }
$displayName = "$Family $ParameterCount ($Quantization)"
$entry = [pscustomobject]@{
    id = $modelId
    family = $Family
    parameterCount = $ParameterCount
    quantization = $Quantization
    displayName = if ($existing) { [string]$existing.displayName } else { $displayName }
    primaryPath = $primaryPath
    files = @($sourceFiles | ForEach-Object { [IO.Path]::GetFullPath($_.FullName) })
    apiAlias = if ($existing -and $existing.apiAlias) { [string]$existing.apiAlias } else { $modelId }
    port = $port
    outputLimit = if ($existing) { [int]$existing.outputLimit } else { [int]$Registry.preferences.defaultOutputLimit }
    reasoning = if ($existing) { [string]$existing.reasoning } else { [string]$Registry.preferences.defaultReasoning }
    modalities = if ($existing) { @($existing.modalities) } else { @('text') }
    serverOptions = if ($existing) { Get-AllamaServerOptions -Model $existing } else { New-AllamaServerOptions }
}
$Registry.models = @($Registry.models | Where-Object { $_.id -cne $modelId -and (-not $existing -or $_.id -cne $existing.id) }) + @($entry)
Write-AllamaRegistry -Paths $Paths -Registry $Registry
& (Join-Path $ProjectRoot 'app\actions\connectors\sync-connectors.ps1') -ProjectRoot $ProjectRoot
Write-Host ''
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Модель зарегистрирована: $($entry.displayName)"
Write-AllamaUiDetail -Contract $UiContract -Label 'GGUF' -Value ("Оставлен по исходному пути: {0}" -f $entry.primaryPath)
