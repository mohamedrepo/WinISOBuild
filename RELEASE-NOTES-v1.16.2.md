# v1.16.2 - servicing, download and USB burn reliability fixes

Seven defects found in a review of the build, download, integration and burn
paths. The most serious one could wipe a USB stick and then abort before any
files were copied.

## Fixes

### USB burn aborted after the disk had already been cleared (critical)

`Burn-WinISOToUsb.ps1` read `$destRoot` in a `bootmgr` pre-check before the
variable was assigned. Under `Set-StrictMode -Version 2` this threw for any ISO
that carries `boot\bootsect.exe`, after `Clear-Disk` had erased the target. The
premature check was removed; the existing post-copy boot-chain verification
still checks `bootmgr`, `boot\bcd`, `sources\boot.wim` and the UEFI loader.

### Offline integration ignored DISM, package and oscdimg failures

`Invoke-WinISOIntegrate.ps1` now:

- checks the `/Mount-Image` exit code before treating the image as mounted;
- checks every `/Add-Package` result and discards the mount instead of
  committing a partially serviced image;
- checks `/Unmount-Image /Commit` and reports failure instead of logging
  `commit done`;
- checks the `oscdimg` exit code and treats a missing output ISO as failure;
- releases the mounted ISO when no drive letter is found;
- accepts `install.esd` when locating the media, but rejects ESD-only media
  before copying the tree;
- names the output ISO from the installed package level reported by
  `/Get-Packages`, not the stale `ServicePack Build` left by offline servicing.

### MissedOnly downloads silently skipped SSU, .NET and dynamic updates

Servicing stacks, .NET cumulative updates, Safe OS and Setup dynamic updates
have no `(build.revision)` in their catalog titles. The image level cannot prove
them present, and `-MissedOnly` used to drop every `unknown` candidate. The new
`Select-WinISOMissedOnlyCandidates` helper keeps `missed` **and** `unknown`
rows, with self-test coverage. ISO detection now accepts `install.esd`, and
`Get-WinISOImageLevel` always dismounts the ISO, including when no drive letter
was found. Catalog hash failures now exit non-zero like size and container
failures.

### Failed image commits could leave the image mounted

`WinISOBuildTasks.psm1` cleared `$mounted` before checking the
`/Unmount-Image /Commit` exit code in both servicing paths, so a failed commit
bypassed the catch block's `/Discard`. The flag is cleared only after a
successful commit.

### Phase 4 cleanup failures were silent

`WinISOService.psm1` now wraps the mid-build cleanup mount in
`try/catch/finally`. Mount and cleanup failures are logged and recorded in the
step report, unmount always runs, `/Commit` failure falls back to `/Discard`,
and skipped cleanup records its reason.

### Phase progress lines disappeared from the GUI log

The `Phase N (name)` branch in `WinISO-GUI.ps1` updated the progress bar but
never called `Add-Log`. The line is logged again, the percentage uses
`$script:TotalPhases` instead of a hardcoded `/10`, and it is clamped.

### Wiring test temp logs collided

`Test-WinISOGuiWiring.ps1` named temp logs from a one-second timestamp, so
same-second runs shared one file. A GUID suffix makes each run unique.

## Verification

All headless gates pass:

- `Validate-WinISO.ps1` (12 scripts plus headless GUI wiring)
- `WinISO-GUI.ps1 -SelfTest`
- `Get-WinISOUpdates.ps1 -SelfTest`
- `Test-WinISOIntegrity.ps1 -SelfTest`
- `Build-WinISOUpdated.ps1 -SelfTest`
- `Test-WinISOGuiWiring.ps1`
- Catalog selection 19/19
- Level naming 18/18
- Pester suite 59/59
- PSScriptAnalyzer with the CI settings: 0 Error/Warning findings

Not verified: an actual USB burn, an offline integration against a real ISO,
and a servicing run whose package or commit step fails. Those paths require
removable hardware, a Windows image and a forced DISM failure; CI exercises
parsing, wiring and the self-tests only.
