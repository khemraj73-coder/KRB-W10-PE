<#
.SYNOPSIS
    Measures memory, CPU, processes and services and saves the result for before/after comparisons.
.DESCRIPTION
    Read-only. For comparable numbers, restart, sign in, wait five minutes without using the PC, then
    run 'krb measure -Label before'. Compare later with 'krb measure -Label after -Compare <file>'.
#>
[CmdletBinding()]
param(
    [string] $Label = 'measurement',
    [string] $Compare,
    [ValidateRange(2, 600)] [int] $Seconds = 30,
    [string] $OutputDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking

if (-not $OutputDirectory) { $OutputDirectory = Join-Path $env:LOCALAPPDATA 'KRB\measurements' }
$previous = $null
if ($Compare) { $previous = Read-KrbJson $Compare }

$os = Get-CimInstance Win32_OperatingSystem
$uptime = (Get-Date) - $os.LastBootUpTime
if ($uptime.TotalMinutes -lt 5) { Write-KrbLog 'The PC started less than five minutes ago; numbers are higher than at rest.' 'WARN' }

Write-KrbLog "Sampling CPU for $Seconds seconds..."
$samples = @()
$end = (Get-Date).AddSeconds($Seconds)
do {
    $cpu = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'"
    $samples += [double] $cpu.PercentProcessorTime
    Start-Sleep -Seconds 2
} while ((Get-Date) -lt $end)

$os = Get-CimInstance Win32_OperatingSystem
$memory = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
$processes = @(Get-Process)
$bootMs = $null
try {
    $boot = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1
    $bootMs = [long] (([xml] $boot.ToXml()).Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }).'#text'
} catch { Write-Verbose "Boot time not available: $($_.Exception.Message)" }

$totalKB = [double] $os.TotalVisibleMemorySize
$result = [ordered]@{
    label          = $Label
    measuredAt     = (Get-Date).ToString('o')
    computer       = $env:COMPUTERNAME
    osBuild        = [string] $os.BuildNumber
    uptimeMinutes  = [math]::Round($uptime.TotalMinutes, 1)
    totalRamMB     = [math]::Round($totalKB / 1024)
    usedRamMB      = [math]::Round(($totalKB - [double] $os.FreePhysicalMemory) / 1024)
    committedMB    = [math]::Round([double] $memory.CommittedBytes / 1MB)
    cpuAveragePct  = [math]::Round((($samples | Measure-Object -Average).Average), 1)
    processes      = $processes.Count
    threads        = [int] (($processes | ForEach-Object { $_.Threads.Count } | Measure-Object -Sum).Sum)
    handles        = [long] (($processes | ForEach-Object { $_.HandleCount } | Measure-Object -Sum).Sum)
    runningServices = @(Get-Service | Where-Object { $_.Status -eq 'Running' }).Count
    startupEntries = @(Get-CimInstance Win32_StartupCommand).Count
    bootTimeMs     = $bootMs
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$safeLabel = $Label -replace '[^A-Za-z0-9._-]', '_'
$file = Join-Path $OutputDirectory ('{0}-{1}.json' -f $safeLabel, (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-KrbJson -Path $file -InputObject $result

$rows = foreach ($key in 'totalRamMB', 'usedRamMB', 'committedMB', 'cpuAveragePct', 'processes', 'threads', 'handles', 'runningServices', 'startupEntries', 'bootTimeMs', 'uptimeMinutes') {
    $row = [ordered]@{ Metric = $key; Now = $result[$key] }
    if ($previous) {
        $before = Get-KrbProp $previous $key
        $row.Before = $before
        if ($null -ne $before -and $null -ne $result[$key]) { $row.Change = [math]::Round([double] $result[$key] - [double] $before, 1) }
        else { $row.Change = $null }
    }
    [pscustomobject] $row
}
$rows | Format-Table -AutoSize | Out-Host
Write-KrbLog "Saved $file" 'OK'
exit 0
