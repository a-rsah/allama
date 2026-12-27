param(
    [Parameter(Mandatory = $true)][string]$ProjectRoot,
    [switch]$ForceCheck
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-state.psm1') -Force
Import-Module (Join-Path $ProjectRoot 'app\lib\allama-ui.psm1') -Force
$paths = Get-AllamaPaths -ProjectRoot $ProjectRoot
$registry = Read-AllamaRegistry -Paths $paths
$contract = Get-AllamaUiContract -ProjectRoot $ProjectRoot
$currentVersion = [version]$contract.version
$now = [DateTimeOffset]::UtcNow
foreach ($preference in @(@{ Name = 'autoCheckUpdates'; Value = $true },@{ Name = 'updateCheckCheckedAt'; Value = $null },@{ Name = 'updateCheckLastError'; Value = $null },@{ Name = 'updateAvailableVersion'; Value = $null },@{ Name = 'updateReleaseUrl'; Value = $null })) {
    if (-not $registry.preferences.PSObject.Properties[$preference.Name]) {
        $registry.preferences | Add-Member -MemberType NoteProperty -Name $preference.Name -Value $preference.Value
    }
}

if (-not $ForceCheck -and $registry.preferences.updateCheckCheckedAt) {
    $previousCheck = [DateTimeOffset]::Parse([string]$registry.preferences.updateCheckCheckedAt,[Globalization.CultureInfo]::InvariantCulture)
    if (($now - $previousCheck.ToUniversalTime()).TotalMinutes -lt 10) {
        $available = $registry.preferences.updateAvailableVersion
        if ($registry.preferences.updateCheckLastError) {
            return [pscustomobject]@{
                Status = 'error'
                CurrentVersion = $contract.version
                AvailableVersion = $available
                ReleaseUrl = $registry.preferences.updateReleaseUrl
                CheckedAt = $registry.preferences.updateCheckCheckedAt
                Cached = $true
                Error = $registry.preferences.updateCheckLastError
            }
        }
        return [pscustomobject]@{
            Status = if ($available -and ([version]$available -gt $currentVersion)) { 'available' } else { 'current' }
            CurrentVersion = $contract.version
            AvailableVersion = $available
            ReleaseUrl = $registry.preferences.updateReleaseUrl
            CheckedAt = $registry.preferences.updateCheckCheckedAt
            Cached = $true
        }
    }
}

try {
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/a-rsah/allama/releases/latest' -Method Get -Headers @{ Accept = 'application/vnd.github+json'; 'User-Agent' = 'Allama-Update-Checker' } -TimeoutSec 5 -ErrorAction Stop
    if ($release.draft -or $release.prerelease) { throw 'GitHub returned a non-stable release.' }
    $tag = [string]$release.tag_name
    if ($tag -notmatch '^v(\d+\.\d+\.\d+)$') { throw "Последний релиз имеет неподдерживаемый тег: $tag" }
    $latestVersionText = $Matches[1]
    $latestVersion = [version]$latestVersionText
    $releaseUrl = [string]$release.html_url
    if ($releaseUrl -notmatch '^https://github\.com/a-rsah/allama/releases/tag/v\d+\.\d+\.\d+$') { throw 'GitHub вернул некорректную ссылку на релиз.' }
    $registry = Read-AllamaRegistry -Paths $paths
    $registry.preferences.updateAvailableVersion = if ($latestVersion -gt $currentVersion) { $latestVersionText } else { $null }
    $registry.preferences.updateReleaseUrl = if ($latestVersion -gt $currentVersion) { $releaseUrl } else { $null }
    $registry.preferences.updateCheckCheckedAt = $now.ToString('o')
    $registry.preferences.updateCheckLastError = $null
    Write-AllamaRegistry -Paths $paths -Registry $registry
    return [pscustomobject]@{
        Status = if ($latestVersion -gt $currentVersion) { 'available' } else { 'current' }
        CurrentVersion = $contract.version
        AvailableVersion = if ($latestVersion -gt $currentVersion) { $latestVersionText } else { $null }
        ReleaseUrl = if ($latestVersion -gt $currentVersion) { $releaseUrl } else { $null }
        CheckedAt = $registry.preferences.updateCheckCheckedAt
        Cached = $false
    }
}
catch {
    try { $registry = Read-AllamaRegistry -Paths $paths } catch { }
    $registry.preferences.updateCheckCheckedAt = $now.ToString('o')
    $registry.preferences.updateCheckLastError = $_.Exception.Message
    try { Write-AllamaRegistry -Paths $paths -Registry $registry } catch { }
    return [pscustomobject]@{
        Status = 'error'
        CurrentVersion = $contract.version
        AvailableVersion = $registry.preferences.updateAvailableVersion
        ReleaseUrl = $registry.preferences.updateReleaseUrl
        CheckedAt = $registry.preferences.updateCheckCheckedAt
        Cached = $false
        Error = $registry.preferences.updateCheckLastError
    }
}
