# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**WinISOBuild** - Windows 10/11 ISO servicing toolchain. A reproducible, verifiable PowerShell toolchain that:
- Inspects a Windows installation ISO
- Researches applicable Microsoft updates (SSU, CU, .NET CU, Safe OS, Setup DU)
- Downloads and integrates updates offline into the install image
- Injects drivers, applies OOBE/unattend configuration
- Rebuilds a bootable ISO

**Current version**: 1.16.3 (see `VERSION` file)

## Key Scripts

| Script | Purpose |
|--------|---------|
| `Scripts/Invoke-WinISOService.ps1` | Master orchestrator / state machine (Phases 1-10) |
| `Scripts/WinISOService.psm1` | All phase implementations and helpers |
| `Scripts/Initialize-WorkSpace.ps1` | Creates workspace layout + initial STATE.json |
| `Scripts/New-UnattendXml.ps1` | Generates unattend.xml from parameters |
| `Scripts/Get-WinISOUpdates.ps1` | Finds/downoads updates for a build |
| `Scripts/WinISO-GUI.ps1` | WinForms front-end |
| `Scripts/Invoke-WinISOIntegrate.ps1` | Extracts ISO, integrates .msu, rebuilds ISO |
| `Scripts/Add-WinISODrivers.ps1` | Injects drivers into install.wim |
| `Scripts/Test-WinISOIntegrity.ps1` | Hash verification, manifest validation, unattend validation |
| `Scripts/WinISOIntegrity.psm1` | Verification helpers |

## Development Commands

### Validation & Linting
```powershell
# Parse all entry points + headless GUI wiring
.\Scripts\Validate-WinISO.ps1

# PSScriptAnalyzer with project settings
Invoke-ScriptAnalyzer -Path .\Scripts -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

### Testing
```powershell
# Full Pester suite (uses Pester 3.4/4.x syntax - Pester 5 removed "Should Be")
Invoke-Pester -Path .\Scripts\Tests

# Individual test scripts (headless, no elevation needed)
.\Scripts\Test-WinISOCatalogSelection.ps1
.\Scripts\Test-WinISOLevelNaming.ps1
.\Scripts\Test-WinISOCleanup.ps1
.\Scripts\Test-WinISOGuiWiring.ps1
.\Scripts\Test-WinISOIntegrity.ps1 -SelfTest
.\Scripts\Get-WinISOUpdates.ps1 -SelfTest
```

### DISM Servicing Test (requires Windows ADK, elevated)
```powershell
# Installs ADK, builds WinPE, mounts, adds package, commits, re-mounts, verifies
.\Scripts\Test-WinISODismServicing.ps1
```

### CI Pipeline (`.github/workflows/ci.yml`)
Five jobs on `windows-latest`:
1. **validate** - `Validate-WinISO.ps1`
2. **tests** - Headless test scripts + self-tests
3. **lint** - PSScriptAnalyzer
4. **pester** - Pester suite (pinned to 3.4/4.x)
5. **servicing** - Real DISM mount/Add-Package/commit against WinPE image

## Working Directories
- `ISO/` - Source ISOs
- `Updates/` - Downloaded .msu packages
- `Drivers/` - Driver packages for injection
- `ExtractedISO/` - Extracted ISO contents
- `Mount/` - DISM mount points
- `Output/` - Built ISOs
- `Logs/` - DISM logs + orchestrator transcripts
- `Reports/` - Build reports, manifests, inventories
- `State/` - STATE.json, BUILD-CANCEL.json, BuildProfile.json
- `Backup/` - Backup of original WIMs
- `WinISOBuild/` - Additional workspace

## Architecture Notes

### State Machine (Phases 1-10)
The orchestrator (`Invoke-WinISOService.ps1`) runs phases in order, persists progress to `State/STATE.json` after each phase. Phases ≤ `state.phase` are skipped unless `-Force` is used.

**Restartability**: A phase re-runs only when its recorded artifacts in STATE.json are missing.

### Key Modules
- `WinISOService.psm1` - Core phase functions (inspection, update discovery, servicing, OOBE, media rebuild, validation, VM test, final report)
- `WinISOIntegrity.psm1` - Pure verification helpers (hashing, manifest validation, package ordering, already-applied detection, unattend validation, build profiles, cancel requests)

### Verification Philosophy
- **Integrity checked before modification**: MD5+SHA256 vs sidecar, manifest re-hash before DISM sees packages
- **Servicing stack before CU**: Enforced ordering, illegal order refused
- **Already-applied detection**: LCU skipped if image reached same/higher revision
- **Component store health**: `Dism /Cleanup-Image /CheckHealth` before servicing

### Version Resolution
- Version read from `VERSION` file (single source of truth)
- Build/revision for ISO naming comes from newest level Microsoft lists for base build (release info page), falls back to image level

## Common Tasks

### Find & Download Missed Updates
```powershell
.\Scripts\Get-WinISOUpdates.ps1 -Iso D:\ISO\Win11.iso -ListOnly -MissedOnly
.\Scripts\Get-WinISOUpdates.ps1 -Iso D:\ISO\Win11.iso -MissedOnly -IncludeOptional
```

### Integrate Updates & Rebuild
```powershell
# 1. Integrate updates
.\Scripts\Invoke-WinISOIntegrate.ps1 -SourceIso D:\ISO\Win11.iso `
    -UpdatesDir D:\WimMount\Updates -Work C:\WinISOBuild\Integrate -OutDir D:\WimMount\Output

# 2. Add drivers
dism /Online /Export-Driver /Destination:D:\WimMount\Drivers-Laptop
.\Scripts\Add-WinISODrivers.ps1 -Media C:\WinISOBuild\Integrate\Media `
    -Drivers D:\WimMount\Drivers-Laptop -OutDir D:\WimMount\Output
```

### Validate ISO
```powershell
# ISO hash vs sidecar
.\Scripts\Test-WinISOIntegrity.ps1 -IsoPath .\Output\Win11_Pro_x64_26300.9711_Updated_20261020.iso

# Re-hash downloaded .msu against manifest
.\Scripts\Test-WinISOIntegrity.ps1 -Updates .\Updates -RequireAllPayloads

# Validate unattend.xml
.\Scripts\New-UnattendXml.ps1 -ValidatePath .\Output\unattend.xml
```

### Run GUI
```powershell
.\Scripts\WinISO-GUI.ps1
.\Scripts\WinISO-GUI.ps1 -SelfTest  # headless wiring validation
```

## Requirements
- Windows host, **elevated** PowerShell (DISM requires admin)
- Windows ADK Deployment Tools (oscdimg for media rebuild)
- ~40 GB disk headroom for multi-edition build

## Code Style (PowerShell)
- Function names: PascalCase (`Add-WinISODrivers`)
- Variables: camelCase (`$isoPath`)
- Indentation: 4 spaces
- Avoid aliases in scripts
- Comment blocks: SYNOPSIS, DESCRIPTION, PARAMETER, EXAMPLES
- Lint with PSScriptAnalyzer using `PSScriptAnalyzerSettings.psd1`

## Testing Notes
- No formal test framework beyond Pester
- Test files: `*.Tests.ps1` in `Scripts/Tests/`
- Legacy "Should Be" syntax (Pester 3.4/4.x) - Pester 5 removed this
- Tests are headless, no DISM/disk/elevation needed

## Conventional Commits
Use `feat`, `fix`, `docs`, `refactor`, `test`, `chore` prefixes or clear descriptive summaries.