[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path $_ -PathType Container })]
    [string]$SourceMedia,

    [Parameter(Mandatory = $true)]
    [ValidateRange(1, 999)]
    [int]$ImageIndex,

    [Parameter(Mandatory = $true)]
    [string]$OutputIso,

    [string]$WorkDirectory = (Join-Path $env:TEMP 'KRB-W10-PE-Build')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-RequiredTool {
    param([Parameter(Mandatory = $true)][string]$Name)
    $tool = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $tool) { throw "Required tool '$Name' not found. Install Windows ADK Deployment Tools." }
    return $tool.Source
}

$dism = Get-RequiredTool -Name 'dism.exe'
$robocopy = Get-RequiredTool -Name 'robocopy.exe'
$oscdimg = Get-RequiredTool -Name 'oscdimg.exe'

$source = (Resolve-Path -LiteralPath $SourceMedia).Path
$wimPath = Join-Path $source 'sources\install.wim'
$esdPath = Join-Path $source 'sources\install.esd'
$imagePath = if (Test-Path -LiteralPath $wimPath) { $wimPath } elseif (Test-Path -LiteralPath $esdPath) { $esdPath } else { throw 'Source media must contain sources\install.wim or sources\install.esd.' }

Write-Host 'Available Windows image editions:'
& $dism /Get-WimInfo "/WimFile:$imagePath"
if ($LASTEXITCODE -ne 0) { throw 'DISM could not inspect the installation image.' }

$confirm = Read-Host "Confirm that image index $ImageIndex is Windows 10 Pro by typing the index"
if ($confirm -ne [string]$ImageIndex) { throw 'Edition confirmation did not match. Build cancelled.' }

if (Test-Path -LiteralPath $WorkDirectory) { Remove-Item -LiteralPath $WorkDirectory -Recurse -Force }
$mediaOut = Join-Path $WorkDirectory 'media'
New-Item -ItemType Directory -Path $mediaOut -Force | Out-Null

& $robocopy $source $mediaOut /E /COPY:DAT /R:2 /W:2 /NFL /NDL /NP
if ($LASTEXITCODE -ge 8) { throw "Robocopy failed with exit code $LASTEXITCODE." }

$bootEtfs = Join-Path $mediaOut 'boot\etfsboot.com'
$efiImage = Join-Path $mediaOut 'efi\microsoft\boot\efisys.bin'
if (-not (Test-Path -LiteralPath $bootEtfs) -or -not (Test-Path -LiteralPath $efiImage)) {
    throw 'Required BIOS/UEFI boot files are missing from source media.'
}

$null = & $dism /Get-WimInfo "/WimFile:$imagePath" "/Index:$ImageIndex"
if ($LASTEXITCODE -ne 0) { throw 'Selected image index validation failed.' }

$outFolder = Split-Path -Parent $OutputIso
if ($outFolder -and -not (Test-Path -LiteralPath $outFolder)) {
    New-Item -ItemType Directory -Path $outFolder -Force | Out-Null
}

$bootData = '-bootdata:2#p0,e,b' + $bootEtfs + '#pEF,e,b' + $efiImage
& $oscdimg -m -o -u2 -udfver102 $bootData $mediaOut $OutputIso
if ($LASTEXITCODE -ne 0) { throw "oscdimg failed with exit code $LASTEXITCODE." }

$hash = Get-FileHash -LiteralPath $OutputIso -Algorithm SHA256
$manifest = [pscustomobject]@{
    Project = 'KRB-W10-PE'
    BuiltAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    SourceMediaPath = $source
    ImageFile = Split-Path -Leaf $imagePath
    SelectedImageIndex = $ImageIndex
    OutputIso = (Resolve-Path -LiteralPath $OutputIso).Path
    Sha256 = $hash.Hash
    BuildNote = 'Baseline copy of supplied installation media. No custom WinPE installer injection or component servicing is performed by this script.'
}
$manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath ($OutputIso + '.manifest.json') -Encoding UTF8
Write-Host "ISO created: $OutputIso"
Write-Host "SHA256: $($hash.Hash)"
