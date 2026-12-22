[CmdletBinding(SupportsShouldProcess = $true)]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
if (-not (Test-Path $key)) { Write-Output 'No appearance settings found.'; return }

if ($PSCmdlet.ShouldProcess('Current user appearance settings', 'Restore light theme and disable transparency')) {
    Set-ItemProperty -Path $key -Name EnableTransparency -Type DWord -Value 0
    Set-ItemProperty -Path $key -Name AppsUseLightTheme -Type DWord -Value 1
    Set-ItemProperty -Path $key -Name SystemUsesLightTheme -Type DWord -Value 1
    Write-Output 'Default light appearance preferences restored for the current user.'
}
