<#
.SYNOPSIS
    VM test only: checks the test scripts, OCR and VM screenshots before the long part of the test.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $ResultDirectory,
    [string] $Tesseract = "$env:ProgramFiles\Tesseract-OCR\tesseract.exe"
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version 2.0

foreach ($file in Get-ChildItem -LiteralPath $PSScriptRoot -File | Where-Object { $_.Extension -in '.ps1', '.psm1' }) {
    $errors = $null
    [void] [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref] $null, [ref] $errors)
    if (@($errors).Count) { throw "$($file.Name): line $($errors[0].Extent.StartLineNumber): $($errors[0].Message)" }
}

Import-Module (Join-Path $PSScriptRoot 'KrbVmConsole.psm1') -Force -DisableNameChecking
$vmName = 'krb-vm-check'
New-Item -ItemType Directory -Force -Path $ResultDirectory | Out-Null
Initialize-KrbVmConsole -VmName $vmName -ResultDirectory $ResultDirectory -Tesseract $Tesseract
Test-KrbVmOcr

# An empty Generation 2 VM stops at the firmware's boot summary: read it through the whole pipeline.
New-VM -Name $vmName -Generation 2 -MemoryStartupBytes 1GB -NoVHD | Out-Null
try {
    Start-VM -Name $vmName
    $null = Wait-KrbVmScreen -Stage 'firmware' -TimeoutMinutes 3 -Pattern @{ summary = 'No operating system|Boot Summary|Start PXE|boot loader' }
    Send-KrbVmKey Space
} finally {
    Stop-VM -Name $vmName -TurnOff -Force -ErrorAction SilentlyContinue
    Remove-VM -Name $vmName -Force -ErrorAction SilentlyContinue
}
Write-KrbVmLog 'Test tools work.'
