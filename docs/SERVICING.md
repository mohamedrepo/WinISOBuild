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

## Why a package can be unusable even though its hash matches

An `.msu` is a CAB: it starts with the four bytes `MSCF`. DISM `/Add-Package`
accepts nothing else.

On 2026-11-29 this workspace's catalog downloads were all WIM containers
(`4d 53 57 49 4d` = `MSWIM`) with an `.msu` name:

```
windows11.0-kb5132057-x64_ed1098ec….msu   4,755,390,029 bytes  sha256 ed158876…
windows11.0-kb5043080-x64_95344967….msu     533,761,740 bytes  sha256 81963261…
windows11.0-kb5126052-x64-ndp481_082cfd58….msu  96,738,688 bytes  MSCF (a real CAB)
```

Every `windows11.0-kb…` (OS) payload was a WIM; every `…-ndp481` (.NET) payload
was a genuine CAB. What was checked, so the conclusion is not a guess:

- `curl -I` on each delivery URL returns a `Content-Length` equal to the file on
  disk, so nothing was truncated by the download;
- `curl -r 0-15` on the same URL returns the same first bytes as the local file;
- the local SHA-256 equals the digest the catalog publishes for that file name,
  so the bytes are what Microsoft's catalog describes — a WIM;
- all four KB5132057 rows (25H2/26H2 × arm64/x64) and both files of each are
  WIMs, so no alternate row serves a CAB;
- the catalog row size `5,289,151,769` is exactly `533,761,740 + 4,755,390,029`,
  the sum of the two files, which is why comparing it to one file warned falsely;
- `dism /Get-WimInfo` reads a single image named `content` in each, and mounting
  them fails with `Error: 87`.

Consequence: `Add-Package` reports `0x80070570` after the whole mount, and the
image cannot reach 26300.10075 from these files. The tool now says so up front
instead of after twelve minutes.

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

| entry point | behaviour on a non-CAB |
|---|---|
| Phase 4 (`WinISOService.psm1`) | `not-a-package` result, image error, no mount work |
| `Get-WinISOUpdates.ps1` | `DL-UNUSABLE`, `payload_ok = false` in `Reports\DOWNLOAD-MANIFEST.json`, exit 1 |
| `Invoke-WinISOIntegrate.ps1` | throws before mounting |
| `WinISOBuildTasks.psm1` | `not-a-package` in the failed list (image and WinPE stages) |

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
