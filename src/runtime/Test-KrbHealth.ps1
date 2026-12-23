<#
.SYNOPSIS
    Checks that security, updates, recovery and hardware features still work. Changes nothing.
.DESCRIPTION
    Exit code 1 when a check fails. Some checks need an elevated PowerShell and are reported as
    skipped without it.
#>
[CmdletBinding()]
param([string] $JsonPath)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking

$script:Results = New-Object System.Collections.Generic.List[object]
$admin = Test-KrbAdmin

function Add-Result {
    param([string] $Area, [ValidateSet('OK', 'WARN', 'FAIL', 'INFO', 'SKIP')] [string] $Status, [string] $Detail)
    $script:Results.Add([pscustomobject]@{ Area = $Area; Status = $Status; Detail = $Detail })
}

function Test-Area {
    param([string] $Area, [scriptblock] $Check, [switch] $NeedsAdmin)
    if ($NeedsAdmin -and -not $admin) { Add-Result $Area 'SKIP' 'Run as administrator to check this.'; return }
    try { & $Check } catch { Add-Result $Area 'WARN' "Could not check: $($_.Exception.Message)" }
}

function Get-RegValue {
    param([string] $Path, [string] $Name)
    return (Get-KrbProp (Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue) $Name)
}

function Test-ServiceUsable {
    param([string] $Name)
    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    return ($service -and [string] $service.StartType -ne 'Disabled')
}

Test-Area 'Windows version' {
    $cv = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    Add-Result 'Windows version' 'INFO' ('{0} {1}, build {2}.{3}' -f (Get-RegValue $cv 'EditionID'), (Get-RegValue $cv 'DisplayVersion'), (Get-RegValue $cv 'CurrentBuild'), (Get-RegValue $cv 'UBR'))
}

Test-Area 'Antivirus' {
    $status = Get-MpComputerStatus
    if ($status.AntivirusEnabled -and $status.RealTimeProtectionEnabled) { Add-Result 'Antivirus' 'OK' 'Microsoft Defender is on with real-time protection.' }
    else {
        $other = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | Where-Object { $_.displayName -notmatch 'Defender' })
        if ($other.Count) { Add-Result 'Antivirus' 'INFO' "Another antivirus is registered: $($other[0].displayName)" }
        else { Add-Result 'Antivirus' 'FAIL' 'Real-time protection is off.' }
    }
    if ($status.AntivirusSignatureAge -gt 7) { Add-Result 'Antivirus definitions' 'WARN' "$($status.AntivirusSignatureAge) days old. Run Windows Update." }
    else { Add-Result 'Antivirus definitions' 'OK' "$($status.AntivirusSignatureAge) day(s) old." }
}

Test-Area 'Firewall' {
    $off = @(Get-NetFirewallProfile | Where-Object { [string] $_.Enabled -ne 'True' } | ForEach-Object Name)
    if ($off.Count) { Add-Result 'Firewall' 'FAIL' "Off for: $($off -join ', ')" } else { Add-Result 'Firewall' 'OK' 'On for all network profiles.' }
}

Test-Area 'Windows Update' {
    $disabled = @('wuauserv', 'UsoSvc', 'BITS' | Where-Object { -not (Test-ServiceUsable $_) })
    if ($disabled.Count) { Add-Result 'Windows Update' 'FAIL' "Disabled services: $($disabled -join ', ')" }
    else { Add-Result 'Windows Update' 'OK' 'Update services are available.' }
    $latest = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($latest) {
        $age = [int] ((Get-Date) - $latest.InstalledOn).TotalDays
        $status = 'OK'; if ($age -gt 45) { $status = 'WARN' }
        Add-Result 'Latest update' $status "$($latest.HotFixID), installed $age day(s) ago."
    }
}

Test-Area 'Windows 10 support' {
    Add-Result 'Windows 10 support' 'WARN' 'Support ended 14 October 2025. Enrol in Extended Security Updates (Settings > Update & Security) or move to a supported Windows.'
}

Test-Area 'SmartScreen' {
    $explorer = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' 'SmartScreenEnabled'
    $policy = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen'
    if ($explorer -eq 'Off' -or $policy -eq 0) { Add-Result 'SmartScreen' 'WARN' 'SmartScreen for apps is turned off.' }
    else { Add-Result 'SmartScreen' 'OK' 'Not turned off.' }
}

Test-Area 'User Account Control' {
    if ((Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA') -eq 1) { Add-Result 'User Account Control' 'OK' 'On.' }
    else { Add-Result 'User Account Control' 'FAIL' 'UAC is off.' }
}

Test-Area 'Recovery environment' -NeedsAdmin {
    $info = (& "$env:SystemRoot\System32\reagentc.exe" /info | Out-String)
    # The device path is printed only when Windows RE is enabled (independent of the display language).
    if ($info -match 'GLOBALROOT') { Add-Result 'Recovery environment' 'OK' 'Windows RE is enabled.' }
    else { Add-Result 'Recovery environment' 'WARN' "Windows RE is not enabled. Try 'reagentc /enable'." }
}

Test-Area 'System Restore' -NeedsAdmin {
    $points = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
    if ($points.Count) { Add-Result 'System Restore' 'OK' "$($points.Count) restore point(s)." }
    else { Add-Result 'System Restore' 'WARN' "No restore points. Run 'krb restorepoint'." }
}

Test-Area 'Secure Boot' -NeedsAdmin {
    try {
        if (Confirm-SecureBootUEFI) { Add-Result 'Secure Boot' 'OK' 'On.' } else { Add-Result 'Secure Boot' 'INFO' 'Off.' }
    } catch { Add-Result 'Secure Boot' 'INFO' 'Not available (BIOS firmware).' }
}

Test-Area 'Microsoft Store' {
    if (Get-AppxPackage -Name Microsoft.WindowsStore) { Add-Result 'Microsoft Store' 'OK' 'Installed.' }
    else { Add-Result 'Microsoft Store' 'WARN' 'Not installed for this account.' }
}

Test-Area 'Network' {
    $adapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
    $up = @($adapters | Where-Object { $_.Status -eq 'Up' })
    if ($up.Count) { Add-Result 'Network' 'OK' "Connected: $($up[0].InterfaceDescription)" }
    elseif ($adapters.Count) { Add-Result 'Network' 'WARN' 'No adapter is connected.' }
    else { Add-Result 'Network' 'WARN' 'No network adapter found. A driver may be missing.' }
}

Test-Area 'Wi-Fi and Bluetooth' {
    $missing = @('WlanSvc', 'bthserv' | Where-Object { -not (Test-ServiceUsable $_) })
    if ($missing.Count) { Add-Result 'Wi-Fi and Bluetooth' 'WARN' "Not available or disabled: $($missing -join ', ')" }
    else { Add-Result 'Wi-Fi and Bluetooth' 'OK' 'Services available.' }
}

Test-Area 'Audio' {
    $stopped = @('Audiosrv', 'AudioEndpointBuilder' | Where-Object { (Get-Service -Name $_).Status -ne 'Running' })
    if ($stopped.Count) { Add-Result 'Audio' 'FAIL' "Not running: $($stopped -join ', ')" }
    elseif (-not (Get-CimInstance Win32_SoundDevice)) { Add-Result 'Audio' 'INFO' 'Audio services run; no sound device found.' }
    else { Add-Result 'Audio' 'OK' 'Services run and a sound device is present.' }
}

Test-Area 'Printing' {
    if (Test-ServiceUsable 'Spooler') { Add-Result 'Printing' 'OK' 'Print spooler available.' }
    else { Add-Result 'Printing' 'WARN' 'Print spooler is disabled.' }
}

Test-Area 'Accessibility tools' {
    $missing = @('narrator.exe', 'magnify.exe', 'osk.exe' | Where-Object { -not (Test-Path -LiteralPath "$env:SystemRoot\System32\$_") })
    if ($missing.Count) { Add-Result 'Accessibility tools' 'FAIL' "Missing: $($missing -join ', ')" }
    else { Add-Result 'Accessibility tools' 'OK' 'Narrator, Magnifier and On-Screen Keyboard present.' }
}

Test-Area 'Drivers' {
    $problems = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Error' -or $_.Status -eq 'Degraded' })
    if ($problems.Count) { Add-Result 'Drivers' 'WARN' ('{0} device(s) with problems: {1}' -f $problems.Count, (($problems | Select-Object -First 4 | ForEach-Object FriendlyName) -join ', ')) }
    else { Add-Result 'Drivers' 'OK' 'No devices report a problem.' }
}

Test-Area 'Activation' {
    $license = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" | Select-Object -First 1
    if ($license -and $license.LicenseStatus -eq 1) { Add-Result 'Activation' 'OK' 'Windows is activated.' }
    else { Add-Result 'Activation' 'INFO' 'Windows is not activated. Activate it with your own licence in Settings.' }
}

$script:Results | Format-Table -AutoSize -Wrap | Out-Host
$failed = @($script:Results | Where-Object { $_.Status -eq 'FAIL' }).Count
if ($JsonPath) { Write-KrbJson -Path $JsonPath -InputObject @($script:Results.ToArray()) }
if ($failed) { Write-KrbLog "$failed check(s) failed." 'ERROR'; exit 1 }
Write-KrbLog 'No failed checks.' 'OK'
exit 0
