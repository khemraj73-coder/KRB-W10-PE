# Changes the computer: installs the payload into Program Files, applies every tweak and rolls it
# back, then runs the setup-time scripts as Windows Setup would. Disposable machines only.

BeforeAll {
    if (-not $env:CI) { throw 'Integration tests change the computer. Run them on a disposable machine with $env:CI set.' }
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\common\KrbCommon.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\runtime\KrbTweaks.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\builder\KrbBuild.psm1') -Force -DisableNameChecking

    $script:Install = Join-Path $env:ProgramFiles 'KRB'
    Copy-KrbPayload -Destination $script:Install -Version '0.0.0-test'
    $script:PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $script:Catalog = Get-KrbCatalog -ConfigDirectory (Join-Path $script:Install 'config')
    $allOps = @(Get-KrbProfileTweaks -Catalog $script:Catalog -TweakProfile lite |
            ForEach-Object { foreach ($p in 'Glass', 'Lite') { Expand-KrbOperations -Tweak $_ -Catalog $script:Catalog -Preset $p } })
    $script:MachineOps = @($allOps | Where-Object { (Get-KrbOperationScope $_) -eq 'Machine' })
    $script:UserOps = @($allOps | Where-Object { $_.type -eq 'registry' -and $_.hive -eq 'HKCU' })
    $script:Logs = Join-Path $env:ProgramData 'KRB\logs'

    function Invoke-Krb {
        param([string[]] $Arguments)
        $output = & $script:PowerShell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Install 'runtime\krb.ps1') @Arguments
        return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
    }

    # The current value of everything the operations can change, one line each.
    function Get-Snapshot {
        param([object[]] $Operations, $UserRoot)
        $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
        $lines = foreach ($op in $Operations) {
            switch ($op.type) {
                'registry' {
                    $root = $UserRoot
                    if ($op.hive -eq 'HKLM') { $root = $machine }
                    $s = Get-KrbRegistryState -Root $root -SubKey $op.key -Name $op.name
                    '{0}\{1}\{2} = {3} {4}' -f $op.hive, $op.key, $op.name, $s.Kind, (@($s.Data) -join ',')
                }
                'service' {
                    $v = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($op.name)" -ErrorAction SilentlyContinue
                    # A missing DelayedAutostart value means the same as 0.
                    'service {0} = {1}/{2}' -f $op.name, $v.Start, [int] $v.DelayedAutostart
                }
                'task' {
                    $t = Get-ScheduledTask -TaskPath $op.path -TaskName $op.name -ErrorAction SilentlyContinue
                    'task {0}{1} = {2}' -f $op.path, $op.name, $(if ($t) { $t.State -ne 'Disabled' })
                }
                'feature' {
                    # Enabled or not; a pending restart does not change the answer.
                    'feature {0} = {1}' -f $op.name, ([string] (Get-WindowsOptionalFeature -Online -FeatureName $op.name -ErrorAction SilentlyContinue).State -like 'Enable*')
                }
            }
        }
        return @($lines | Sort-Object -Unique)
    }
    function Get-CurrentUserSnapshot { Get-Snapshot -Operations $script:UserOps -UserRoot ([Microsoft.Win32.Registry]::CurrentUser) }
    function Get-DefaultUserSnapshot {
        $hive = Join-Path $env:SystemDrive 'Users\Default\NTUSER.DAT'
        & "$env:SystemRoot\System32\reg.exe" load HKU\KRB_TEST $hive | Out-Null
        try {
            $key = [Microsoft.Win32.Registry]::Users.OpenSubKey('KRB_TEST')
            try { Get-Snapshot -Operations $script:UserOps -UserRoot $key } finally { $key.Close() }
        } finally {
            [gc]::Collect(); [gc]::WaitForPendingFinalizers()
            & "$env:SystemRoot\System32\reg.exe" unload HKU\KRB_TEST | Out-Null
        }
    }

    $script:MachineBefore = Get-Snapshot -Operations $script:MachineOps
    $script:UserBefore = Get-CurrentUserSnapshot
    $script:DefaultBefore = Get-DefaultUserSnapshot
}

Describe 'krb apply and rollback (current account and system)' {
    It 'applies the lite profile' {
        $result = Invoke-Krb @('apply', '-Profile', 'lite', '-NoRestorePoint')
        Write-Host $result.Output
        $result.ExitCode | Should -Be 0
        $result.Output | Should -Not -Match 'failed'
    }

    It 'changes the system' {
        (Get-Snapshot -Operations $script:MachineOps) -join "`n" | Should -Not -Be ($script:MachineBefore -join "`n")
    }

    It 'rolls everything back to exactly the previous values' {
        $result = Invoke-Krb @('rollback')
        Write-Host $result.Output
        $result.ExitCode | Should -Be 0
        (Get-Snapshot -Operations $script:MachineOps) -join "`n" | Should -BeExactly ($script:MachineBefore -join "`n")
        (Get-CurrentUserSnapshot) -join "`n" | Should -BeExactly ($script:UserBefore -join "`n")
    }
}

Describe 'scripts\Apply-Profile.ps1 and Restore-Profile.ps1' {
    It 'apply dark glass and restore exactly the previous values' {
        $names = 'AppsUseLightTheme', 'SystemUsesLightTheme', 'EnableTransparency', 'ColorPrevalence'
        $path = 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $read = {
            foreach ($name in $names) {
                $state = Get-KrbRegistryState -Root ([Microsoft.Win32.Registry]::CurrentUser) -SubKey $path -Name $name
                '{0}={1} {2}' -f $name, $state.Kind, $state.Data
            }
        }
        $before = @(& $read)
        & (Join-Path $script:Repo 'scripts\Apply-Profile.ps1')
        (Get-ItemProperty -LiteralPath "HKCU:\$path").AppsUseLightTheme | Should -Be 0
        (Get-ItemProperty -LiteralPath "HKCU:\$path").EnableTransparency | Should -Be 1
        & (Join-Path $script:Repo 'scripts\Restore-Profile.ps1')
        (@(& $read) -join ';') | Should -Be ($before -join ';')
    }
}

Describe 'Setup-time installation path' {
    It 'runs the specialize script without problems' {
        & $script:PowerShell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Install 'runtime\Invoke-KrbSpecialize.ps1') -TweakProfile lite
        $LASTEXITCODE | Should -Be 0
        $log = Get-Content -LiteralPath (Join-Path $script:Logs 'specialize.log')
        $log | Write-Host
        $log -join "`n" | Should -Match 'finished with 0 problem'
    }

    It 'records the installation, journals, shortcuts and PATH' {
        (Get-Content -LiteralPath (Join-Path $env:ProgramData 'KRB\state\install.json') -Raw | ConvertFrom-Json).profile | Should -Be 'lite'
        Join-Path $env:ProgramData 'KRB\state\machine.json' | Should -Exist
        Join-Path $env:ProgramData 'KRB\state\default-user.json' | Should -Exist
        Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\KRB-W10-PE\KRB Control Center.lnk' | Should -Exist
        [Environment]::GetEnvironmentVariable('Path', 'Machine') | Should -Match ([regex]::Escape((Join-Path $script:Install 'runtime')))
    }

    It 'creates every shortcut that the Start layout pins' {
        $layout = [xml] (Get-Content -LiteralPath (Join-Path $script:Repo 'assets\layout\LayoutModification.xml') -Raw)
        $links = @($layout.SelectNodes("//*[@DesktopApplicationLinkPath]") | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.GetAttribute('DesktopApplicationLinkPath')) })
        $links.Count | Should -Be 3
        foreach ($link in $links) { $link | Should -Exist }
    }

    It 'prepares the profile of new accounts' {
        $after = (Get-DefaultUserSnapshot) -join "`n"
        $after | Should -Not -Be ($script:DefaultBefore -join "`n")
        # A missing value would read "... KrbFirstRun =  ", so match the kind and the expanded script path.
        $after | Should -Match 'RunOnce\\KrbFirstRun = ExpandString .*Program Files\\KRB\\runtime\\Invoke-KrbFirstRun\.ps1'
    }

    It 'runs the first-logon and first-run scripts' {
        foreach ($script_ in 'Invoke-KrbFirstLogon.ps1', 'Invoke-KrbFirstRun.ps1') {
            & $script:PowerShell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Install "runtime\$script_")
            $LASTEXITCODE | Should -Be 0
        }
        Get-Content -LiteralPath (Join-Path $env:LOCALAPPDATA 'KRB\logs\first-run.log') | Write-Host
    }

    It 'reports status, health and performance' {
        $status = Invoke-Krb @('status')
        Write-Host $status.Output
        $status.ExitCode | Should -Be 0
        $health = Invoke-Krb @('health')
        Write-Host $health.Output
        $health.Output | Should -Match 'Firewall'
        $measure = Invoke-Krb @('measure', '-Label', 'ci')
        Write-Host $measure.Output
        $measure.ExitCode | Should -Be 0
        @(Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'KRB\measurements') -Filter 'ci-*.json').Count | Should -BeGreaterThan 0
    }

    It 'rolls the system and new-account template back' {
        $result = Invoke-Krb @('rollback')
        Write-Host $result.Output
        $result.ExitCode | Should -Be 0
        (Get-Snapshot -Operations $script:MachineOps) -join "`n" | Should -BeExactly ($script:MachineBefore -join "`n")
        (Get-DefaultUserSnapshot) -join "`n" | Should -BeExactly ($script:DefaultBefore -join "`n")
    }
}
