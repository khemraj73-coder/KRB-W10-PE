<#
.SYNOPSIS
    VM test only: assembles Windows 10 22H2 installation media from Microsoft's own download server.
.DESCRIPTION
    Reads the catalog that Microsoft's Media Creation Tool uses, downloads the newest 19045 x64
    consumer ESD (verified against the catalog's SHA-1) and unpacks it into a media folder with
    sources\boot.wim and sources\install.wim (Windows 10 Pro). The files stay on this machine; the
    CI workflow never uploads or caches them.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $MediaDirectory,
    [Parameter(Mandatory)] [string] $WorkDirectory,
    [ValidatePattern('^[a-z]{2}-[a-z]{2}$')] [string] $Language = 'en-us'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version 2.0

function Save-Download {
    param([string] $Uri, [string] $Path)
    & "$env:SystemRoot\System32\curl.exe" -sSL --fail --retry 5 --retry-delay 10 -o $Path $Uri
    if ($LASTEXITCODE -ne 0) { throw "Download failed (curl $LASTEXITCODE): $Uri" }
}

New-Item -ItemType Directory -Force -Path $MediaDirectory, $WorkDirectory | Out-Null

$cab = Join-Path $WorkDirectory 'products.cab'
Save-Download 'https://go.microsoft.com/fwlink/?LinkId=841361' $cab
$extracted = Join-Path $WorkDirectory 'catalog'
New-Item -ItemType Directory -Force -Path $extracted | Out-Null
& "$env:SystemRoot\System32\expand.exe" $cab '-F:*' $extracted | Out-Null
$file = Get-ChildItem -LiteralPath $extracted -Recurse -File | Select-Object -First 1
if (-not $file) { throw 'The media catalog could not be unpacked.' }
[xml] $catalog = Get-Content -LiteralPath $file.FullName -Raw

$pattern = "19045*CLIENTCONSUMER_RET_x64FRE_$Language.esd"
$entry = @($catalog.MCT.Catalogs.Catalog.PublishedMedia.Files.File | Where-Object { $_.FileName -like $pattern }) |
    Sort-Object FileName | Select-Object -Last 1
if (-not $entry) { throw "The catalog has no file matching $pattern." }
Write-Host "Source: $($entry.FileName) ($([math]::Round([long]$entry.Size / 1GB, 2)) GB)"

$esd = Join-Path $WorkDirectory 'windows.esd'
Save-Download $entry.FilePath $esd
if ((Get-FileHash -LiteralPath $esd -Algorithm SHA1).Hash -ne $entry.Sha1) { throw 'The download does not match the catalog SHA-1.' }

# ESD layout: 1 = setup media files, 2 = Windows PE, 3 = Windows Setup, 4 and up = editions.
Write-Host 'Unpacking the media files'
Expand-WindowsImage -ImagePath $esd -Index 1 -ApplyPath $MediaDirectory | Out-Null
$sources = Join-Path $MediaDirectory 'sources'
Write-Host 'Creating boot.wim'
Export-WindowsImage -SourceImagePath $esd -SourceIndex 2 -DestinationImagePath (Join-Path $sources 'boot.wim') -CompressionType max | Out-Null
Export-WindowsImage -SourceImagePath $esd -SourceIndex 3 -DestinationImagePath (Join-Path $sources 'boot.wim') -CompressionType max -Setbootable | Out-Null
$pro = @(Get-WindowsImage -ImagePath $esd | Where-Object { $_.ImageName -eq 'Windows 10 Pro' }) | Select-Object -First 1
if (-not $pro) { throw 'The download has no Windows 10 Pro image.' }
Write-Host "Creating install.wim from index $($pro.ImageIndex)"
Export-WindowsImage -SourceImagePath $esd -SourceIndex $pro.ImageIndex -DestinationImagePath (Join-Path $sources 'install.wim') -CompressionType fast | Out-Null
Remove-Item -LiteralPath $esd -Force
Write-Host "Media ready: $MediaDirectory"
