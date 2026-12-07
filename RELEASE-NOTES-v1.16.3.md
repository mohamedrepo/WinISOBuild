# v1.16.3 - inspection, validation, resume and Phase 9 fixes

Nine defects found in two review passes over the servicing, build and validation
paths. The two most visible ones were a Phase 2 inspection that never released
the source ISO and a Phase 8 comparison that failed every build using an
intentional edition selection.

## Fixes

### The source ISO stayed mounted after Phase 2 inspection

`Invoke-WinISOInspectSource` mounted the source ISO read-only and returned
without dismounting it. The leaked mount kept the file locked and left a stale
drive behind. The ISO is now dismounted in a `finally` block, including when
inspection throws, and the log records whether the dismount succeeded.

### Phase 8 rejected intentional edition selections

The rebuilt media was compared for exact equality with the full source
inventory. A Phase 4 build that exported only the editions selected with
`-ImageIndexes` therefore always failed with `Source-vs-destination inventory
comparison`. The check now reads `source_indexes` from
`Reports\SERVICING-RESULTS.json` and compares the rebuilt set with that
selection. Missing editions and editions that were never in the source still
fail. The comparison is a pure helper, `Compare-WinISOMediaEditions`, covered by
Pester.

### Resume failed after `install.wim` was re-encoded as `install.esd`

Stage 7b deletes `install.wim` after writing a re-indexed `install.esd`. A later
`-Resume` re-ran the export and validated the original `-IndexList` against the
reduced ESD, so it failed with "Image index N does not exist". The build now
detects that state, rebuilds the image metadata from the ESD and continues at
the ISO stage. The ESD conversion records an `esd` checkpoint stage, and the
resume decision is covered by the build self-test.

### Phase 9 always failed because its generator never existed

`Invoke-WinISOVmTest` invoked `Test-ISOInVM.ps1`, which has never been in the
repository. The new script detects Hyper-V and VirtualBox, writes
`vm-definition.json`, `hypervisor-detection.json` and `TEST-PLAN.md`, and never
creates or starts a VM. Phase 9 now fails only when plan generation itself
fails, and the generator has a self-test, Pester coverage and a CI step. The
phase still reports `Skipped`: a generated plan is not a passed installation
test.

### The environment audit crashed in PowerShell 7

`$PSVersionTable.CLRVersion` does not exist in PowerShell 7, so calling
`ToString()` on it aborted the audit. The audit now uses `Environment.Version`
when `CLRVersion` is absent.

### ESD re-encoding kept only the first edition

Stage 7b exported only source index 1 and silently dropped every other selected
edition from the ISO. It now loops over every exported index and appends each
one to `install.esd`, failing on the first DISM error.

### Driver injection ignored DISM, commit and oscdimg failures

`Add-WinISODrivers.ps1` treated a failed mount, driver injection, commit or
`oscdimg` run as success. It now:

- checks the `/Mount-Image` exit code before using the mount;
- discards the image when `/Add-Driver` fails instead of committing a partial
  injection;
- checks `/Unmount-Image /Commit` and refuses to rebuild the ISO when the
  changes were not saved;
- checks the `oscdimg` exit code and that the output file exists;
- removes a stale output ISO before rebuilding.

### AutoLogon could be generated without a username

`New-UnattendXml.ps1 -AutoLogon` without `-LocalAccountName` emitted an empty
`<Username>`, which Setup rejects. The generator now refuses that combination,
and `Test-WinUnattendDocument` reports any AutoLogon entry without a username.

### `-WhatIf` still wrote `STATE.json`

`Initialize-WorkSpace.ps1` honored `-WhatIf` for the directory layout but wrote
the initial state file anyway. The write is now inside `ShouldProcess`, so
`-WhatIf` changes nothing.

## Tests

- Pester coverage for AutoLogon without a local account, an empty AutoLogon
  username, `-WhatIf` workspace initialization, the edition-selection
  comparison and the VM test plan generator.
- `Validate-WinISO.ps1` now parses `Test-ISOInVM.ps1`.
- CI runs `Test-ISOInVM.ps1 -SelfTest` with the other headless suites.

## Verification

- `Validate-WinISO.ps1`: 13 scripts parse, headless GUI wiring passes.
- Pester: 69/69.
- Headless suites: catalog selection 19/19, level naming 18/18, cleanup, GUI
  wiring, both module self-tests, the build self-test and the VM generator
  self-test all exit 0.
- PSScriptAnalyzer with the CI settings: 0 Error/Warning findings on 23 files.

Not verified: a real resumed run after an ESD re-encode, a real Phase 8
validation of a selected-edition ISO, and execution of a generated VM test
plan. Those need a Windows image, DISM and a hypervisor; CI exercises parsing,
wiring and the self-tests only.
