# v1.15.0 — a USB stick that boots on UEFI and on BIOS/CSM

The burner wiped the disk, created one partition, formatted it and copied the
media — and stopped there. A stick built that way has no boot code: firmware on
an older machine answered `No bootable device`, and even on UEFI it depended on
the firmware finding `\EFI\BOOT\BOOTX64.EFI` on its own. The filesystem default
was NTFS, which UEFI firmware is not required to read.

## What the burner does now

- **Writes the boot sectors.** `bootsect.exe` comes off the mounted ISO itself
  (`boot\bootsect.exe`), so no ADK or system-tool dependency is added, and is
  run as `/nt60 <drive>: /mbr /force` — NT60 boot code on the partition, the
  standard MBR on the disk. A non-zero exit is reported as a warning with its
  code rather than silently ignored.
- **Marks the partition active**, which is what BIOS/CSM boot code looks for.
  If `Set-Partition -IsActive` refuses (a GPT disk has no active flag), the run
  warns and continues instead of failing after the copy.
- **Defaults to `-FileSystem Auto`**, which picks FAT32 for the widest firmware
  compatibility, and NTFS when `sources\install.esd` is 4 GB or larger, because
  an ESD cannot be split the way `install.wim` can. A FAT32 partition is capped
  at 32 GB, the largest volume Windows itself will format as FAT32 — the plan
  line now says which filesystem was chosen before anything is erased.
- **`Auto` appears in the GUI's Format list.** The dropdown previously offered
  only the three explicit filesystems while the script accepted `Auto`.

The guard rails are unchanged: nothing is erased until the ISO's own
`autounattend.xml` and any `-AnswerFile` have been audited for a credential that
would ship on the stick.

## Workspace cleanup in the GUI

The orchestrator has always been able to remove the intermediate trees a build
leaves behind (`-CleanupWorkspace`, `-KeepBuildBackup`, `-CleanupUpdates`) but
the GUI never passed them. Three checkboxes in the Output group now do:

| checkbox | effect |
|---|---|
| Clean workspace after build (on by default) | removes `Mount`, `ExtractedISO`, `Work`, `_expanded` once the build succeeds |
| Keep backup (`Backup\install.wim.pre-servicing`) | keeps the pre-servicing WIM |
| Clean downloaded updates | also deletes `Updates\*.msu` |

Delivery (`Output\*.iso`, sidecar, `Reports`, `Logs`, `State`) and inputs
(`Source`, `Updates`, `Drivers`) are never touched, and cleanup still refuses to
run while an image is mounted.

## Argument builder hardening

The cleanup checkboxes were first wired with a `-NoKeepBuildBackup` flag that
the orchestrator does not declare — parameter binding would have failed before
phase 1 on every GUI run, since not keeping the backup is already the default.
The builder now emits only `-KeepBuildBackup`, and the GUI self-test parses the
orchestrator's parameter block and fails if the builder ever emits a switch that
does not exist there.

## Also in this release

- `CLAUDE.md` documents the layout, the phase map, the test commands and the
  Pester 3.4 `Should Be` constraint for anyone working in the repository.

## Verification

`Invoke-Pester -Path .\Scripts\Tests`: 59 passed, 0 failed. All headless suites
pass: `Validate-WinISO.ps1`, GUI wiring and `-SelfTest`, catalog selection
19/19, level naming 18/18, cleanup, and both module self-tests.

Not verified: an actual burn to a USB stick. It needs a real drive, erases it,
and was not run for this release; the boot-sector and active-flag steps are
exercised only by the parse/wiring checks. First real burn on hardware is what
proves the boot path.
