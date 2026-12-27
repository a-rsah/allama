# Synthetic inputs only. Never read a real registry, GGUF, network or connector config here.
param([version]$Version)

$next = '{0}.{1}.{2}' -f $Version.Major, $Version.Minor, ($Version.Build + 1)
$cuda = [pscustomobject]@{ variantId = 'cuda'; displayName = 'Windows x64 · CUDA 12.4'; stableTag = 'v1.2.0'; buildTag = 'b13368'; installable = $true }
$vulkan = [pscustomobject]@{ variantId = 'vulkan'; displayName = 'Windows x64 · Vulkan'; stableTag = 'v1.2.0'; buildTag = 'b13368'; installable = $true }
$cpu = [pscustomobject]@{ variantId = 'cpu'; displayName = 'Windows x64 · CPU'; installable = $true }
$missing = [pscustomobject]@{ variantId = 'hip'; displayName = 'Windows x64 · HIP'; installable = $false; unavailableReason = 'нет SHA-256 digest' }
$catalog = @{ stableTag = 'v1.2.0'; buildTag = 'b13368'; checkedAt = '2026-12-27T10:30:00'; variants = @($cpu,$cuda,$missing,$vulkan) }
$options = @{ gpuLayers = 'auto'; kvOffload = $true; cacheTypeK = 'q8_0'; cacheTypeV = 'q8_0'; fit = $true; fitTarget = 1024; fitContext = 4096; parallel = 1; jinja = $true; flashAttention = 'auto'; metrics = $false }
$model = @{ displayName = 'Qwen 2.5 14B Q4_K_M'; primaryPath = 'Qwen2.5-14B-Instruct-Q4_K_M.gguf'; apiAlias = 'qwen-local'; port = 9932; available = $true; outputLimit = 8192; reasoning = 'auto' }
$other = @{ displayName = 'Mistral Nemo 12B Q5_K_M'; primaryPath = 'Mistral-Nemo-12B-Q5_K_M.gguf'; apiAlias = 'mistral-local'; port = 9933; available = $true; outputLimit = 4096; reasoning = 'off' }
$connector = @{ id = 'opencode'; displayName = 'OpenCode'; enabled = $true; status = 'synced' }
$update = @{ updateAvailableVersion = $next; updateCheckCheckedAt = '2026-12-27T10:30:00'; autoCheckUpdates = $true }
$failed = $other.Clone()
$failed.available = $false
$offlineOptions = $options.Clone()
$offlineOptions.fit = $false
$offlineOptions.kvOffload = $false

[ordered]@{
    fresh = @{
        label = 'Первый запуск'
        models = @()
        connectors = @(@{ id = 'opencode'; displayName = 'OpenCode'; enabled = $true; status = 'not-synced' })
        catalog = $catalog
        builds = @{ installed = @() }
        preferences = $update
    }
    ready = @{
        label = 'Готово к работе'
        models = @($other,$model)
        options = $options
        connectors = @($connector)
        catalog = $catalog
        builds = @{ installed = @($cuda,$vulkan); selectedVariantId = 'cuda' }
        preferences = $update
        web = @{ available = $true }
    }
    issues = @{
        label = 'Нужны действия'
        models = @($failed,$model)
        options = $options
        connectors = @(@{ id = 'opencode'; displayName = 'OpenCode'; enabled = $true; status = 'needs-sync'; lastError = 'Не удалось прочитать конфигурацию интеграции.' })
        catalog = $catalog
        builds = @{ installed = @($vulkan); selectedVariantId = 'vulkan' }
        preferences = @{ updateCheckLastError = 'Не удалось подключиться к GitHub.'; autoCheckUpdates = $false; updateCheckCheckedAt = '2026-12-27T09:15:00' }
    }
    offline = @{
        label = 'Без сети и веб-чата'
        models = @($model)
        options = $offlineOptions
        connectors = @(@{ id = 'opencode'; displayName = 'OpenCode'; enabled = $false })
        catalog = @{ variants = @() }
        builds = @{ installed = @($cuda,$vulkan); selectedVariantId = 'vulkan' }
        preferences = @{ autoCheckUpdates = $false }
        web = @{ available = $false; state = 'missing' }
    }
}
