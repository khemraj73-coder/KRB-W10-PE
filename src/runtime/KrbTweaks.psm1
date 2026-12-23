# KRB-W10-PE reversible tweak engine.
#
# Every change is described in config/tweaks.json. Before a value is changed, its original state is
# written to a journal so that it can be restored with one command. Items in config/protected.json
# are refused. Compatible with Windows PowerShell 5.1 and PowerShell 7.

Set-StrictMode -Version 2.0
# Module functions do not inherit the caller's preference variables.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking

# ---------------------------------------------------------------------------------------------- layout

function Get-KrbRoot {
    # Installed layout: C:\Program Files\KRB\{runtime,config,assets}. Repository: src\runtime.
    $candidates = @((Split-Path -Parent $PSScriptRoot), (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
    foreach ($root in $candidates) {
        if ($root -and (Test-Path -LiteralPath (Join-Path $root 'config\tweaks.json'))) { return $root }
    }
    throw 'KRB configuration folder not found.'
}

function Get-KrbJournalPath {
    param([Parameter(Mandatory)] [ValidateSet('Machine', 'User', 'DefaultUser')] [string] $Scope)
    switch ($Scope) {
        'Machine' { return (Join-Path $env:ProgramData 'KRB\state\machine.json') }
        'DefaultUser' { return (Join-Path $env:ProgramData 'KRB\state\default-user.json') }
        'User' { return (Join-Path $env:LOCALAPPDATA 'KRB\state\user.json') }
    }
}

# --------------------------------------------------------------------------------------------- catalog

function Get-KrbCatalog {
    param([string] $ConfigDirectory)
    if (-not $ConfigDirectory) { $ConfigDirectory = Join-Path (Get-KrbRoot) 'config' }
    $tweaks = Read-KrbJson (Join-Path $ConfigDirectory 'tweaks.json')
    $effects = Read-KrbJson (Join-Path $ConfigDirectory 'visual-effects.json')
    $protected = Read-KrbJson (Join-Path $ConfigDirectory 'protected.json')
    return [pscustomobject]@{
        Tweaks          = @($tweaks.tweaks)
        Profiles        = $tweaks.profiles
        Presets         = $effects.presets
        Protected       = $protected
        ConfigDirectory = $ConfigDirectory
    }
}

function Get-KrbProfilePreset {
    param([Parameter(Mandatory)] $Catalog, [Parameter(Mandatory)] [string] $TweakProfile)
    return (Get-KrbProp (Get-KrbProp $Catalog.Profiles $TweakProfile) 'effectsPreset' 'Glass')
}

function Get-KrbProfileTweaks {
    param([Parameter(Mandatory)] $Catalog, [Parameter(Mandatory)] [string] $TweakProfile)
    $definition = Get-KrbProp $Catalog.Profiles $TweakProfile
    if (-not $definition) {
        $known = ($Catalog.Profiles.PSObject.Properties | ForEach-Object Name) -join ', '
        throw "Unknown profile '$TweakProfile'. Known profiles: $known"
    }
    return @($Catalog.Tweaks | Where-Object { @($definition.includes) -contains $_.profile })
}

# The tweaks of a profile for one target: 'Machine' (system-wide changes), 'CurrentUser' (a signed-in
# account) or 'DefaultUser' (the template for new accounts, the only target of defaultUserOnly tweaks).
function Select-KrbTweaks {
    param(
        [Parameter(Mandatory)] $Catalog,
        [Parameter(Mandatory)] [string] $TweakProfile,
        [Parameter(Mandatory)] [ValidateSet('Machine', 'CurrentUser', 'DefaultUser')] [string] $Context
    )
    $tweaks = @(Get-KrbProfileTweaks -Catalog $Catalog -TweakProfile $TweakProfile)
    if ($Context -eq 'DefaultUser') { return $tweaks }
    return @($tweaks | Where-Object { -not (Get-KrbProp $_ 'defaultUserOnly' $false) })
}

# Returns $null when an operation is allowed, otherwise the reason it is refused.
function Test-KrbOperationAllowed {
    param([Parameter(Mandatory)] $Operation, [Parameter(Mandatory)] $Protected)
    switch ($Operation.type) {
        'registry' {
            if (@('HKLM', 'HKCU') -notcontains $Operation.hive) { return "unsupported hive $($Operation.hive)" }
            foreach ($prefix in @($Protected.registryKeyPrefixes)) {
                if ($Operation.key.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return "registry key is protected: $($Operation.key)" }
            }
            if (@($Protected.registryValueNames) -contains $Operation.name) { return "registry value is protected: $($Operation.name)" }
        }
        'service' {
            if (@($Protected.services) -contains $Operation.name) { return "service is protected: $($Operation.name)" }
            if (@('Automatic', 'Manual', 'Disabled') -notcontains $Operation.startType) { return "unsupported start type $($Operation.startType)" }
        }
        'task' {
            foreach ($path in @($Protected.scheduledTaskPaths)) {
                if ($Operation.path.StartsWith($path, [StringComparison]::OrdinalIgnoreCase)) { return "scheduled task folder is protected: $($Operation.path)" }
            }
        }
        'feature' {
            if (@($Protected.optionalFeatures) -contains $Operation.name) { return "optional feature is protected: $($Operation.name)" }
        }
        'spi' { }
        'lockScreen' { }
        default { return "unknown operation type $($Operation.type)" }
    }
    return $null
}

# Turns a tweak into concrete operations (a visualEffects operation becomes registry + SPI operations).
function Expand-KrbOperations {
    param([Parameter(Mandatory)] $Tweak, [Parameter(Mandatory)] $Catalog, [string] $Preset)
    foreach ($op in @($Tweak.operations)) {
        if ($op.type -ne 'visualEffects') { $op; continue }
        $presetName = $op.preset
        if ($Preset) { $presetName = $Preset }
        $definition = Get-KrbProp $Catalog.Presets $presetName
        if (-not $definition) { throw "Unknown visual effects preset '$presetName'" }
        foreach ($r in @($definition.registry)) {
            [pscustomobject]@{ type = 'registry'; hive = 'HKCU'; key = $r.key; name = $r.name; kind = $r.kind; value = $r.value }
        }
        foreach ($p in $definition.spi.PSObject.Properties) {
            [pscustomobject]@{ type = 'spi'; name = $p.Name; value = $p.Value }
        }
    }
}

# Policy keys in a user's own hive can be written only with administrator rights.
function Test-KrbPolicyOperation {
    param([Parameter(Mandatory)] $Operation)
    return ($Operation.type -eq 'registry' -and $Operation.hive -eq 'HKCU' -and $Operation.key -match '(^|\\)Policies(\\|$)')
}

function Get-KrbOperationScope {
    param([Parameter(Mandatory)] $Operation)
    switch ($Operation.type) {
        'registry' { if ($Operation.hive -eq 'HKLM') { return 'Machine' } return 'User' }
        'spi' { return 'User' }
        'lockScreen' { return 'User' }
        default { return 'Machine' }
    }
}

function Get-KrbOperationKey {
    param([Parameter(Mandatory)] $Operation)
    switch ($Operation.type) {
        'registry' { return ('registry|{0}|{1}|{2}' -f $Operation.hive, $Operation.key, $Operation.name).ToLowerInvariant() }
        'task' { return ('task|{0}{1}' -f $Operation.path, $Operation.name).ToLowerInvariant() }
        'lockScreen' { return 'lockscreen|' }
        default { return ('{0}|{1}' -f $Operation.type, $Operation.name).ToLowerInvariant() }
    }
}

# -------------------------------------------------------------------------------------------- registry

function ConvertTo-KrbRegistryData {
    param([Parameter(Mandatory)] [string] $Kind, $Value)
    switch ($Kind) {
        'DWord' {
            if ($Value -is [string] -and $Value -like '0x*') {
                $u = [Convert]::ToUInt32($Value.Substring(2), 16)
                return [BitConverter]::ToInt32([BitConverter]::GetBytes($u), 0)
            }
            return [int] $Value
        }
        'QWord' { return [long] $Value }
        { $_ -eq 'Binary' -or $_ -eq 'None' } {
            $hex = [string] $Value
            $bytes = New-Object byte[] ($hex.Length / 2)
            for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = [Convert]::ToByte($hex.Substring($i * 2, 2), 16) }
            return , $bytes
        }
        'MultiString' { return , ([string[]] @($Value)) }
        default { return [string] $Value }
    }
}

function ConvertTo-KrbJournalData {
    param([Parameter(Mandatory)] [string] $Kind, $Data)
    if ($Kind -eq 'Binary' -or $Kind -eq 'None') { return (@($Data | ForEach-Object { ([byte] $_).ToString('X2') }) -join '') }
    if ($Kind -eq 'MultiString') { return @($Data) }
    return $Data
}

function Get-KrbRegistryState {
    param([Parameter(Mandatory)] $Root, [Parameter(Mandatory)] [string] $SubKey, [AllowEmptyString()] [string] $Name)
    $key = $Root.OpenSubKey($SubKey, $false)
    if ($null -eq $key) { return [pscustomobject]@{ KeyExists = $false; Exists = $false; Kind = $null; Data = $null } }
    try {
        if (@($key.GetValueNames()) -notcontains $Name) {
            return [pscustomobject]@{ KeyExists = $true; Exists = $false; Kind = $null; Data = $null }
        }
        $kind = $key.GetValueKind($Name).ToString()
        $data = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        return [pscustomobject]@{ KeyExists = $true; Exists = $true; Kind = $kind; Data = $data }
    } finally { $key.Close() }
}

# Creates missing keys, writes the value and returns the list of keys that did not exist before.
function Set-KrbRegistryData {
    param($Root, [string] $SubKey, [AllowEmptyString()] [string] $Name, [string] $Kind, $Data)
    $created = @()
    $parts = $SubKey.Split('\')
    for ($i = 1; $i -le $parts.Length; $i++) {
        $path = [string]::Join('\', $parts, 0, $i)
        $probe = $Root.OpenSubKey($path, $false)
        if ($null -eq $probe) { $created += $path } else { $probe.Close() }
    }
    $key = $Root.CreateSubKey($SubKey)
    try { $key.SetValue($Name, $Data, [Microsoft.Win32.RegistryValueKind] $Kind) } finally { $key.Close() }
    return $created
}

function Remove-KrbRegistryValue {
    param($Root, [string] $SubKey, [AllowEmptyString()] [string] $Name)
    $key = $Root.OpenSubKey($SubKey, $true)
    if ($null -eq $key) { return }
    try { $key.DeleteValue($Name, $false) } finally { $key.Close() }
}

function Remove-KrbEmptyKeys {
    param($Root, [string[]] $Keys)
    foreach ($path in @($Keys | Sort-Object { $_.Length } -Descending)) {
        $key = $Root.OpenSubKey($path, $false)
        if ($null -eq $key) { continue }
        $empty = ($key.SubKeyCount -eq 0 -and $key.ValueCount -eq 0)
        $key.Close()
        if ($empty) { $Root.DeleteSubKey($path, $false) }
    }
}

function Get-KrbExpandedValue {
    param($Operation, [string] $KrbRoot)
    $value = Get-KrbProp $Operation 'value'
    if ($value -is [string] -and $KrbRoot) { $value = $value.Replace('%KRB_ROOT%', $KrbRoot) }
    return $value
}

function Test-KrbRegistryMatch {
    param([Parameter(Mandatory)] $State, [Parameter(Mandatory)] $Operation, [string] $KrbRoot)
    if ((Get-KrbProp $Operation 'action' 'set') -eq 'delete') { return (-not $State.Exists) }
    if (-not $State.Exists -or $State.Kind -ne $Operation.kind) { return $false }
    $wanted = ConvertTo-KrbRegistryData -Kind $Operation.kind -Value (Get-KrbExpandedValue $Operation $KrbRoot)
    $a = @(ConvertTo-KrbJournalData -Kind $State.Kind -Data $State.Data) -join "`0"
    $b = @(ConvertTo-KrbJournalData -Kind $Operation.kind -Data $wanted) -join "`0"
    return ($a -ceq $b)
}

# ------------------------------------------------------------------------------- services, tasks, features

function Get-KrbServiceStart {
    param([Parameter(Mandatory)] [string] $Name)
    $item = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" -ErrorAction SilentlyContinue
    if (-not $item) { return $null }
    $start = [int] (Get-KrbProp $item 'Start' -1)
    $flag = Get-KrbProp $item 'DelayedAutostart'
    $type = switch ($start) { 2 { 'Automatic' } 3 { 'Manual' } 4 { 'Disabled' } default { $null } }
    if (-not $type) { return $null }
    return [pscustomobject]@{ StartType = $type; Delayed = ($type -eq 'Automatic' -and $flag -eq 1); DelayedFlag = $flag }
}

function Set-KrbServiceStart {
    param([string] $Name, [string] $StartType, [bool] $Delayed)
    $mode = switch ($StartType) {
        'Automatic' { if ($Delayed) { 'delayed-auto' } else { 'auto' } }
        'Manual' { 'demand' }
        'Disabled' { 'disabled' }
    }
    Invoke-KrbNative -FilePath (Join-Path $env:SystemRoot 'System32\sc.exe') -ArgumentList @('config', $Name, 'start=', $mode) -Quiet
}

function Get-KrbTaskEnabled {
    param([string] $Path, [string] $Name)
    $task = Get-ScheduledTask -TaskPath $Path -TaskName $Name -ErrorAction SilentlyContinue
    if (-not $task) { return $null }
    return ([string] $task.State -ne 'Disabled')
}

function Get-KrbFeatureState {
    param([string] $Name)
    $feature = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction SilentlyContinue
    if (-not $feature) { return $null }
    return [string] $feature.State
}

# ------------------------------------------------------------------------------------------- user32 SPI

function Initialize-KrbNativeMethods {
    if ('Krb.NativeMethods' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Krb {
    public static class NativeMethods {
        [StructLayout(LayoutKind.Sequential)]
        public struct ANIMATIONINFO { public uint cbSize; public int iMinAnimate; }

        [DllImport("user32.dll", SetLastError = true, EntryPoint = "SystemParametersInfoW")]
        static extern bool SpiRef(uint action, uint uiParam, ref int pvParam, uint winIni);
        [DllImport("user32.dll", SetLastError = true, EntryPoint = "SystemParametersInfoW")]
        static extern bool SpiPtr(uint action, uint uiParam, IntPtr pvParam, uint winIni);
        [DllImport("user32.dll", SetLastError = true, EntryPoint = "SystemParametersInfoW")]
        static extern bool SpiAnim(uint action, uint uiParam, ref ANIMATIONINFO pvParam, uint winIni);
        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "SystemParametersInfoW")]
        static extern bool SpiString(uint action, uint uiParam, string pvParam, uint winIni);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageTimeoutW")]
        static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);

        const uint UpdateAndNotify = 0x1 | 0x2;

        static void Check(bool ok) { if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error()); }
        static int Read(uint action) { int v = 0; Check(SpiRef(action, 0, ref v, 0)); return v; }

        public static int Get(string name) {
            switch (name) {
                case "windowAnimations":
                    ANIMATIONINFO a = new ANIMATIONINFO();
                    a.cbSize = (uint)Marshal.SizeOf(typeof(ANIMATIONINFO));
                    Check(SpiAnim(0x0048, a.cbSize, ref a, 0));
                    return a.iMinAnimate != 0 ? 1 : 0;
                case "clientAreaAnimations": return Read(0x1042) != 0 ? 1 : 0;
                case "menuAnimation": return Read(0x1002) != 0 ? 1 : 0;
                case "dragFullWindows": return Read(0x0026) != 0 ? 1 : 0;
                case "fontSmoothing": return Read(0x004A) != 0 ? 1 : 0;
                case "menuShowDelayMs": return Read(0x006A);
                default: throw new ArgumentException("Unknown setting " + name);
            }
        }

        public static void Set(string name, int value) {
            switch (name) {
                case "windowAnimations":
                    ANIMATIONINFO a = new ANIMATIONINFO();
                    a.cbSize = (uint)Marshal.SizeOf(typeof(ANIMATIONINFO));
                    a.iMinAnimate = value != 0 ? 1 : 0;
                    Check(SpiAnim(0x0049, a.cbSize, ref a, UpdateAndNotify));
                    break;
                case "clientAreaAnimations": Check(SpiPtr(0x1043, 0, (IntPtr)(value != 0 ? 1 : 0), UpdateAndNotify)); break;
                case "menuAnimation": Check(SpiPtr(0x1003, 0, (IntPtr)(value != 0 ? 1 : 0), UpdateAndNotify)); break;
                case "dragFullWindows": Check(SpiPtr(0x0025, (uint)(value != 0 ? 1 : 0), IntPtr.Zero, UpdateAndNotify)); break;
                case "fontSmoothing": Check(SpiPtr(0x004B, (uint)(value != 0 ? 1 : 0), IntPtr.Zero, UpdateAndNotify)); break;
                case "menuShowDelayMs": Check(SpiPtr(0x006B, (uint)value, IntPtr.Zero, UpdateAndNotify)); break;
                default: throw new ArgumentException("Unknown setting " + name);
            }
        }

        public static void SetWallpaper(string path) { Check(SpiString(0x0014, 0, path, UpdateAndNotify)); }

        public static void NotifySettingChange(string area) {
            UIntPtr result;
            SendMessageTimeout((IntPtr)0xffff, 0x001A, UIntPtr.Zero, area, 0x0002, 1000, out result);
        }
    }
}
'@
}

function Set-KrbWallpaper {
    param([Parameter(Mandatory)] [string] $Path)
    Initialize-KrbNativeMethods
    [Krb.NativeMethods]::SetWallpaper($Path)
}

# Tells running programs (including Explorer) to re-read theme and environment settings.
function Send-KrbSettingChange {
    Initialize-KrbNativeMethods
    foreach ($area in 'ImmersiveColorSet', 'Environment', 'Policy') { [Krb.NativeMethods]::NotifySettingChange($area) }
}

# ------------------------------------------------------------------------------------------ lock screen

function Initialize-KrbWinRt {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
    $null = [Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType = WindowsRuntime]
}

function Get-KrbLockScreenPath {
    Initialize-KrbWinRt
    $uri = [Windows.System.UserProfile.LockScreen]::OriginalImageFile
    if ($uri -and $uri.IsFile) { return $uri.LocalPath }
    return $null
}

# Sets the signed-in user's lock screen with the official WinRT API (Windows PowerShell only).
function Set-KrbLockScreen {
    param([Parameter(Mandatory)] [string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Lock screen image not found: $Path" }
    Initialize-KrbWinRt
    $methods = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 }
    $asOperation = $methods | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    $asAction = $methods | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1
    # These calls sometimes stall on first use; setting the same image again is harmless.
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $fileTask = $asOperation.MakeGenericMethod([Windows.Storage.StorageFile]).Invoke($null, @([Windows.Storage.StorageFile]::GetFileFromPathAsync($Path)))
        if ($fileTask.Wait(20000)) {
            $setTask = $asAction.Invoke($null, @([Windows.System.UserProfile.LockScreen]::SetImageFileAsync($fileTask.Result)))
            if ($setTask.Wait(20000)) { return }
        }
        Write-KrbLog "The lock screen did not respond (attempt $attempt of 3)." 'WARN'
    }
    throw 'Timed out setting the lock screen image.'
}

# --------------------------------------------------------------------------------------------- journal

function Read-KrbJournal {
    param([Parameter(Mandatory)] [string] $Path)
    $entries = [ordered]@{}
    if (Test-Path -LiteralPath $Path) {
        $journal = Read-KrbJson $Path
        $stored = Get-KrbProp $journal 'entries'
        if ($stored) { foreach ($p in $stored.PSObject.Properties) { $entries[$p.Name] = $p.Value } }
    }
    return $entries
}

function Save-KrbJournal {
    param([string] $Path, $Entries, [string] $Scope)
    Write-KrbJson -Path $Path -InputObject ([ordered]@{
            schemaVersion = 1
            scope         = $Scope
            updatedAt     = (Get-Date).ToString('o')
            entries       = $Entries
        })
}

# ----------------------------------------------------------------------------------------------- apply

# Applies one operation and returns a record of the previous state (or $null when nothing exists to change).
function Invoke-KrbOperation {
    param($Operation, $Root, [string] $KrbRoot, [hashtable] $Baseline)
    switch ($Operation.type) {
        'registry' {
            $state = Get-KrbRegistryState -Root $Root -SubKey $Operation.key -Name $Operation.name
            $record = [ordered]@{ type = 'registry'; hive = $Operation.hive; key = $Operation.key; name = $Operation.name; existed = $state.Exists; kind = $null; value = $null; createdKeys = @() }
            if ($state.Exists) {
                $record.kind = $state.Kind
                $record.value = ConvertTo-KrbJournalData -Kind $state.Kind -Data $state.Data
            }
            $isDelete = (Get-KrbProp $Operation 'action' 'set') -eq 'delete'
            if (Test-KrbRegistryMatch -State $state -Operation $Operation -KrbRoot $KrbRoot) {
                $opKey = Get-KrbOperationKey $Operation
                if ($Baseline -and $Baseline.ContainsKey($opKey)) { return $Baseline[$opKey] }
                return $record
            }
            if ($isDelete) {
                Remove-KrbRegistryValue -Root $Root -SubKey $Operation.key -Name $Operation.name
            } else {
                $data = ConvertTo-KrbRegistryData -Kind $Operation.kind -Value (Get-KrbExpandedValue $Operation $KrbRoot)
                $record.createdKeys = @(Set-KrbRegistryData -Root $Root -SubKey $Operation.key -Name $Operation.name -Kind $Operation.kind -Data $data)
            }
            return $record
        }
        'service' {
            $previous = Get-KrbServiceStart -Name $Operation.name
            if (-not $previous) { Write-KrbLog "Service $($Operation.name) is not present; skipped." 'WARN'; return $null }
            if ($previous.StartType -ne $Operation.startType) {
                Set-KrbServiceStart -Name $Operation.name -StartType $Operation.startType -Delayed $false
                if ($Operation.startType -eq 'Disabled') { Stop-Service -Name $Operation.name -Force -ErrorAction SilentlyContinue }
            }
            return [ordered]@{ type = 'service'; name = $Operation.name; startType = $previous.StartType; delayed = $previous.Delayed; delayedFlag = $previous.DelayedFlag }
        }
        'task' {
            $enabled = Get-KrbTaskEnabled -Path $Operation.path -Name $Operation.name
            if ($null -eq $enabled) { Write-KrbLog "Task $($Operation.path)$($Operation.name) is not present; skipped." 'WARN'; return $null }
            if ($enabled) { Disable-ScheduledTask -TaskPath $Operation.path -TaskName $Operation.name | Out-Null }
            return [ordered]@{ type = 'task'; path = $Operation.path; name = $Operation.name; enabled = $enabled }
        }
        'feature' {
            $state = Get-KrbFeatureState -Name $Operation.name
            if (-not $state) { Write-KrbLog "Feature $($Operation.name) is not present; skipped." 'WARN'; return $null }
            if ($state -eq 'Enabled' -and $Operation.state -eq 'Disabled') {
                Disable-WindowsOptionalFeature -Online -FeatureName $Operation.name -NoRestart -WarningAction SilentlyContinue | Out-Null
            }
            return [ordered]@{ type = 'feature'; name = $Operation.name; state = $state }
        }
        'spi' {
            Initialize-KrbNativeMethods
            $previous = [Krb.NativeMethods]::Get($Operation.name)
            [Krb.NativeMethods]::Set($Operation.name, [int] $Operation.value)
            return [ordered]@{ type = 'spi'; name = $Operation.name; value = $previous }
        }
        'lockScreen' {
            $previous = Get-KrbLockScreenPath
            Set-KrbLockScreen -Path (([string] $Operation.path).Replace('%KRB_ROOT%', $KrbRoot))
            return [ordered]@{ type = 'lockScreen'; path = $previous }
        }
    }
}

function Invoke-KrbApply {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Tweaks,
        [Parameter(Mandatory)] $Catalog,
        [Parameter(Mandatory)] [ValidateSet('Machine', 'User')] [string] $Scope,
        $Root,
        [Parameter(Mandatory)] [string] $JournalPath,
        [string] $KrbRoot,
        [string] $Preset,
        [switch] $Live,
        [string] $BaselineJournalPath,
        # SkipPolicy: without administrator rights; PolicyOnly: the elevated part that follows.
        [ValidateSet('All', 'SkipPolicy', 'PolicyOnly')] [string] $Policy = 'All'
    )
    if (-not $Root) {
        $hive = [Microsoft.Win32.RegistryHive]::CurrentUser
        if ($Scope -eq 'Machine') { $hive = [Microsoft.Win32.RegistryHive]::LocalMachine }
        $Root = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Registry64)
    }
    if (-not $KrbRoot) { $KrbRoot = Get-KrbRoot }

    $baseline = @{}
    if ($BaselineJournalPath -and (Test-Path -LiteralPath $BaselineJournalPath)) {
        foreach ($entry in (Read-KrbJournal $BaselineJournalPath).Values) {
            foreach ($r in @($entry.ops)) { $baseline[(Get-KrbOperationKey $r)] = $r }
        }
    }

    $journal = Read-KrbJournal $JournalPath
    foreach ($tweak in $Tweaks) {
        $operations = @(Expand-KrbOperations -Tweak $tweak -Catalog $Catalog -Preset $Preset |
                Where-Object { (Get-KrbOperationScope $_) -eq $Scope -and ($Live -or @('spi', 'lockScreen') -notcontains $_.type) -and
                    ($Policy -ne 'PolicyOnly' -or (Test-KrbPolicyOperation $_)) })
        if ($operations.Count -eq 0) { continue }
        $records = [ordered]@{}
        if ($journal.Contains($tweak.id)) {
            foreach ($r in @($journal[$tweak.id].ops)) { $records[(Get-KrbOperationKey $r)] = $r }
        }
        $failed = 0
        $later = 0
        foreach ($op in $operations) {
            $reason = Test-KrbOperationAllowed -Operation $op -Protected $Catalog.Protected
            if ($reason) { Write-KrbLog "$($tweak.id): refused, $reason" 'ERROR'; $failed++; continue }
            # A policy value that must change is left to the elevated part.
            if ($Policy -eq 'SkipPolicy' -and (Test-KrbPolicyOperation $op) -and
                -not (Test-KrbRegistryMatch -State (Get-KrbRegistryState -Root $Root -SubKey $op.key -Name $op.name) -Operation $op -KrbRoot $KrbRoot)) { $later++; continue }
            try {
                $record = Invoke-KrbOperation -Operation $op -Root $Root -KrbRoot $KrbRoot -Baseline $baseline
                $opKey = Get-KrbOperationKey $op
                # The first recorded state is the original one; never overwrite it on re-apply.
                if ($record -and -not $records.Contains($opKey)) { $records[$opKey] = $record }
            } catch {
                Write-KrbLog "$($tweak.id): $($op.type) failed: $($_.Exception.Message)" 'WARN'
                $failed++
            }
        }
        if ($records.Count -gt 0) {
            $journal[$tweak.id] = [ordered]@{ appliedAt = (Get-Date).ToString('o'); ops = @($records.Values) }
            Save-KrbJournal -Path $JournalPath -Entries $journal -Scope $Scope
        }
        if ($later -lt $operations.Count) {
            [pscustomobject]@{ Id = $tweak.id; Title = $tweak.title; Scope = $Scope; Operations = $operations.Count - $later; Failed = $failed }
        }
    }
}

# -------------------------------------------------------------------------------------------- rollback

function Restore-KrbRecord {
    param($Record, $Root, [switch] $Live)
    switch ($Record.type) {
        'registry' {
            if ($Record.existed) {
                $data = ConvertTo-KrbRegistryData -Kind $Record.kind -Value $Record.value
                Set-KrbRegistryData -Root $Root -SubKey $Record.key -Name $Record.name -Kind $Record.kind -Data $data | Out-Null
            } else {
                Remove-KrbRegistryValue -Root $Root -SubKey $Record.key -Name $Record.name
                Remove-KrbEmptyKeys -Root $Root -Keys @(Get-KrbProp $Record 'createdKeys' @())
            }
        }
        'service' {
            Set-KrbServiceStart -Name $Record.name -StartType $Record.startType -Delayed ([bool] $Record.delayed)
            # sc.exe resets the delayed-start flag, even on disabled services; put the recorded value back.
            $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$($Record.name)"
            $flag = Get-KrbProp $Record 'delayedFlag'
            if ($null -ne $flag) { New-ItemProperty -LiteralPath $key -Name 'DelayedAutostart' -Value ([int] $flag) -PropertyType DWord -Force | Out-Null }
            else { Remove-ItemProperty -LiteralPath $key -Name 'DelayedAutostart' -ErrorAction SilentlyContinue }
        }
        'task' { if ($Record.enabled) { Enable-ScheduledTask -TaskPath $Record.path -TaskName $Record.name | Out-Null } }
        'feature' {
            if ($Record.state -eq 'Enabled') {
                Enable-WindowsOptionalFeature -Online -FeatureName $Record.name -All -NoRestart -WarningAction SilentlyContinue | Out-Null
            }
        }
        'spi' {
            if (-not $Live) { throw 'This setting can only be restored from the signed-in user session.' }
            Initialize-KrbNativeMethods
            [Krb.NativeMethods]::Set($Record.name, [int] $Record.value)
        }
        'lockScreen' {
            if (-not $Live) { throw 'The lock screen can only be restored from the signed-in user session.' }
            if ($Record.path -and (Test-Path -LiteralPath $Record.path)) { Set-KrbLockScreen -Path $Record.path }
            else { Write-KrbLog 'The previous lock screen image is no longer available. Change it in Settings > Personalization > Lock screen.' 'WARN' }
        }
    }
}

function Invoke-KrbRollback {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Catalog,
        [string[]] $Id,
        [Parameter(Mandatory)] [ValidateSet('Machine', 'User')] [string] $Scope,
        $Root,
        [Parameter(Mandatory)] [string] $JournalPath,
        [switch] $Live,
        [ValidateSet('All', 'SkipPolicy', 'PolicyOnly')] [string] $Policy = 'All'
    )
    if (-not $Root) {
        $hive = [Microsoft.Win32.RegistryHive]::CurrentUser
        if ($Scope -eq 'Machine') { $hive = [Microsoft.Win32.RegistryHive]::LocalMachine }
        $Root = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Registry64)
    }
    $journal = Read-KrbJournal $JournalPath
    if ($Id) { $targets = @($Id | Where-Object { $journal.Contains($_) }) } else { $targets = @($journal.Keys) }
    [array]::Reverse($targets)
    # Restoring the lock screen picture makes Windows change related settings, so it goes first.
    $pictures = @($targets | Where-Object { @($journal[$_].ops | ForEach-Object { $_.type }) -contains 'lockScreen' })
    $targets = $pictures + @($targets | Where-Object { $pictures -notcontains $_ })

    foreach ($tweakId in $targets) {
        $tweak = $Catalog.Tweaks | Where-Object { $_.id -eq $tweakId } | Select-Object -First 1
        if (-not $tweak) { Write-KrbLog "Journal entry '$tweakId' is not in the catalog; left unchanged." 'WARN'; continue }
        # Only restore operations that the catalog can produce (any effects preset).
        $allowed = @{}
        foreach ($presetName in @($Catalog.Presets.PSObject.Properties | ForEach-Object Name)) {
            foreach ($op in @(Expand-KrbOperations -Tweak $tweak -Catalog $Catalog -Preset $presetName)) { $allowed[(Get-KrbOperationKey $op)] = $true }
        }
        $records = @($journal[$tweakId].ops)
        [array]::Reverse($records)
        $remaining = @()
        $later = 0
        foreach ($record in $records) {
            if (-not $allowed.ContainsKey((Get-KrbOperationKey $record))) {
                Write-KrbLog "${tweakId}: unexpected journal record ignored." 'WARN'
                continue
            }
            $isPolicy = Test-KrbPolicyOperation $record
            if (($Policy -eq 'SkipPolicy' -and $isPolicy) -or ($Policy -eq 'PolicyOnly' -and -not $isPolicy)) { $remaining += $record; $later++; continue }
            try { Restore-KrbRecord -Record $record -Root $Root -Live:$Live } catch {
                Write-KrbLog "${tweakId}: could not restore $($record.type): $($_.Exception.Message)" 'WARN'
                $remaining += $record
            }
        }
        if ($remaining.Count -gt 0) { [array]::Reverse($remaining); $journal[$tweakId].ops = $remaining } else { $journal.Remove($tweakId) }
        Save-KrbJournal -Path $JournalPath -Entries $journal -Scope $Scope
        if ($later -lt $records.Count) {
            [pscustomobject]@{ Id = $tweakId; Scope = $Scope; Restored = ($records.Count - $remaining.Count); Failed = $remaining.Count - $later }
        }
    }
}

# ---------------------------------------------------------------------------------------------- status

function Get-KrbTweakState {
    param([Parameter(Mandatory)] $Tweak, [Parameter(Mandatory)] $Catalog, [string] $KrbRoot, [string] $Preset)
    if (-not $KrbRoot) { $KrbRoot = Get-KrbRoot }
    $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    $user = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser, [Microsoft.Win32.RegistryView]::Registry64)
    $admin = Test-KrbAdmin
    $total = 0; $applied = 0; $unknown = 0
    foreach ($op in @(Expand-KrbOperations -Tweak $Tweak -Catalog $Catalog -Preset $Preset)) {
        $ok = $null
        switch ($op.type) {
            'registry' {
                $root = $user; if ($op.hive -eq 'HKLM') { $root = $machine }
                $state = Get-KrbRegistryState -Root $root -SubKey $op.key -Name $op.name
                $ok = Test-KrbRegistryMatch -State $state -Operation $op -KrbRoot $KrbRoot
            }
            'service' { $s = Get-KrbServiceStart -Name $op.name; if ($s) { $ok = ($s.StartType -eq $op.startType) } }
            'task' { $e = Get-KrbTaskEnabled -Path $op.path -Name $op.name; if ($null -ne $e) { $ok = (-not $e) } }
            'feature' {
                if (-not $admin) { $unknown++; continue }
                $f = Get-KrbFeatureState -Name $op.name; if ($f) { $ok = ($f -like 'Disabled*') }
            }
            'lockScreen' {
                # Windows cannot reliably report the current image, so ask the journal whether KRB set it.
                $ok = (Read-KrbJournal (Get-KrbJournalPath User)).Contains($Tweak.id)
            }
            default { continue }
        }
        if ($null -eq $ok) { continue }
        $total++
        if ($ok) { $applied++ }
    }
    if ($total -eq 0) { if ($unknown) { return 'Unknown' } return 'NotPresent' }
    if ($applied -eq $total) { return 'Applied' }
    if ($applied -eq 0) { return 'NotApplied' }
    return 'Partial'
}

Export-ModuleMember -Function Get-KrbRoot, Get-KrbJournalPath, Get-KrbCatalog, Get-KrbProfileTweaks, Select-KrbTweaks, Get-KrbProfilePreset, Test-KrbOperationAllowed,
    Expand-KrbOperations, Get-KrbOperationScope, Test-KrbPolicyOperation, Get-KrbOperationKey, ConvertTo-KrbRegistryData, Get-KrbRegistryState,
    Read-KrbJournal, Invoke-KrbApply, Invoke-KrbRollback, Get-KrbTweakState, Set-KrbWallpaper, Send-KrbSettingChange,
    Initialize-KrbNativeMethods, Set-KrbLockScreen
