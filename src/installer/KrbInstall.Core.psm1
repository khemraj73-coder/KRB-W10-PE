# Installer logic without any user interface: disk inventory and safety rules, partition plan and
# answer-file (unattend) generation. Used by the WinPE front end, the builder and the unit tests.

Set-StrictMode -Version 2.0
# Module functions do not inherit the caller's preference variables.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking

$script:MinimumDiskBytes = 32GB
$script:EfiSizeMB = 260
$script:MsrSizeMB = 16
$script:BiosSystemSizeMB = 500
$script:RecoverySizeMB = 1024
$script:ConfirmationWord = 'ERASE'
$script:DefaultTimeZone = 'Nepal Standard Time'   # Kathmandu, UTC+05:45
# Offered only when Windows PE cannot list the time zones itself.
$script:CommonTimeZones = [ordered]@{
    'Pacific Standard Time'     = '(UTC-08:00) Pacific Time (US & Canada)'
    'Mountain Standard Time'    = '(UTC-07:00) Mountain Time (US & Canada)'
    'Central Standard Time'     = '(UTC-06:00) Central Time (US & Canada)'
    'Eastern Standard Time'     = '(UTC-05:00) Eastern Time (US & Canada)'
    'UTC'                       = '(UTC) Coordinated Universal Time'
    'GMT Standard Time'         = '(UTC+00:00) Dublin, Edinburgh, Lisbon, London'
    'W. Europe Standard Time'   = '(UTC+01:00) Amsterdam, Berlin, Bern, Rome, Stockholm, Vienna'
    'Arab Standard Time'        = '(UTC+03:00) Kuwait, Riyadh'
    'Arabian Standard Time'     = '(UTC+04:00) Abu Dhabi, Muscat'
    'India Standard Time'       = '(UTC+05:30) Chennai, Kolkata, Mumbai, New Delhi'
    'Nepal Standard Time'       = '(UTC+05:45) Kathmandu'
    'China Standard Time'       = '(UTC+08:00) Beijing, Chongqing, Hong Kong, Urumqi'
    'Singapore Standard Time'   = '(UTC+08:00) Kuala Lumpur, Singapore'
    'Tokyo Standard Time'       = '(UTC+09:00) Osaka, Sapporo, Tokyo'
    'Korea Standard Time'       = '(UTC+09:00) Seoul'
    'AUS Eastern Standard Time' = '(UTC+10:00) Canberra, Melbourne, Sydney'
    'New Zealand Standard Time' = '(UTC+12:00) Auckland, Wellington'
}

function Get-KrbConfirmationWord { return $script:ConfirmationWord }

function Get-KrbDefaultTimeZone { return $script:DefaultTimeZone }

# Time zones to choose from (Id and Name), ordered by offset. Nepal is always offered.
function Get-KrbTimeZoneChoices {
    param([AllowEmptyCollection()] [object[]] $SystemZones)
    if (-not $PSBoundParameters.ContainsKey('SystemZones')) {
        try { $SystemZones = @([System.TimeZoneInfo]::GetSystemTimeZones()) } catch { $SystemZones = @() }
    }
    $choices = @($SystemZones | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Name = $_.DisplayName } })
    if (@($choices | ForEach-Object { $_.Id }) -contains $script:DefaultTimeZone) { return $choices }
    return @($script:CommonTimeZones.Keys | ForEach-Object { [pscustomobject]@{ Id = $_; Name = $script:CommonTimeZones[$_] } })
}

# ------------------------------------------------------------------------------------------ installation source

# Finds the drive that holds the Windows installation files (USB stick or DVD).
function Find-KrbInstallSource {
    param([string[]] $Roots)
    if (-not $Roots) { $Roots = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object Root) }
    foreach ($root in $Roots) {
        if ($env:SystemDrive -and $root.TrimEnd('\') -eq $env:SystemDrive) { continue }
        foreach ($name in 'install.wim', 'install.esd', 'install.swm') {
            $image = Join-Path $root "sources\$name"
            if (Test-Path -LiteralPath $image) {
                return [pscustomobject]@{
                    Root      = $root
                    ImagePath = $image
                    SetupPath = (Join-Path $root 'setup.exe')
                }
            }
        }
    }
    return $null
}

# ------------------------------------------------------------------------------------------------ disks

function ConvertTo-KrbDisk {
    param($Disk, $Partitions, [Nullable[int]] $MediaDiskNumber)
    $parts = foreach ($p in @($Partitions)) {
        $volume = $p | Get-Volume -ErrorAction SilentlyContinue
        $letter = $null
        if ($p.DriveLetter -and [int][char]$p.DriveLetter -ne 0) { $letter = [string] $p.DriveLetter }
        $used = $null
        $label = $null
        $fs = $null
        if ($volume) {
            $label = $volume.FileSystemLabel
            $fs = $volume.FileSystem
            if ($volume.Size -gt 0) { $used = $volume.Size - $volume.SizeRemaining }
        }
        [pscustomobject]@{
            Number     = $p.PartitionNumber
            Type       = [string] $p.Type
            Letter     = $letter
            Label      = $label
            FileSystem = $fs
            SizeBytes  = [long] $p.Size
            UsedBytes  = $used
            HasWindows = ($letter -and (Test-Path -LiteralPath "${letter}:\Windows\System32\config\SYSTEM"))
        }
    }
    return [pscustomobject]@{
        Number         = [int] $Disk.Number
        Name           = [string] $Disk.FriendlyName
        SizeBytes      = [long] $Disk.Size
        BusType        = [string] $Disk.BusType
        SerialNumber   = ([string] $Disk.SerialNumber).Trim()
        UniqueId       = [string] $Disk.UniqueId
        PartitionStyle = [string] $Disk.PartitionStyle
        IsReadOnly     = [bool] $Disk.IsReadOnly
        IsOffline      = [bool] $Disk.IsOffline
        IsMediaDisk    = ($null -ne $MediaDiskNumber -and $Disk.Number -eq $MediaDiskNumber)
        Partitions     = @($parts)
    }
}

function Get-KrbDiskInventory {
    param([string] $MediaRoot)
    $mediaDisk = $null
    if ($MediaRoot -and $MediaRoot -match '^([A-Za-z]):') {
        $partition = Get-Partition -DriveLetter $Matches[1] -ErrorAction SilentlyContinue
        if ($partition) { $mediaDisk = $partition.DiskNumber }
    }
    $disks = foreach ($disk in @(Get-Disk | Sort-Object Number)) {
        $partitions = @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue)
        ConvertTo-KrbDisk -Disk $disk -Partitions $partitions -MediaDiskNumber $mediaDisk
    }
    return @($disks)
}

# Decides whether a disk may be offered for erasing, with the reason when it may not.
function Get-KrbDiskEligibility {
    param([Parameter(Mandatory)] $Disk)
    $reason = $null
    if ($Disk.IsMediaDisk) { $reason = 'media' }
    elseif ($Disk.BusType -eq 'USB') { $reason = 'usb' }
    elseif ($Disk.SizeBytes -lt $script:MinimumDiskBytes) { $reason = 'small' }
    elseif ($Disk.IsReadOnly) { $reason = 'readonly' }
    return [pscustomobject]@{ Eligible = (-not $reason); Reason = $reason }
}

# True when the disk at this number is still the same physical disk the user confirmed.
function Test-KrbSameDisk {
    param([Parameter(Mandatory)] $Expected, $Current)
    if (-not $Current) { return $false }
    return ($Current.Number -eq $Expected.Number -and
        $Current.SizeBytes -eq $Expected.SizeBytes -and
        $Current.Name -ceq $Expected.Name -and
        $Current.SerialNumber -ceq $Expected.SerialNumber -and
        $Current.UniqueId -ceq $Expected.UniqueId)
}

function Test-KrbEraseConfirmation {
    param([bool] $Acknowledged, [AllowEmptyString()] [AllowNull()] [string] $Typed)
    return ($Acknowledged -and $null -ne $Typed -and $Typed.Trim() -ceq $script:ConfirmationWord)
}

function Test-KrbProductKeyFormat {
    param([AllowEmptyString()] [AllowNull()] [string] $Key)
    if (-not $Key) { return $true }
    return ($Key.Trim() -match '^[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}$')
}

# ------------------------------------------------------------------------------------- partition plan

# Partition layout recommended by Microsoft, with the recovery partition after Windows.
function Get-KrbPartitionPlan {
    param([Parameter(Mandatory)] [ValidateSet('UEFI', 'BIOS')] [string] $Firmware, [Parameter(Mandatory)] [long] $DiskSizeBytes)
    $diskMB = [long] [math]::Floor($DiskSizeBytes / 1MB)
    if ($Firmware -eq 'UEFI') { $fixed = $script:EfiSizeMB + $script:MsrSizeMB } else { $fixed = $script:BiosSystemSizeMB }
    # 16 MB spare for alignment and the backup partition table.
    $windowsMB = $diskMB - $fixed - $script:RecoverySizeMB - 16
    if ($windowsMB -lt 24000) { throw 'This disk is too small for Windows.' }
    if ($Firmware -eq 'UEFI') {
        return @(
            [pscustomobject]@{ Id = 1; Type = 'EFI'; SizeMB = $script:EfiSizeMB; Format = 'FAT32'; Label = 'System'; TypeId = $null; Active = $false; Letter = $null }
            [pscustomobject]@{ Id = 2; Type = 'MSR'; SizeMB = $script:MsrSizeMB; Format = $null; Label = $null; TypeId = $null; Active = $false; Letter = $null }
            [pscustomobject]@{ Id = 3; Type = 'Primary'; SizeMB = $windowsMB; Format = 'NTFS'; Label = 'Windows'; TypeId = $null; Active = $false; Letter = 'C' }
            [pscustomobject]@{ Id = 4; Type = 'Primary'; SizeMB = $null; Format = 'NTFS'; Label = 'Recovery'; TypeId = 'de94bba4-06d1-4d40-a16a-bfd50179d6ac'; Active = $false; Letter = $null }
        )
    }
    return @(
        [pscustomobject]@{ Id = 1; Type = 'Primary'; SizeMB = $script:BiosSystemSizeMB; Format = 'NTFS'; Label = 'System'; TypeId = $null; Active = $true; Letter = $null }
        [pscustomobject]@{ Id = 2; Type = 'Primary'; SizeMB = $windowsMB; Format = 'NTFS'; Label = 'Windows'; TypeId = $null; Active = $false; Letter = 'C' }
        [pscustomobject]@{ Id = 3; Type = 'Primary'; SizeMB = $null; Format = 'NTFS'; Label = 'Recovery'; TypeId = '0x27'; Active = $false; Letter = $null }
    )
}

# ------------------------------------------------------------------------------------------- unattend

function ConvertTo-KrbXmlText { param([AllowEmptyString()] [string] $Value) return [System.Security.SecurityElement]::Escape($Value) }

function New-KrbComponent {
    param([string] $Name, [string] $Body)
    return @"
    <component name="$Name" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
$Body
    </component>
"@
}

function New-KrbDiskConfigurationXml {
    param([int] $DiskNumber, [object[]] $Plan)
    $create = foreach ($p in $Plan) {
        $size = if ($p.SizeMB) { "<Size>$($p.SizeMB)</Size>" } else { '<Extend>true</Extend>' }
        "            <CreatePartition wcm:action=`"add`"><Order>$($p.Id)</Order><Type>$($p.Type)</Type>$size</CreatePartition>"
    }
    $modify = foreach ($p in $Plan) {
        $xml = "<Order>$($p.Id)</Order><PartitionID>$($p.Id)</PartitionID>"
        if ($p.Format) { $xml += "<Format>$($p.Format)</Format>" }
        if ($p.Label) { $xml += "<Label>$($p.Label)</Label>" }
        if ($p.Letter) { $xml += "<Letter>$($p.Letter)</Letter>" }
        if ($p.Active) { $xml += '<Active>true</Active>' }
        if ($p.TypeId) { $xml += "<TypeID>$($p.TypeId)</TypeID>" }
        "            <ModifyPartition wcm:action=`"add`">$xml</ModifyPartition>"
    }
    return @"
      <DiskConfiguration>
        <WillShowUI>OnError</WillShowUI>
        <Disk wcm:action="add">
          <DiskID>$DiskNumber</DiskID>
          <WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
$($create -join "`n")
          </CreatePartitions>
          <ModifyPartitions>
$($modify -join "`n")
          </ModifyPartitions>
        </Disk>
      </DiskConfiguration>
"@
}

# Builds an answer file.
#  Without -ImageIndex: only KRB post-install settings (used as autounattend.xml on the media; Setup
#  asks every question itself and nothing is erased).
#  With -ImageIndex: adds the edition and language; -DiskNumber additionally erases that disk.
function New-KrbUnattend {
    [CmdletBinding()]
    param(
        [ValidateSet('standard', 'lite')] [string] $TweakProfile = 'standard',
        [Nullable[int]] $ImageIndex,
        [Nullable[int]] $DiskNumber,
        [long] $DiskSizeBytes,
        [ValidateSet('UEFI', 'BIOS')] [string] $Firmware = 'UEFI',
        [string] $ProductKey,
        [string] $InputLocale = '0409:00000409',
        [string] $TimeZone = $script:DefaultTimeZone,
        [string] $InstallRoot = '%ProgramFiles%\KRB'
    )
    if ($null -ne $DiskNumber -and $null -eq $ImageIndex) { throw 'Erasing a disk requires a selected image.' }
    if ($ProductKey -and -not (Test-KrbProductKeyFormat $ProductKey)) { throw 'The product key format is not valid (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX).' }
    if ($InputLocale -notmatch '^[0-9a-fA-F]{4}:[0-9a-fA-F]{8}(;[0-9a-fA-F]{4}:[0-9a-fA-F]{8})*$') { throw "Invalid input locale '$InputLocale'" }
    if ($TimeZone -notmatch '^[A-Za-z0-9 .()+-]{1,64}$') { throw "Invalid time zone '$TimeZone'" }

    $passes = @()

    if ($null -ne $ImageIndex) {
        $international = New-KrbComponent 'Microsoft-Windows-International-Core-WinPE' @"
      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
      <InputLocale>$InputLocale</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
"@
        $setup = ''
        $installTo = ''
        if ($null -ne $DiskNumber) {
            $plan = Get-KrbPartitionPlan -Firmware $Firmware -DiskSizeBytes $DiskSizeBytes
            $setup += New-KrbDiskConfigurationXml -DiskNumber $DiskNumber -Plan $plan
            $windowsPartition = ($plan | Where-Object { $_.Letter -eq 'C' }).Id
            $installTo = "<InstallTo><DiskID>$DiskNumber</DiskID><PartitionID>$windowsPartition</PartitionID></InstallTo>"
        }
        $keyXml = ''
        if ($ProductKey) { $keyXml = "<Key>$(ConvertTo-KrbXmlText $ProductKey.Trim().ToUpperInvariant())</Key>" }
        $setup += @"

      <ImageInstall>
        <OSImage>
          <InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>$ImageIndex</Value></MetaData></InstallFrom>
          $installTo
          <WillShowUI>OnError</WillShowUI>
        </OSImage>
      </ImageInstall>
      <UserData>
        <ProductKey>$keyXml<WillShowUI>OnError</WillShowUI></ProductKey>
      </UserData>
"@
        $passes += @"
  <settings pass="windowsPE">
$international
$(New-KrbComponent 'Microsoft-Windows-Setup' $setup)
  </settings>
"@
    }

    # Hidden: otherwise a console window with KRB's log lines shows during "Getting ready".
    $command = 'cmd /c powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}\runtime\Invoke-KrbSpecialize.ps1" -TweakProfile {1}' -f $InstallRoot, $TweakProfile
    $deployment = New-KrbComponent 'Microsoft-Windows-Deployment' @"
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Description>KRB-W10-PE setup</Description>
          <Path>$(ConvertTo-KrbXmlText $command)</Path>
        </RunSynchronousCommand>
      </RunSynchronous>
"@
    # The person installing picks the time zone in the KRB installer; Nepal unless they change it.
    $clock = New-KrbComponent 'Microsoft-Windows-Shell-Setup' "      <TimeZone>$(ConvertTo-KrbXmlText $TimeZone)</TimeZone>"
    $passes += @"
  <settings pass="specialize">
$deployment
$clock
  </settings>
"@

    # Elevated at the first sign-in: retry system settings and create a restore point. The look for new
    # accounts comes from reversible registry settings, not from the answer file.
    $firstLogon = 'cmd /c powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}\runtime\Invoke-KrbFirstLogon.ps1"' -f $InstallRoot
    $oobeComponents = New-KrbComponent 'Microsoft-Windows-Shell-Setup' @"
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Description>KRB-W10-PE first sign-in</Description>
          <CommandLine>$(ConvertTo-KrbXmlText $firstLogon)</CommandLine>
        </SynchronousCommand>
      </FirstLogonCommands>
"@
    if ($InputLocale -ne '0409:00000409') {
        $oobeComponents += "`n" + (New-KrbComponent 'Microsoft-Windows-International-Core' "      <InputLocale>$InputLocale</InputLocale>")
    }
    $passes += @"
  <settings pass="oobeSystem">
$oobeComponents
  </settings>
"@

    $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<!-- KRB-W10-PE answer file. Generated; do not edit on the media. -->
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
$($passes -join "`n")
</unattend>
"@
    $null = [xml] $xml   # fail early if the document is not well-formed
    return $xml
}

# ----------------------------------------------------------------------------------------------- logs

function Get-KrbSetupErrorSummary {
    param([string[]] $Candidates, [int] $Lines = 8)
    foreach ($path in $Candidates) {
        if (Test-Path -LiteralPath $path) {
            $text = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | Select-Object -Last $Lines)
            if ($text) { return $text }
        }
    }
    return @()
}

function Format-KrbExitCode {
    param([Parameter(Mandatory)] [int] $Code)
    return ('0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes($Code), 0))
}

Export-ModuleMember -Function Get-KrbConfirmationWord, Find-KrbInstallSource, ConvertTo-KrbDisk, Get-KrbDiskInventory,
    Get-KrbDiskEligibility, Test-KrbSameDisk, Test-KrbEraseConfirmation, Test-KrbProductKeyFormat, Get-KrbPartitionPlan,
    Get-KrbDefaultTimeZone, Get-KrbTimeZoneChoices, New-KrbUnattend, Get-KrbSetupErrorSummary, Format-KrbExitCode
