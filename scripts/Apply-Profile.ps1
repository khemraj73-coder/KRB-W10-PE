[CmdletBinding(SupportsShouldProcess = $true)]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Reversible per-user appearance preferences only. No security services are changed.
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }

if ($PSCmdlet.ShouldProcess('Current user appearance settings', 'Enable subtle transparency and dark theme')) {
    Set-ItemProperty -Path $key -Name EnableTransparency -Type DWord -Value 1
    Set-ItemProperty -Path $key -Name AppsUseLightTheme -Type DWord -Value 0
    Set-ItemProperty -Path $key -Name SystemUsesLightTheme -Type DWord -Value 0
    Write-Output 'KRB-W10-PE appearance preferences applied for the current user.'
}
