# System-level helpers: install information, restore points, removed apps and default-profile layout.
Set-StrictMode -Version 2.0
# Module functions do not inherit the caller's preference variables.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking

function Get-KrbInstallInfoPath { return (Join-Path $env:ProgramData 'KRB\state\install.json') }

function Get-KrbInstallInfo {
    $path = Get-KrbInstallInfoPath
    if (Test-Path -LiteralPath $path) { return (Read-KrbJson $path) }
    return $null
}

# Creates a System Restore point. Requires administrator rights (Windows client editions only).
function New-KrbRestorePoint {
    [CmdletBinding()]
    param([string] $Description = 'KRB-W10-PE restore point')
    if (-not (Test-KrbAdmin)) { throw 'Creating a restore point needs administrator rights.' }
    Enable-ComputerRestore -Drive "$env:SystemDrive\"
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $old = Get-ItemProperty -Path $key -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue
    # Windows allows one point per 24 hours by default; lift that limit for this request only.
    New-ItemProperty -Path $key -Name SystemRestorePointCreationFrequency -PropertyType DWord -Value 0 -Force | Out-Null
    try {
        Checkpoint-Computer -Description $Description -RestorePointType MODIFY_SETTINGS -WarningAction SilentlyContinue
    } finally {
        if ($old) { Set-ItemProperty -Path $key -Name SystemRestorePointCreationFrequency -Value $old.SystemRestorePointCreationFrequency }
        else { Remove-ItemProperty -Path $key -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue }
    }
    $point = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object { $_.Description -eq $Description } | Select-Object -Last 1
    if (-not $point) { throw 'Windows did not create the restore point. Check that System Protection is on for the system drive.' }
    return $point
}

function Get-KrbRemovedApps {
    param([Parameter(Mandatory)] [string] $ConfigDirectory)
    return @((Read-KrbJson (Join-Path $ConfigDirectory 'apps.json')).remove)
}

# Reinstalls an app that the KRB build removed, from the Microsoft Store.
function Restore-KrbApp {
    param([Parameter(Mandatory)] $App)
    if (-not (Get-KrbProp $App 'storeId')) {
        Write-KrbLog "$($App.title) is no longer offered in the Microsoft Store." 'WARN'
        return $false
    }
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($winget) {
        & $winget.Source install --id $App.storeId --source msstore --accept-package-agreements --accept-source-agreements | Out-Host
        if ($LASTEXITCODE -eq 0) { Write-KrbLog "$($App.title) reinstalled." 'OK'; return $true }
        Write-KrbLog "winget could not install $($App.title) (exit $LASTEXITCODE); opening the Store page instead." 'WARN'
    }
    Start-Process "ms-windows-store://pdp/?ProductId=$($App.storeId)"
    return $false
}

function Get-KrbDefaultLayoutPath {
    return (Join-Path $env:SystemDrive 'Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.xml')
}

# Removes the KRB Start/taskbar layout from the default profile (new accounts get the Windows layout).
function Remove-KrbDefaultLayout {
    $path = Get-KrbDefaultLayoutPath
    if ((Test-Path -LiteralPath $path) -and (Select-String -LiteralPath $path -SimpleMatch 'KRB-W10-PE' -Quiet)) {
        Rename-Item -LiteralPath $path -NewName 'LayoutModification.xml.krb-disabled' -Force
        Write-KrbLog 'KRB Start and taskbar layout removed for new accounts.' 'OK'
    }
}

# Used by 'krb rollback': reinstalls every removed app that winget can get from the Store. Apps it cannot
# install are listed, with the command to run later; no Store pages are opened automatically.
function Restore-KrbRemovedApps {
    param([Parameter(Mandatory)] [string] $ConfigDirectory)
    $apps = @(Get-KrbRemovedApps -ConfigDirectory $ConfigDirectory)
    if (-not $apps.Count) { return }
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    $failed = @()
    foreach ($app in $apps) {
        if (-not $winget -or -not (Get-KrbProp $app 'storeId')) { $failed += $app.title; continue }
        Write-KrbLog "Reinstalling $($app.title) from the Microsoft Store."
        & $winget.Source install --id $app.storeId --source msstore --accept-package-agreements --accept-source-agreements | Out-Host
        if ($LASTEXITCODE -eq 0) { Write-KrbLog "$($app.title) reinstalled." 'OK' } else { $failed += $app.title }
    }
    if ($failed.Count) {
        Write-KrbLog "Not reinstalled: $($failed -join ', '). Later, with winget and the internet, run 'krb apps restore <name|all>'." 'WARN'
    }
}

Export-ModuleMember -Function Get-KrbInstallInfoPath, Get-KrbInstallInfo, New-KrbRestorePoint, Get-KrbRemovedApps, Restore-KrbApp, Restore-KrbRemovedApps,
    Get-KrbDefaultLayoutPath, Remove-KrbDefaultLayout
