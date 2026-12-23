<#
.SYNOPSIS
    Runs once, elevated, at the first sign-in after installation (FirstLogonCommands).
.DESCRIPTION
    Repeats the system settings (some Windows services are not available during Setup; settings that
    are already in place are left alone) and creates the first restore point.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbTweaks.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbSystem.psm1') -DisableNameChecking

Initialize-KrbLog -Path (Join-Path $env:ProgramData 'KRB\logs\first-logon.log')
if (-not (Test-KrbAdmin)) { Write-KrbLog 'First sign-in tasks need administrator rights; skipped.' 'WARN'; exit 0 }

try {
    $tweakProfile = Get-KrbProp (Get-KrbInstallInfo) 'profile' 'standard'
    $catalog = Get-KrbCatalog
    $tweaks = @(Select-KrbTweaks -Catalog $catalog -TweakProfile $tweakProfile -Context Machine)
    foreach ($r in @(Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope Machine -JournalPath (Get-KrbJournalPath Machine))) {
        if ($r.Failed) { Write-KrbLog ('{0}: {1} change(s) failed' -f $r.Id, $r.Failed) 'WARN' }
    }
    Write-KrbLog 'System settings checked.' 'OK'
} catch {
    Write-KrbLog "System settings: $($_.Exception.Message)" 'ERROR'
}

try {
    $point = New-KrbRestorePoint -Description 'KRB-W10-PE installed'
    Write-KrbLog "Restore point $($point.SequenceNumber) created." 'OK'
} catch {
    Write-KrbLog "No restore point: $($_.Exception.Message)" 'WARN'
}
exit 0
