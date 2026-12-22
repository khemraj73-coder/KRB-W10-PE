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
    It 'renders every installer page from the Windows PE folder layout' {
        $folder = Join-Path $script:Output 'installer'
        & $script:PowerShell -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $script:WinPe 'installer\Start-KrbInstaller.ps1') -Preview -RenderTo $folder
        $LASTEXITCODE | Should -Be 0
        @(Get-ChildItem -Path $folder -Filter *.png).Count | Should -Be 12
    }

    It 'renders every installer page at 800x600, the smallest screen it must fit' {
        $folder = Join-Path $script:Output 'installer-800x600'
        & $script:PowerShell -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $script:WinPe 'installer\Start-KrbInstaller.ps1') -Preview -PreviewSize 800x600 -RenderTo $folder
        $LASTEXITCODE | Should -Be 0
        @(Get-ChildItem -Path $folder -Filter *.png).Count | Should -Be 12
    }

    It 'renders every Control Center page from the installed layout' {
        $folder = Join-Path $script:Output 'control-center'
        & $script:PowerShell -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $script:Install 'runtime\ControlCenter.ps1') -RenderTo $folder
        $LASTEXITCODE | Should -Be 0
        @(Get-ChildItem -Path $folder -Filter *.png).Count | Should -Be 6
    }
}
