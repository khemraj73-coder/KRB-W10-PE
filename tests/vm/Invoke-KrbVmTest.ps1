<#
.SYNOPSIS
    Installs a KRB-W10-PE ISO in a Hyper-V VM (UEFI with Secure Boot, or BIOS) by operating the real
    screens, then checks the installed system, its network and updates, rollback and Windows recovery.
.DESCRIPTION
    The VM has no network adapter, except for the network check, and is deleted afterwards. The KRB installer and Windows Setup are
    operated with keystrokes, reading each screen with Tesseract OCR; when a key does not work, that
    is recorded as a failure and the mouse is used so the rest is still tested. To get past Microsoft's
    account screens, a test-only local account with automatic sign-in is added to the answer file that
    Setup keeps on the new disk (Windows\Panther\unattend.xml); the KRB answer file is not changed.
    Memory use is measured five minutes after a restart.
    With -Stock, unchanged Windows 10 Pro from -MediaDirectory is installed unattended and measured
    the same way: the baseline for the 4 GB comparison.
    Results: screenshots, logs and checks.json in -ResultDirectory. Needs an elevated Hyper-V host.
#>
[CmdletBinding()]
param(
    [string] $IsoPath,
    [Parameter(Mandatory)] [string] $ResultDirectory,
    [Parameter(Mandatory)] [string] $VmDirectory,
    [string] $Tesseract = "$env:ProgramFiles\Tesseract-OCR\tesseract.exe",
    [ValidateSet('uefi', 'bios')] [string] $Firmware = 'uefi',
    [int] $MemoryGB = 4,
    [switch] $Stock,
    [string] $MediaDirectory
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version 2.0

if ($Stock -and -not $MediaDirectory) { throw '-Stock needs -MediaDirectory.' }
if (-not $Stock -and -not $IsoPath) { throw '-IsoPath is required.' }
if ($Stock -and $Firmware -ne 'uefi') { throw 'The baseline runs with UEFI firmware.' }
# The installer preselects Lite below 6 GB of memory, Standard otherwise.
$expectedProfile = 'standard'
if ($MemoryGB -lt 6) { $expectedProfile = 'lite' }

Import-Module (Join-Path $PSScriptRoot 'KrbVmConsole.psm1') -Force -DisableNameChecking

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$appList = Get-Content -LiteralPath (Join-Path $repo 'config\apps.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$removedApps = @($appList.remove | ForEach-Object { $_.name })
$vmName = 'krb-vm-test'
$user = 'krbtest'
$password = 'Krb!' + [guid]::NewGuid().ToString('N').Substring(0, 16)
$credential = New-Object System.Management.Automation.PSCredential($user, (ConvertTo-SecureString $password -AsPlainText -Force))
$vhd = Join-Path $VmDirectory "$vmName.vhdx"
$checks = New-Object System.Collections.ArrayList

New-Item -ItemType Directory -Force -Path $ResultDirectory, $VmDirectory | Out-Null
if (Get-VM -Name $vmName -ErrorAction SilentlyContinue) { throw "A VM named $vmName already exists; remove it first." }
Initialize-KrbVmConsole -VmName $vmName -ResultDirectory $ResultDirectory -Tesseract $Tesseract

function Add-Check {
    param([string] $Name, [bool] $Passed, [string] $Detail = '')
    [void] $checks.Add([pscustomobject]@{ name = $Name; passed = $Passed; detail = $Detail })
    $mark = 'FAIL'
    if ($Passed) { $mark = 'PASS' }
    Write-KrbVmLog "$mark  $Name  $Detail"
    # Shows failures on the run page without downloading the results.
    if (-not $Passed -and $env:GITHUB_ACTIONS) { Write-Host "::error title=VM check failed ($Firmware)::$Name $($Detail -replace '\r?\n', ' ')" }
}

function New-TestVm {
    $generation = 2
    if ($Firmware -eq 'bios') { $generation = 1 }
    New-VM -Name $vmName -Generation $generation -MemoryStartupBytes ($MemoryGB * 1GB) -NewVHDPath $vhd -NewVHDSizeBytes 64GB -Path $VmDirectory | Out-Null
    Set-VM -Name $vmName -StaticMemory -ProcessorCount ([Environment]::ProcessorCount) -CheckpointType Disabled
    Get-VMNetworkAdapter -VMName $vmName | Remove-VMNetworkAdapter
    if ($generation -eq 2) {
        $dvd = Add-VMDvdDrive -VMName $vmName -Path $IsoPath -Passthru
        Set-VMFirmware -VMName $vmName -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -FirstBootDevice $dvd
    } else {
        Get-VMDvdDrive -VMName $vmName | Set-VMDvdDrive -Path $IsoPath
        Set-VMBios -VMName $vmName -StartupOrder @('CD', 'IDE', 'LegacyNetworkAdapter', 'Floppy')
    }
    Write-KrbVmLog "VM: $Firmware, $MemoryGB GB memory, $([Environment]::ProcessorCount) processors, no network adapter."
}

# Boots the DVD, answering "Press any key to boot from CD or DVD", until one of the screens shows.
function Start-FromDvd {
    param([Parameter(Mandatory)] [System.Collections.Specialized.OrderedDictionary] $Expect)
    foreach ($attempt in 1..3) {
        Start-VM -Name $vmName
        foreach ($i in 1..15) { Send-KrbVmKey Space }
        $patterns = [ordered]@{}
        foreach ($name in $Expect.Keys) { $patterns[$name] = $Expect[$name] }
        $patterns.failed = 'No operating system|boot failed|Boot Summary|Start PXE|Reboot and Select|operating system wasn'
        # The installer's opening screen lasts seconds: look often, and keep a picture of it (the only
        # screen that shows the name and nothing else).
        $opening = @{ 'opening' = '^(?!.*(Starting|wait|Install|Repair|Next)).*K\s*R\s*B\W{0,5}W' }
        try { $seen = Wait-KrbVmScreen -Stage 'boot' -TimeoutMinutes 6 -Pattern $patterns -IntervalSeconds 1 -Keep $opening }
        catch { $seen = 'timeout' }
        if ($Expect.Contains($seen)) { return $seen }
        Write-KrbVmLog "Boot attempt $attempt did not reach the DVD's screen ($seen)."
        Stop-VM -Name $vmName -TurnOff -Force -ErrorAction SilentlyContinue
    }
    throw 'The VM did not boot from the DVD.'
}

function Start-Installer {
    $seen = Start-FromDvd -Expect ([ordered]@{ welcome = 'Repair this PC'; setup = 'Language to install|Install now' })
    if ($seen -eq 'setup') { throw 'The KRB installer did not start: the standard Windows Setup screen is shown.' }
}

# Presses the keys for one installer step and waits for the next page. When that fails, it is
# recorded and the mouse is tried, so the rest of the installation is still tested.
function Step-Installer {
    param([string] $Stage, [string] $Pattern, [scriptblock] $Keys, [scriptblock] $Mouse)
    & $Keys
    try {
        $null = Wait-KrbVmScreen -Stage $Stage -TimeoutMinutes 2 -Pattern @{ $Stage = $Pattern }
    } catch {
        Add-Check "Keyboard reaches the $Stage page" $false $_.Exception.Message
        & $Mouse
        $null = Wait-KrbVmScreen -Stage "$Stage-mouse" -TimeoutMinutes 2 -Pattern @{ $Stage = $Pattern }
    }
}

# Screenshots of the welcome page in Nepali, with large text and in high contrast.
function Save-InstallerModes {
    Send-KrbVmShortcut L   # other language
    Start-Sleep -Seconds 4
    $null = Read-KrbVmScreen -SaveAs 'welcome-nepali'
    Send-KrbVmShortcut L
    Send-KrbVmShortcut Z   # text size: 1.2, then 1.4
    Send-KrbVmShortcut Z
    Start-Sleep -Seconds 4
    $null = Read-KrbVmScreen -SaveAs 'welcome-large-text'
    Send-KrbVmShortcut Z
    Send-KrbVmShortcut C   # high contrast
    Start-Sleep -Seconds 4
    $null = Read-KrbVmScreen -SaveAs 'welcome-contrast'
    Send-KrbVmShortcut C
    Start-Sleep -Seconds 3
}

function Invoke-InstallerPages {
    Save-InstallerModes
    Step-Installer -Stage 'check' -Pattern 'Checking this PC' -Keys { Send-KrbVmKey Enter } -Mouse { $null = Invoke-KrbVmClick 'Install KRB' }
    $text = Read-KrbVmScreen
    Add-Check 'Installer system checks show no problem' ($text -notmatch 'Problem') $text
    Step-Installer -Stage 'edition' -Pattern 'Choose your edition' -Keys { Send-KrbVmKey Enter } -Mouse { $null = Invoke-KrbVmClick '\bNext\b' }
    Step-Installer -Stage 'disk' -Pattern 'Where should Windows go' -Keys { Send-KrbVmKey Enter } -Mouse { $null = Invoke-KrbVmClick '\bNext\b' }
    Step-Installer -Stage 'confirm' -Pattern 'Please confirm' -Keys {
        Send-KrbVmKey Down    # select the only disk
        Start-Sleep -Seconds 2
        $null = Read-KrbVmScreen -SaveAs 'disk-selected'
        Send-KrbVmKey Enter
    } -Mouse {
        $null = Invoke-KrbVmClick 'Disk 0'
        $null = Invoke-KrbVmClick '\bNext\b'
    }
    Step-Installer -Stage 'start' -Pattern 'Installing|Setup is starting|accept the licen|have a product key|files are in place|Installation stopped' -Keys {
        Send-KrbVmKey Space   # the acknowledgement check box has the focus
        Send-KrbVmKey Tab
        Send-KrbVmText 'ERASE'
        $null = Read-KrbVmScreen -SaveAs 'confirm-typed'
        Send-KrbVmKey Tab, Enter   # "Start installation"
    } -Mouse { Send-KrbVmShortcut S }
}

# The installer's own log is only in Windows PE memory: show its end in a Command Prompt.
function Show-WinPeLog {
    Send-KrbVmShortcut P   # "Command Prompt" on the failure page
    Start-Sleep -Seconds 5
    Send-KrbVmText 'powershell -c "gc X:\krb\logs\installer.log -tail 20"'
    Send-KrbVmKey Enter
    Start-Sleep -Seconds 15
    $null = Read-KrbVmScreen -SaveAs 'installer-log'
}

function Wait-Setup {
    $license = 0
    $productKey = 0
    $deadline = (Get-Date).AddMinutes(75)
    while ((Get-Date) -lt $deadline) {
        $seen = Wait-KrbVmScreen -Stage 'setup' -TimeoutMinutes 45 -IntervalSeconds 10 -Pattern ([ordered]@{
                done     = 'files are in place'
                failed   = 'Installation stopped'
                license  = 'accept the licen[cs]e terms'
                key      = 'have a product key'
                question = 'Which type of installation|Select the operating system|Where do you want to install'
                install  = 'Install now'
                error    = 'Windows (could not|cannot)|Setup (is exiting|was unable)'
            })
        if ($seen -eq 'done') { return }
        if ($seen -eq 'failed') { Show-WinPeLog; throw 'Windows Setup stopped; the KRB failure page is shown.' }
        if ($seen -eq 'question') { throw 'Windows Setup asked a question that the answer file should answer.' }
        if ($seen -eq 'off') { throw 'The VM turned off during Windows Setup.' }
        if ($seen -eq 'error') { throw 'Windows Setup shows an error.' }
        if ($seen -eq 'install') {
            Add-Check 'Setup starts installing without an "Install now" page' $false
            Send-KrbVmShortcut I
        }
        if ($seen -eq 'license') {
            $license++
            if ($license -eq 1) {
                Send-KrbVmShortcut A   # "I accept the license terms"
                Send-KrbVmShortcut N   # "Next"
            } elseif ($license -le 3) {
                $null = Invoke-KrbVmClick 'accept the licen'
                $null = Invoke-KrbVmClick '\bNext\b'
            } else { throw 'Could not accept the licence page.' }
        }
        if ($seen -eq 'key') {
            $productKey++
            if ($productKey -eq 1) { Send-KrbVmShortcut I }   # "I don't have a product key"
            elseif ($productKey -le 3) { $null = Invoke-KrbVmClick 'have a product key' }
            else { throw 'Could not skip the product key page.' }
        }
        Start-Sleep -Seconds 15
    }
    throw 'Windows Setup did not finish in time.'
}

function Stop-AfterSetup {
    Send-KrbVmShortcut D   # "Shut down" on the "Windows files are in place" page
    Start-Sleep -Seconds 20
    if ((Get-VM -Name $vmName).State -ne 'Off' -and (Read-KrbVmScreen) -match 'files are in place') {
        Add-Check 'Keyboard shuts down from the finished page' $false
        $null = Invoke-KrbVmClick 'Shut down'   # before the automatic restart
    }
    $deadline = (Get-Date).AddMinutes(5)
    while ((Get-VM -Name $vmName).State -ne 'Off') {
        if ((Get-Date) -gt $deadline) { throw 'The VM did not shut down after Windows Setup.' }
        Start-Sleep -Seconds 5
    }
    Write-KrbVmLog 'VM shut down from the installer.'
}

# Assigns a drive letter when the mounted partition has none and returns its root.
function Get-PartitionRoot {
    param($Partition)
    if ([int][char] $Partition.DriveLetter -eq 0) {
        Add-PartitionAccessPath -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber -AssignDriveLetter
        $Partition = Get-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber
    }
    return "$($Partition.DriveLetter):\"
}

# Adds a test-only administrator with automatic sign-in and hides the account screens.
function Add-TestAccountSettings {
    param([System.Xml.XmlDocument] $Document, [System.Xml.XmlElement] $Pass, [System.Xml.XmlNamespaceManager] $Namespaces)
    # Not "$namespaces": PowerShell ignores case, so that would be the $Namespaces parameter.
    $xmlns = 'xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State"'
    $shell = $Pass.SelectSingleNode("u:component[@name='Microsoft-Windows-Shell-Setup']", $Namespaces)
    $fragment = $Document.CreateDocumentFragment()
    $fragment.InnerXml = @"
<OOBE $xmlns><HideEULAPage>true</HideEULAPage><HideOEMRegistrationScreen>true</HideOEMRegistrationScreen><HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE><ProtectYourPC>3</ProtectYourPC></OOBE>
<UserAccounts $xmlns><LocalAccounts><LocalAccount wcm:action="add"><Name>$user</Name><Group>Administrators</Group><Password><Value>$password</Value><PlainText>true</PlainText></Password></LocalAccount></LocalAccounts></UserAccounts>
<AutoLogon $xmlns><Enabled>true</Enabled><LogonCount>5</LogonCount><Username>$user</Username><Password><Value>$password</Value><PlainText>true</PlainText></Password></AutoLogon>
"@
    [void] $shell.AppendChild($fragment)
    if (-not $Pass.SelectSingleNode("u:component[@name='Microsoft-Windows-International-Core']", $Namespaces)) {
        $locale = $Document.CreateDocumentFragment()
        $locale.InnerXml = @"
<component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" $xmlns><InputLocale>0409:00000409</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale></component>
"@
        [void] $Pass.AppendChild($locale)
    }
}

function Get-UnattendNamespaces {
    param([System.Xml.XmlDocument] $Document)
    $ns = New-Object System.Xml.XmlNamespaceManager($Document.NameTable)
    $ns.AddNamespace('u', 'urn:schemas-microsoft-com:unattend')
    return , $ns
}

function Edit-AnswerFile {
    param([string] $Path)
    [xml] $document = Get-Content -LiteralPath $Path -Raw
    $ns = Get-UnattendNamespaces $document
    $pass = $document.SelectSingleNode("/u:unattend/u:settings[@pass='oobeSystem']", $ns)
    $shell = $null
    if ($pass) { $shell = $pass.SelectSingleNode("u:component[@name='Microsoft-Windows-Shell-Setup']", $ns) }
    $hasKrb = ($document.OuterXml -match 'Invoke-KrbSpecialize') -and ($document.OuterXml -match 'Invoke-KrbFirstLogon')
    Add-Check 'Setup kept the KRB answer file (specialize and first sign-in steps)' ($hasKrb -and [bool] $shell)
    if (-not $shell) { throw 'The answer file on the new disk has no first sign-in settings.' }
    Add-TestAccountSettings -Document $document -Pass $pass -Namespaces $ns
    $document.Save($Path)
    Write-KrbVmLog 'Added the test account to the answer file on the new disk.'
}

function Add-TestAccount {
    $disk = Mount-VHD -Path $vhd -Passthru | Get-Disk
    try {
        $partitions = @(Get-Partition -DiskNumber $disk.Number | Sort-Object Offset)
        $layout = @($partitions | ForEach-Object { '{0} {1} MB' -f $_.Type, [int]($_.Size / 1MB) }) -join ', '
        $sizes = @($partitions | ForEach-Object { [int]($_.Size / 1MB) })
        if ($Firmware -eq 'uefi') {
            $types = @($partitions | ForEach-Object { [string] $_.Type }) -join ','
            Add-Check 'Disk layout: GPT with EFI 260 MB, MSR 16 MB, Windows, then recovery' (
                $disk.PartitionStyle -eq 'GPT' -and $types -eq 'System,Reserved,Basic,Recovery' -and $sizes[0] -eq 260 -and $sizes[1] -eq 16 -and $sizes[3] -ge 1000) "$($disk.PartitionStyle): $layout"
        } else {
            Add-Check 'Disk layout: MBR with active System 500 MB, Windows, then recovery' (
                $disk.PartitionStyle -eq 'MBR' -and $partitions.Count -eq 3 -and $sizes[0] -eq 500 -and $partitions[0].IsActive -and
                $partitions[2].MbrType -eq 0x27 -and $sizes[2] -ge 1000) "$($disk.PartitionStyle): $layout"
        }
        $windows = $partitions | Sort-Object Size -Descending | Select-Object -First 1
        $root = Get-PartitionRoot $windows
        $answer = Join-Path $root 'Windows\Panther\unattend.xml'
        if (-not (Test-Path -LiteralPath $answer)) {
            throw "Setup did not keep the answer file. Windows\Panther: $(@(Get-ChildItem -LiteralPath (Join-Path $root 'Windows\Panther') -Name) -join ', ')"
        }
        Edit-AnswerFile -Path $answer
    } finally { Dismount-VHD -Path $vhd }
}

# Runs in the VM through PowerShell Direct and returns facts about the installed system.
$collect = {
    param($expected)
    $ErrorActionPreference = 'Continue'
    $ProgressPreference = 'SilentlyContinue'
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $krb = Join-Path $env:ProgramFiles 'KRB\runtime\krb.ps1'
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $status = & $powershell -NoProfile -ExecutionPolicy Bypass -File $krb status 2>&1 | Out-String -Width 200
    $health = & $powershell -NoProfile -ExecutionPolicy Bypass -File $krb health 2>&1 | Out-String -Width 200
    $healthExit = $LASTEXITCODE
    $logs = @{}
    foreach ($file in @(Get-ChildItem -Path "$env:ProgramData\KRB\logs\*.log", "$env:LOCALAPPDATA\KRB\logs\*.log" -ErrorAction SilentlyContinue)) {
        $logs[$file.Name] = [string] (Get-Content -LiteralPath $file.FullName -Raw)
    }
    $install = Join-Path $env:ProgramData 'KRB\state\install.json'
    $installInfo = ''
    if (Test-Path -LiteralPath $install) { $installInfo = [string] (Get-Content -LiteralPath $install -Raw) }
    $defender = Get-MpComputerStatus -ErrorAction SilentlyContinue
    # Services KRB promises to leave alone (audio, network, Bluetooth, printing, updates and more).
    $protected = (Get-Content -LiteralPath "$env:ProgramFiles\KRB\config\protected.json" -Raw | ConvertFrom-Json).services
    $tweaks = @()
    try {
        Import-Module "$env:ProgramFiles\KRB\runtime\KrbCommon.psm1", "$env:ProgramFiles\KRB\runtime\KrbTweaks.psm1" -DisableNameChecking
        $catalog = Get-KrbCatalog
        $preset = Get-KrbProfilePreset -Catalog $catalog -TweakProfile $expected
        $tweaks = @(Select-KrbTweaks -Catalog $catalog -TweakProfile $expected -Context CurrentUser |
                ForEach-Object { '{0}={1}' -f $_.id, (Get-KrbTweakState -Tweak $_ -Catalog $catalog -Preset $preset) })
    } catch { $tweaks = @("error=$($_.Exception.Message)") }
    [pscustomobject]@{
        Version       = "$($cv.CurrentBuild).$($cv.UBR) $($cv.EditionID) $($cv.DisplayVersion)"
        InstallInfo   = $installInfo
        Status        = $status
        Health        = $health
        HealthExit    = $healthExit
        Logs          = $logs
        Antivirus     = [bool] ($defender -and $defender.AntivirusEnabled -and $defender.RealTimeProtectionEnabled)
        Disabled      = @(Get-Service -Name $protected -ErrorAction SilentlyContinue | Where-Object { $_.StartType -eq 'Disabled' } | ForEach-Object { $_.Name })
        DeviceErrors  = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Error' -or $_.Status -eq 'Degraded' } |
                ForEach-Object { '{0}: {1} ({2})' -f $_.Class, $_.FriendlyName, $_.Status })
        Audio         = @(Get-Service -Name Audiosrv, AudioEndpointBuilder | ForEach-Object { '{0}={1}' -f $_.Name, $_.Status })
        Services      = @(Get-Service -Name WinDefend, wuauserv, mpssvc -ErrorAction SilentlyContinue | ForEach-Object { '{0}={1},{2}' -f $_.Name, $_.Status, $_.StartType })
        Firewall      = @(Get-NetFirewallProfile | ForEach-Object { '{0}={1}' -f $_.Name, $_.Enabled })
        Appx          = @(Get-AppxProvisionedPackage -Online | ForEach-Object { $_.DisplayName })
        Wallpaper     = [string] (Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper
        RestorePoints = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { $_.Description })
        SecureBoot    = [bool] $(try { Confirm-SecureBootUEFI } catch { $false })
        TimeZone      = [System.TimeZoneInfo]::Local.Id
        BootLoader    = [string] (& bcdedit.exe /enum '{current}' | Select-String -Pattern 'winload\.\w+' | ForEach-Object { $_.Matches[0].Value } | Select-Object -First 1)
        Tweaks        = $tweaks
    }
}

function Invoke-InVm {
    param([scriptblock] $ScriptBlock, [object[]] $ArgumentList = @())
    return Invoke-Command -VMName $vmName -Credential $credential -ErrorAction Stop -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList
}

# First boot: specialize, out-of-box experience, automatic sign-in and the KRB first sign-in steps.
function Wait-Desktop {
    $start = Get-Date
    $deadline = $start.AddMinutes(50)
    $questions = 0
    while ((Get-Date) -lt $deadline) {
        $text = Read-KrbVmScreen
        if ($text -match 'unexpected error|restarted unexpectedly|installation cannot proceed') { throw "Windows reported an error during first start: $text" }
        if ($text -match 'start with region|keyboard layout|going to use this PC|connect you to a network|privacy settings') {
            $null = Read-KrbVmScreen -SaveAs 'oobe-question'
            $questions++
            if ($questions -ge 6) { throw 'The out-of-box experience is waiting for input despite the test answer file.' }
        }
        if ($text -match 'Recycle' -or ((Get-Date) - $start).TotalMinutes -gt 8) {
            try {
                $ready = Invoke-InVm { [bool] (Get-Process -Name explorer -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath "$env:LOCALAPPDATA\KRB\logs\first-run.log") }
                if ($ready) { break }
            } catch { Write-KrbVmLog "PowerShell Direct not ready: $($_.Exception.Message)" }
        }
        Start-Sleep -Seconds 20
    }
    if ((Get-Date) -ge $deadline) { $null = Read-KrbVmScreen -SaveAs 'desktop-timeout'; throw 'The desktop did not appear in time.' }

    # The elevated first sign-in step creates a restore point; give it time to finish.
    $deadline = (Get-Date).AddMinutes(10)
    while ((Get-Date) -lt $deadline) {
        try {
            if (Invoke-InVm { (Test-Path -LiteralPath "$env:ProgramData\KRB\logs\first-logon.log") -and [bool] (Select-String -LiteralPath "$env:ProgramData\KRB\logs\first-logon.log" -Pattern 'estore point' -Quiet) }) { break }
        } catch { Write-KrbVmLog "PowerShell Direct: $($_.Exception.Message)" }
        Start-Sleep -Seconds 20
    }
    Start-Sleep -Seconds 30
    $null = Read-KrbVmScreen -SaveAs 'desktop'
}

function Test-InstalledSystem {
    $facts = Invoke-InVm $collect -ArgumentList $expectedProfile
    $logDirectory = Join-Path $ResultDirectory 'guest-logs'
    New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null
    foreach ($name in $facts.Logs.Keys) { Set-Content -LiteralPath (Join-Path $logDirectory $name) -Value $facts.Logs[$name] -Encoding UTF8 }
    Set-Content -LiteralPath (Join-Path $logDirectory 'krb-status.txt') -Value $facts.Status -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $logDirectory 'krb-health.txt') -Value $facts.Health -Encoding UTF8
    $facts | Select-Object Version, InstallInfo, HealthExit, Antivirus, Disabled, DeviceErrors, Audio, Services, Firewall, Appx, Wallpaper, RestorePoints, SecureBoot, BootLoader, TimeZone, Tweaks |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultDirectory 'facts.json') -Encoding UTF8

    $log = { param($name) if ($facts.Logs.ContainsKey($name)) { $facts.Logs[$name] } else { '' } }
    Add-Check 'Windows 10 Pro 22H2 (19045) is installed' ($facts.Version -match '^19045\.\d+ Professional 22H2$') $facts.Version
    if ($Firmware -eq 'uefi') { Add-Check 'Installed in UEFI mode with Secure Boot on' ($facts.BootLoader -eq 'winload.efi' -and $facts.SecureBoot) $facts.BootLoader }
    else { Add-Check 'Installed in BIOS mode' ($facts.BootLoader -eq 'winload.exe') $facts.BootLoader }
    Add-Check "Windows uses the installer's time zone, Nepal" ($facts.TimeZone -eq 'Nepal Standard Time') $facts.TimeZone
    Add-Check "KRB recorded the installation with the $expectedProfile profile ($MemoryGB GB VM)" ($facts.InstallInfo -match ('"profile":\s*"' + $expectedProfile + '"'))
    Add-Check 'Setup-time settings applied without problems' ((& $log 'specialize.log') -match 'Specialize finished with 0 problem')
    Add-Check 'First sign-in system settings checked' ((& $log 'first-logon.log') -match 'System settings checked')
    Add-Check 'First restore point created' ((& $log 'first-logon.log') -match 'Restore point \d+ created') (@($facts.RestorePoints) -join '; ')
    Add-Check 'First sign-in look applied' ((& $log 'first-run.log') -match 'First sign-in settings applied')
    Add-Check 'Installer log kept with the installation; installer had the keyboard' ((& $log 'installer.log') -match 'Installer has the keyboard: True')
    $opening = [regex]::Match((& $log 'installer.log'), 'Opening screen (\w+) after [\d.,]+ s: (\d+) frames, [\d.,]+ ms to draw each, had the keyboard: (\w+)')
    # "skipped" passes too: on a fast VM the boot key presses of Start-FromDvd reach it.
    Add-Check 'The opening screen ran smoothly before the first page' ($opening.Success -and [int] $opening.Groups[2].Value -ge 60) $opening.Value
    Add-Check 'The opening screen had the keyboard, so a key skips it' ($opening.Success -and $opening.Groups[3].Value -eq 'True')
    $errors = @(foreach ($name in $facts.Logs.Keys) { $facts.Logs[$name] -split "`r?`n" | Where-Object { $_ -match '\[ERROR\]' } | ForEach-Object { "$name $_" } })
    Add-Check 'No errors in the KRB logs' ($errors.Count -eq 0) (@($errors | Select-Object -First 5) -join ' | ')
    Add-Check 'krb health reports no failures' ($facts.HealthExit -eq 0) "exit $($facts.HealthExit)"
    Add-Check 'Microsoft Defender antivirus and real-time protection are on' $facts.Antivirus
    Add-Check 'No service that KRB promises to keep is disabled' (@($facts.Disabled).Count -eq 0) (@($facts.Disabled) -join ', ')
    Add-Check 'Every device has a working driver' (@($facts.DeviceErrors).Count -eq 0) (@($facts.DeviceErrors) -join ' | ')
    Add-Check 'Windows Audio is running' (@(@($facts.Audio) -match '=Running$').Count -eq 2) (@($facts.Audio) -join ', ')
    Add-Check 'Windows Update is not disabled' (-not (@($facts.Services) -match '^wuauserv=.*,Disabled$')) (@($facts.Services) -join '; ')
    Add-Check 'Windows Firewall is on for every profile' (@(@($facts.Firewall) -match '=True$').Count -eq @($facts.Firewall).Count) (@($facts.Firewall) -join '; ')
    $left = @($facts.Appx | Where-Object { $removedApps -contains $_ })
    Add-Check 'Apps listed in apps.json are not provisioned' ($left.Count -eq 0) ($left -join ', ')
    Add-Check 'The KRB Liquid Glass wallpaper is set' ($facts.Wallpaper -match 'krb-liquid-glass') $facts.Wallpaper
    Add-Check 'Microsoft Store is still provisioned' (@($facts.Appx) -contains 'Microsoft.WindowsStore')
    $notApplied = @($facts.Tweaks | Where-Object { $_ -notmatch '=(Applied|NotPresent)$' })
    Add-Check "Every tweak of the $expectedProfile profile is applied" (@($facts.Tweaks).Count -gt 20 -and $notApplied.Count -eq 0) ($notApplied -join ', ')
}

function Test-ControlCenter {
    Send-KrbVmKey Windows
    Start-Sleep -Seconds 8
    $null = Read-KrbVmScreen -SaveAs 'start-menu'
    Send-KrbVmText 'KRB Control'
    Start-Sleep -Seconds 8
    $null = Read-KrbVmScreen -SaveAs 'start-search'
    Send-KrbVmKey Enter
    Start-Sleep -Seconds 30
    $text = Read-KrbVmScreen -SaveAs 'control-center'
    Add-Check 'KRB Control Center opens from the Start menu' ($text -match 'Memory in use|Running for|system health')
}

# Waits until the test account is signed in (Explorer runs).
function Wait-SignedIn {
    $deadline = (Get-Date).AddMinutes(10)
    do {
        Start-Sleep -Seconds 20
        try { if (Invoke-InVm { [bool] (Get-Process -Name explorer -ErrorAction SilentlyContinue) }) { return } }
        catch { Write-KrbVmLog "PowerShell Direct not ready: $($_.Exception.Message)" }
    } while ((Get-Date) -lt $deadline)
    Write-KrbVmLog 'Nobody is signed in after 10 minutes.'
}

# The 4 GB target: restart, leave the PC alone for five minutes, then measure. KRB and the baseline
# use the same copy of the measuring script, copied before the restart.
function Measure-Idle {
    $session = New-PSSession -VMName $vmName -Credential $credential -ErrorAction Stop
    try {
        Invoke-Command -Session $session -ScriptBlock { New-Item -ItemType Directory -Force -Path 'C:\krb-measure' | Out-Null }
        Copy-Item -ToSession $session -Destination 'C:\krb-measure' -Path (Join-Path $repo 'src\runtime\Measure-KrbPerformance.ps1'), (Join-Path $repo 'src\common\KrbCommon.psm1')
    } finally { Remove-PSSession $session }
    Stop-VM -Name $vmName -Force   # a clean shutdown through the integration services
    Start-VM -Name $vmName
    Wait-SignedIn
    Start-Sleep -Seconds 300
    $json = Invoke-InVm {
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
        & 'C:\krb-measure\Measure-KrbPerformance.ps1' -Label vm-idle -OutputDirectory 'C:\krb-measure' *> $null
        Get-Content -LiteralPath (Get-ChildItem -LiteralPath 'C:\krb-measure' -Filter *.json | Select-Object -Last 1).FullName -Raw
    }
    Set-Content -LiteralPath (Join-Path $ResultDirectory 'measurement.json') -Value $json -Encoding UTF8
    Write-KrbVmLog "Idle after restart: $($json -replace '\s+', ' ')"
    $null = Read-KrbVmScreen -SaveAs 'after-restart'
    Add-Check 'Memory is measured five minutes after a restart' ([bool] ($json -match 'usedRamMB'))
}

# The VM has no network. For this check only, it gets one through a NAT switch on the host, to see
# that the internet and Windows Update still work after KRB's changes. Generation 1 VMs cannot take a
# network adapter while running, so the BIOS test skips it.
function Test-Network {
    $switch = 'krb-nat'
    try {
        New-VMSwitch -Name $switch -SwitchType Internal | Out-Null
        New-NetIPAddress -InterfaceAlias "vEthernet ($switch)" -IPAddress 192.168.250.1 -PrefixLength 24 | Out-Null
        if (Get-NetNat -ErrorAction SilentlyContinue) { Get-NetNat | Remove-NetNat -Confirm:$false }
        New-NetNat -Name $switch -InternalIPInterfaceAddressPrefix 192.168.250.0/24 | Out-Null
        $dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ -ne '127.0.0.1' } | Select-Object -First 1) + '8.8.8.8'
        Add-VMNetworkAdapter -VMName $vmName -SwitchName $switch
        $online = Invoke-InVm -ArgumentList (, $dns) -ScriptBlock {
            param($dns)
            $deadline = (Get-Date).AddMinutes(2)
            do { Start-Sleep -Seconds 3; $adapter = @(Get-NetAdapter | Where-Object Status -eq 'Up')[0] } while (-not $adapter -and (Get-Date) -lt $deadline)
            if (-not $adapter) { return 'no network adapter' }
            New-NetIPAddress -InterfaceIndex $adapter.ifIndex -IPAddress 192.168.250.10 -PrefixLength 24 -DefaultGateway 192.168.250.1 | Out-Null
            Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $dns
            foreach ($attempt in 1..6) {
                try { return (Invoke-WebRequest -UseBasicParsing -Uri 'http://www.msftconnecttest.com/connecttest.txt' -TimeoutSec 30).Content }
                catch { $failure = $_.Exception.Message; Start-Sleep -Seconds 10 }
            }
            return $failure
        }
        Add-Check 'The network connects to the internet' ($online -eq 'Microsoft Connect Test') $online
        $updates = Invoke-InVm {
            $job = Start-Job {
                $result = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().Search("IsInstalled=0 and Type='Software'")
                '{0};{1};{2}' -f [int] $result.ResultCode, $result.Updates.Count, (@($result.Updates | Select-Object -First 3 | ForEach-Object { $_.Title }) -join ' / ')
            }
            if (-not (Wait-Job $job -Timeout 1200)) { return 'timeout after 20 minutes' }
            try { return Receive-Job $job -ErrorAction Stop } catch { return $_.Exception.Message }
        }
        Add-Check 'Windows Update searches for updates' ($updates -match '^[23];') $updates   # 2: succeeded, 3: with errors
    } finally {
        Get-VMNetworkAdapter -VMName $vmName -ErrorAction SilentlyContinue | Remove-VMNetworkAdapter -ErrorAction SilentlyContinue
        Get-NetNat -Name $switch -ErrorAction SilentlyContinue | Remove-NetNat -Confirm:$false
        Remove-VMSwitch -Name $switch -Force -ErrorAction SilentlyContinue
    }
}

# Compares every original value in KRB's records with the system (runs in the VM).
$compareRollback = {
    param($journals, [string] $Runtime = "$env:ProgramFiles\KRB\runtime")
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
    Import-Module "$Runtime\KrbCommon.psm1", "$Runtime\KrbTweaks.psm1" -DisableNameChecking
    $view = [Microsoft.Win32.RegistryView]::Registry64
    $roots = @{
        HKLM = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $view)
        HKCU = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser, $view)
    }
    $users = $null
    $defaultUser = $null
    if ($journals.ContainsKey('DefaultUser')) {
        & reg.exe load HKU\KRB_CHECK "$env:SystemDrive\Users\Default\NTUSER.DAT" | Out-Null
        $users = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, $view)
        $defaultUser = $users.OpenSubKey('KRB_CHECK')
    }
    $mismatches = New-Object System.Collections.ArrayList
    $skipped = New-Object System.Collections.ArrayList
    $defaults = New-Object System.Collections.ArrayList
    # When these are removed, Windows writes them back with its default blue accent (#0078D7).
    $windowsColours = @{ AccentColor = -2656256; ColorizationColor = -1006602025; ColorizationAfterglow = -1006602025; ColorPrevalence = 0 }
    $checked = 0
    foreach ($scope in @($journals.Keys)) {
        $entries = ($journals[$scope] | ConvertFrom-Json).entries
        foreach ($entry in @($entries.PSObject.Properties)) {
            foreach ($record in @($entry.Value.ops)) {
                $ok = $null; $now = ''
                switch ($record.type) {
                    'registry' {
                        $root = $roots[[string] $record.hive]
                        if ($scope -eq 'DefaultUser' -and $record.hive -eq 'HKCU') { $root = $defaultUser }
                        $state = Get-KrbRegistryState -Root $root -SubKey $record.key -Name $record.name
                        if ($record.existed) {
                            $data = $state.Data
                            if ($state.Kind -eq 'Binary' -or $state.Kind -eq 'None') { $data = @($data | ForEach-Object { ([byte] $_).ToString('X2') }) -join '' }
                            $ok = $state.Exists -and $state.Kind -eq $record.kind -and
                                (ConvertTo-Json -InputObject $data -Compress) -eq (ConvertTo-Json -InputObject $record.value -Compress)
                        } else {
                            $ok = -not $state.Exists
                            if (-not $ok -and $record.key -eq 'Software\Microsoft\Windows\DWM' -and $windowsColours.ContainsKey([string] $record.name)) {
                                $ok = $state.Data -eq $windowsColours[[string] $record.name]
                                if ($ok) { [void] $defaults.Add($record.name) }
                            }
                        }
                        $now = "exists=$($state.Exists) data=$($state.Data)"
                    }
                    'service' {
                        $now = [string] (Get-Service -Name $record.name).StartType
                        $ok = $now -eq $record.startType
                    }
                    'task' {
                        $now = [string] (Get-ScheduledTask -TaskPath $record.path -TaskName $record.name).State
                        $ok = ($now -ne 'Disabled') -eq [bool] $record.enabled
                    }
                    'feature' {
                        $now = [string] (Get-WindowsOptionalFeature -Online -FeatureName $record.name).State
                        # Turning a feature back on can stay pending until the restart.
                        $ok = $now -eq $record.state -or ($record.state -eq 'Enabled' -and $now -eq 'EnablePending')
                    }
                }
                if ($null -eq $ok) { [void] $skipped.Add("$($entry.Name) $($record.type)"); continue }
                $checked++
                if (-not $ok) { [void] $mismatches.Add("$scope $($entry.Name) $($record.type) $($record.key)$($record.path) $($record.name): $now") }
            }
        }
    }
    if ($users) {
        $defaultUser.Close(); $users.Close(); [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        & reg.exe unload HKU\KRB_CHECK | Out-Null
    }
    $left = @(foreach ($file in "$env:ProgramData\KRB\state\machine.json", "$env:LOCALAPPDATA\KRB\state\user.json", "$env:ProgramData\KRB\state\default-user.json") {
            $journal = Read-KrbJournal $file
            if ($journal.Count) { "$(Split-Path -Leaf $file): $(@($journal.Keys) -join ', ')" }
        })
    [pscustomobject]@{ Checked = $checked; Mismatches = @($mismatches); Skipped = @($skipped); WindowsDefaults = @($defaults); Left = $left }
}

# 'krb rollback' the way a person runs it: the Run box, then the administrator question. Then every
# original value KRB recorded is compared with the system.
function Test-Rollback {
    $journals = Invoke-InVm {
        $files = @{
            Machine     = "$env:ProgramData\KRB\state\machine.json"
            User        = "$env:LOCALAPPDATA\KRB\state\user.json"
            DefaultUser = "$env:ProgramData\KRB\state\default-user.json"
        }
        $found = @{}
        foreach ($name in $files.Keys) {
            if (Test-Path -LiteralPath $files[$name]) { $found[$name] = [string] (Get-Content -LiteralPath $files[$name] -Raw) }
        }
        return $found
    }
    Send-KrbVmChord -Modifier Windows -Letter R
    Start-Sleep -Seconds 5
    Send-KrbVmText 'cmd /k krb rollback'
    Send-KrbVmKey Enter
    $null = Wait-KrbVmScreen -Stage 'rollback' -TimeoutMinutes 3 -Pattern @{ uac = 'allow this app' }
    Send-KrbVmShortcut Y   # "Yes"
    $null = Wait-KrbVmScreen -Stage 'rollback' -TimeoutMinutes 10 -Pattern @{ finished = 'Press Enter to close' }
    Send-KrbVmKey Enter
    Start-Sleep -Seconds 10
    $null = Read-KrbVmScreen -SaveAs 'after-rollback'

    $result = Invoke-InVm -ScriptBlock $compareRollback -ArgumentList $journals
    Set-Content -LiteralPath (Join-Path $ResultDirectory 'rollback.json') -Encoding UTF8 -Value (
        $result | Select-Object Checked, Mismatches, Skipped, WindowsDefaults, Left | ConvertTo-Json -Depth 4)
    Add-Check "'krb rollback' restores every original value" (@($result.Mismatches).Count -eq 0 -and $result.Checked -gt 30) (
        "$($result.Checked) checked; $(@($result.Mismatches | Select-Object -First 8) -join ' | ')")
    Add-Check "'krb rollback' empties its records" (@($result.Left).Count -eq 0) (@($result.Left) -join ' | ')
}

# Windows recovery (WinRE) belongs on the partition the KRB layout makes for it, and must start.
function Test-Recovery {
    $info = Invoke-InVm { (reagentc.exe /info | Out-String) }
    Set-Content -LiteralPath (Join-Path $ResultDirectory 'reagentc.txt') -Value $info -Encoding UTF8
    $partition = 4
    if ($Firmware -eq 'bios') { $partition = 3 }
    Add-Check 'Windows recovery is enabled on the recovery partition' (
        $info -match 'Enabled' -and $info -match "harddisk0\\partition$partition\\Recovery\\WindowsRE") (($info -replace '\s+', ' ').Trim())
    Invoke-InVm {
        reagentc.exe /boottore | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "reagentc /boottore exit code $LASTEXITCODE" }
        shutdown.exe /r /t 5 | Out-Null
    }
    $null = Wait-KrbVmScreen -Stage 'winre' -TimeoutMinutes 10 -Pattern @{ menu = 'Choose an option|Troubleshoot|keyboard layout' }
    Add-Check 'Windows recovery starts from the disk' $true
}

# Back to the DVD: the installer's "Repair this PC" opens Windows recovery.
function Test-RepairButton {
    Stop-VM -Name $vmName -TurnOff -Force
    Get-VMDvdDrive -VMName $vmName | Set-VMDvdDrive -Path $IsoPath
    if ($Firmware -eq 'uefi') { Set-VMFirmware -VMName $vmName -FirstBootDevice (Get-VMDvdDrive -VMName $vmName) }
    Start-Installer
    Send-KrbVmShortcut R
    $null = Wait-KrbVmScreen -Stage 'repair' -TimeoutMinutes 5 -Pattern @{ menu = 'Choose an option|Troubleshoot|keyboard layout' }
    Add-Check '"Repair this PC" on the installer opens Windows recovery' $true
}

# A test that fails or throws is recorded, and the next one still runs.
function Invoke-Test {
    param([string] $Name, [scriptblock] $Body)
    try { & $Body } catch {
        Add-Check $Name $false $_.Exception.Message
        Write-KrbVmLog $_.ScriptStackTrace
        try { $null = Read-KrbVmScreen -SaveAs 'failure' } catch { Write-KrbVmLog "No screenshot: $($_.Exception.Message)" }
    }
}

# ------------------------------------------------------------------------------------------ baseline

# An unattended answer file for the baseline: the installer's disk layout, none of KRB's steps.
function New-StockAnswerFile {
    Import-Module (Join-Path $repo 'src\installer\KrbInstall.Core.psm1') -DisableNameChecking
    [xml] $document = New-KrbUnattend -ImageIndex 1 -DiskNumber 0 -DiskSizeBytes 64GB -Firmware UEFI
    $ns = Get-UnattendNamespaces $document
    $specialize = $document.SelectSingleNode("/u:unattend/u:settings[@pass='specialize']", $ns)
    [void] $specialize.ParentNode.RemoveChild($specialize)
    $commands = $document.SelectSingleNode('//u:FirstLogonCommands', $ns)
    [void] $commands.ParentNode.RemoveChild($commands)
    $accept = $document.CreateElement('AcceptEula', 'urn:schemas-microsoft-com:unattend')
    $accept.InnerText = 'true'
    [void] $document.SelectSingleNode('//u:UserData', $ns).AppendChild($accept)
    $pass = $document.SelectSingleNode("/u:unattend/u:settings[@pass='oobeSystem']", $ns)
    Add-TestAccountSettings -Document $document -Pass $pass -Namespaces $ns
    return , $document   # XmlDocument would otherwise be enumerated into its nodes
}

function New-StockIso {
    $oscdimg = "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe"
    if (-not (Test-Path -LiteralPath $oscdimg)) { throw 'oscdimg.exe (Windows ADK) is missing.' }
    (New-StockAnswerFile).Save((Join-Path $MediaDirectory 'autounattend.xml'))
    # As on KRB media, name the edition: without it Setup asks for a product key, and stops.
    Set-Content -LiteralPath (Join-Path $MediaDirectory 'sources\ei.cfg') -Value "[EditionID]`r`nProfessional`r`n[Channel]`r`nRetail`r`n[VL]`r`n0" -Encoding ASCII
    Import-Module (Join-Path $repo 'src\common\KrbCommon.psm1') -DisableNameChecking
    $iso = Join-Path $VmDirectory 'stock.iso'
    Invoke-KrbNative -FilePath $oscdimg -WorkingDirectory $MediaDirectory -Quiet -ArgumentList @(
        '-m', '-o', '-u2', '-udfver102', '-bootdata:2#p0,e,bboot\etfsboot.com#pEF,e,befi\microsoft\boot\efisys.bin', $MediaDirectory, $iso)
    return $iso
}

# Setup runs unattended; a product key or licence page would still be answered.
function Wait-StockDesktop {
    $start = Get-Date
    $deadline = $start.AddMinutes(60)
    while ((Get-Date) -lt $deadline) {
        $text = Read-KrbVmScreen
        if ($text -match 'Windows (could not|cannot)|Setup (is exiting|was unable)|unexpected error|restarted unexpectedly') { throw "Windows Setup reported an error: $text" }
        if ($text -match 'accept the licen[cs]e terms') { Send-KrbVmShortcut A; Send-KrbVmShortcut N }
        elseif ($text -match 'have a product key') { Send-KrbVmShortcut I }
        elseif ($text -match 'Recycle' -or ((Get-Date) - $start).TotalMinutes -gt 10) {
            try {
                if (Invoke-InVm { [bool] (Get-Process -Name explorer -ErrorAction SilentlyContinue) }) {
                    $null = Read-KrbVmScreen -SaveAs 'desktop'
                    return
                }
            } catch { Write-KrbVmLog "PowerShell Direct not ready: $($_.Exception.Message)" }
        }
        Start-Sleep -Seconds 20
    }
    $null = Read-KrbVmScreen -SaveAs 'desktop-timeout'
    throw 'The unattended installation did not reach the desktop in time.'
}

# Setup and KRB logs from the VM disk, also after a failure. Never the answer file (it holds the test password).
function Save-DiskLogs {
    if (-not (Test-Path -LiteralPath $vhd)) { return }
    $target = Join-Path $ResultDirectory 'disk-logs'
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    $disk = Mount-VHD -Path $vhd -Passthru | Get-Disk
    try {
        foreach ($partition in @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 10GB })) {
            $root = Get-PartitionRoot $partition
            foreach ($relative in 'Windows\Panther\setuperr.log', 'Windows\Panther\setupact.log', 'Windows\Panther\UnattendGC\setupact.log',
                'ProgramData\KRB\logs\installer.log', 'ProgramData\KRB\logs\specialize.log', 'ProgramData\KRB\logs\first-logon.log', 'ProgramData\KRB\state\install.json',
                "Users\$user\AppData\Local\KRB\logs\first-run.log") {
                $source = Join-Path $root $relative
                if (Test-Path -LiteralPath $source) {
                    Get-Content -LiteralPath $source -Tail 1500 | Set-Content -LiteralPath (Join-Path $target ($relative -replace '\\', '_')) -Encoding UTF8
                }
            }
        }
    } finally { Dismount-VHD -Path $vhd }
}

try {
    if ($Stock) {
        $IsoPath = New-StockIso
        New-TestVm
        $seen = Start-FromDvd -Expect ([ordered]@{
                setup    = 'Setup is starting|Installing Windows|Collecting information|Copying Windows|product key|licen[cs]e terms'
                language = 'Language to install'
            })
        if ($seen -eq 'language') { throw 'Windows Setup did not use the answer file.' }
        Wait-StockDesktop
        Add-Check 'Unchanged Windows 10 Pro installs unattended' $true
        Get-VMDvdDrive -VMName $vmName | Set-VMDvdDrive -Path $null
        Invoke-Test 'Memory is measured five minutes after a restart' { Measure-Idle }
    } else {
        New-TestVm
        Start-Installer
        Invoke-InstallerPages
        Wait-Setup
        Add-Check 'Windows Setup finished from the KRB installer' $true
        Stop-AfterSetup
        Add-TestAccount
        Get-VMDvdDrive -VMName $vmName | Set-VMDvdDrive -Path $null
        Start-VM -Name $vmName
        Wait-Desktop
        Add-Check 'The desktop appears after first sign-in' $true
        Test-InstalledSystem
        Test-ControlCenter
        Invoke-Test 'Memory is measured five minutes after a restart' { Measure-Idle }
        if ($Firmware -eq 'uefi') { Invoke-Test 'The network and Windows Update work' { Test-Network } }
        Invoke-Test "'krb rollback' restores every original value" { Test-Rollback }
        Invoke-Test 'Windows recovery starts from the disk' { Test-Recovery }
        Invoke-Test '"Repair this PC" on the installer opens Windows recovery' { Test-RepairButton }
    }
} catch {
    Add-Check 'The test ran to the end' $false $_.Exception.Message
    Write-KrbVmLog $_.ScriptStackTrace
    try { $null = Read-KrbVmScreen -SaveAs 'failure' } catch { Write-KrbVmLog "No screenshot: $($_.Exception.Message)" }
} finally {
    ConvertTo-Json -InputObject @($checks) -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultDirectory 'checks.json') -Encoding UTF8
    try {
        if (Get-VM -Name $vmName -ErrorAction SilentlyContinue) {
            Stop-VM -Name $vmName -TurnOff -Force -ErrorAction SilentlyContinue
            Save-DiskLogs
        }
    } catch { Write-KrbVmLog "Disk logs: $($_.Exception.Message)" }
    Remove-VM -Name $vmName -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $vhd -Force -ErrorAction SilentlyContinue
}

$failed = @($checks | Where-Object { -not $_.passed })
Write-KrbVmLog "$($checks.Count - $failed.Count) of $($checks.Count) checks passed."
if ($env:GITHUB_ACTIONS) { Write-Host "::notice title=VM test ($Firmware)::$($checks.Count - $failed.Count) of $($checks.Count) checks passed." }
if ($failed.Count) { exit 1 }
