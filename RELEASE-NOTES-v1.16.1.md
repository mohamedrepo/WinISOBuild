# v1.16.1 — bug fixes for mid-build cleanup and phase progress bar

Two regressions were introduced in v1.16.0 and are fixed in this patch release.

## Fixes

### Phase progress bar crashed the GUI (v1.16.0 regression)

The progress-percent label tried to append `"%"` with the `+` operator:
```powershell
$lblPhasePct.Text = ($script:CurrentPhase * 10 + "%")
```
PowerShell parsed `%` as the modulus operator and threw `Cannot convert value "%" to type "System.Int32"`. The fix uses string interpolation so the percent sign is literal:
```powershell
$lblPhasePct.Text = "$($script:CurrentPhase * 10)%"
```

### Mid-build WIM cleanup mount command was missing `/Mount-Image`

The DISM command that mounts the serviced WIM for `StartComponentCleanup` omitted the required verb:
```powershell
# Broken
@('/English', ('/ImageFile:' + $installWim), ('/Index:' + $idx), ('/MountDir:' + $dir))
# Fixed
@('/English', '/Mount-Image', ('/ImageFile:' + $installWim), ('/Index:' + $idx), ('/MountDir:' + $dir))
```
Without `/Mount-Image`, DISM returns an error and the cleanup step silently fails.

## Verification

All headless suites pass:
- `Validate-WinISO.ps1`
- `WinISO-GUI.ps1 -SelfTest`
- `Test-WinISOGuiWiring.ps1`
- `Test-WinISOIntegrity.ps1 -SelfTest`
- `Get-WinISOUpdates.ps1 -SelfTest`
- Catalog selection 19/19
- Level naming 18/18
- Pester suite 59/59

Not verified: an actual servicing run with `-CleanupAfterServicing` enabled end-to-end. The DISM path is exercised only by parse/wiring checks in CI; the first real run on a Windows image is what proves the cleanup shaves the expected space off the WIM.