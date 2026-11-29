# v1.13.0 — the right cumulative update, and the newest level

Two defects made a run look successful while changing nothing, and one made
validation fail on a perfectly good ISO. All three are fixed.

## Catalog row selection

The Microsoft Update Catalog lists the same KB id once per Windows version, and
the newest-first order does not put this image's row first. Phase 3 kept
whichever row for a KB happened to arrive first, so for a 26H2 image
`KB5132061` resolved to the **25H2 (26200.9974)** row and was correctly — but
uselessly — rejected as `Not applicable`. The only `Required` left was a Setup
Dynamic Update with no package file, so Phase 4 applied nothing and still
committed.

- Rows are now scored per KB: a title declaring this build's level
  (`(26300.xxxx)`) wins, then the version hint (`26H2`), then the architecture;
  the first row is only a fallback when nothing matches.
- The package kind is read from the title (servicing stack / .NET / dynamic
  update / cumulative), not from the query that returned the row. The
  cumulative-update query also returns Setup Dynamic Updates and .NET rollups,
  and those were being typed as cumulative updates.
- Setup and Safe OS Dynamic Updates are `Optional` rather than `Recommended`:
  they patch `boot.wim` and WinRE and cannot be added to `install.wim`, which is
  the only image Phase 4 services.

## Preview opt-in (`-IncludeOptional`)

A preview (D-week) update states a **higher** level than the same month's
security (B-week) release — for 26H2, `KB5132057` produces `26300.10075` while
`KB5132061` produces `26300.9974` — so the preview is the newest build
Microsoft publishes for the image. It was unreachable: previews were always
`Do not integrate`, and the GUI's Optional checkbox only reached the
downloader, never the service run.

- `-IncludeOptional` now goes from the GUI checkbox through
  `Invoke-WinISOService.ps1` into Phases 3 and 4, so the preview is selected,
  downloaded and serviced. Without it, behaviour is unchanged.
- Only install-image packages are added from `Optional`: the preview cumulative
  update, not dynamic updates or .NET previews.
- When both a security update and its newer preview are selected for the same
  build, only the newest is applied. Integrating a superseded cumulative update
  costs a second full DISM pass per edition and can fail outright.
- Package order is SSU first, then ascending declared level, then packages that
  declare no level (.NET rollups) last.

## ISO attach

Phase 7 and Phase 8 both captured the drive-letter list *after* mounting the
ISO, so the "new letter" difference was always empty and validation failed with
`ISO attach (read-only): no drive letter assigned` on a build that was fine.
The pre-mount list is now captured before mounting and the volume is polled
(`Get-DiskImage | Get-Volume`) in one shared helper, also used by the full media
extraction.

## Reporting

- Phase 4 reports `Skipped` with an explicit reason when nothing was applied,
  instead of `Succeeded` over an unchanged image. A run whose only selected
  updates had no package file no longer records a `SERVICED-LEVEL.json`, and
  `Get-WinISOServicedLevel` ignores a record with an empty `applied_kb` — that
  record is what kept naming later builds after the source revision.
- An image discarded because a package failed is now recorded in the results,
  so the phase reports `Failed` rather than `Skipped`.
- `Test-Path ... -or (Test-Path ...)` in the built-ISO check is parenthesised;
  PowerShell parsed `-or` as a parameter to `Test-Path`, which only became
  reachable once the drive letter was actually found.

## Tests

- `Scripts/Test-WinISOCatalogSelection.ps1` (new) — row selection across
  versions, kind derivation, the package selection for production vs
  `-IncludeOptional`, apply order, and the superseded-update collapse.
- `Scripts/Test-WinISOLevelNaming.ps1` — 18 checks, including that a
  `SERVICED-LEVEL.json` with no applied package is ignored.

## Upgrade notes

- `VERSION` is 1.13.0; tag the same commit `v1.13.0`.
- A `State\SERVICED-LEVEL.json` written by 1.12.0 for a run that applied nothing
  is ignored automatically; no manual cleanup is needed.
- Phase 4 does not yet validate that a package file really is an MSU/CAB. A file
  with the wrong container (an attempt to add one fails with DISM
  `0x80070570`) is now reported as a failed phase instead of a silent skip —
  check `Updates\` if that appears.
- Offline servicing still does not refresh the WIM's own `ServicePack Build`;
  `/Get-ImageInfo` on the output keeps the source revision. Verify the applied
  level with `/Get-Packages` (KB identity, e.g. `26300.10075`), which Phase 7
  does before it accepts the build.
