# Renders every page of the installer and the Control Center with real Windows controls and saves
# screenshots (to $env:KRB_SCREENSHOTS when set) for visual review.

BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\common\KrbCommon.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\builder\KrbBuild.psm1') -Force -DisableNameChecking
    $script:PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $script:Output = $env:KRB_SCREENSHOTS
    if (-not $script:Output) { $script:Output = Join-Path $TestDrive 'screenshots' }
    $script:WinPe = Join-Path $TestDrive 'winpe\krb'
    Copy-KrbWinPePayload -Destination $script:WinPe
    $script:Install = Join-Path $TestDrive 'Program Files\KRB'
    Copy-KrbPayload -Destination $script:Install -Version '1.0.0'
}

Describe 'Screens' {
    # 800x600 is the smallest screen the installer must fit; the others are common laptop and desktop sizes.
    It 'renders every installer page from the Windows PE folder layout at <Size>' -ForEach @(
        @{ Size = '1024x768'; Name = 'installer' }
        @{ Size = '800x600'; Name = 'installer-800x600' }
        @{ Size = '1366x768'; Name = 'installer-1366x768' }
        @{ Size = '1920x1080'; Name = 'installer-1920x1080' }
    ) {
        $folder = Join-Path $script:Output $Name
        & $script:PowerShell -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $script:WinPe 'installer\Start-KrbInstaller.ps1') -Preview -PreviewSize $Size -RenderTo $folder
        $LASTEXITCODE | Should -Be 0
        $pages = @(Get-ChildItem -Path $folder -Filter *.png)
        $pages.Count | Should -Be 12
        Add-Type -AssemblyName System.Drawing
        $first = [System.Drawing.Image]::FromFile($pages[0].FullName)
        try { "$($first.Width)x$($first.Height)" | Should -Be $Size } finally { $first.Dispose() }
    }

    It 'renders every Control Center page from the installed layout' {
        $folder = Join-Path $script:Output 'control-center'
        & $script:PowerShell -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $script:Install 'runtime\ControlCenter.ps1') -RenderTo $folder
        $LASTEXITCODE | Should -Be 0
        @(Get-ChildItem -Path $folder -Filter *.png).Count | Should -Be 6
    }
}
