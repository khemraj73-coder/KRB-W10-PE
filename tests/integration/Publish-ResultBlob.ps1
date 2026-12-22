# Posts a zip of the log directory as an unreferenced git blob and prints its SHA as an annotation.
# Used only so that results can be read back through api.github.com. Creates no branch or commit.
param(
    [Parameter(Mandatory)] [string] $Path,
    [string] $Label = 'results'
)
$ErrorActionPreference = 'Stop'
if (-not $env:GH_TOKEN) { Write-Host '::warning::GH_TOKEN not set; skipping result blob'; return }
$zip = Join-Path $env:RUNNER_TEMP ("$Label-" + [guid]::NewGuid().ToString('N') + '.zip')
Compress-Archive -Path (Join-Path $Path '*') -DestinationPath $zip -Force
$size = (Get-Item $zip).Length
if ($size -gt 40MB) { Write-Host "::warning::Result zip is $size bytes; too large to publish"; return }
$body = @{ content = [Convert]::ToBase64String([IO.File]::ReadAllBytes($zip)); encoding = 'base64' } | ConvertTo-Json -Compress
$bodyFile = "$zip.json"
[IO.File]::WriteAllText($bodyFile, $body)
$sha = gh api "repos/$env:GITHUB_REPOSITORY/git/blobs" --method POST --input $bodyFile --jq .sha
Write-Host "::notice title=blob-$Label::$sha"
