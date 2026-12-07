# Test-ISOInVM.ps1
# Generates a plan for testing a built Windows ISO in a local virtual machine.
#
# The toolchain never creates, starts or installs a VM automatically. This
# script only writes the VM definition, the detected hypervisor details and an
# operator checklist. Phase 9 stays "Skipped" until a person runs the plan and
# records every checklist item as passed; a generated plan is not a test result.
#
# Supported hypervisors:
#   Hyper-V     - detected through the Hyper-V PowerShell module (Get-VM)
#   VirtualBox  - detected through VBoxManage on PATH or in its default folder
#
# Compatibility : Windows PowerShell 5.1 and PowerShell 7.
# Encoding      : BOM-less UTF-8, ASCII-only content.
#
# Examples:
#   .\Test-ISOInVM.ps1 -IsoPath D:\WimMount\Output\win11.iso
#   .\Test-ISOInVM.ps1 -IsoPath D:\WimMount\Output\win11.iso -Hypervisor VirtualBox
#   .\Test-ISOInVM.ps1 -SelfTest

[CmdletBinding()]
param(
    [string]$IsoPath = '',
    [string]$VmName = 'WinISO-TestVM',
    [ValidateSet('Auto', 'Hyper-V', 'VirtualBox')][string]$Hypervisor = 'Auto',
    [ValidateSet('Generate')][string]$Action = 'Generate',
    [string]$OutputDir = '',
    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-WinISOVmHypervisorInfo {
    $hyperVCommand = Get-Command -Name 'Get-VM' -ErrorAction SilentlyContinue
    $hyperVService = Get-Service -Name 'vmms' -ErrorAction SilentlyContinue
    $hyperV = ($null -ne $hyperVCommand)
    $hyperVDetail = if ($null -ne $hyperVCommand) { 'Get-VM is available' } else { 'Hyper-V PowerShell module (Get-VM) not found' }
    if ($null -ne $hyperVService) {
        $hyperVDetail += '; vmms service is ' + [string]$hyperVService.Status
    }
    else {
        $hyperVDetail += '; vmms service not found'
    }

    $vboxPath = ''
    $vboxCommand = Get-Command -Name 'VBoxManage' -ErrorAction SilentlyContinue
    if ($null -ne $vboxCommand) {
        $vboxPath = [string]$vboxCommand.Source
    }
    else {
        $candidates = @()
        if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe') }
        $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
        if ($programFilesX86) { $candidates += (Join-Path $programFilesX86 'Oracle\VirtualBox\VBoxManage.exe') }
        foreach ($candidate in $candidates) {
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { $vboxPath = $candidate; break }
        }
    }
    $virtualBox = [bool]$vboxPath
    $virtualBoxDetail = if ($virtualBox) { 'VBoxManage: ' + $vboxPath } else { 'VBoxManage not found on PATH or in the default VirtualBox folder' }

    return [pscustomobject]@{
        HyperV            = $hyperV
        HyperVDetail      = $hyperVDetail
        VirtualBox        = $virtualBox
        VBoxManagePath    = $vboxPath
        VirtualBoxDetail  = $virtualBoxDetail
    }
}

function New-WinISOVmTestPlan {
    param(
        [Parameter(Mandatory)][string]$IsoPath,
        [string]$VmName = 'WinISO-TestVM',
        [string]$Hypervisor = 'Auto',
        [string]$OutputDir = ''
    )

    if (-not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        throw ('ISO not found: ' + $IsoPath)
    }
    if ($VmName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$') {
        throw 'VmName must be 1-63 characters: letters, digits, dot, underscore or dash, starting with a letter or digit.'
    }

    $fullIso = [System.IO.Path]::GetFullPath($IsoPath)
    if (-not $OutputDir) { $OutputDir = Join-Path (Split-Path -Parent $fullIso) 'VM-Test' }
    $out = [System.IO.Path]::GetFullPath($OutputDir)
    if (-not (Test-Path -LiteralPath $out)) { [void](New-Item -ItemType Directory -Path $out -Force) }

    $detection = Get-WinISOVmHypervisorInfo
    $chosen = $Hypervisor
    $warnings = @()
    if ($Hypervisor -eq 'Auto') {
        if ($detection.HyperV) { $chosen = 'Hyper-V' }
        elseif ($detection.VirtualBox) { $chosen = 'VirtualBox' }
        else {
            $chosen = 'None'
            $warnings += 'No supported hypervisor was detected. Install Hyper-V or VirtualBox, then regenerate this plan.'
        }
    }
    elseif ($Hypervisor -eq 'Hyper-V' -and -not $detection.HyperV) {
        $warnings += 'Hyper-V was requested but Get-VM is not available: ' + $detection.HyperVDetail
    }
    elseif ($Hypervisor -eq 'VirtualBox' -and -not $detection.VirtualBox) {
        $warnings += 'VirtualBox was requested but VBoxManage was not found: ' + $detection.VirtualBoxDetail
    }

    $vhdPath = Join-Path $out ($VmName + '.vhdx')
    $vdiPath = Join-Path $out ($VmName + '.vdi')
    $commands = @()
    if ($chosen -eq 'Hyper-V') {
        $commands = @(
            ('New-VM -Name "' + $VmName + '" -Generation 2 -MemoryStartupBytes 4GB -NewVHDPath "' + $vhdPath + '" -NewVHDSizeBytes 64GB'),
            ('Set-VMProcessor -VMName "' + $VmName + '" -Count 2'),
            ('Add-VMDvdDrive -VMName "' + $VmName + '" -Path "' + $fullIso + '"'),
            ('Set-VMFirmware -VMName "' + $VmName + '" -FirstBootDevice (Get-VMDvdDrive -VMName "' + $VmName + '")'),
            ('Start-VM -Name "' + $VmName + '"')
        )
    }
    elseif ($chosen -eq 'VirtualBox') {
        $vbox = if ($detection.VBoxManagePath) { $detection.VBoxManagePath } else { 'VBoxManage' }
        $commands = @(
            ('"' + $vbox + '" createvm --name "' + $VmName + '" --ostype Windows11_64 --register'),
            ('"' + $vbox + '" modifyvm "' + $VmName + '" --memory 4096 --cpus 2 --firmware efi'),
            ('"' + $vbox + '" createmedium disk --filename "' + $vdiPath + '" --size 65536'),
            ('"' + $vbox + '" storagectl "' + $VmName + '" --name SATA --add sata'),
            ('"' + $vbox + '" storageattach "' + $VmName + '" --storagectl SATA --port 0 --device 0 --type hdd --medium "' + $vdiPath + '"'),
            ('"' + $vbox + '" storageattach "' + $VmName + '" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "' + $fullIso + '"'),
            ('"' + $vbox + '" startvm "' + $VmName + '"')
        )
    }
    else {
        $commands = @('No hypervisor detected. Install Hyper-V or VirtualBox, then regenerate this plan.')
    }

    $isoItem = Get-Item -LiteralPath $fullIso
    $definition = [ordered]@{
        generated_utc      = [DateTime]::UtcNow.ToString('o')
        plan_only          = $true
        created_or_started = $false
        vm_name            = $VmName
        iso_path           = $fullIso
        iso_bytes          = [long]$isoItem.Length
        hypervisor         = $chosen
        detection          = [ordered]@{
            hyperv     = [bool]$detection.HyperV
            hyperv_detail = [string]$detection.HyperVDetail
            virtualbox = [bool]$detection.VirtualBox
            virtualbox_detail = [string]$detection.VirtualBoxDetail
            vboxmanage_path = [string]$detection.VBoxManagePath
        }
        generation         = 2
        memory_mb          = 4096
        processors         = 2
        disk_gb            = 64
        secure_boot        = $false
        commands           = @($commands)
        warnings           = @($warnings)
    }

    $detectionDoc = [ordered]@{
        generated_utc      = [DateTime]::UtcNow.ToString('o')
        hyperv             = [bool]$detection.HyperV
        hyperv_detail      = [string]$detection.HyperVDetail
        virtualbox         = [bool]$detection.VirtualBox
        virtualbox_detail  = [string]$detection.VirtualBoxDetail
        vboxmanage_path    = [string]$detection.VBoxManagePath
        chosen_hypervisor  = $chosen
        requested          = $Hypervisor
    }

    $definitionPath = Join-Path $out 'vm-definition.json'
    $detectionPath = Join-Path $out 'hypervisor-detection.json'
    $planPath = Join-Path $out 'TEST-PLAN.md'
    [System.IO.File]::WriteAllText($definitionPath, ($definition | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText($detectionPath, ($detectionDoc | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# Windows ISO VM test plan')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Generated (UTC): ' + [DateTime]::UtcNow.ToString('o'))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('**Status: NOT RUN.** This file is a plan. No virtual machine was created or started and no unattended install was triggered.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Target')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- ISO: ' + $fullIso)
    [void]$sb.AppendLine('- VM name: ' + $VmName)
    [void]$sb.AppendLine('- Hypervisor: ' + $chosen)
    [void]$sb.AppendLine('- Hyper-V detected: ' + $(if ($detection.HyperV) { 'yes' } else { 'no' }))
    [void]$sb.AppendLine('- VirtualBox detected: ' + $(if ($detection.VirtualBox) { 'yes' } else { 'no' }))
    [void]$sb.AppendLine('')
    if (@($warnings).Count -gt 0) {
        [void]$sb.AppendLine('## Warnings')
        [void]$sb.AppendLine('')
        foreach ($warning in @($warnings)) { [void]$sb.AppendLine('- ' + $warning) }
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('## Create the VM')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Run these commands on the test machine. Review the paths and the memory/CPU values first.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('```powershell')
    foreach ($command in @($commands)) { [void]$sb.AppendLine($command) }
    [void]$sb.AppendLine('```')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('For a Windows 11 image, enable Secure Boot and a virtual TPM before starting the VM. Hyper-V: `Set-VMKeyProtector -VMName "' + $VmName + '" -NewLocalKeyProtector` then `Enable-VMTPM -VMName "' + $VmName + '"`. VirtualBox: add `--tpm-type 2.0` to the `modifyvm` command.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Checklist')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- [ ] Hypervisor installed and the VM definition created.')
    [void]$sb.AppendLine('- [ ] VM boots from the ISO (UEFI, DVD first).')
    [void]$sb.AppendLine('- [ ] Setup reaches the disk screen and installs to the blank disk.')
    [void]$sb.AppendLine('- [ ] Setup completes and reboots into OOBE.')
    [void]$sb.AppendLine('- [ ] OOBE accepts the answer file settings, or the documented manual path completes.')
    [void]$sb.AppendLine('- [ ] Desktop loads; `winver` shows the expected build and revision.')
    [void]$sb.AppendLine('- [ ] Device Manager shows no unknown devices from the injected driver set.')
    [void]$sb.AppendLine('- [ ] Windows Update history shows the expected cumulative update level.')
    [void]$sb.AppendLine('- [ ] Requested optional features and capabilities are present.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Recording the result')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('A generated plan is not a passed test. Record the outcome (and every checklist item) in `Reports\TEST-RESULTS.json`; only then may the phase be reported as successful.')
    $planText = $sb.ToString()
    [System.IO.File]::WriteAllText($planPath, $planText, (New-Object System.Text.UTF8Encoding($false)))

    $artifacts = [ordered]@{
        'vm-definition.json'        = $definitionPath
        'test-plan.md'              = $planPath
        'hypervisor-detection.json' = $detectionPath
    }
    return [pscustomobject]@{
        Ok                 = $true
        Action             = 'Generate'
        IsoPath            = $fullIso
        OutputDir          = $out
        VmName             = $VmName
        HyperVisorDetected = [pscustomobject]@{ HyperV = [bool]$detection.HyperV; VirtualBox = [bool]$detection.VirtualBox }
        ChosenHypervisor   = $chosen
        Artifacts          = $artifacts
        Warnings           = @($warnings)
        Error              = ''
    }
}

function Invoke-WinISOVmSelfTest {
    $problems = @()
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('winiso-vm-selftest-' + [guid]::NewGuid().ToString('N'))
    try {
        [void](New-Item -ItemType Directory -Path $tmp -Force)
        $fakeIso = Join-Path $tmp 'fake.iso'
        [System.IO.File]::WriteAllText($fakeIso, 'not a real iso')

        $result = New-WinISOVmTestPlan -IsoPath $fakeIso -VmName 'WinISO-SelfTest' -Hypervisor 'Auto' -OutputDir (Join-Path $tmp 'out')
        if (-not $result.Ok) { $problems += 'plan generation did not report Ok' }
        if (-not $result.Artifacts -or @($result.Artifacts.Keys).Count -ne 3) { $problems += 'expected three artifacts' }
        foreach ($key in @('vm-definition.json', 'test-plan.md', 'hypervisor-detection.json')) {
            if (-not $result.Artifacts.Contains($key)) { $problems += ('missing artifact: ' + $key) }
            elseif (-not (Test-Path -LiteralPath ([string]$result.Artifacts[$key]) -PathType Leaf)) { $problems += ('artifact not written: ' + $key) }
        }
        if ($result.ChosenHypervisor -notin @('Hyper-V', 'VirtualBox', 'None')) { $problems += ('unexpected hypervisor: ' + [string]$result.ChosenHypervisor) }

        $plan = Get-Content -LiteralPath ([string]$result.Artifacts['test-plan.md']) -Raw
        if ($plan -notmatch 'Status: NOT RUN') { $problems += 'test plan does not state NOT RUN' }
        if ($plan -notmatch '\[ \]') { $problems += 'test plan has no checklist items' }

        $definition = Get-Content -LiteralPath ([string]$result.Artifacts['vm-definition.json']) -Raw | ConvertFrom-Json
        if (-not [bool]$definition.plan_only) { $problems += 'definition does not say plan_only' }
        if ([bool]$definition.created_or_started) { $problems += 'definition claims a VM was created or started' }

        $detection = Get-Content -LiteralPath ([string]$result.Artifacts['hypervisor-detection.json']) -Raw | ConvertFrom-Json
        if ($null -eq $detection.hyperv -or $null -eq $detection.virtualbox) { $problems += 'detection report misses a hypervisor flag' }

        $threw = $false
        try { $null = New-WinISOVmTestPlan -IsoPath (Join-Path $tmp 'missing.iso') -OutputDir (Join-Path $tmp 'missing-out') }
        catch { $threw = $true }
        if (-not $threw) { $problems += 'a missing ISO did not throw' }

        $threw = $false
        try { $null = New-WinISOVmTestPlan -IsoPath $fakeIso -VmName 'bad/name' -OutputDir (Join-Path $tmp 'bad-out') }
        catch { $threw = $true }
        if (-not $threw) { $problems += 'an invalid VM name did not throw' }
    }
    finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    if ($problems.Count -gt 0) {
        foreach ($problem in $problems) { Write-Host ('FAIL: ' + $problem) -ForegroundColor Red }
        exit 1
    }
    Write-Host 'Test-ISOInVM self-test passed: plan, definition and detection artifacts were generated without creating a VM.' -ForegroundColor Green
    exit 0
}

if ($SelfTest) { Invoke-WinISOVmSelfTest }

if (-not $IsoPath) { throw '-IsoPath is required (or pass -SelfTest).' }
$result = New-WinISOVmTestPlan -IsoPath $IsoPath -VmName $VmName -Hypervisor $Hypervisor -OutputDir $OutputDir
Write-Host ('VM test plan: ' + $result.Artifacts['test-plan.md'])
Write-Host ('Hypervisor  : ' + $result.ChosenHypervisor + ' (Hyper-V=' + $result.HyperVisorDetected.HyperV + ', VirtualBox=' + $result.HyperVisorDetected.VirtualBox + ')')
foreach ($warning in @($result.Warnings)) { Write-Host ('WARNING: ' + $warning) -ForegroundColor Yellow }
Write-Host 'No VM was created or started. Run the plan and record the checklist result before calling the test passed.'
return $result
