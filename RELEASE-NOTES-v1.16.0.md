# v1.16.0 — mid-build component cleanup and a live phase progress bar

A serviced `install.wim` keeps every superseded component the cumulative update
laid down. The component store of the mounted image was already known to be
healthy, but nothing reclaimed the space the superseded editions occupied, and
the image that shipped on the ISO carried that weight to every machine it was
deployed to.

## What's new

### Mid-build WIM cleanup (`-CleanupAfterServicing`)

A new orchestrator switch runs DISM's `StartComponentCleanup` against the
serviced image as part of Phase 4, immediately after packages are applied and
committed:

- Mounts the last serviced index from `install.wim` into a dedicated
  `Mount\phase4-cleanup` directory.
- Runs `/Cleanup-Image /StartComponentCleanup` (with `/ResetBase` when
  `-ResetBase` is already set) to remove superseded components and shrink the
  WIM.
- Unmounts with `/Commit`, so the cleaned image is what Phase 7 exports and
  Phase 9 burns.

The cleanup is opt-in, guarded on `Health -match 'CheckHealth OK'`, and it
reports its own step entries — success and failure both land in the Phase 4 log
and in `$r.Steps`, so a failed cleanup never silently masquerades as a skipped
one. The image is always unmounted with `/Commit` after the cleanup attempt,
whatever its exit code, so a failed cleanup cannot leave the mount attached.

### Phase progress bar in the GUI

The GUI log already showed `Phase N (name): running...` lines, but nothing
translated them into a picture of how far along the build was. The new
controls:

- A `Phase N/10: <name>` label and a progress bar under the Output group.
- Both fill from the child orchestrator's own phase lines, so the bar tracks
  real progress rather than a timer.
- They hide again when the child exits, leaving the final log lines in place.

### GUI wiring for the new switch

A checkbox in the Output group — **Clean WIM storage after servicing
(Phase 4)** — passes `-CleanupAfterServicing` to the orchestrator. The argument
builder emits it, and the self-test asserts both that the builder emits the
flag and that the orchestrator actually declares the parameter, the same
orchestrator-parameter check that caught the `-NoKeepBuildBackup` mistake in
v1.15.0.

The Output group row grew from 165 to 210 pixels to hold the new controls; the
hash label moved down to make room.

## Verification

All headless suites pass: `Validate-WinISO.ps1`, GUI wiring and `-SelfTest`,
catalog selection, level naming, cleanup, and both module self-tests.

Not verified: a real servicing run with the cleanup enabled end to end. The
DISM path is exercised only by the parse/wiring checks in CI; the first real
run on a Windows image is what proves the cleanup shaves the expected space off
the WIM.
