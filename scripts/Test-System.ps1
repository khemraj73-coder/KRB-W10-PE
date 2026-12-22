[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$os = Get-CimInstance -ClassName Win32_OperatingSystem
$computer = Get-CimInstance -ClassName Win32_ComputerSystem
$disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"

[pscustomobject]@{
    ComputerName = $env:COMPUTERNAME
    Caption = $os.Caption
    Version = $os.Version
    BuildNumber = $os.BuildNumber
    Architecture = $os.OSArchitecture
    TotalRamGB = [math]::Round($computer.TotalPhysicalMemory / 1GB, 2)
    FreeSystemDriveGB = [math]::Round($disk.FreeSpace / 1GB, 2)
    SystemDrive = $env:SystemDrive
} | Format-List
Write-Output 'Diagnostic only: this script does not change security settings.'
