# v1.13.2 — read the image's version, not the tool's

A build that had completed correctly failed its own last check:

```
Built ISO reports build 26100 but the file name claims 26300.
```

The ISO was right. `DISM /Get-ImageInfo` prints the version of the DISM binary
at the top of every output, before it describes anything, and the check read
that line:

```
Deployment Image Servicing and Management tool
Version: 10.0.26100.10068        <- the DISM on this machine
                                 
Details for image : e:\sources\install.wim

Index : 1
...
Version : 10.0.26300             <- the image
ServicePack Build : 9457
```

The pattern was `^\s*Version\s*:\s*10\.0\.(\d+)`. `\s*` lets the colon follow
"Version" with no space, so the banner matched first and `$isoBuild` became
26100. The image and package lines always carry the space (`Version : `); the
banner never does. Requiring it (`Version\s+:`) fixes the read without changing
what the check compares.

## Six parsers had the loose pattern

| file | what it reads |
|---|---|
| `WinISOService.psm1` (Phase 7 level check) | the built ISO's image build |
| `WinISOService.psm1` (post-commit level) | the extracted image's build/revision |
| `WinISOBuildTasks.psm1` `Get-TaskDismLevel` | build and revision after a commit |
| `WinISOBuildTasks.psm1` (revision fallback) | the 4-part `Version` line |
| `Build-WinISOUpdated.ps1` | the image level in the standalone build |
| `WinISOIntegrity.psm1` `ConvertFrom-WinISOPackageInfoText` | the package version |

`Invoke-WinISOIntegrate.ps1`, `Get-WinISOUpdates.ps1`, `Add-WinISODrivers` and
the GUI's inspect path already required the space; they are unchanged.

Against the real output above, and against the log of the failing run:

```
old  (?im)^\s*Version\s*:\s*10\.0\.(\d+)  -> 26100
new  (?im)^\s*Version\s+:\s*10\.0\.(\d+)  -> 26300
```

`Test-WinISOIntegrity -SelfTest` now parses a fixture that contains both the
banner and a package line and requires the package version, so the loose
pattern cannot come back unnoticed.

## Phase 4 applies the file that was downloaded

Package selection is now `Resolve-WinISOPackageFiles`, and the file recorded as
`file` for a KB in `Reports\UPDATE-MANIFEST.json` wins. A name search is only
the fallback for a manifest written before downloads were recorded, so a stray
copy under `Updates\` can no longer be substituted for the file that was
verified. Refused instead of guessed:

- **the recorded file is gone** — says so, and that re-downloading is the fix;
- **two candidates** — lists them and asks you to move one out or record `file`;
- **a foreign architecture** — `-arm64_` package on an x64 image, checked by the
  new `Get-WinISOPackageArchitecture`, which returns nothing for a name that
  carries no architecture so that "unknown" is never read as "mismatch".

Expanded payloads (`Updates\_expanded\`) and quarantined copies are excluded:
neither is the file that was verified. `docs/SERVICING.md` has a new "Which file
gets applied" section.

## The download phase states a verdict

`Get-WinISOUpdates.ps1` used to close with

```
Downloaded/verified 4 package file(s), 4 with a matching catalog digest.
```

and then exit 1 — every number true, the impression wrong. It now counts what
can actually be applied and says which it is:

```
Downloaded/verified 2 package file(s), 2 with a matching catalog digest, 0 usable.
DL-VERDICT FAILED: the download is not serviceable; see DL-UNUSABLE / DL-SIZE MISMATCH / DL-VERIFY FAILED above.
```

```
Downloaded/verified 1 package file(s), 1 with a matching catalog digest, 1 usable.
DL-VERDICT OK: every file is a CAB/MSU, matches its digest, and the set matches the catalog size.
```

The manifest entry written for a file that failed its digest after re-download
now carries `payload_ok = $false` and the reason, instead of omitting the field.

## The GUI says which child failed

`Start-GuiChild` records its `-Kind` (`build`, `download`, `run`), and a
non-zero download exit gets its own status and an explanation:

```
[gui] child exited with code 1
[gui] the downloader refused one or more files (see DL-UNUSABLE / DL-SIZE MISMATCH above).
      Those packages cannot be applied; fix or remove them before running the build.
Status: Download failed (exit 1)
```

The build is still allowed to start after a failed download — a run with no
usable packages is a legitimate driver-only build — but it no longer looks like
a successful one.

## CI runs the suites on every push

`.github/workflows/ci.yml` gains a `tests` job: `Test-WinISOCatalogSelection`,
`Test-WinISOLevelNaming`, `Test-WinISOCleanup`, `Test-WinISOGuiWiring`, and both
`-SelfTest` entry points, each a separate step so a failure names itself. Pushes
on branches other than `main` are now built too, and `Test-WinISODismServicing`
stays in the ADK `servicing` job only.

## Still open

None of this makes a cumulative update applicable. Every `windows11.0-kb*.msu`
row in the catalog still serves a WIM (`MSWIM`) rather than a CAB, so Phase 4
refuses it by name and an output ISO stays at its source level — `26300.9457`
in the reported run. That is the honest outcome; the tool now says so at
download time, at selection time, and in the level check instead of after a
twelve-minute mount.
