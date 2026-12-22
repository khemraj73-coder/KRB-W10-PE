<#
.SYNOPSIS
    Applies KRB-W10-PE settings during Windows Setup (specialize pass, runs as SYSTEM).
.DESCRIPTION
    Records the installation, applies machine-wide tweaks and the template for new accounts, and adds
    Start menu shortcuts and the 'krb' command. Every step is logged and isolated: a failure is
    recorded in %ProgramData%\KRB\logs\specialize.log and never stops Windows Setup.
#>
[CmdletBinding()]
param([ValidateSet('standard', 'lite')] [string] $TweakProfile = 'standard')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbTweaks.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbSystem.psm1') -DisableNameChecking

Initialize-KrbLog -Path (Join-Path $env:ProgramData 'KRB\logs\specialize.log')
$root = Split-Path -Parent $PSScriptRoot
$script:Failures = 0

function Invoke-Step {
    param([string] $Name, [scriptblock] $Action)
    Write-KrbLog $Name 'STEP'
    try { & $Action }
    catch {
        $script:Failures++
        Write-KrbLog "$Name failed: $($_.Exception.Message)" 'ERROR'
        Write-KrbLog $_.ScriptStackTrace 'ERROR'
    }
}

function Write-Results {
    param($Results)
    foreach ($r in @($Results)) {
        if (-not $r) { continue }
        $level = 'OK'
        if ($r.Failed) { $level = 'WARN'; $script:Failures += $r.Failed }
        Write-KrbLog ('{0} [{1}]: {2} change(s), {3} failed' -f $r.Id, $r.Scope, $r.Operations, $r.Failed) $level
    }
}

Invoke-Step 'Record installation' {
    $version = Get-KrbProp (Read-KrbJson (Join-Path $root 'version.json')) 'version' '0'
    Write-KrbJson -Path (Get-KrbInstallInfoPath) -InputObject ([ordered]@{
            product = 'KRB-W10-PE'; version = $version; profile = $TweakProfile; installedAt = (Get-Date).ToString('o')
        })
}

Invoke-Step 'Apply system settings' {
    $catalog = Get-KrbCatalog
    $tweaks = @(Select-KrbTweaks -Catalog $catalog -TweakProfile $TweakProfile -Context Machine)
    Write-Results (Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope Machine -JournalPath (Get-KrbJournalPath Machine) -KrbRoot $root)
}

Invoke-Step 'Prepare new accounts' {
    $catalog = Get-KrbCatalog
    $profiles = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $hive = Join-Path ([Environment]::ExpandEnvironmentVariables($profiles.Default)) 'NTUSER.DAT'
    Invoke-KrbNative -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList @('load', 'HKU\KRB_DEFAULT', $hive) -Quiet
    $users = $null
    $userRoot = $null
    try {
        $users = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, [Microsoft.Win32.RegistryView]::Registry64)
        $userRoot = $users.OpenSubKey('KRB_DEFAULT', $true)
        $tweaks = @(Select-KrbTweaks -Catalog $catalog -TweakProfile $TweakProfile -Context DefaultUser)
        $preset = Get-KrbProfilePreset -Catalog $catalog -TweakProfile $TweakProfile
        Write-Results (Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope User -Root $userRoot -Preset $preset -JournalPath (Get-KrbJournalPath DefaultUser) -KrbRoot $root)
    } finally {
        if ($userRoot) { $userRoot.Close() }
        if ($users) { $users.Close() }
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        Invoke-KrbNative -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList @('unload', 'HKU\KRB_DEFAULT') -Quiet
    }
}

Invoke-Step 'Add Start menu shortcuts' {
    $folder = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\KRB-W10-PE'
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shortcuts = @(
        @{ Name = 'KRB Control Center'; Target = $powershell; Arguments = ('-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $PSScriptRoot 'ControlCenter.ps1')); Icon = 'control-center.ico'; Window = 7 }
        @{ Name = 'KRB User Guide'; Target = "$env:SystemRoot\System32\notepad.exe"; Arguments = ('"{0}"' -f (Join-Path $root 'docs\USER-GUIDE.md')); Icon = 'control-center.ico'; Window = 1 }
        @{ Name = 'KRB User Guide (Nepali)'; Target = "$env:SystemRoot\System32\notepad.exe"; Arguments = ('"{0}"' -f (Join-Path $root 'docs\USER-GUIDE.ne.md')); Icon = 'control-center.ico'; Window = 1 }
    )
    foreach ($s in $shortcuts) {
        $link = $shell.CreateShortcut((Join-Path $folder "$($s.Name).lnk"))
        $link.TargetPath = $s.Target
        $link.Arguments = $s.Arguments
        $link.WorkingDirectory = $root
        $link.IconLocation = '{0},0' -f (Join-Path $root "assets\icons\$($s.Icon)")
        $link.WindowStyle = $s.Window
        $link.Save()
    }
}

Invoke-Step "Add the 'krb' command to PATH" {
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
    $path = [string] (Get-Item -Path $key).GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if (@($path -split ';') -notcontains $PSScriptRoot) {
        Set-ItemProperty -Path $key -Name Path -Value ($path.TrimEnd(';') + ';' + $PSScriptRoot) -Type ExpandString
    }
}

Write-KrbLog "Specialize finished with $($script:Failures) problem(s)." 'STEP'
# Always succeed: Windows Setup must not fail because of a customisation.
exit 0
