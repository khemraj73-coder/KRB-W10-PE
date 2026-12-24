<#
.SYNOPSIS
    Builds the KRB-W10-PE ISO from official Windows 10 22H2 x64 installation media.

.DESCRIPTION
    One command: validates the source, selects and confirms Windows 10 Pro, services the install
    and Windows Setup images, and writes a BIOS + UEFI bootable ISO with a manifest and SHA-256.
    The source media is never modified. Safe to run again after a failure or interruption.
    Requires an elevated Windows PowerShell, DISM, and the Windows ADK 2004 with the WinPE add-on.

.EXAMPLE
    .\scripts\Build-ISO.ps1 -IsoPath C:\ISO\Win10_22H2_English_x64.iso

.EXAMPLE
    .\scripts\Build-ISO.ps1 -IsoPath D:\ -ImageIndex 6 -TweakProfile lite -ExpectedSha256 <hash>
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [Alias('SourceMedia', 'SourceIso')] [string] $IsoPath,
    [int] $ImageIndex,
    [switch] $Yes,
    [Alias('OutputPath')] [string] $OutputIso,
    [string] $WorkDirectory,
    [ValidateSet('standard', 'lite')] [string] $TweakProfile,
    [ValidatePattern('^[0-9A-Fa-f]{64}$')] [string] $ExpectedSha256,
    [string] $DriversPath,
    [string] $UpdatesPath,
    [string] $AdkRoot,
    [ValidateSet('max', 'fast')] [string] $Compression = 'max',
    [switch] $KeepApps,
    [switch] $SplitForFat32,
    [switch] $KeepWorkDirectory,
    [switch] $ValidateOnly
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version 2.0

$repo = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repo 'src\common\KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $repo 'src\builder\KrbBuild.psm1') -DisableNameChecking

$config = Read-KrbJson (Join-Path $repo 'config\build.json')
if (-not $TweakProfile) { $TweakProfile = $config.defaultTweakProfile }
$version = $config.version
if (-not $OutputIso) { $OutputIso = Join-Path $repo ('out\' + $config.iso.fileName.Replace('{version}', $version)) }
$OutputIso = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputIso)
if (-not $WorkDirectory) { $WorkDirectory = Join-Path $repo 'work' }
$WorkDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WorkDirectory)
$outputDirectory = Split-Path -Parent $OutputIso
New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
Initialize-KrbLog -Path (Join-Path $outputDirectory "logs\build-$stamp.log")
# Global, so that the DISM cmdlets called inside modules log next to the build log too.
$dismLog = Join-Path $outputDirectory "logs\dism-$stamp.log"
$savedDefaults = @{}
foreach ($pattern in '*-Windows*:LogPath', '*-Appx*:LogPath') {
    $savedDefaults[$pattern] = $global:PSDefaultParameterValues[$pattern]
    $global:PSDefaultParameterValues[$pattern] = $dismLog
}

Write-KrbLog "KRB-W10-PE $version build started" 'STEP'
if (-not (Test-KrbAdmin)) { throw 'Run this script from an elevated (Run as administrator) Windows PowerShell.' }
foreach ($path in $DriversPath, $UpdatesPath) { if ($path -and -not (Test-Path -LiteralPath $path)) { throw "Folder not found: $path" } }

$adk = Get-KrbAdk -AdkRoot $AdkRoot
$winPeVersion = Test-KrbAdkWinPeVersion -Adk $adk
Write-KrbLog "ADK: $($adk.Root) (WinPE $winPeVersion)"

$workRoot = [System.IO.Path]::GetPathRoot($WorkDirectory)
$free = (New-Object System.IO.DriveInfo($workRoot)).AvailableFreeSpace
if ($free -lt ($config.minimumFreeSpaceGB * 1GB)) { throw "Not enough free space on ${workRoot}: $(Format-KrbSize $free) free, $($config.minimumFreeSpaceGB) GB needed." }

$source = $null
$started = Get-Date
try {
    Write-KrbLog 'Validating the source media' 'STEP'
    $sourceItem = Get-Item -LiteralPath $IsoPath
    $sourceHash = $null
    if (-not $sourceItem.PSIsContainer) {
        $sourceHash = (Get-FileHash -LiteralPath $sourceItem.FullName -Algorithm SHA256).Hash
        Write-KrbLog "Source SHA-256: $sourceHash"
        if ($ExpectedSha256 -and $sourceHash -ne $ExpectedSha256) { throw 'The source ISO does not match -ExpectedSha256.' }
    } elseif ($ExpectedSha256) { throw '-ExpectedSha256 applies to an .iso file.' }

    $source = Mount-KrbSource -Path $IsoPath
    $layout = Get-KrbSourceLayout -Root $source.Root
    $images = @(Get-KrbImageList -ImagePath $layout.InstallImage)
    foreach ($i in $images) { Write-KrbLog ('  [{0}] {1} ({2}, {3})' -f $i.Index, $i.Name, $i.EditionId, $i.Version) }
    $select = @{ Images = $images; SourceConfig = $config.source; Yes = $Yes }
    if ($PSBoundParameters.ContainsKey('ImageIndex')) { $select.ImageIndex = $ImageIndex }
    if ([Environment]::UserInteractive -and -not $env:CI) { $select.Prompt = { param($message) Read-Host $message } }
    $image = Select-KrbImage @select
    Write-KrbLog "Selected index $($image.Index): $($image.Name) $($image.Version)" 'OK'
    if ($ValidateOnly) { Write-KrbLog 'Validation passed (-ValidateOnly).' 'OK'; return }

    $work = Initialize-KrbWorkDirectory -Path $WorkDirectory
    $media = Join-Path $work 'media'
    Write-KrbLog 'Copying media files' 'STEP'
    Copy-KrbMedia -SourceRoot $source.Root -Destination $media

    Write-KrbLog 'Extracting Windows 10 Pro' 'STEP'
    $proImage = Join-Path $work 'install-pro.wim'
    $export = @{ SourceImagePath = $layout.InstallImage; SourceIndex = $image.Index; DestinationImagePath = $proImage; CompressionType = 'fast'; CheckIntegrity = $true }
    if ($layout.Split) { $export.SplitImageFilePattern = (Join-Path $source.Root 'sources\install*.swm') }
    Export-WindowsImage @export | Out-Null
    Dismount-KrbSource -Source $source
    $source = $null

    Write-KrbLog 'Customising Windows 10 Pro' 'STEP'
    $imageResult = Update-KrbInstallImage -ImagePath $proImage -MountDirectory (Join-Path $work 'mount-install') -Config $config -Version $version -KeepApps:$KeepApps -DriversPath $DriversPath -UpdatesPath $UpdatesPath

    Write-KrbLog "Saving install.wim ($Compression compression)" 'STEP'
    $installWim = Join-Path $media 'sources\install.wim'
    Export-WindowsImage -SourceImagePath $proImage -SourceIndex 1 -DestinationImagePath $installWim -CompressionType $Compression -CheckIntegrity | Out-Null
    Remove-Item -LiteralPath $proImage -Force
    $installSize = (Get-Item -LiteralPath $installWim).Length
    if ($installSize -ge 4GB) {
        if ($SplitForFat32) {
            Split-WindowsImage -ImagePath $installWim -SplitImagePath (Join-Path $media 'sources\install.swm') -FileSize 4000 -CheckIntegrity | Out-Null
            Remove-Item -LiteralPath $installWim -Force
            Write-KrbLog 'install.wim split into .swm files for FAT32 USB drives.'
        } else {
            Write-KrbLog "install.wim is $(Format-KrbSize $installSize): write the ISO with a tool that supports files over 4 GB, or rebuild with -SplitForFat32." 'WARN'
        }
    }

    Write-KrbLog 'Customising the Windows Setup boot image' 'STEP'
    Update-KrbBootImage -BootImage (Join-Path $media 'sources\boot.wim') -MountDirectory (Join-Path $work 'mount-boot') -Config $config -Adk $adk -Workspace $work -DriversPath $DriversPath -UpdatesPath $UpdatesPath
    Add-KrbMediaFiles -MediaDirectory $media -TweakProfile $TweakProfile -Workspace $work

    Write-KrbLog 'Writing the ISO (BIOS and UEFI)' 'STEP'
    New-KrbIsoFile -MediaDirectory $media -OutputIso $OutputIso -Label $config.iso.volumeLabel -Adk $adk
    $hash = Write-KrbChecksum -Path $OutputIso

    $commit = $null
    # No stderr redirection: in Windows PowerShell 5.1 that would turn a git message into an error.
    if ((Test-Path -LiteralPath (Join-Path $repo '.git')) -and (Get-Command git -ErrorAction SilentlyContinue)) {
        try { $commit = (& git -C $repo rev-parse HEAD) } catch { Write-KrbLog "Commit not recorded: $($_.Exception.Message)" 'WARN' }
    }
    Write-KrbJson -Path "$OutputIso.manifest.json" -InputObject ([ordered]@{
            product    = 'KRB-W10-PE'
            version    = $version
            commit     = $commit
            builtAtUtc = (Get-Date).ToUniversalTime().ToString('o')
            source     = [ordered]@{ fileName = $sourceItem.Name; sha256 = $sourceHash; imageIndex = $image.Index; editionId = $image.EditionId; imageVersion = $image.Version; currentBuild = "$($imageResult.CurrentBuild).$($imageResult.UBR)"; displayVersion = $imageResult.DisplayVersion }
            options    = [ordered]@{ tweakProfile = $TweakProfile; keepApps = [bool]$KeepApps; compression = $Compression; splitForFat32 = [bool]$SplitForFat32; drivers = [bool]$DriversPath; updates = [bool]$UpdatesPath }
            removedApps = @($imageResult.RemovedApps)
            tools      = [ordered]@{ winPe = $winPeVersion; dism = [string](Get-Item "$env:SystemRoot\System32\dism.exe").VersionInfo.ProductVersion; powershell = [string]$PSVersionTable.PSVersion }
            output     = [ordered]@{ fileName = [System.IO.Path]::GetFileName($OutputIso); sizeBytes = (Get-Item -LiteralPath $OutputIso).Length; sha256 = $hash }
        })
    if (-not $KeepWorkDirectory) { Remove-Item -LiteralPath $work -Recurse -Force }
    Write-KrbLog ('Done in {0:N0} minutes' -f ((Get-Date) - $started).TotalMinutes) 'OK'
    Write-KrbLog "ISO:    $OutputIso" 'OK'
    Write-KrbLog "SHA256: $hash" 'OK'
} catch {
    Write-KrbLog $_.Exception.Message 'ERROR'
    Write-KrbLog $_.ScriptStackTrace 'ERROR'
    Clear-KrbStaleState -WorkDirectory $WorkDirectory
    throw
} finally {
    if ($source) { Dismount-KrbSource -Source $source }
    foreach ($pattern in @($savedDefaults.Keys)) {
        if ($null -eq $savedDefaults[$pattern]) { $global:PSDefaultParameterValues.Remove($pattern) }
        else { $global:PSDefaultParameterValues[$pattern] = $savedDefaults[$pattern] }
    }
}
