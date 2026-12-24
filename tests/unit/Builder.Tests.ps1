BeforeDiscovery {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\common\KrbCommon.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\builder\KrbBuild.psm1') -Force -DisableNameChecking
    $script:SourceConfig = (Get-Content -LiteralPath (Join-Path $script:Repo 'config\build.json') -Raw | ConvertFrom-Json).source

    function New-FakeImage {
        param([int] $Index, [string] $Edition, [string] $Version = '10.0.19041.3803', [int] $Architecture = 9)
        return [pscustomobject]@{ Index = $Index; Name = "Windows 10 $Edition"; EditionId = $Edition; Version = $Version; Architecture = $Architecture; Languages = @('en-US') }
    }
    $script:Images = @((New-FakeImage 1 'Core'), (New-FakeImage 2 'Professional'), (New-FakeImage 3 'ProfessionalN'))
}

Describe 'Edition selection' {
    It 'finds Windows 10 Pro and accepts it after confirmation' {
        (Select-KrbImage -Images $script:Images -SourceConfig $script:SourceConfig -Prompt { param($message) '2' }).Index | Should -Be 2
    }

    It 'does not continue without confirmation' {
        { Select-KrbImage -Images $script:Images -SourceConfig $script:SourceConfig } | Should -Throw '*-ImageIndex 2*'
        { Select-KrbImage -Images $script:Images -SourceConfig $script:SourceConfig -Prompt { '1' } } | Should -Throw '*not confirmed*'
    }

    It 'refuses an index that is not Pro' {
        { Select-KrbImage -Images $script:Images -SourceConfig $script:SourceConfig -ImageIndex 1 } | Should -Throw '*not Windows 10 Pro*'
        { Select-KrbImage -Images $script:Images -SourceConfig $script:SourceConfig -ImageIndex 9 } | Should -Throw '*no image index 9*'
    }

    It 'refuses 32-bit images and other Windows versions' {
        $x86 = @(New-FakeImage 1 'Professional' '10.0.19041.3803' 0)
        { Select-KrbImage -Images $x86 -SourceConfig $script:SourceConfig -Yes } | Should -Throw '*64-bit*'
        $old = @(New-FakeImage 1 'Professional' '10.0.17763.1')
        { Select-KrbImage -Images $old -SourceConfig $script:SourceConfig -Yes } | Should -Throw '*22H2*'
    }
}

Describe 'Source media' {
    It 'accepts complete installation media and names what is missing' {
        $root = Join-Path $TestDrive 'media'
        foreach ($file in 'sources\boot.wim', 'sources\install.esd', 'setup.exe', 'boot\etfsboot.com', 'efi\microsoft\boot\efisys.bin', 'efi\boot\bootx64.efi') {
            New-Item -ItemType File -Force -Path (Join-Path $root $file) | Out-Null
        }
        (Get-KrbSourceLayout -Root $root).InstallImage | Should -BeLike '*install.esd'
        Remove-Item -LiteralPath (Join-Path $root 'efi\boot\bootx64.efi')
        { Get-KrbSourceLayout -Root $root } | Should -Throw '*bootx64.efi*'
    }

    It 'refuses a source file that is not an ISO' {
        $file = Join-Path $TestDrive 'windows.txt'
        Set-Content -LiteralPath $file -Value 'x'
        { Mount-KrbSource -Path $file } | Should -Throw '*ISO*'
    }

    It 'explains how to get the ADK when it is missing' {
        { Get-KrbAdk -AdkRoot (Join-Path $TestDrive 'no-adk') } | Should -Throw '*BUILD-GUIDE*'
    }

    It 'refuses a work folder with files it did not create' -Skip:(-not $isAdmin) {
        $work = Join-Path $TestDrive 'work'
        New-Item -ItemType File -Force -Path (Join-Path $work 'important.docx') | Out-Null
        { Initialize-KrbWorkDirectory -Path $work } | Should -Throw '*not created by KRB*'
        Join-Path $work 'important.docx' | Should -Exist
    }
}

Describe 'Build outputs' {
    It 'writes a SHA-256 file next to the ISO' {
        $iso = Join-Path $TestDrive 'out.iso'
        Set-Content -LiteralPath $iso -Value 'test'
        $hash = Write-KrbChecksum -Path $iso
        $hash | Should -Be (Get-FileHash -LiteralPath $iso -Algorithm SHA256).Hash
        (Get-Content -LiteralPath "$iso.sha256") | Should -Be "$hash  out.iso"
    }

    It 'converts images to 24-bit bitmaps of the requested size' {
        Add-Type -AssemblyName System.Drawing
        $bmp = Join-Path $TestDrive 'setup.bmp'
        Convert-KrbImageToBmp -Source (Join-Path $script:Repo 'assets\wallpapers\krb-setup-background-1024x768.jpg') -Destination $bmp -Width 1024 -Height 768
        $image = [System.Drawing.Image]::FromFile($bmp)
        try {
            $image.Width | Should -Be 1024
            $image.Height | Should -Be 768
            $image.PixelFormat | Should -Be 'Format24bppRgb'
        } finally { $image.Dispose() }
    }

    It 'generates the Windows PE installer folder with everything it loads' {
        $krb = Join-Path $TestDrive 'winpe\krb'
        Copy-KrbWinPePayload -Destination $krb
        foreach ($file in 'installer\Start-KrbInstaller.ps1', 'installer\KrbInstall.Core.psm1', 'installer\KrbCommon.psm1', 'installer\KrbSplash.cs', 'installer\start-installer.cmd', 'config\strings.json', 'config\profile.json',
            'assets\branding\krb-mark-256.png', 'assets\branding\krb-logo-source.jpg', 'assets\fonts\Poppins-Regular.ttf', 'assets\splash\Montserrat-Regular.ttf', 'assets\installer-font\NotoSansDevanagari-Regular.ttf') {
            Join-Path $krb $file | Should -Exist
        }
    }
}

Describe 'Guide pages' {
    BeforeAll { Import-Module (Join-Path $script:Repo 'src\builder\KrbGuides.psm1') -Force -DisableNameChecking }

    It 'turns lists, continuation lines and code blocks into HTML' {
        $markdown = @(
            '# Title', '', '1. One <x> `a|b`', '   - nested', '   still item one', '2. Two', '', 'Type:', '', '    krb status', '    krb apply', '', 'See KNOWN-ISSUES.md.'
        ) -join "`n"
        $html = ConvertTo-KrbGuideHtml -Markdown $markdown
        $html | Should -Match '<title>Title</title>'
        $html | Should -Match '<ol><li>One &lt;x&gt; <code>a\|b</code><ul><li>nested</li></ul>\s*<br>still item one</li><li>Two</li></ol>'
        $html | Should -Match '<pre><code>krb status\nkrb apply</code></pre>'
        $html | Should -Match '<a href="KNOWN-ISSUES\.html">KNOWN-ISSUES\.html</a>'
        # Nepali digits number lists too.
        $devanagari = [string] [char] 0x0969
        ConvertTo-KrbGuideHtml -Markdown "$devanagari. Three" -Language ne | Should -Match '<ol start="3"><li>Three</li></ol>'
    }
}

Describe 'Installed layout' {
    BeforeAll {
        $script:Payload = Join-Path $TestDrive 'Program Files\KRB'
        Copy-KrbPayload -Destination $script:Payload -Version '9.9.9'
    }

    It 'contains the runtime, configuration, assets and documents' {
        foreach ($file in 'runtime\krb.ps1', 'runtime\krb.cmd', 'runtime\KrbCommon.psm1', 'runtime\KrbNepaliDate.psm1', 'runtime\ControlCenter.ps1',
            'runtime\Invoke-KrbSpecialize.ps1', 'config\tweaks.json', 'config\nepali-calendar.json', 'assets\branding\oemlogo.bmp',
            'assets\wallpapers\krb-liquid-glass-1920x1080.jpg', 'assets\branding\krb-mark-256.png', 'assets\branding\krb-mark-128.png', 'assets\icons\this-pc.ico', 'assets\sounds\krb-chime.wav',
            'docs\USER-GUIDE.md', 'docs\USER-GUIDE.ne.md', 'docs\KNOWN-ISSUES.md', 'docs\RELEASE-NOTES.md', 'docs\THIRD-PARTY-NOTICES.md', 'assets\fonts\OFL.txt', 'version.json',
            'docs\USER-GUIDE.html', 'docs\USER-GUIDE.ne.html', 'docs\KNOWN-ISSUES.html', 'assets\icons\guide.ico', 'assets\icons\guide-nepali.ico') {
            Join-Path $script:Payload $file | Should -Exist
        }
    }

    It 'makes the guides readable pages that link to each other' {
        $english = Get-Content -LiteralPath (Join-Path $script:Payload 'docs\USER-GUIDE.html') -Raw -Encoding UTF8
        $nepali = Get-Content -LiteralPath (Join-Path $script:Payload 'docs\USER-GUIDE.ne.html') -Raw -Encoding UTF8
        $english | Should -Match '<h1>KRB-W10-PE user guide</h1>'
        $english | Should -Match 'href="USER-GUIDE\.ne\.html"'
        $english | Should -Match '<code>krb rollback</code>'
        $english | Should -Not -Match '(?m)^#'
        $nepali | Should -Match '<html lang="ne">'
        $nepali | Should -Match ([string] [char] 0x0928)   # Devanagari survives
    }

    It 'runs "krb status" from the installed location' {
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Payload 'runtime\krb.ps1') status
        $LASTEXITCODE | Should -Be 0
        ($output -join "`n") | Should -Match 'appearance\.wallpaper'
    }
}
