<#
.SYNOPSIS
    KRB-W10-PE command line.
.DESCRIPTION
    krb status                          Show every tweak and whether it is applied
    krb apply [-Profile standard|lite]  Apply the KRB tweaks
    krb apply -Id <id,id>               Apply selected tweaks
    krb rollback                        Undo everything KRB changed (one command)
    krb rollback -Id <id,id>            Undo selected tweaks
    krb effects on|off|windows          Visual effects switch (Glass, Lite, Windows default)
    krb wallpaper glass|dawn|night|graphite   Switch between the KRB wallpapers
    krb restorepoint [-Name <text>]     Create a System Restore point
    krb apps [list|restore <name|all>]  Reinstall apps the build removed
    krb measure [-Label x] [-Compare f] Measure RAM and CPU use
    krb health                          Check security, update, hardware and recovery features
    krb control-center                  Open the KRB Control Center
    krb version
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)] [string] $Command = 'help',
    [Parameter(Position = 1)] [string] $Argument,
    [Parameter(Position = 2)] [string] $Argument2,
    [Alias('Profile')] [string] $TweakProfile,
    [string[]] $Id,
    [string] $Name,
    [string] $Label = 'measurement',
    [string] $Compare,
    [switch] $MachineOnly,
    [switch] $NoRestorePoint,
    [switch] $Pause,
    [ValidatePattern('^S-1-(5-21|12-1)(-\d+)+$')] [string] $UserSid   # set for the elevated window
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbTweaks.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbSystem.psm1') -DisableNameChecking

# -File passes "a,b" as one string.
if ($Id) { $Id = @($Id | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }

$script:ExitCode = 0

function Invoke-ElevatedSelf {
    param([string[]] $Arguments)
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath) + $Arguments + @('-Pause')
    $line = (@($all | ForEach-Object { ConvertTo-KrbArgument $_ }) -join ' ')
    Write-KrbLog 'Administrator approval is needed for system-wide changes...'
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $line -Verb RunAs -Wait -PassThru
        if ($p.ExitCode -ne 0) { $script:ExitCode = $p.ExitCode }
    } catch {
        Write-KrbLog 'Administrator approval was not given; the changes that need it were not made.' 'WARN'
        $script:ExitCode = 1
    }
}

# Only an administrator can write a user's policy values. The elevated window changes them in the
# signed-in user's hive and journal, found by their SID (it may run as another administrator).
function Open-UserHive {
    param([string] $Sid)
    $profileKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid"
    $folder = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty -Path $profileKey).ProfileImagePath)
    $users = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, [Microsoft.Win32.RegistryView]::Registry64)
    $root = $users.OpenSubKey($Sid, $true)
    if (-not $root) { throw "The settings of user $Sid are not loaded." }
    return @{ Root = $root; Journal = (Join-Path $folder 'AppData\Local\KRB\state\user.json') }
}

function Test-PolicyOperations {
    param($Tweaks, $Catalog, $Preset)
    foreach ($t in $Tweaks) {
        if (@(Expand-KrbOperations -Tweak $t -Catalog $Catalog -Preset $Preset | Where-Object { Test-KrbPolicyOperation $_ }).Count) { return $true }
    }
    return $false
}

function Test-PolicyPending {
    param([string] $Path, [string[]] $Ids)
    foreach ($entry in (Read-KrbJournal $Path).GetEnumerator()) {
        if ($Ids -and $Ids -notcontains $entry.Key) { continue }
        if (@($entry.Value.ops | Where-Object { Test-KrbPolicyOperation $_ }).Count) { return $true }
    }
    return $false
}

function Test-MachineOperations {
    param($Tweaks, $Catalog)
    foreach ($t in $Tweaks) {
        foreach ($op in @(Expand-KrbOperations -Tweak $t -Catalog $Catalog)) {
            if ((Get-KrbOperationScope $op) -eq 'Machine') { return $true }
        }
    }
    return $false
}

function Show-Results {
    param($Results)
    foreach ($r in @($Results)) {
        if (-not $r) { continue }
        if ($r.Failed -gt 0) { Write-KrbLog ('{0} ({1}): {2} of the changes failed' -f $r.Id, $r.Scope, $r.Failed) 'WARN'; $script:ExitCode = 2 }
        else { Write-KrbLog ('{0} ({1}): done' -f $r.Id, $r.Scope) 'OK' }
    }
}

function Get-ActiveProfile {
    if ($TweakProfile) { return $TweakProfile }
    return (Get-KrbProp (Get-KrbInstallInfo) 'profile' 'standard')
}

function Get-SelectedTweaks {
    param($Catalog)
    if ($Id) {
        $unknown = @($Id | Where-Object { @($Catalog.Tweaks | ForEach-Object id) -notcontains $_ })
        if ($unknown) { throw "Unknown tweak id(s): $($unknown -join ', '). Run 'krb status' to list them." }
        return @($Catalog.Tweaks | Where-Object { $Id -contains $_.id })
    }
    return @(Select-KrbTweaks -Catalog $Catalog -TweakProfile (Get-ActiveProfile) -Context CurrentUser)
}

function Invoke-Status {
    $catalog = Get-KrbCatalog
    $info = Get-KrbInstallInfo
    if ($info) { Write-Host ("KRB-W10-PE {0}, profile '{1}'" -f (Get-KrbProp $info 'version' '?'), (Get-KrbProp $info 'profile' '?')) }
    $preset = Get-KrbProfilePreset -Catalog $catalog -TweakProfile (Get-ActiveProfile)
    $rows = foreach ($t in $catalog.Tweaks) {
        if (Get-KrbProp $t 'defaultUserOnly' $false) { continue }
        [pscustomobject]@{ State = (Get-KrbTweakState -Tweak $t -Catalog $catalog -Preset $preset); Profile = $t.profile; Id = $t.id; Title = $t.title }
    }
    $rows | Format-Table -AutoSize | Out-Host
}

function Invoke-Apply {
    $catalog = Get-KrbCatalog
    $tweaks = Get-SelectedTweaks $catalog
    $preset = Get-KrbProfilePreset -Catalog $catalog -TweakProfile (Get-ActiveProfile)
    $admin = Test-KrbAdmin
    $policyLater = $false
    if (-not $MachineOnly) {
        $policy = 'All'
        if (-not $admin) { $policy = 'SkipPolicy'; $policyLater = Test-PolicyOperations $tweaks $catalog $preset }
        $results = @(Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope User -Live -Preset $preset -Policy $policy -JournalPath (Get-KrbJournalPath User) -BaselineJournalPath (Get-KrbJournalPath DefaultUser))
        Show-Results $results
        if ($results.Count) { Send-KrbSettingChange }
    }
    if (-not $policyLater -and -not $UserSid -and -not (Test-MachineOperations $tweaks $catalog)) { return }
    if (-not $admin) {
        $forward = @('apply', '-MachineOnly')
        if ($TweakProfile) { $forward += @('-TweakProfile', $TweakProfile) }
        if ($Id) { $forward += @('-Id', ($Id -join ',')) }
        if ($policyLater) { $forward += @('-UserSid', [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value) }
        Invoke-ElevatedSelf $forward
        return
    }
    if ($UserSid) {
        $hive = Open-UserHive $UserSid
        try { Show-Results @(Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope User -Root $hive.Root -Preset $preset -Policy PolicyOnly -JournalPath $hive.Journal -BaselineJournalPath (Get-KrbJournalPath DefaultUser)) }
        finally { $hive.Root.Close() }
    }
    if (-not $NoRestorePoint) {
        try { New-KrbRestorePoint -Description 'Before KRB apply' | Out-Null; Write-KrbLog 'Restore point created.' 'OK' }
        catch { Write-KrbLog "No restore point: $($_.Exception.Message)" 'WARN' }
    }
    Show-Results @(Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope Machine -JournalPath (Get-KrbJournalPath Machine))
    if ($TweakProfile -and -not $Id) {
        $info = Get-KrbInstallInfo
        if ($info) { $info.profile = $TweakProfile; Write-KrbJson -Path (Get-KrbInstallInfoPath) -InputObject $info }
    }
}

function Test-JournalHas {
    param([string] $Path, [string[]] $Ids)
    $entries = Read-KrbJournal $Path
    if (-not $Ids) { return ($entries.Count -gt 0) }
    return (@($Ids | Where-Object { $entries.Contains($_) }).Count -gt 0)
}

function Restore-DefaultProfile {
    param($Catalog)
    $journal = Get-KrbJournalPath DefaultUser
    if (-not (Test-JournalHas $journal $Id)) { return }
    $profileList = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $hiveFile = Join-Path ([Environment]::ExpandEnvironmentVariables($profileList.Default)) 'NTUSER.DAT'
    Invoke-KrbNative -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList @('load', 'HKU\KRB_DEFAULT', $hiveFile) -Quiet
    $users = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, [Microsoft.Win32.RegistryView]::Registry64)
    try {
        $root = $users.OpenSubKey('KRB_DEFAULT', $true)
        try { Show-Results @(Invoke-KrbRollback -Catalog $Catalog -Id $Id -Scope User -Root $root -JournalPath $journal | ForEach-Object { $_.Scope = 'NewAccounts'; $_ }) }
        finally { $root.Close() }
    } finally {
        $users.Close()
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        Invoke-KrbNative -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList @('unload', 'HKU\KRB_DEFAULT') -Quiet
    }
}

function Invoke-Rollback {
    $catalog = Get-KrbCatalog
    $admin = Test-KrbAdmin
    $policyLater = $false
    if (-not $MachineOnly) {
        $policy = 'All'
        if (-not $admin) { $policy = 'SkipPolicy' }
        $results = @(Invoke-KrbRollback -Catalog $catalog -Id $Id -Scope User -Live -Policy $policy -JournalPath (Get-KrbJournalPath User))
        Show-Results $results
        if ($results.Count) { Send-KrbSettingChange }
        if (-not $admin) { $policyLater = Test-PolicyPending (Get-KrbJournalPath User) $Id }
    }
    $machineWork = $policyLater -or $UserSid -or (Test-JournalHas (Get-KrbJournalPath Machine) $Id) -or
        (Test-JournalHas (Get-KrbJournalPath DefaultUser) $Id) -or (-not $Id)
    if (-not $machineWork) { return }
    if (-not $admin) {
        $forward = @('rollback', '-MachineOnly')
        if ($Id) { $forward += @('-Id', ($Id -join ',')) }
        if ($policyLater) { $forward += @('-UserSid', [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value) }
        Invoke-ElevatedSelf $forward
        return
    }
    if ($UserSid) {
        $hive = Open-UserHive $UserSid
        try { Show-Results @(Invoke-KrbRollback -Catalog $catalog -Id $Id -Scope User -Root $hive.Root -Policy PolicyOnly -JournalPath $hive.Journal) }
        finally { $hive.Root.Close() }
    }
    Show-Results @(Invoke-KrbRollback -Catalog $catalog -Id $Id -Scope Machine -JournalPath (Get-KrbJournalPath Machine))
    Restore-DefaultProfile $catalog
    if (-not $Id) { Remove-KrbDefaultLayout }
    Write-KrbLog 'Sign out or restart to complete the rollback.'
    if (-not $Id) { Write-KrbLog "Apps the build removed are not reinstalled: run 'krb apps list', then 'krb apps restore <name>' or 'krb apps restore all'." }
}

function Invoke-Effects {
    $preset = switch ($Argument) { 'on' { 'Glass' } 'off' { 'Lite' } 'glass' { 'Glass' } 'lite' { 'Lite' } 'windows' { 'Windows' } default { $null } }
    if (-not $preset) { throw "Use: krb effects on|off|windows" }
    $catalog = Get-KrbCatalog
    $tweak = @($catalog.Tweaks | Where-Object { $_.id -eq 'appearance.minimal-motion' })
    Show-Results @(Invoke-KrbApply -Tweaks $tweak -Catalog $catalog -Scope User -Live -Preset $preset -JournalPath (Get-KrbJournalPath User) -BaselineJournalPath (Get-KrbJournalPath DefaultUser))
    Send-KrbSettingChange
    Write-KrbLog "Visual effects: $preset. Some changes appear after signing out." 'OK'
}

function Invoke-Wallpaper {
    $files = @{ glass = 'krb-liquid-glass-1920x1080.jpg'; dawn = 'krb-himal-dawn-1920x1080.jpg'; night = 'krb-lock-screen-1920x1080.jpg'; graphite = 'krb-graphite-1920x1080.jpg' }
    if (-not $files.ContainsKey([string] $Argument)) { throw 'Use: krb wallpaper glass|dawn|night|graphite' }
    $catalog = Get-KrbCatalog
    # Applying the tweak first records the original wallpaper for 'krb rollback'.
    $tweak = @($catalog.Tweaks | Where-Object { $_.id -eq 'appearance.wallpaper' })
    Show-Results @(Invoke-KrbApply -Tweaks $tweak -Catalog $catalog -Scope User -Live -JournalPath (Get-KrbJournalPath User) -BaselineJournalPath (Get-KrbJournalPath DefaultUser))
    Set-KrbWallpaper -Path (Join-Path (Get-KrbRoot) "assets\wallpapers\$($files[[string] $Argument])")
    Write-KrbLog "Wallpaper: $Argument" 'OK'
}

function Invoke-RestorePoint {
    if (-not (Test-KrbAdmin)) {
        $forward = @('restorepoint')
        if ($Name) { $forward += @('-Name', $Name) }
        Invoke-ElevatedSelf $forward
        return
    }
    $description = $Name
    if (-not $description) { $description = 'KRB-W10-PE restore point' }
    $point = New-KrbRestorePoint -Description $description
    Write-KrbLog "Restore point $($point.SequenceNumber) created: $($point.Description)" 'OK'
}

function Invoke-Apps {
    $catalog = Get-KrbCatalog
    $apps = Get-KrbRemovedApps -ConfigDirectory $catalog.ConfigDirectory
    if (-not $Argument -or $Argument -eq 'list') {
        $apps | ForEach-Object { [pscustomobject]@{ Name = $_.name; Title = $_.title; Store = (Get-KrbProp $_ 'storeId' 'not available') } } | Format-Table -AutoSize | Out-Host
        return
    }
    if ($Argument -ne 'restore' -or -not $Argument2) { throw 'Use: krb apps restore <name|all>' }
    $targets = $apps
    if ($Argument2 -ne 'all') {
        $targets = @($apps | Where-Object { $_.name -eq $Argument2 -or $_.title -eq $Argument2 })
        if (-not $targets) { throw "Not an app removed by KRB: $Argument2" }
    }
    foreach ($app in $targets) { $null = Restore-KrbApp -App $app }
}

function Invoke-Script {
    param([string] $Script, [hashtable] $Parameters = @{})
    $global:LASTEXITCODE = 0
    & (Join-Path $PSScriptRoot $Script) @Parameters
    if ($LASTEXITCODE) { $script:ExitCode = $LASTEXITCODE }
}

try {
    switch ($Command.ToLowerInvariant()) {
        'status' { Invoke-Status }
        'apply' { Invoke-Apply }
        'rollback' { Invoke-Rollback }
        'effects' { Invoke-Effects }
        'wallpaper' { Invoke-Wallpaper }
        'restorepoint' { Invoke-RestorePoint }
        'apps' { Invoke-Apps }
        'measure' {
            $p = @{ Label = $Label }
            if ($Compare) { $p.Compare = $Compare }
            Invoke-Script 'Measure-KrbPerformance.ps1' $p
        }
        'health' { Invoke-Script 'Test-KrbHealth.ps1' }
        'control-center' {
            $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            Start-Process -FilePath $exe -ArgumentList "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $PSScriptRoot 'ControlCenter.ps1')`""
        }
        'version' {
            $info = Get-KrbInstallInfo
            if ($info) { $info | Format-List | Out-Host } else { Write-Host 'KRB-W10-PE (not installed by the KRB installer)' }
        }
        default { Get-Help $PSCommandPath -Detailed | Out-String | Write-Host }
    }
} catch {
    Write-KrbLog $_.Exception.Message 'ERROR'
    $script:ExitCode = 1
}

if ($Pause) { Read-Host 'Press Enter to close' | Out-Null }
exit $script:ExitCode
