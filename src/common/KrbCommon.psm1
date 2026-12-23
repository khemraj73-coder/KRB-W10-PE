# Shared helpers for the KRB-W10-PE build system, installer and runtime.
# Must stay compatible with Windows PowerShell 5.1 (including WinPE) and PowerShell 7.

Set-StrictMode -Version 2.0
# Module functions do not inherit the caller's preference variables.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$script:KrbLogPath = $null
$script:KrbLogSink = $null

function Initialize-KrbLog {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $script:KrbLogPath = $Path
}

function Get-KrbLogPath { $script:KrbLogPath }

# Optional callback that also receives every log line (used by the installer UI).
function Set-KrbLogSink {
    param([scriptblock] $Sink)
    $script:KrbLogSink = $Sink
}

function Write-KrbLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)] [AllowEmptyString()] [string] $Message,
        [Parameter(Position = 1)] [ValidateSet('INFO', 'WARN', 'ERROR', 'STEP', 'OK')] [string] $Level = 'INFO'
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    switch ($Level) {
        'WARN' { Write-Host $line -ForegroundColor Yellow }
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'STEP' { Write-Host $line -ForegroundColor Cyan }
        'OK' { Write-Host $line -ForegroundColor Green }
        default { Write-Host $line }
    }
    if ($script:KrbLogPath) {
        try { Add-Content -LiteralPath $script:KrbLogPath -Value $line -Encoding UTF8 } catch { Write-Verbose "log write failed: $($_.Exception.Message)" }
    }
    if ($script:KrbLogSink) { & $script:KrbLogSink $line }
}

function Read-KrbJson {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Configuration file not found: $Path" }
    try {
        return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        throw "Invalid JSON in ${Path}: $($_.Exception.Message)"
    }
}

# Writes JSON atomically (temporary file, then replace) as UTF-8 without BOM.
function Write-KrbJson {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] $InputObject)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = ConvertTo-Json -InputObject $InputObject -Depth 12
    $tmp = "$Path.tmp"
    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

# Returns a property value, or a default when the property does not exist (safe under StrictMode).
function Get-KrbProp {
    param($InputObject, [Parameter(Mandatory)] [string] $Name, $Default = $null)
    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $Default
    }
    $p = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $p) { return $Default }
    return $p.Value
}

function Test-KrbAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Quotes one argument following the Windows C runtime command-line rules.
function ConvertTo-KrbArgument {
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Value)
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

# Runs a native program, logs its output and throws when the exit code is unexpected.
function Invoke-KrbNative {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string[]] $ArgumentList = @(),
        [int[]] $SuccessExitCodes = @(0),
        [string] $WorkingDirectory,
        [switch] $Quiet,
        [switch] $PassThru
    )
    $argumentLine = (@($ArgumentList | ForEach-Object { ConvertTo-KrbArgument $_ }) -join ' ')
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $argumentLine
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    if (-not $Quiet) { Write-KrbLog "> $FilePath $argumentLine" }
    $process = [System.Diagnostics.Process]::Start($psi)
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $output = @(($stdoutTask.Result + "`n" + $stderrTask.Result) -split "`r?`n" |
            Where-Object { $_.Trim() -and $_ -notmatch '^\s*\[[=\s]*\d+(\.\d+)?%[=\s]*\]\s*$' })
    $code = $process.ExitCode
    $process.Dispose()
    if (-not $Quiet) { foreach ($l in $output) { Write-KrbLog "  $l" } }
    if ($SuccessExitCodes -notcontains $code) {
        $tail = ($output | Select-Object -Last 8) -join ' | '
        throw "$([System.IO.Path]::GetFileName($FilePath)) failed with exit code $code. $tail"
    }
    if ($PassThru) { return [pscustomobject]@{ ExitCode = $code; Output = $output } }
}

# 1 = BIOS (legacy), 2 = UEFI. Works in Windows and WinPE.
function Get-KrbFirmwareType {
    $v = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction SilentlyContinue
    if ($v) { return [int] $v.PEFirmwareType }
    if ($env:firmware_type -eq 'UEFI') { return 2 }
    if ($env:firmware_type -eq 'Legacy') { return 1 }
    return 0
}

function Format-KrbSize {
    param([Parameter(Mandatory)] [double] $Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N1} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

Export-ModuleMember -Function Initialize-KrbLog, Get-KrbLogPath, Set-KrbLogSink, Write-KrbLog, Read-KrbJson, Write-KrbJson,
    Get-KrbProp, Test-KrbAdmin, ConvertTo-KrbArgument, Invoke-KrbNative, Get-KrbFirmwareType, Format-KrbSize
