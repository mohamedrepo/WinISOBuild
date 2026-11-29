# v1.13.1 — check the container before the mount, and fail the download loudly

A downloaded cumulative update turned out to be a WIM with an `.msu` name. The
download was faithful — same size, same SHA-256 as the catalog publishes — so
every integrity check passed, Phase 4 mounted the image, spent twelve minutes,
and surfaced `0x80070570` from DISM. This release makes the container itself a
checked property, at download time and before every `Add-Package`.

## Container guard

New `Test-WinISOPackageContainer` in `WinISOIntegrity.psm1`: reads the first
bytes and the size, and requires the cabinet signature `MSCF`. A `MSWIM` payload
gets a message that names the problem instead of a DISM code:

```
windows11.0-kb5132057-x64_ed1098ec….msu is a WIM container (MSWIM), not an
MSU/CAB: DISM /Add-Package cannot use it. Replace it with a real package from
the Microsoft Update Catalog.
```

It is called from every site that mounts and calls `Add-Package`, not just
Phase 4:

| entry point | result |
|---|---|
| Phase 4 | `not-a-package`, recorded as an image error, no mount time spent |
| `Get-WinISOUpdates.ps1` | `DL-UNUSABLE`, exit 1 |
| `Invoke-WinISOIntegrate.ps1` | throws before mounting |
| `WinISOBuildTasks.psm1` | `not-a-package` in the failed list (image and WinPE stages) |

Empty and truncated files (under 1 KB) are refused the same way, and a missing
or unreadable file reports that rather than throwing.

## The download phase now fails instead of warning

- **`payload_ok` / `payload_detail` per file** in `Reports\DOWNLOAD-MANIFEST.json`,
  plus a `unusable` list and `payload_verified` count. The container is checked
  as soon as the digest is verified, so a wrong container is reported in the
  download phase — where the cost is a minute, not a mount.
- **A catalog size mismatch is fatal.** `DL-SIZE MISMATCH` and a non-zero exit,
  instead of a console warning the run ignored.
- **The size comparison itself was wrong.** A catalog row's size is the sum of
  its files (KB5132057's 5,289,151,769 = 533,761,740 + 4,755,390,029), so
  comparing it with each individual file warned on every multi-file update. The
  files of an update are now summed and compared once, and the outcome is
  recorded per file as `kb_bytes` / `size_match`.

`DL-VERIFY OK` now means all three things: digest, set size, and container.

## Reporting

- A failed image is recorded in the results from the `finally` of the per-index
  loop, so mount failures, discarded mounts and commit failures all appear in
  `SERVICING-RESULTS` — previously only the success path and an explicit
  discard recorded anything, which is how a broken run could report "nothing
  was applied" instead of a failure.

## Documentation

`docs/SERVICING.md` records the level ladder, the SSU/LCU ordering rules, what
`-IncludeOptional` does, and the container finding with the evidence (delivery
URL sizes, digests, all four catalog rows, the WIM image name, `Error: 87`).
That page is the reason the next person will not spend a day rediscovering it.

## Tests

- `Test-WinISOIntegrity.ps1`: the container guard accepts a CAB, refuses a WIM
  (naming `MSWIM`), and refuses a missing file.
- `Get-WinISOUpdates.ps1 -SelfTest`: same three cases for the download path.

`Validate-WinISO.ps1`, `Test-WinISOCatalogSelection.ps1` (19) and
`Test-WinISOLevelNaming.ps1` (18) continue to pass.

## Upgrade notes

- Scripts that previously tolerated a bad download now exit non-zero. If a
  pipeline treats a non-zero downloader exit as fatal, that is intentional:
  the set is not serviceable.
- This changes the *message*, not the outcome — a catalog that serves WIM
  containers for OS updates still cannot produce 26300.10075. It now says so in
  a second instead of after a full mount.
- `VERSION` is 1.13.1; tag the same commit `v1.13.1`.
