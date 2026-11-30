# Servicing a Windows image offline

How `Invoke-WinISOService.ps1` (and the older `Invoke-WinISOIntegrate.ps1` /
`Build-WinISOUpdated.ps1` paths) apply updates to `install.wim`, what the level
numbers mean, and why a package file can be exactly what the catalog publishes
and still be unusable.

## The level ladder

A cumulative update is identified by build and revision, not by the KB number:

| level | date | KB | kind |
|---|---|---|---|
| 26300.9457 | RTM | — | source ISO |
| 26300.9974 | 2026-11-10 | KB5132061 | security (B week) |
| 26300.10075 | 2026-11-19 | KB5132057 | preview (D week) |

The preview is newer than the security update, which is why it is opt-in: it is
optional by Microsoft's definition, and next month's B release supersedes it.
The image is serviced from whatever revision it carries up to the selected one,
so 26300.9457 → 26300.10075 is a single hop, not two.

Only one cumulative update per base build is applied. `Select-WinISONewestCumulativeUpdate`
keeps the winner and drops the rest, so a run that selects both KB5132061 and
KB5132057 applies KB5132057 and records KB5132061 as superseded — applying both
is what produces `0x800f081e` on an offline image.

## Package order

`Get-WinISOUpdatePackageOrder` fixes the order every entry point uses:

1. servicing stack update (SSU) — always first;
2. then ascending level;
3. packages with no declared level last.

`Test-WinISOPackageOrder` reports violations instead of repairing them, so a
caller that passes an LCU before its SSU is told, rather than silently fixed.

## `-IncludeOptional`

`-IncludeOptional` (GUI: **Optional (preview)**) lets the preview bucket reach
Phase 3 and Phase 4. Without it, only required and recommended packages are
selected, and the image stops at the newest security update. A preview is not a
roll-forward step to a later security update — the next B release supersedes it.

## WIM-based packages (Windows 11 24H2 and later)

An `.msu` for Windows 10 or Windows 11 21H2-23H2 is a CAB: it starts with
`MSCF`. From Windows 11 24H2 the cumulative update is instead a **WIM-based
package** - the `.msu` itself starts with `4d 53 57 49 4d` (`MSWIM`) - and
DISM `/Add-Package` applies it directly.

That is what this workspace downloaded on 2026-11-29:

```
windows11.0-kb5132057-x64_ed1098ec....msu      4,755,390,029 bytes  sha256 ed158876...  MSWIM
windows11.0-kb5043080-x64_95344967....msu        533,761,740 bytes  sha256 81963261...  MSWIM
windows11.0-kb5126052-x64-ndp481_082cfd58....msu  96,738,688 bytes  MSCF (a real CAB)
```

The first release of the container guard treated `MSWIM` as "not a package" and
refused it. That was wrong: the container is the documented 24H2+ format, and
refusing it meant no cumulative update could ever be applied.

### Checkpoint cumulative updates

From 24H2 a cumulative update may depend on an earlier *checkpoint* cumulative
update (the 24H2 baseline is KB5043080). Microsoft's instruction is to call
`/Add-Package` with the target update and keep only the target and its
checkpoint packages in the folder named by `/PackagePath`; DISM discovers and
installs the checkpoints it needs, and processes packages whose revision is less
than or equal to the target.

`New-WinISOPackageStage` builds that folder per KB under `Work\stage\<KB>`:
hard links (a copy only across volumes) to the target package and to the
checkpoint files the download recorded for the same KB, plus KB5043080 when no
sibling was recorded. Unrelated MSUs are never staged, so DISM cannot pick up a
package that was not selected.

`Test-WinISOPackageContainer` therefore takes `-AllowWimPackage`. Phase 4,
`Invoke-WinISOIntegrate.ps1` and `Get-WinISOUpdates.ps1` (for build 26100 and
later) opt in; `WinISOBuildTasks` keeps refusing, because a WinPE image has no
checkpoint chain to satisfy.

### What was verified, and what was not

The container classification, the WIM opt-in, the staging layout and the
selection rules are covered by the headless suites. The end-to-end
`/Add-Package` against a real 24H2 image needs elevation and about twelve
minutes of mount time and has **not** been run in this workspace, so the
first real servicing run is still the proof.

## Which file gets applied

Phase 4 applies the file the download recorded for each KB (`file` in
`Reports\UPDATE-MANIFEST.json`) and falls back to a name search only when the
manifest predates that field. If two files match a KB, or the recorded file is
gone, the run reports it and refuses to choose — it no longer takes whichever
`Get-ChildItem` enumerated first. Expanded payloads (`Updates\_expanded\`) and
quarantined copies are ignored: neither is the file that was verified.

A package named for another architecture (`-arm64_` on an x64 image) is refused
before it reaches DISM. `Get-WinISOPackageArchitecture` reads it from the file
name and returns nothing when the name carries none, so an unknown name is
never treated as a mismatch.

## Guards that catch this

`Test-WinISOPackageContainer` (in `WinISOIntegrity.psm1`) reads the first bytes
and the size, and every `Add-Package` caller runs it first:

| entry point | CAB/MSU | WIM-based (24H2+) | anything else |
|---|---|---|---|
| Phase 4 (`WinISOService.psm1`) | extract payload, apply | accepted, staged with its checkpoints | `not-a-package`, image error, no mount work |
| `Get-WinISOUpdates.ps1` | accepted | accepted for build 26100+, else `DL-UNUSABLE` | `DL-UNUSABLE`, exit 1 |
| `Invoke-WinISOIntegrate.ps1` | accepted | accepted | throws before mounting |
| `WinISOBuildTasks.psm1` | accepted | `not-a-package` (no checkpoint chain in WinPE) | `not-a-package` in the failed list |

Check a file yourself:

```powershell
Get-Content -LiteralPath .\Updates\<file>.msu -Encoding Byte -TotalCount 4 | ForEach-Object { $_.ToString('x2') }
# 4d534346 = MSCF (a CAB, usable)   4d535749 = MSWI… (a WIM, not usable)
```

## Fatal download conditions

The download phase fails the run (non-zero exit) rather than warning when:

- **the digest does not match** — the file is quarantined and fetched once more,
  and if it still fails it is not kept;
- **the update's bytes do not sum to the published size** (`DL-SIZE MISMATCH`) —
  the set is incomplete or not what the catalog offers;
- **the payload is not a CAB/MSU** (`DL-UNUSABLE`) — the bytes are what was
  published, so re-downloading will not help.

`Reports\DOWNLOAD-MANIFEST.json` records `size_match`, `payload_ok` and
`payload_detail` per file, so a failed run can be diagnosed from the manifest
without re-running the download.
