#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$SourceDirectory = (Join-Path $PSScriptRoot '..\assets\icons\glass-fluent'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot '..\dist\icons\glass-fluent')
)
$ErrorActionPreference = 'Stop'
$magick = Get-Command magick.exe -ErrorAction SilentlyContinue
if (-not $magick) {
    throw 'ImageMagick was not found. Install ImageMagick for Windows and ensure magick.exe is on PATH. No system settings were changed.'
}
$source = [System.IO.Path]::GetFullPath($SourceDirectory)
$output = [System.IO.Path]::GetFullPath($OutputDirectory)
if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "Icon source directory not found: $source" }
New-Item -ItemType Directory -Path $output -Force | Out-Null
$files = Get-ChildItem -LiteralPath $source -Filter '*.svg' -File | Sort-Object Name
if (-not $files) { throw "No SVG files found in $source" }
foreach ($file in $files) {
    $target = Join-Path $output ($file.BaseName + '.ico')
    & $magick.Source $file.FullName -background none -define 'icon:auto-resize=256,128,64,48,32,16' $target
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $target)) {
        throw "ImageMagick failed to convert $($file.Name)"
    }
    Write-Host "Created $target"
}
Write-Host "Built $($files.Count) Glass Fluent Hybrid icons in $output"
Write-Host 'This script only creates files; it does not modify Windows registry or system files.'
