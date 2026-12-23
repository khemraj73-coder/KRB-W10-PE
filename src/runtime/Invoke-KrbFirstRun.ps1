<#
.SYNOPSIS
    Finishes the KRB look once for each new account (RunOnce from the default profile).
.DESCRIPTION
    Applies the settings that only a signed-in session can apply (effects, lock screen) and records the
    original values, so that 'krb rollback' restores this account too.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbTweaks.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbSystem.psm1') -DisableNameChecking

Initialize-KrbLog -Path (Join-Path $env:LOCALAPPDATA 'KRB\logs\first-run.log')

try {
    $tweakProfile = Get-KrbProp (Get-KrbInstallInfo) 'profile' 'standard'
    $catalog = Get-KrbCatalog
    $tweaks = @(Select-KrbTweaks -Catalog $catalog -TweakProfile $tweakProfile -Context CurrentUser)
    $preset = Get-KrbProfilePreset -Catalog $catalog -TweakProfile $tweakProfile
    $results = @(Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope User -Live -Preset $preset -JournalPath (Get-KrbJournalPath User) -BaselineJournalPath (Get-KrbJournalPath DefaultUser))
    foreach ($r in $results) {
        if ($r.Failed) { Write-KrbLog ('{0}: {1} change(s) failed' -f $r.Id, $r.Failed) 'WARN' }
    }
    if (@($tweaks | ForEach-Object { $_.id }) -contains 'appearance.wallpaper') {
        Set-KrbWallpaper -Path (Join-Path (Get-KrbRoot) 'assets\wallpapers\krb-liquid-glass-1920x1080.jpg')
    }
    Send-KrbSettingChange
    Write-KrbLog "First sign-in settings applied ($($results.Count) item(s), profile $tweakProfile)." 'OK'
} catch {
    Write-KrbLog $_.Exception.Message 'ERROR'
    exit 1
}
