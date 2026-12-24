# KRB-W10-PE build system: validates official Windows 10 22H2 media, services the Pro image and the
# Windows Setup boot image, and writes a BIOS + UEFI bootable ISO.
# Requires Windows, administrator rights, DISM and the Windows ADK 2004 with the WinPE add-on.

Set-StrictMode -Version 2.0
# Module functions do not inherit the caller's preference variables.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $script:RepoRoot 'src\common\KrbCommon.psm1') -DisableNameChecking
Import-Module (Join-Path $script:RepoRoot 'src\installer\KrbInstall.Core.psm1') -DisableNameChecking
Import-Module (Join-Path $script:RepoRoot 'src\builder\KrbGuides.psm1') -DisableNameChecking

$script:HiveName = 'KRB_OFFLINE'

function Get-KrbRepoRoot { return $script:RepoRoot }

# ------------------------------------------------------------------------------------------------ host

function Get-KrbAdk {
    param([string] $AdkRoot)
    if (-not $AdkRoot) {
        foreach ($key in 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots', 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots') {
            $value = Get-ItemProperty -Path $key -Name KitsRoot10 -ErrorAction SilentlyContinue
            if ($value) { $AdkRoot = Join-Path $value.KitsRoot10 'Assessment and Deployment Kit'; break }
        }
    }
    $help = 'Install the Windows ADK for Windows 10, version 2004 (Deployment Tools) and its Windows PE add-on. See docs\BUILD-GUIDE.md.'
    if (-not $AdkRoot -or -not (Test-Path -LiteralPath $AdkRoot)) { throw "Windows ADK not found. $help" }
    $adk = [pscustomobject]@{
        Root    = $AdkRoot
        Oscdimg = Join-Path $AdkRoot 'Deployment Tools\amd64\Oscdimg\oscdimg.exe'
        OcPath  = Join-Path $AdkRoot 'Windows Preinstallation Environment\amd64\WinPE_OCs'
        WinPe   = Join-Path $AdkRoot 'Windows Preinstallation Environment\amd64\en-us\winpe.wim'
    }
    if (-not (Test-Path -LiteralPath $adk.Oscdimg)) { throw "oscdimg.exe not found. $help" }
    if (-not (Test-Path -LiteralPath $adk.OcPath)) { throw "Windows PE add-on not found. $help" }
    return $adk
}

function Test-KrbAdkWinPeVersion {
    param([Parameter(Mandatory)] $Adk)
    $image = Get-WindowsImage -ImagePath $Adk.WinPe -Index 1
    if ($image.Version -notmatch '^10\.0\.1904') {
        throw "The installed Windows PE add-on is version $($image.Version). Windows 10 22H2 media needs the version 2004 (10.0.19041) add-on."
    }
    return $image.Version
}

# ------------------------------------------------------------------------------------------ work folder

# Creates an empty work folder. Only folders that KRB created earlier are ever emptied.
function Initialize-KrbWorkDirectory {
    param([Parameter(Mandatory)] [string] $Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.TrimEnd('\') -match '^[A-Za-z]:$') { throw 'The work folder cannot be a drive root.' }
    $marker = Join-Path $full '.krb-work'
    Clear-KrbStaleState -WorkDirectory $full
    if (Test-Path -LiteralPath $full) {
        $children = @(Get-ChildItem -LiteralPath $full -Force)
        if ($children.Count -and -not (Test-Path -LiteralPath $marker)) {
            throw "The work folder '$full' is not empty and was not created by KRB. Choose another folder."
        }
        foreach ($child in $children) { Remove-Item -LiteralPath $child.FullName -Recurse -Force }
    } else {
        New-Item -ItemType Directory -Force -Path $full | Out-Null
    }
    Set-Content -LiteralPath $marker -Value 'KRB-W10-PE build work folder. Safe to delete when no build is running.' -Encoding ASCII
    return $full
}

function Dismount-KrbOfflineHive {
    if (Test-Path -LiteralPath "HKLM:\$($script:HiveName)") {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        Invoke-KrbNative -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList @('unload', "HKLM\$($script:HiveName)") -Quiet
    }
}

# Removes leftovers of an interrupted build: loaded hives and mounted images below the work folder.
function Clear-KrbStaleState {
    param([Parameter(Mandatory)] [string] $WorkDirectory)
    try { Dismount-KrbOfflineHive } catch { Write-KrbLog $_.Exception.Message 'WARN' }
    $mounted = @(Get-WindowsImage -Mounted -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$WorkDirectory*" })
    foreach ($m in $mounted) {
        Write-KrbLog "Discarding an image left mounted by an earlier build: $($m.Path)" 'WARN'
        try { Dismount-WindowsImage -Path $m.Path -Discard | Out-Null }
        catch { Write-KrbLog "Dismount failed: $($_.Exception.Message)" 'WARN' }
    }
    if ($mounted.Count) { Clear-WindowsCorruptMountPoint | Out-Null }
}

# --------------------------------------------------------------------------------------------- source

# Accepts an .iso file or a folder/drive that contains extracted installation media.
function Mount-KrbSource {
    param([Parameter(Mandatory)] [string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Source not found: $Path" }
    $item = Get-Item -LiteralPath $Path
    if ($item.PSIsContainer) { return [pscustomobject]@{ Root = $item.FullName; IsoPath = $null } }
    if ($item.Extension -ne '.iso') { throw 'The source must be a Windows 10 ISO file or an extracted media folder.' }
    $image = Mount-DiskImage -ImagePath $item.FullName -PassThru
    $letter = $null
    for ($i = 0; $i -lt 30 -and -not $letter; $i++) {
        $volume = $image | Get-Volume -ErrorAction SilentlyContinue
        if ($volume) { $letter = $volume.DriveLetter }
        if (-not $letter) { Start-Sleep -Milliseconds 500 }
    }
    if (-not $letter) { Dismount-DiskImage -ImagePath $item.FullName | Out-Null; throw 'The ISO was mounted but got no drive letter.' }
    return [pscustomobject]@{ Root = "${letter}:\"; IsoPath = $item.FullName }
}

function Dismount-KrbSource {
    param($Source)
    if ($Source -and $Source.IsoPath) { Dismount-DiskImage -ImagePath $Source.IsoPath | Out-Null }
}

function Get-KrbSourceLayout {
    param([Parameter(Mandatory)] [string] $Root)
    $required = 'sources\boot.wim', 'setup.exe', 'boot\etfsboot.com', 'efi\microsoft\boot\efisys.bin', 'efi\boot\bootx64.efi'
    $missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Root $_)) })
    if ($missing.Count) { throw "This is not Windows 10 x64 installation media; missing: $($missing -join ', ')" }
    foreach ($name in 'install.wim', 'install.esd', 'install.swm') {
        $path = Join-Path $Root "sources\$name"
        if (Test-Path -LiteralPath $path) { return [pscustomobject]@{ InstallImage = $path; BootImage = (Join-Path $Root 'sources\boot.wim'); Split = ($name -eq 'install.swm') } }
    }
    throw 'The media has no sources\install.wim, install.esd or install.swm.'
}

function Get-KrbImageList {
    param([Parameter(Mandatory)] [string] $ImagePath)
    foreach ($entry in @(Get-WindowsImage -ImagePath $ImagePath)) {
        $d = Get-WindowsImage -ImagePath $ImagePath -Index $entry.ImageIndex
        [pscustomobject]@{ Index = [int] $entry.ImageIndex; Name = [string] $entry.ImageName; EditionId = [string] $d.EditionId; Version = [string] $d.Version; Architecture = [int] $d.Architecture; Languages = @($d.Languages) }
    }
}

# Picks the Windows 10 Pro image. An explicit index must be Pro; otherwise the user confirms it.
function Select-KrbImage {
    param(
        [Parameter(Mandatory)] [object[]] $Images,
        [Parameter(Mandatory)] $SourceConfig,
        [Nullable[int]] $ImageIndex,
        [switch] $Yes,
        [scriptblock] $Prompt
    )
    $list = ($Images | ForEach-Object { '  [{0}] {1} ({2}, {3})' -f $_.Index, $_.Name, $_.EditionId, $_.Version }) -join "`n"
    if ($null -ne $ImageIndex) {
        $image = @($Images | Where-Object { $_.Index -eq $ImageIndex }) | Select-Object -First 1
        if (-not $image) { throw "There is no image index $ImageIndex.`n$list" }
        if ($image.EditionId -ne $SourceConfig.editionId) { throw "Image index $ImageIndex is '$($image.Name)', not $($SourceConfig.editionName).`n$list" }
    } else {
        $image = @($Images | Where-Object { $_.EditionId -eq $SourceConfig.editionId }) | Select-Object -First 1
        if (-not $image) { throw "The media has no $($SourceConfig.editionName) image.`n$list" }
    }
    if ($image.Architecture -ne $SourceConfig.architecture) { throw "Image $($image.Index) is not 64-bit (x64)." }
    $build = [int] ($image.Version.Split('.')[2])
    if (@($SourceConfig.builds) -notcontains $build) { throw "Image $($image.Index) is Windows version $($image.Version). Windows 10 22H2 media is required." }
    if ($null -eq $ImageIndex -and -not $Yes) {
        if (-not $Prompt) { throw "Confirm the edition: run again with -ImageIndex $($image.Index) (or -Yes).`n$list" }
        $answer = & $Prompt "Found $($image.Name) at index $($image.Index). Type $($image.Index) to confirm"
        if ([string] $answer -ne [string] $image.Index) { throw 'Edition not confirmed; build cancelled.' }
    }
    return $image
}

# --------------------------------------------------------------------------------------------- helpers

function Copy-KrbMedia {
    param([string] $SourceRoot, [string] $Destination)
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $source = $SourceRoot.TrimEnd('\')
    if ($source -match '^[A-Za-z]:$') { $source += '\' }
    Invoke-KrbNative -FilePath "$env:SystemRoot\System32\robocopy.exe" -ArgumentList @($source, $Destination, '/E', '/COPY:DAT', '/DCOPY:DAT', '/R:2', '/W:2', '/NFL', '/NDL', '/NP', '/XF', 'install.wim', 'install.esd', 'install*.swm') -SuccessExitCodes @(0, 1, 2, 3, 4, 5, 6, 7) -Quiet
    Get-ChildItem -LiteralPath $Destination -Recurse -File -Force | ForEach-Object { if ($_.IsReadOnly) { $_.IsReadOnly = $false } }
}

function Mount-KrbOfflineHive {
    param([Parameter(Mandatory)] [string] $HiveFile)
    Invoke-KrbNative -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList @('load', "HKLM\$($script:HiveName)", $HiveFile) -Quiet
}

function Get-KrbOfflineVersion {
    param([Parameter(Mandatory)] [string] $MountDirectory)
    Mount-KrbOfflineHive (Join-Path $MountDirectory 'Windows\System32\config\SOFTWARE')
    try {
        $cv = Get-ItemProperty -Path "HKLM:\$($script:HiveName)\Microsoft\Windows NT\CurrentVersion"
        return [pscustomobject]@{ EditionId = [string] $cv.EditionID; CurrentBuild = [int] $cv.CurrentBuild; UBR = [int] (Get-KrbProp $cv 'UBR' 0); DisplayVersion = [string] (Get-KrbProp $cv 'DisplayVersion' '') }
    } finally { Dismount-KrbOfflineHive }
}

# Registers TrueType fonts in an offline image (copy plus registry entry).
function Install-KrbOfflineFonts {
    param([string] $MountDirectory, [string] $FontDirectory)
    $fonts = @(Get-ChildItem -LiteralPath $FontDirectory -Filter *.ttf -Recurse)
    if (-not $fonts.Count) { return }
    foreach ($font in $fonts) { Copy-Item -LiteralPath $font.FullName -Destination (Join-Path $MountDirectory "Windows\Fonts\$($font.Name)") -Force }
    Mount-KrbOfflineHive (Join-Path $MountDirectory 'Windows\System32\config\SOFTWARE')
    try {
        $key = "HKLM:\$($script:HiveName)\Microsoft\Windows NT\CurrentVersion\Fonts"
        foreach ($font in $fonts) {
            $name = ($font.BaseName -replace '-Regular$', '' -replace '-', ' ') + ' (TrueType)'
            New-ItemProperty -Path $key -Name $name -Value $font.Name -PropertyType String -Force | Out-Null
        }
    } finally { Dismount-KrbOfflineHive }
}

# Converts an image to a 24-bit bitmap of the given size (Windows Setup backgrounds, OEM logo).
function Convert-KrbImageToBmp {
    param([string] $Source, [string] $Destination, [int] $Width, [int] $Height)
    Add-Type -AssemblyName System.Drawing
    $picture = [System.Drawing.Image]::FromFile($Source)
    try {
        $bitmap = New-Object System.Drawing.Bitmap($Width, $Height, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        # Fill the target, cropping the longer side.
        $scale = [math]::Max($Width / $picture.Width, $Height / $picture.Height)
        $w = [int][math]::Ceiling($picture.Width * $scale); $h = [int][math]::Ceiling($picture.Height * $scale)
        $graphics.DrawImage($picture, [int](($Width - $w) / 2), [int](($Height - $h) / 2), $w, $h)
        $graphics.Dispose()
        $bitmap.Save($Destination, [System.Drawing.Imaging.ImageFormat]::Bmp)
        $bitmap.Dispose()
    } finally { $picture.Dispose() }
}

# Replaces a file inside a mounted image that is owned by TrustedInstaller (images only).
function Set-KrbImageFile {
    param([string] $Path, [string] $Replacement)
    if (-not (Test-Path -LiteralPath $Path)) { Write-KrbLog "Not present, skipped: $Path" 'WARN'; return }
    Invoke-KrbNative -FilePath "$env:SystemRoot\System32\takeown.exe" -ArgumentList @('/F', $Path, '/A') -Quiet
    Invoke-KrbNative -FilePath "$env:SystemRoot\System32\icacls.exe" -ArgumentList @($Path, '/grant', '*S-1-5-32-544:F') -Quiet
    Copy-Item -LiteralPath $Replacement -Destination $Path -Force
}

# ------------------------------------------------------------------------------------------- payload

# Files installed to C:\Program Files\KRB.
function Copy-KrbPayload {
    param([string] $Destination, [string] $Version)
    $repo = $script:RepoRoot
    foreach ($dir in 'runtime', 'config', 'assets', 'docs') { New-Item -ItemType Directory -Force -Path (Join-Path $Destination $dir) | Out-Null }
    Copy-Item -Path (Join-Path $repo 'src\runtime\*') -Destination (Join-Path $Destination 'runtime') -Recurse -Force
    Copy-Item -Path (Join-Path $repo 'src\common\*.psm1') -Destination (Join-Path $Destination 'runtime') -Force
    foreach ($file in 'tweaks.json', 'visual-effects.json', 'protected.json', 'apps.json', 'profile.json', 'strings.json', 'nepali-calendar.json') {
        Copy-Item -LiteralPath (Join-Path $repo "config\$file") -Destination (Join-Path $Destination 'config') -Force
    }
    foreach ($dir in 'wallpapers', 'icons', 'sounds', 'branding', 'fonts') {
        Copy-Item -LiteralPath (Join-Path $repo "assets\$dir") -Destination (Join-Path $Destination 'assets') -Recurse -Force
    }
    foreach ($doc in 'USER-GUIDE.md', 'USER-GUIDE.ne.md', 'KNOWN-ISSUES.md', 'RELEASE-NOTES.md', 'THIRD-PARTY-NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $repo "docs\$doc") -Destination (Join-Path $Destination 'docs') -Force
    }
    ConvertTo-KrbGuidePages -Directory (Join-Path $Destination 'docs')   # readable pages for the browser
    Convert-KrbImageToBmp -Source (Join-Path $repo 'assets\branding\krb-oemlogo.png') -Destination (Join-Path $Destination 'assets\branding\oemlogo.bmp') -Width 120 -Height 120
    Write-KrbJson -Path (Join-Path $Destination 'version.json') -InputObject ([ordered]@{ version = $Version })
}

function Remove-KrbProvisionedApps {
    param([string] $MountDirectory, [object[]] $Apps)
    $provisioned = @(Get-AppxProvisionedPackage -Path $MountDirectory)
    $removed = @()
    foreach ($app in $Apps) {
        $matches_ = @($provisioned | Where-Object { $_.DisplayName -eq $app.name })
        if (-not $matches_.Count) { Write-KrbLog "App not in this image: $($app.name)"; continue }
        foreach ($package in $matches_) {
            Remove-AppxProvisionedPackage -Path $MountDirectory -PackageName $package.PackageName | Out-Null
            $removed += $app.name
            Write-KrbLog "Removed app: $($app.title)"
        }
    }
    return $removed
}

function Update-KrbInstallImage {
    param(
        [string] $ImagePath, [string] $MountDirectory, $Config, [string] $Version,
        [switch] $KeepApps, [string] $DriversPath, [string] $UpdatesPath
    )
    $apps = @((Read-KrbJson (Join-Path $script:RepoRoot 'config\apps.json')).remove)
    $protected = @((Read-KrbJson (Join-Path $script:RepoRoot 'config\protected.json')).appxPackages)
    foreach ($app in $apps) {
        if (@($protected | Where-Object { $app.name -like $_ }).Count) { throw "apps.json names a protected app: $($app.name)" }
    }
    New-Item -ItemType Directory -Force -Path $MountDirectory | Out-Null
    Mount-WindowsImage -ImagePath $ImagePath -Index 1 -Path $MountDirectory | Out-Null
    $save = $false
    try {
        $info = Get-KrbOfflineVersion -MountDirectory $MountDirectory
        Write-KrbLog "Image: edition $($info.EditionId), build $($info.CurrentBuild).$($info.UBR), version $($info.DisplayVersion)"
        if ($info.EditionId -ne $Config.source.editionId -or $info.CurrentBuild -ne $Config.source.requiredCurrentBuild -or $info.DisplayVersion -ne $Config.source.requiredDisplayVersion) {
            throw "The image is not Windows 10 $($Config.source.requiredDisplayVersion) Pro (found $($info.EditionId), build $($info.CurrentBuild), $($info.DisplayVersion))."
        }
        $removed = @()
        if (-not $KeepApps) {
            $removed = @(Remove-KrbProvisionedApps -MountDirectory $MountDirectory -Apps $apps)
        }
        if ($UpdatesPath) {
            foreach ($package in @(Get-ChildItem -LiteralPath $UpdatesPath -Recurse -File | Where-Object { $_.Extension -in '.msu', '.cab' } | Sort-Object Name)) {
                Write-KrbLog "Adding update $($package.Name)"
                Add-WindowsPackage -Path $MountDirectory -PackagePath $package.FullName | Out-Null
            }
        }
        if ($DriversPath) {
            Write-KrbLog "Adding drivers from $DriversPath"
            Add-WindowsDriver -Path $MountDirectory -Driver $DriversPath -Recurse | Out-Null
        }
        Copy-KrbPayload -Destination (Join-Path $MountDirectory 'Program Files\KRB') -Version $Version
        Install-KrbOfflineFonts -MountDirectory $MountDirectory -FontDirectory (Join-Path $script:RepoRoot 'assets\fonts')
        $shell = Join-Path $MountDirectory 'Users\Default\AppData\Local\Microsoft\Windows\Shell'
        New-Item -ItemType Directory -Force -Path $shell | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'assets\layout\LayoutModification.xml') -Destination $shell -Force
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'assets\theme\KRB.theme') -Destination (Join-Path $MountDirectory 'Windows\Resources\Themes') -Force
        $save = $true
        return [pscustomobject]@{ RemovedApps = $removed; CurrentBuild = $info.CurrentBuild; UBR = $info.UBR; DisplayVersion = $info.DisplayVersion }
    } finally {
        if ($save) { Dismount-WindowsImage -Path $MountDirectory -Save | Out-Null }
        else {
            try { Dismount-KrbOfflineHive } catch { Write-KrbLog $_.Exception.Message 'WARN' }
            Dismount-WindowsImage -Path $MountDirectory -Discard | Out-Null
        }
    }
}

# ------------------------------------------------------------------------------------------ boot image

function Get-KrbSetupImageIndex {
    param([string] $BootImage)
    $images = @(Get-WindowsImage -ImagePath $BootImage)
    $setup = @($images | Where-Object { $_.ImageName -match 'Setup' }) | Select-Object -First 1
    if (-not $setup) { $setup = $images[-1] }
    return [int] $setup.ImageIndex
}

# The KRB installer files inside Windows PE (X:\krb).
function Copy-KrbWinPePayload {
    param([string] $Destination)
    $repo = $script:RepoRoot
    foreach ($dir in 'installer', 'config', 'assets\branding', 'assets\fonts', 'assets\splash', 'assets\installer-font') { New-Item -ItemType Directory -Force -Path (Join-Path $Destination $dir) | Out-Null }
    foreach ($file in 'Start-KrbInstaller.ps1', 'KrbInstall.Core.psm1', 'KrbSplash.cs', 'start-installer.cmd') {
        Copy-Item -LiteralPath (Join-Path $repo "src\installer\$file") -Destination (Join-Path $Destination 'installer') -Force
    }
    Copy-Item -LiteralPath (Join-Path $repo 'src\common\KrbCommon.psm1') -Destination (Join-Path $Destination 'installer') -Force
    foreach ($file in 'profile.json', 'strings.json') { Copy-Item -LiteralPath (Join-Path $repo "config\$file") -Destination (Join-Path $Destination 'config') -Force }
    foreach ($file in 'krb-mark-256.png', 'krb-logo-source.jpg') { Copy-Item -LiteralPath (Join-Path $repo "assets\branding\$file") -Destination (Join-Path $Destination 'assets\branding') -Force }
    Copy-Item -Path (Join-Path $repo 'assets\fonts\*') -Destination (Join-Path $Destination 'assets\fonts') -Recurse -Force
    # The opening screen's font; kept apart from the fonts that are installed into Windows.
    Copy-Item -Path (Join-Path $repo 'assets\splash\*') -Destination (Join-Path $Destination 'assets\splash') -Force
    # The installer's UI font (Nepali digits); kept apart from the fonts installed into Windows.
    Copy-Item -Path (Join-Path $repo 'assets\installer-font\*') -Destination (Join-Path $Destination 'assets\installer-font') -Force
}

function Add-KrbWinPeFiles {
    param([string] $MountDirectory, [string] $Workspace)
    $repo = $script:RepoRoot
    Copy-KrbWinPePayload -Destination (Join-Path $MountDirectory 'krb')
    Copy-Item -LiteralPath (Join-Path $repo 'src\installer\winpeshl.ini') -Destination (Join-Path $MountDirectory 'Windows\System32\winpeshl.ini') -Force
    Install-KrbOfflineFonts -MountDirectory $MountDirectory -FontDirectory (Join-Path $repo 'assets\fonts')

    # Backgrounds: replaced image files only; no program files are modified.
    $background = Join-Path $repo 'assets\wallpapers\krb-setup-background-1024x768.jpg'
    $bmp = Join-Path $Workspace 'setup-background.bmp'
    Convert-KrbImageToBmp -Source $background -Destination $bmp -Width 1024 -Height 768
    Set-KrbImageFile -Path (Join-Path $MountDirectory 'Windows\System32\winpe.jpg') -Replacement $background
    Set-KrbImageFile -Path (Join-Path $MountDirectory 'Windows\System32\setup.bmp') -Replacement $bmp
    Set-KrbImageFile -Path (Join-Path $MountDirectory 'sources\background.bmp') -Replacement $bmp
}

function Update-KrbBootImage {
    param([string] $BootImage, [string] $MountDirectory, $Config, $Adk, [string] $Workspace, [string] $DriversPath, [string] $UpdatesPath)
    $index = Get-KrbSetupImageIndex -BootImage $BootImage
    New-Item -ItemType Directory -Force -Path $MountDirectory | Out-Null
    Set-ItemProperty -LiteralPath $BootImage -Name IsReadOnly -Value $false
    Mount-WindowsImage -ImagePath $BootImage -Index $index -Path $MountDirectory | Out-Null
    $save = $false
    try {
        foreach ($component in @($Config.winpe.optionalComponents)) {
            Write-KrbLog "Adding Windows PE component $component"
            Add-WindowsPackage -Path $MountDirectory -PackagePath (Join-Path $Adk.OcPath "$component.cab") | Out-Null
            $language = Join-Path $Adk.OcPath ('{0}\{1}_{0}.cab' -f $Config.winpe.language, $component)
            if (Test-Path -LiteralPath $language) { Add-WindowsPackage -Path $MountDirectory -PackagePath $language | Out-Null }
        }
        Invoke-KrbNative -FilePath "$env:SystemRoot\System32\dism.exe" -ArgumentList @("/Image:$MountDirectory", "/Set-ScratchSpace:$($Config.winpe.scratchSpaceMB)") -Quiet
        if ($UpdatesPath) {
            foreach ($package in @(Get-ChildItem -LiteralPath $UpdatesPath -Recurse -File | Where-Object { $_.Extension -in '.msu', '.cab' } | Sort-Object Name)) {
                Write-KrbLog "Adding update to Windows PE: $($package.Name)"
                Add-WindowsPackage -Path $MountDirectory -PackagePath $package.FullName | Out-Null
            }
        }
        if ($DriversPath) { Add-WindowsDriver -Path $MountDirectory -Driver $DriversPath -Recurse | Out-Null }
        Add-KrbWinPeFiles -MountDirectory $MountDirectory -Workspace $Workspace
        $save = $true
    } finally {
        if ($save) { Dismount-WindowsImage -Path $MountDirectory -Save | Out-Null }
        else {
            try { Dismount-KrbOfflineHive } catch { Write-KrbLog $_.Exception.Message 'WARN' }
            Dismount-WindowsImage -Path $MountDirectory -Discard | Out-Null
        }
    }
    # Re-export to drop unused data; keep the Setup image as the boot index.
    $compact = Join-Path $Workspace 'boot.wim'
    foreach ($i in @(Get-WindowsImage -ImagePath $BootImage | ForEach-Object ImageIndex)) {
        $export = @{ SourceImagePath = $BootImage; SourceIndex = $i; DestinationImagePath = $compact; CompressionType = 'max' }
        if ($i -eq $index) { $export.Setbootable = $true }
        Export-WindowsImage @export | Out-Null
    }
    Move-Item -LiteralPath $compact -Destination $BootImage -Force
}

# ----------------------------------------------------------------------------------------- media files

function Add-KrbMediaFiles {
    param([string] $MediaDirectory, [string] $TweakProfile, [string] $Workspace)
    # Safe answer file for "Standard Windows Setup": KRB post-install settings only, erases nothing.
    $xml = New-KrbUnattend -TweakProfile $TweakProfile
    [System.IO.File]::WriteAllText((Join-Path $MediaDirectory 'autounattend.xml'), $xml, (New-Object System.Text.UTF8Encoding($false)))
    $ei = "[EditionID]`r`nProfessional`r`n[Channel]`r`nRetail`r`n[VL]`r`n0`r`n"
    [System.IO.File]::WriteAllText((Join-Path $MediaDirectory 'sources\ei.cfg'), $ei, [System.Text.Encoding]::ASCII)
    $bmp = Join-Path $Workspace 'setup-background.bmp'
    $cli = Join-Path $MediaDirectory 'sources\background_cli.bmp'
    if ((Test-Path -LiteralPath $bmp) -and (Test-Path -LiteralPath $cli)) { Copy-Item -LiteralPath $bmp -Destination $cli -Force }
}

# ------------------------------------------------------------------------------------------ ISO output

function New-KrbIsoFile {
    param([string] $MediaDirectory, [string] $OutputIso, [string] $Label, $Adk)
    $partial = "$OutputIso.partial"
    if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
    # Boot entries: BIOS (etfsboot.com) and UEFI (efisys.bin, which keeps the "Press any key" prompt).
    $bootData = '-bootdata:2#p0,e,bboot\etfsboot.com#pEF,e,befi\microsoft\boot\efisys.bin'
    Invoke-KrbNative -FilePath $Adk.Oscdimg -ArgumentList @('-m', '-o', '-u2', '-udfver102', "-l$Label", $bootData, $MediaDirectory, $partial) -WorkingDirectory $MediaDirectory -Quiet
    Move-Item -LiteralPath $partial -Destination $OutputIso -Force
}

function Write-KrbChecksum {
    param([string] $Path)
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    Set-Content -LiteralPath "$Path.sha256" -Value ('{0}  {1}' -f $hash, [System.IO.Path]::GetFileName($Path)) -Encoding ASCII
    return $hash
}

Export-ModuleMember -Function Get-KrbRepoRoot, Get-KrbAdk, Test-KrbAdkWinPeVersion, Initialize-KrbWorkDirectory, Clear-KrbStaleState,
    Mount-KrbSource, Dismount-KrbSource, Get-KrbSourceLayout, Get-KrbImageList, Select-KrbImage, Copy-KrbMedia,
    Get-KrbOfflineVersion, Install-KrbOfflineFonts, Convert-KrbImageToBmp, Copy-KrbPayload, Copy-KrbWinPePayload, Update-KrbInstallImage,
    Update-KrbBootImage, Add-KrbMediaFiles, New-KrbIsoFile, Write-KrbChecksum
