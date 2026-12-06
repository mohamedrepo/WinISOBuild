# WinISO.Tests.ps1
# Pester smoke tests (Pester 3.4 / 4.x / 5.x friendly syntax) for the
# toolchain entry points.
#
# Run with:
#   Invoke-Pester -Path .\Scripts\Tests
#
# These tests never touch DISM, diskpart, oscdimg, a real ISO or a USB drive:
# they exercise argument handling, self tests, the state machine dry run and the
# headless GUI wiring check.

# The scripts live one level above this Tests folder; fall back to this folder
# when the suite is copied next to the scripts instead. Never hard-code a drive.
$script:root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $script:root 'WinISO-GUI.ps1'))) {
    $script:root = $PSScriptRoot
}
$script:psExe = (Get-Process -Id $PID).Path
if (-not $script:psExe) { $script:psExe = 'powershell.exe' }

function Invoke-WinISOChildScript {
    param([string]$ScriptPath, [string[]]$ScriptArgs = @())
    $stamp = [guid]::NewGuid().ToString('N')
    $out = Join-Path $env:TEMP ('winiso-test-' + $stamp + '.out.log')
    $err = Join-Path $env:TEMP ('winiso-test-' + $stamp + '.err.log')
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + $ScriptArgs
    $proc = Start-Process -FilePath $script:psExe -NoNewWindow -Wait -PassThru -ArgumentList $arguments `
            -RedirectStandardOutput $out -RedirectStandardError $err
    $stdout = ''
    if (Test-Path -LiteralPath $out) { $stdout = [string](Get-Content -LiteralPath $out -Raw -Encoding UTF8) }
    $stderr = ''
    if (Test-Path -LiteralPath $err) { $stderr = [string](Get-Content -LiteralPath $err -Raw -Encoding UTF8) }
    Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ ExitCode = $proc.ExitCode; StdOut = $stdout; StdErr = $stderr }
}

Describe 'Scripts parse cleanly' {
    $scripts = @(
        'WinISO-GUI.ps1',
        'WinISOService.psm1',
        'Invoke-WinISOService.ps1',
        'Get-WinISOUpdates.ps1',
        'New-UnattendXml.ps1',
        'Initialize-WorkSpace.ps1',
        'Invoke-WinISOIntegrate.ps1',
        'Add-WinISODrivers.ps1',
        'Build-WinISOUpdated.ps1',
        'Burn-WinISOToUsb.ps1',
        'Validate-WinISO.ps1',
        'Test-WinISOIntegrity.ps1',
        'WinISOIntegrity.psm1',
        'Test-WinISOGuiWiring.ps1'
    )
    foreach ($name in $scripts) {
        $capturedName = $name
        It ($capturedName + ' parses') {
            $path = Join-Path $script:root $capturedName
            (Test-Path -LiteralPath $path) | Should Be $true
            $tokens = $null
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors) | Out-Null
            @($errors).Count | Should Be 0
        }
    }
}

Describe 'External process argument quoting' {
    It 'passes a -bootdata argument through without doubling its quotes' {
        Import-Module (Join-Path $script:root 'WinISOService.psm1') -Force -WarningAction SilentlyContinue
        $r = Invoke-WinISOProcess -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList @(
            '/c', 'echo', '-bootdata:2#p0,e,bD:\x\boot\etfsboot.com#pEF,e,bD:\x\efi.bin', 'D:\media', 'D:\out.iso')
        $r.ExitCode | Should Be 0
        $r.Output.Trim() | Should Be '-bootdata:2#p0,e,bD:\x\boot\etfsboot.com#pEF,e,bD:\x\efi.bin D:\media D:\out.iso'
        $r.Output | Should Not Match '""'
    }

    It 'still quotes an argument that contains spaces' {
        Import-Module (Join-Path $script:root 'WinISOService.psm1') -Force -WarningAction SilentlyContinue
        $r = Invoke-WinISOProcess -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList @('/c', 'echo', 'two words')
        $r.ExitCode | Should Be 0
        $r.Output.Trim() | Should Be '"two words"'
    }
}

Describe 'USB burner' {
    It 'defaults to Auto and accepts FAT32 and exFAT' {
        $path = Join-Path $script:root 'Burn-WinISOToUsb.ps1'
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should Be 0
        $param = @($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'FileSystem' })[0]
        (($param.DefaultValue.Extent.Text).Trim([char]39, [char]34)) | Should Be 'Auto'
        $set = [string]$param.Attributes[0].Extent.Text
        $set | Should Match 'FAT32'
        $set | Should Match 'exFAT'
    }

    It 'reports a missing ISO without touching a disk' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Burn-WinISOToUsb.ps1') `
             -ScriptArgs @('-IsoPath', (Join-Path $env:TEMP 'definitely-not-an.iso'), '-DiskNumber', '99', '-DryRun')
        $r.ExitCode | Should Be 1
        $r.StdOut | Should Match 'ERROR:source ISO not found'
    }
}

Describe 'Workspace initializer' {
    It 'writes nothing under -WhatIf' {
        $ws = Join-Path $env:TEMP ('winiso-whatif-' + [guid]::NewGuid().ToString('N'))
        try {
            $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Initialize-WorkSpace.ps1') `
                 -ScriptArgs @('-Workspace', $ws, '-WhatIf')
            $r.ExitCode | Should Be 0
            (Test-Path -LiteralPath $ws) | Should Be $false
        }
        finally { Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'creates the directory layout and STATE.json on a real run' {
        $ws = Join-Path $env:TEMP ('winiso-init-' + [guid]::NewGuid().ToString('N'))
        try {
            $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Initialize-WorkSpace.ps1') `
                 -ScriptArgs @('-Workspace', $ws)
            $r.ExitCode | Should Be 0
            (Test-Path -LiteralPath (Join-Path $ws 'State\STATE.json')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $ws 'Output')) | Should Be $true
        }
        finally { Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Unattend AutoLogon guard' {
    It 'refuses -AutoLogon without a local account name' {
        $path = Join-Path $env:TEMP ('winiso-autologon-' + [guid]::NewGuid().ToString('N') + '.xml')
        try {
            $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'New-UnattendXml.ps1') `
                 -ScriptArgs @('-OutputPath', $path, '-AutoLogon')
            $r.ExitCode | Should Be 1
            $r.StdErr | Should Match 'AutoLogon requires -LocalAccountName'
            (Test-Path -LiteralPath $path) | Should Be $false
        }
        finally { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Entry point self tests' {
    It 'WinISO-GUI.ps1 -SelfTest succeeds' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'WinISO-GUI.ps1') -ScriptArgs @('-SelfTest')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'SELFTEST OK'
    }

    It 'Get-WinISOUpdates.ps1 -SelfTest succeeds' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Get-WinISOUpdates.ps1') -ScriptArgs @('-SelfTest')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'SELFTEST OK'
    }

    It 'Build-WinISOUpdated.ps1 -SelfTest succeeds' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Build-WinISOUpdated.ps1') -ScriptArgs @('-SelfTest')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'SELFTEST OK'
    }

    It 'Build-WinISOUpdated.ps1 -DryRun reports a plan without touching the image' {
        # A throwaway workspace with a placeholder ISO keeps this test
        # independent of the machine: the dry run must not need real media, and
        # the free-space gate is disabled so a small volume cannot fail it.
        $ws = Join-Path $env:TEMP ('winiso-dryrun-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $ws -Force)
        $iso = Join-Path $ws 'source.iso'
        [System.IO.File]::WriteAllText($iso, 'placeholder')
        try {
            $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Build-WinISOUpdated.ps1') `
                 -ScriptArgs @('-DryRun', '-SkipPackages', '-SkipDrivers', '-Workspace', $ws, '-SourceIso', $iso, '-MinimumFreeGB', '0')
            $r.ExitCode | Should Be 0
            $r.StdOut | Should Match 'DRY RUN'
            $r.StdOut | Should Match 'Would export index 6'
        }
        finally { Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Test-WinISOIntegrity.ps1 -SelfTest succeeds' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Test-WinISOIntegrity.ps1') -ScriptArgs @('-SelfTest')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'SELFTEST OK'
    }

    It 'the GUI builds headlessly with every control wired' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Test-WinISOGuiWiring.ps1')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'WIRING OK'
    }

    It 'the GUI attaches its panes to the form (no blank window)' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'WinISO-GUI.ps1') -ScriptArgs @('-NoShow', '-NoElevate')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'GUICHECK OK'
        $r.StdOut | Should Match 'GUICHECK tree\s*:\s*\d+ controls, \d+ group boxes'
        $m = [regex]::Match($r.StdOut, 'GUICHECK tree\s*:\s*(\d+) controls, (\d+) group boxes')
        $m.Success | Should Be $true
        ([int]$m.Groups[1].Value -gt 50) | Should Be $true
        ([int]$m.Groups[2].Value -ge 8) | Should Be $true
    }

    It 'the orchestrator dry run plans phases 1..10' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Invoke-WinISOService.ps1') `
             -ScriptArgs @('-Workspace', 'D:\WimMount', '-TargetPhase', '10', '-DryRun')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'DRY RUN'
        $r.StdOut | Should Match 'Final report'
    }

    It 'the orchestrator honours -SkipPhase passed as a comma list' {
        $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Invoke-WinISOService.ps1') `
             -ScriptArgs @('-Workspace', 'D:\WimMount', '-TargetPhase', '8', '-DryRun', '-Force', '-SkipPhase', '1,2,3,4,5,6')
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'Environment audit -> SKIP \(user-requested\)'
        $r.StdOut | Should Match 'Boot media rebuild -> RUN'
        $r.StdOut | Should Match 'Validation -> RUN'
    }

    It 're-runs a completed phase whose recorded artifacts are gone' {
        $ws = Join-Path $env:TEMP ('winiso-stale-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path (Join-Path $ws 'State') -Force)
        $state = [ordered]@{
            phase = 7; status = 'complete'; completed_steps = @(); failed_steps = @()
            artifacts = [ordered]@{ Phase7 = @((Join-Path $ws 'Output\gone.iso')) }
            errors = @(); next_action = ''
        }
        $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $ws 'State\STATE.json') -Encoding UTF8
        try {
            $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Invoke-WinISOService.ps1') `
                 -ScriptArgs @('-Workspace', $ws, '-TargetPhase', '7', '-DryRun')
            $r.ExitCode | Should Be 0
            $r.StdOut | Should Match 'Boot media rebuild -> RUN \(recorded artifacts are gone\)'
        }
        finally { Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'still skips a completed phase whose recorded artifacts exist' {
        $ws = Join-Path $env:TEMP ('winiso-kept-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path (Join-Path $ws 'State') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $ws 'Output') -Force)
        $iso = Join-Path $ws 'Output\kept.iso'
        Set-Content -LiteralPath $iso -Value 'x' -Encoding ASCII
        $state = [ordered]@{
            phase = 7; status = 'complete'; completed_steps = @(); failed_steps = @()
            artifacts = [ordered]@{ Phase7 = @($iso) }
            errors = @(); next_action = ''
        }
        $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $ws 'State\STATE.json') -Encoding UTF8
        try {
            $r = Invoke-WinISOChildScript -ScriptPath (Join-Path $script:root 'Invoke-WinISOService.ps1') `
                 -ScriptArgs @('-Workspace', $ws, '-TargetPhase', '7', '-DryRun')
            $r.ExitCode | Should Be 0
            $r.StdOut | Should Match 'Boot media rebuild -> SKIP \(already completed'
        }
        finally { Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
