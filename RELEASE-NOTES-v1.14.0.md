# v1.14.0 — apply the cumulative update Windows 11 24H2 actually ships

v1.13.1 added a container guard that required `MSCF` and refused anything else.
It stopped a twelve-minute mount from ending in `0x80070570`, and it also made
every Windows 11 24H2 cumulative update permanently inapplicable — because on
24H2 and later the cumulative update is a **WIM-based package**: the `.msu`
itself begins with `4d 53 57 49 4d` (`MSWIM`), and DISM `/Add-Package` applies
it directly. The guard was right that the file is a WIM and wrong about what
that means.

## What 24H2 ships

| release | cumulative update container |
|---|---|
| Windows 10, Windows 11 21H2–23H2 | CAB — `MSCF` |
| Windows 11 24H2 and later, Server 2025 | WIM-based package — `MSWIM` |

The download this workspace had been calling unusable is exactly this:

```
windows11.0-kb5132057-x64_ed1098ec....msu      4,755,390,029 bytes  MSWIM
windows11.0-kb5043080-x64_95344967....msu        533,761,740 bytes  MSWIM   (24H2 baseline checkpoint)
windows11.0-kb5126052-x64-ndp481_082cfd58....msu  96,738,688 bytes  MSCF    (.NET, a real CAB)
```

Those bytes, sizes and digests were confirmed against Microsoft's catalog in
v1.13.1; only the conclusion drawn from them changes.

## Checkpoint cumulative updates

From 24H2 a cumulative update can depend on an earlier *checkpoint* cumulative
update, and the documented procedure is to call `/Add-Package` with the target
package while keeping **only** the target and its checkpoint packages in the
folder that `/PackagePath` points at. DISM discovers the checkpoints it needs
from that folder and processes packages whose revision is at or below the
target's.

`New-WinISOPackageStage` builds that folder per KB under `Work\stage\<KB>`:

- the target package, as a hard link (a copy only when the volumes differ);
- every file the download recorded for the same KB, which is where the
  checkpoint arrives;
- `KB5043080`, the 24H2 baseline checkpoint, when no sibling was recorded.

Unrelated MSUs are never staged, so a package nobody selected cannot be picked
up by checkpoint discovery.

## Where the WIM container is now accepted

`Test-WinISOPackageContainer` takes `-AllowWimPackage` and reports `Kind`
(`CAB` / `WIM`) so each caller decides:

| entry point | CAB/MSU | WIM-based (24H2+) | anything else |
|---|---|---|---|
| Phase 4 | extract payload, apply | staged with its checkpoints, applied | `not-a-package`, image error, no mount work |
| `Get-WinISOUpdates.ps1` | accepted | accepted for build 26100+ | `DL-UNUSABLE`, exit 1 |
| `Invoke-WinISOIntegrate.ps1` | accepted | accepted | throws before mounting |
| `WinISOBuildTasks.psm1` | accepted | `not-a-package` — a WinPE image has no checkpoint chain | `not-a-package` |

## Also in this release

- **`-IncludeOptional` now reaches the .NET cumulative update**, not only the
  preview cumulative update. Setup and Safe OS dynamic updates still stay out:
  they patch `boot.wim` and WinRE, not `install.wim`.
- `docs/SERVICING.md` replaces the "these packages cannot be applied" finding
  with the 24H2 format, the checkpoint rule, and the staging layout.

## Verification

Headless: container classification and the WIM opt-in (both directions), the
staging layout, package selection, ordering, level naming, cleanup, GUI wiring
and both self-tests all pass.

Not verified: the actual `/Add-Package` against a 24H2 image. It needs
elevation and roughly twelve minutes of mount time and was not run for this
release. A run that used to stop at `0 usable` should now reach Phase 4 with the
WIM package staged alongside KB5043080 and report the resulting level; that
first real run is what proves it.
