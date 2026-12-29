# KRB-W10-PE Background Auto-Update Daemon
# एप नखोल्दा पनि पृष्ठभूमिमा दैनिक काम गर्छ
# प्लेटफर्म: Windows, Mac (pwsh), Linux (pwsh)

param(
    [int]$IntervalHours = 24,
    [string]$LogFile = "$PSScriptRoot/../logs/daemon.log"
)

$ErrorActionPreference = "Continue"

function Write-Log {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] $Message"
    if (-not (Test-Path (Split-Path $LogFile))) {
        New-Item -ItemType Directory -Path (Split-Path $LogFile) -Force | Out-Null
    }
    Add-Content -Path $LogFile -Value $logEntry
}

while ($true) {
    Write-Log "KRB-W10-PE डेमोन: दैनिक जाँच सुरु..."
    & "$PSScriptRoot/Auto-Update.ps1" | Out-Null
    Write-Log "KRB-W10-PE डेमोन: अर्को जाँचसम्म $IntervalHours घण्टा पर्खिरहेको छ..."
    Start-Sleep -Seconds ($IntervalHours * 3600)
}
