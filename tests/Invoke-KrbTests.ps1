<#
.SYNOPSIS
    Runs the KRB-W10-PE checks with Pester 5 (installed from the PowerShell Gallery when missing).
.DESCRIPTION
    Static checks and unit tests are safe on any Windows PC: they only write to temporary folders and
    to a private HKCU test key. The integration tests apply and roll back every tweak and install the
    payload into Program Files. Run them with -Integration on a disposable machine only.
#>
[CmdletBinding()]
param(
    [switch] $Integration,
    [string] $ResultPath
)

$ErrorActionPreference = 'Stop'
if (-not (Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version] '5.3' })) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Install-Module Pester -MinimumVersion 5.3 -Scope CurrentUser -Force -SkipPublisherCheck
}
Import-Module Pester -MinimumVersion 5.3

$paths = @(Join-Path $PSScriptRoot 'unit')
if ($Integration) {
    if (-not $env:CI) { throw 'Integration tests change the computer. Use a disposable machine and set $env:CI = 1.' }
    $paths += Join-Path $PSScriptRoot 'integration'
}
$config = New-PesterConfiguration
$config.Run.Path = $paths
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
if ($ResultPath) {
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputPath = $ResultPath
}
$result = Invoke-Pester -Configuration $config
Write-Host ('Tests: {0} passed, {1} failed, {2} skipped.' -f $result.PassedCount, $result.FailedCount, $result.SkippedCount)
if (-not ($result.FailedCount -or $result.FailedContainersCount -or $result.FailedBlocksCount)) { exit 0 }

# On GitHub Actions, also report failures as annotations on the run (at most 10 are shown per step).
if ($env:GITHUB_ACTIONS) {
    $failures = @($result.Failed) + @($result.FailedBlocks) + @($result.FailedContainers)
    foreach ($failure in $failures | Where-Object { $_ } | Select-Object -First 10) {
        $name = $failure.ExpandedPath
        if (-not $name) { $name = [string] $failure.Item }
        $message = (@($failure.ErrorRecord) | ForEach-Object { [string] $_ }) -join "`n"
        if ($message.Length -gt 3000) { $message = $message.Substring(0, 3000) }
        $name = $name.Replace('%', '%25').Replace("`r", '').Replace("`n", ' ').Replace(':', '%3A').Replace(',', '%2C')
        $message = $message.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
        Write-Host "::error title=$name::$message"
    }
}
exit 1
