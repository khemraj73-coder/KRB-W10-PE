BeforeDiscovery {
    $configs = 'tweaks', 'visual-effects', 'protected', 'apps', 'build', 'strings', 'nepali-calendar' | ForEach-Object { @{ Name = $_ } }
}

BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $script:ConfigDir = Join-Path $script:Repo 'config'
    Import-Module (Join-Path $script:Repo 'src\common\KrbCommon.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\runtime\KrbTweaks.psm1') -Force -DisableNameChecking
    $script:Catalog = Get-KrbCatalog -ConfigDirectory $script:ConfigDir
    function Read-Utf8 { param([string] $Path) return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8) }
}

Describe 'Configuration files' {
    It '<Name>.json is valid JSON' -ForEach $configs {
        { Read-Utf8 (Join-Path $script:ConfigDir "$Name.json") | ConvertFrom-Json } | Should -Not -Throw
    }

    It '<Name>.json matches its schema' -ForEach $configs -Skip:($PSVersionTable.PSVersion.Major -lt 7) {
        $json = Read-Utf8 (Join-Path $script:ConfigDir "$Name.json")
        Test-Json -Json $json -SchemaFile (Join-Path $script:ConfigDir "schema\$Name.schema.json") | Should -BeTrue
    }

    It 'has every interface text in both English and Nepali' {
        $strings = Read-Utf8 (Join-Path $script:ConfigDir 'strings.json') | ConvertFrom-Json
        $english = @($strings.en.PSObject.Properties | ForEach-Object Name | Sort-Object)
        @($strings.ne.PSObject.Properties | ForEach-Object Name | Sort-Object) | Should -Be $english
    }

    It 'keeps the project safety settings' {
        $settings = Read-Utf8 (Join-Path $script:ConfigDir 'profile.json') | ConvertFrom-Json
        $settings.safety.preserveDefender | Should -BeTrue
        $settings.safety.preserveFirewall | Should -BeTrue
        $settings.safety.preserveWindowsUpdate | Should -BeTrue
    }
}

Describe 'Tweak catalog' {
    It 'has unique ids' {
        $ids = @($script:Catalog.Tweaks | ForEach-Object id)
        @($ids | Sort-Object -Unique).Count | Should -Be $ids.Count
    }

    It 'never touches a protected item, with any effects preset' {
        $problems = foreach ($tweak in $script:Catalog.Tweaks) {
            foreach ($preset in 'Glass', 'Lite', 'Windows') {
                foreach ($op in @(Expand-KrbOperations -Tweak $tweak -Catalog $script:Catalog -Preset $preset)) {
                    $reason = Test-KrbOperationAllowed -Operation $op -Protected $script:Catalog.Protected
                    if ($reason) { "$($tweak.id): $reason" }
                }
            }
        }
        $problems | Should -BeNullOrEmpty
    }

    It 'refuses <Type> changes to protected items' -ForEach @(
        @{ Type = 'service'; Operation = [pscustomobject]@{ type = 'service'; name = 'WinDefend'; startType = 'Disabled' } }
        @{ Type = 'update service'; Operation = [pscustomobject]@{ type = 'service'; name = 'wuauserv'; startType = 'Disabled' } }
        @{ Type = 'registry'; Operation = [pscustomobject]@{ type = 'registry'; hive = 'HKLM'; key = 'SOFTWARE\Policies\Microsoft\Windows Defender'; name = 'DisableAntiSpyware' } }
        @{ Type = 'UAC'; Operation = [pscustomobject]@{ type = 'registry'; hive = 'HKLM'; key = 'SOFTWARE\Example'; name = 'EnableLUA' } }
        @{ Type = 'scheduled task'; Operation = [pscustomobject]@{ type = 'task'; path = '\Microsoft\Windows\WindowsUpdate\'; name = 'Scheduled Start' } }
    ) {
        Test-KrbOperationAllowed -Operation $Operation -Protected $script:Catalog.Protected | Should -Not -BeNullOrEmpty
    }

    It 'never removes a protected app' {
        $apps = @((Get-Content -Raw -LiteralPath (Join-Path $script:ConfigDir 'apps.json') | ConvertFrom-Json).remove | ForEach-Object name)
        $patterns = @($script:Catalog.Protected.appxPackages)
        $apps | Should -Not -BeNullOrEmpty
        $patterns | Should -Not -BeNullOrEmpty
        @(foreach ($name in $apps) { if (@($patterns | Where-Object { $name -like $_ }).Count) { $name } }) | Should -BeNullOrEmpty
    }

    It 'gives new accounts the first-run step, and signed-in accounts not' {
        $new = @(Select-KrbTweaks -Catalog $script:Catalog -TweakProfile standard -Context DefaultUser | ForEach-Object id)
        $current = @(Select-KrbTweaks -Catalog $script:Catalog -TweakProfile standard -Context CurrentUser | ForEach-Object id)
        $new | Should -Contain 'appearance.first-run'
        $current | Should -Not -Contain 'appearance.first-run'
    }

    It 'includes everything from standard in lite' {
        $standard = @(Get-KrbProfileTweaks -Catalog $script:Catalog -TweakProfile standard | ForEach-Object id)
        $lite = @(Get-KrbProfileTweaks -Catalog $script:Catalog -TweakProfile lite | ForEach-Object id)
        @($standard | Where-Object { $lite -notcontains $_ }) | Should -BeNullOrEmpty
        $lite.Count | Should -BeGreaterThan $standard.Count
    }
}

Describe 'Assets and layout' {
    It 'has every asset that code and configuration mention' {
        $files = @(Get-ChildItem -Path (Join-Path $script:Repo 'src'), (Join-Path $script:Repo 'config'), (Join-Path $script:Repo 'assets\theme'), (Join-Path $script:Repo 'assets\layout') -Recurse -File)
        $pattern = 'assets\\(?:[\w-]+\\)*[\w-]+(?:\.[\w-]+)*\.(?:png|jpg|ico|bmp|wav|ttf|theme|xml)'
        $missing = foreach ($file in $files) {
            $text = (Get-Content -LiteralPath $file.FullName -Raw).Replace('\\', '\')
            foreach ($match in [regex]::Matches($text, $pattern)) {
                $relative = $match.Value
                if ($relative -like '*oemlogo.bmp') { continue }  # created while building
                if (-not (Test-Path -LiteralPath (Join-Path $script:Repo $relative))) { "$($file.Name): $relative" }
            }
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'has a well-formed Start layout that KRB can recognise and remove' {
        $path = Join-Path $script:Repo 'assets\layout\LayoutModification.xml'
        { [xml] (Get-Content -LiteralPath $path -Raw) } | Should -Not -Throw
        Select-String -LiteralPath $path -SimpleMatch 'KRB-W10-PE' -Quiet | Should -BeTrue
    }

    It 'has a theme with the required sections' {
        $theme = Get-Content -LiteralPath (Join-Path $script:Repo 'assets\theme\KRB.theme') -Raw
        foreach ($section in '[Theme]', '[VisualStyles]', '[MasterThemeSelector]', '[Control Panel\Desktop]') {
            $theme.Contains($section) | Should -BeTrue -Because $section
        }
    }

    It 'has a 1024x768 setup background and a 256 pixel logo' {
        Add-Type -AssemblyName System.Drawing
        foreach ($check in @(@('assets\wallpapers\krb-setup-background-1024x768.jpg', 1024, 768), @('assets\branding\krb-logo-256.png', 256, 256))) {
            $image = [System.Drawing.Image]::FromFile((Join-Path $script:Repo $check[0]))
            try {
                $image.Width | Should -Be $check[1]
                $image.Height | Should -Be $check[2]
            } finally { $image.Dispose() }
        }
    }
}
