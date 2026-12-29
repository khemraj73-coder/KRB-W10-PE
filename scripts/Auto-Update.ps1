# KRB-W10-PE Auto-Update Script
# दैनिक स्वचालित अपडेट - एप नखोल्दा पनि पृष्ठभूमिमा काम गर्छ
# प्लेटफर्म: Windows, Mac (pwsh), Linux (pwsh)

param(
    [string]$RepoPath = "$PSScriptRoot/..",
    [string]$Branch = "main",
    [string]$LogFile = "$PSScriptRoot/../logs/update.log"
)

$ErrorActionPreference = "Continue"
$VersionFile = "$RepoPath/config/build.json"

function Write-Log {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] $Message"
    if (-not (Test-Path (Split-Path $LogFile))) {
        New-Item -ItemType Directory -Path (Split-Path $LogFile) -Force | Out-Null
    }
    Add-Content -Path $LogFile -Value $logEntry
    Write-Host $logEntry
}

function Get-CurrentVersion {
    if (Test-Path $VersionFile) {
        try {
            $config = Get-Content -Path $VersionFile -Raw | ConvertFrom-Json
            if ($config.version) {
                return [string]$config.version
            }
        } catch {
            Write-Log "संस्करण पढ्न असफल: $($_.Exception.Message)"
        }
    }
    return "0.0.0"
}

function Set-CurrentVersion {
    param([string]$NewVersion)
    if (-not (Test-Path $VersionFile)) {
        Write-Log "संस्करण फाइल फेला परेन: $VersionFile"
        return
    }
    $content = Get-Content -Path $VersionFile -Raw
    $newContent = $content -replace '("version"\s*:\s*")[^"]+(")', "`${1}$NewVersion`${2}"
    Set-Content -Path $VersionFile -Value $newContent -NoNewline
    Write-Log "संस्करण $NewVersion मा अपडेट गरियो"
}

function Test-GitHubUpdate {
    Write-Log "GitHub बाट नयाँ संस्करण जाँच भइरहेको छ..."
    try {
        $response = Invoke-RestMethod -Uri "https://api.github.com/repos/khemraj73-coder/KRB-W10-PE/releases/latest" -TimeoutSec 15
        $remoteVersion = $response.tag_name.TrimStart("v")
        $currentVersion = Get-CurrentVersion
        Write-Log "हालको संस्करण: $currentVersion, रिमोट संस्करण: $remoteVersion"
        if ([version]$remoteVersion -gt [version]$currentVersion) {
            return $true
        }
    } catch {
        Write-Log "अपडेट जाँच गर्न असफल: $($_.Exception.Message)"
    }
    return $false
}

function Apply-Update {
    Write-Log "अपडेट लागू भइरहेको छ..."
    Push-Location $RepoPath
    git pull origin $Branch 2>&1 | ForEach-Object { Write-Log "$_" }
    Pop-Location
    Write-Log "अपडेट सफल भयो!"
}

# मुख्य कार्यान्वयन
Write-Log "KRB-W10-PE ऑटो-अपडेट सुरु भयो"
if (Test-GitHubUpdate) {
    Apply-Update
} else {
    Write-Log "कुनै नयाँ अपडेट छैन"
}
Write-Log "KRB-W10-PE ऑटो-अपडेट सक्यो"
