<#
.SYNOPSIS
    Undoes Apply-Profile.ps1: restores the exact previous theme and transparency settings.
.DESCRIPTION
    Uses the values recorded in the KRB journal. Changes made by other means are left alone.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repo 'src\common\KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $repo 'src\runtime\KrbTweaks.psm1') -DisableNameChecking

$journal = Read-KrbJournal (Get-KrbJournalPath User)
$recorded = @('appearance.dark-glass', 'appearance.transparency' | Where-Object { $journal.Contains($_) })
if (-not $recorded) {
    Write-Output 'Nothing to restore: no KRB appearance change is recorded for this user.'
    return
}
if ($PSCmdlet.ShouldProcess('Current user appearance settings', 'Restore the previous theme and transparency')) {
    $results = @(Invoke-KrbRollback -Catalog (Get-KrbCatalog) -Id $recorded -Scope User -Live -JournalPath (Get-KrbJournalPath User))
    Send-KrbSettingChange
    if (@($results | Where-Object { $_.Failed }).Count) { throw 'Some settings could not be restored. See the messages above.' }
    Write-Output 'Previous appearance preferences restored for the current user.'
}
