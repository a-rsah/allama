param(
    [Parameter(Mandatory = $true)][string]$ModelId,
    [Parameter(Mandatory = $true)][ValidateSet('GpuLayers','KvOffload','CacheTypeK','CacheTypeV','Fit','FitTarget','FitContext','Parallel','Jinja','FlashAttention','Metrics')][string]$Setting,
    [Parameter(Mandatory = $true)][string]$Value,
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$UiContract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$Paths = Initialize-AllamaState -ProjectRoot $ProjectRoot
$Registry = Read-AllamaRegistry -Paths $Paths
$Model = @($Registry.models | Where-Object { $_.id -ceq $ModelId }) | Select-Object -First 1
if (-not $Model) { throw "Модель $ModelId не зарегистрирована." }
$Options = Get-AllamaServerOptions -Model $Model

switch ($Setting) {
    'GpuLayers' {
        if ($Value -notmatch '^(?i:auto|all|\d{1,4})$') { throw 'GPU layers: укажи auto, all или число от 0 до 9999.' }
        $Options.gpuLayers = $Value.ToLowerInvariant()
    }
    { $_ -in @('KvOffload','Fit','Jinja','Metrics') } {
        if ($Value -notmatch '^(?i:on|off)$') { throw 'Укажи on или off.' }
        $propertyName = switch ($Setting) { 'KvOffload' { 'kvOffload' } 'Fit' { 'fit' } 'Jinja' { 'jinja' } 'Metrics' { 'metrics' } }
        $Options.$propertyName = $Value -match '^(?i:on)$'
    }
    { $_ -in @('CacheTypeK','CacheTypeV') } {
        if ($Value -notmatch '^(?i:f32|f16|bf16|f8_e4m3|q8_0|q4_0|q4_1|iq4_nl|q5_0|q5_1)$') { throw 'Допустимые типы кэша: f32, f16, bf16, f8_e4m3, q8_0, q4_0, q4_1, iq4_nl, q5_0, q5_1.' }
        $Options.($Setting.Substring(0,1).ToLowerInvariant() + $Setting.Substring(1)) = $Value.ToLowerInvariant()
    }
    { $_ -in @('FitTarget','FitContext','Parallel') } {
        $number = 0
        if (-not [int]::TryParse($Value,[ref]$number) -or $number -lt 1 -or $number -gt 1048576) { throw 'Укажи целое число от 1 до 1048576.' }
        $propertyName = switch ($Setting) { 'FitTarget' { 'fitTarget' } 'FitContext' { 'fitContext' } 'Parallel' { 'parallel' } }
        $Options.$propertyName = $number
    }
    'FlashAttention' {
        if ($Value -notmatch '^(?i:auto|on|off)$') { throw 'Flash attention принимает auto, on или off.' }
        $Options.flashAttention = $Value.ToLowerInvariant()
    }
}

$Model.serverOptions = $Options
Write-AllamaRegistry -Paths $Paths -Registry $Registry
Write-Host ''
Write-AllamaUiStatus -Contract $UiContract -State 'ok' -Text "Параметр сервера обновлён: $Setting = $Value."
