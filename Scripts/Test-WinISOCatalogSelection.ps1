# Test-WinISOCatalogSelection.ps1
# Checks the Phase 3 catalog helpers offline (no network, no DISM):
#   - Select-WinISOCatalogRow keeps this image's row when the catalog lists the
#     same KB id for several Windows versions.
#   - Get-WinISOUpdateType reads the kind from the title, not from the query that
#     returned the row.
#
# Exit codes: 0 = all checks passed, 1 = at least one failed.

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$modulePath = Join-Path $PSScriptRoot 'WinISOService.psm1'
Import-Module -Name $modulePath -Force -WarningAction SilentlyContinue

$script:pass = 0
$script:fail = 0
function Check([string]$Name, [string]$Got, [string]$Want) {
    if ($Got -eq $Want) {
        $script:pass++
        Write-Host ('  PASS  ' + $Name)
    }
    else {
        $script:fail++
        Write-Host ('  FAIL  ' + $Name + ' -> got "' + $Got + '" expected "' + $Want + '"')
    }
}

# The rows the catalog actually returns for one KB: several Windows versions,
# newest first, and the image's own row is not first.
$rows = @(
    [pscustomobject]@{ Kb = 'KB5132061'; Title = '2026-11 Cumulative Update for Windows 11, version 25H2 for x64-based Systems (KB5132061) (26200.9974)' },
    [pscustomobject]@{ Kb = 'KB5132061'; Title = '2026-11 Cumulative Update for Windows 11, version 26H2 for x64-based Systems (KB5132061) (26300.9974)' },
    [pscustomobject]@{ Kb = 'KB5132061'; Title = '2026-11 Cumulative Update for Windows 11, version 26H1 for arm64-based Systems (KB5132061) (28000.9974)' },
    [pscustomobject]@{ Kb = 'KB5135609'; Title = '2026-11 Setup Dynamic Update for Windows 11, version 26H2 for x64-based Systems (KB5135609)' }
)

Write-Host 'Select-WinISOCatalogRow'
$picked = @(Select-WinISOCatalogRow -Rows $rows -Build 26300 -VersionHint '26H2' -Architecture 'x64')
Check 'one row per KB id' ([string]$picked.Count) '2'
$cu = @($picked | Where-Object { $_.Kb -eq 'KB5132061' })[0]
Check 'picks the 26H2 row for build 26300' ([bool]($cu.Title -match 'version 26H2')) 'True'
Check 'picked row declares the image level' ([bool]($cu.Title -match '\(26300\.9974\)')) 'True'
$noHint = @(Select-WinISOCatalogRow -Rows $rows -Build 26300 -VersionHint '' -Architecture 'x64')
$cuNoHint = @($noHint | Where-Object { $_.Kb -eq 'KB5132061' })[0]
Check 'build level alone is enough' ([bool]($cuNoHint.Title -match '\(26300\.9974\)')) 'True'
$fallback = @(Select-WinISOCatalogRow -Rows @($rows | Where-Object { $_.Kb -eq 'KB5132061' }) -Build 99999 -VersionHint '99H9' -Architecture 'x86')
Check 'no match keeps the first row' ([string]$fallback[0].Title) ([string]$rows[0].Title)

Write-Host 'Get-WinISOUpdateType'
Check 'cumulative update' (Get-WinISOUpdateType -Title '2026-11 Cumulative Update for Windows 11, version 26H2 for x64-based Systems (KB5132061) (26300.9974)') 'Latest CU'
Check 'servicing stack' (Get-WinISOUpdateType -Title '2026-11 Servicing Stack Update for Windows 11, version 26H2 for x64-based Systems (KB5126052)') 'SSU'
Check '.NET rollup' (Get-WinISOUpdateType -Title '2026-11 Cumulative Update for .NET Framework 3.5 and 4.8.1 for Windows 11, version 26H2 for x64 (KB5126052)') '.NET CU'
Check 'setup dynamic update' (Get-WinISOUpdateType -Title '2026-11 Setup Dynamic Update for Windows 11, version 26H2 for x64-based Systems (KB5135609)') 'Setup & Dynamic Updates'

Write-Host 'Select-WinISONewestCumulativeUpdate'
$cumulative = @(
    [pscustomobject]@{ kb = 'KB5132061'; type = 'Latest CU'; title = '2026-11 Cumulative Update for Windows 11, version 26H2 for x64-based Systems (KB5132061) (26300.9974)' },
    [pscustomobject]@{ kb = 'KB5132057'; type = 'Latest CU'; title = '2026-11 Cumulative Update Preview for Windows 11, version 26H2 for x64-based Systems (KB5132057) (26300.10075)' },
    [pscustomobject]@{ kb = 'KB5126052'; type = '.NET CU'; title = '2026-11 Cumulative Update for .NET Framework 3.5 and 4.8.1 for Windows 11, version 26H2 for x64 (KB5126052)' }
)
$both = Select-WinISONewestCumulativeUpdate -Candidates $cumulative -Kbs @('KB5132061', 'KB5132057', 'KB5126052')
Check 'newest CU only' ((@($both.Kbs) | Sort-Object) -join ',') ((@('KB5126052', 'KB5132057') | Sort-Object) -join ',')
Check 'older CU reported as dropped' (@($both.Dropped) -join ',') 'KB5132061'
$onlySecurity = Select-WinISONewestCumulativeUpdate -Candidates $cumulative -Kbs @('KB5132061')
Check 'security CU kept when preview is absent' (@($onlySecurity.Kbs) -join ',') 'KB5132061'
Check 'nothing dropped when preview is absent' ([string]@($onlySecurity.Dropped).Count) '0'
$twoBuilds = @(
    [pscustomobject]@{ kb = 'KB5132061'; type = 'Latest CU'; title = '2026-11 CU for Windows 11, version 26H2 for x64 (KB5132061) (26300.9974)' },
    [pscustomobject]@{ kb = 'KB5132062'; type = 'Latest CU'; title = '2026-11 CU for Windows 11, version 25H2 for x64 (KB5132062) (26200.9974)' }
)
$perBuild = Select-WinISONewestCumulativeUpdate -Candidates $twoBuilds -Kbs @('KB5132061', 'KB5132062')
Check 'one CU per base build' ((@($perBuild.Kbs) | Sort-Object) -join ',') 'KB5132061,KB5132062'
Check 'different builds drop nothing' ([string]@($perBuild.Dropped).Count) '0'

Write-Host 'Select-WinISOUpdatePackages'
$manifest = [pscustomobject]@{
    buckets = [pscustomobject]@{
        Required    = @('KB5132061')
        Recommended = @('KB5126052')
        Optional    = @('KB5132057', 'KB5135609', 'KB5137006')
    }
    candidates = @(
        [pscustomobject]@{ kb = 'KB5132061'; type = 'Latest CU'; recommendation = 'Required' },
        [pscustomobject]@{ kb = 'KB5126052'; type = '.NET CU'; recommendation = 'Recommended' },
        [pscustomobject]@{ kb = 'KB5132057'; type = 'Latest CU'; recommendation = 'Optional' },
        [pscustomobject]@{ kb = 'KB5135609'; type = 'Setup & Dynamic Updates'; recommendation = 'Optional' },
        [pscustomobject]@{ kb = 'KB5137006'; type = '.NET CU'; recommendation = 'Optional' }
    )
}
Check 'production selection' ((@(Select-WinISOUpdatePackages -Manifest $manifest) | Sort-Object) -join ',') 'KB5126052,KB5132061'
# -IncludeOptional adds the preview cumulative update and the .NET cumulative
# update; Setup / Safe OS dynamic updates stay out because they patch boot.wim
# and WinRE, not install.wim.
Check 'optional adds the preview CU and the .NET CU, never Setup' ((@(Select-WinISOUpdatePackages -Manifest $manifest -IncludeOptional) | Sort-Object) -join ',') 'KB5126052,KB5132057,KB5132061,KB5137006'
Check 'no manifest selects nothing' ([string]@(Select-WinISOUpdatePackages -Manifest $null).Count) '0'

Write-Host 'Get-WinISOUpdatePackageOrder'
$packages = @(
    [pscustomobject]@{ Kb = 'KB5126052'; Revision = 0 },
    [pscustomobject]@{ Kb = 'KB5132057'; Revision = 10075 },
    [pscustomobject]@{ Kb = 'KB5132061'; Revision = 9974 },
    [pscustomobject]@{ Kb = 'KB5120708'; Revision = 0 }
)
$orderedKbs = @(Get-WinISOUpdatePackageOrder -Packages $packages -SsuKbs @('KB5120708'))
Check 'ssu first, then ascending, unknowns last' (($orderedKbs | ForEach-Object { $_.Kb }) -join ',') 'KB5120708,KB5132061,KB5132057,KB5126052'

Write-Host ''
Write-Host ('RESULT: ' + $script:pass + ' passed, ' + $script:fail + ' failed')
if ($script:fail -gt 0) { exit 1 }
