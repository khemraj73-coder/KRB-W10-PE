<#
.SYNOPSIS
    Dark theme with subtle transparency for the current user. Reversible.
.DESCRIPTION
    Appearance only; no security settings are touched. The previous values are recorded in the
    KRB journal, so Restore-Profile.ps1 (or 'krb rollback') puts back exactly what was there.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repo 'src\common\KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $repo 'src\runtime\KrbTweaks.psm1') -DisableNameChecking

if ($PSCmdlet.ShouldProcess('Current user appearance settings', 'Enable subtle transparency and dark theme')) {
    $catalog = Get-KrbCatalog
    $tweaks = @($catalog.Tweaks | Where-Object { 'appearance.dark-glass', 'appearance.transparency' -contains $_.id })
    $results = @(Invoke-KrbApply -Tweaks $tweaks -Catalog $catalog -Scope User -Live -JournalPath (Get-KrbJournalPath User) -BaselineJournalPath (Get-KrbJournalPath DefaultUser))
    Send-KrbSettingChange
    if (@($results | Where-Object { $_.Failed }).Count) { throw 'Some appearance settings could not be changed. See the messages above.' }
    Write-Output 'KRB-W10-PE appearance preferences applied for the current user.'
}
