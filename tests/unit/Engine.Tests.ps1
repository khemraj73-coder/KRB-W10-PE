BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\common\KrbCommon.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\runtime\KrbTweaks.psm1') -Force -DisableNameChecking
    $script:Real = Get-KrbCatalog -ConfigDirectory (Join-Path $script:Repo 'config')
    $script:TestKey = 'Software\KRB-Tests\{0}' -f [guid]::NewGuid().ToString('N')

    function New-TestCatalog {
        param([object[]] $Operations)
        return [pscustomobject]@{
            Tweaks    = @([pscustomobject]@{ id = 'test.engine'; title = 'Engine test'; profile = 'standard'; operations = $Operations })
            Profiles  = $script:Real.Profiles
            Presets   = $script:Real.Presets
            Protected = $script:Real.Protected
        }
    }
    function New-RegOp {
        param([string] $Name, [string] $Kind = 'DWord', $Value = 1, [string] $SubKey, [string] $Action)
        $key = $script:TestKey
        if ($SubKey) { $key = "$key\$SubKey" }
        $op = [ordered]@{ type = 'registry'; hive = 'HKCU'; key = $key; name = $Name; kind = $Kind; value = $Value }
        if ($Action) { $op.action = $Action }
        return [pscustomobject] $op
    }
    function Set-Value {
        param([string] $Name, $Data, [string] $Kind)
        $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:TestKey)
        try { $k.SetValue($Name, $Data, [Microsoft.Win32.RegistryValueKind] $Kind) } finally { $k.Close() }
    }
    function Get-Value {
        param([string] $Name, [string] $SubKey)
        $path = $script:TestKey
        if ($SubKey) { $path = "$path\$SubKey" }
        $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($path)
        if (-not $k) { return $null }
        try {
            if (@($k.GetValueNames()) -notcontains $Name) { return $null }
            return [pscustomobject]@{ Kind = $k.GetValueKind($Name).ToString(); Data = $k.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
        } finally { $k.Close() }
    }
    function Invoke-TestApply {
        param($Catalog, [string] $Journal, [string] $Baseline)
        return @(Invoke-KrbApply -Tweaks $Catalog.Tweaks -Catalog $Catalog -Scope User -JournalPath $Journal -BaselineJournalPath $Baseline)
    }
}

AfterAll { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\KRB-Tests', $false) }

Describe 'Reversible registry changes' {
    BeforeEach {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\KRB-Tests', $false)
        $script:Journal = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).json"
    }

    It 'creates values, and rollback removes them together with the keys it created' {
        $catalog = New-TestCatalog @((New-RegOp -Name 'Number' -SubKey 'A\B'))
        (Invoke-TestApply $catalog $script:Journal)[0].Failed | Should -Be 0
        (Get-Value 'Number' 'A\B').Data | Should -Be 1
        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $script:Journal
        [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\KRB-Tests') | Should -BeNullOrEmpty
    }

    It 'restores existing values with their original type and data' {
        Set-Value 'Expand' '%TEMP%\a' 'ExpandString'
        Set-Value 'Big' ([long] 5000000000) 'QWord'
        Set-Value 'Flags' -1 'DWord'
        Set-Value 'Bytes' ([byte[]] (1, 2, 250)) 'Binary'
        Set-Value 'List' ([string[]] ('one', 'two')) 'MultiString'
        $catalog = New-TestCatalog @(
            (New-RegOp -Name 'Expand' -Kind 'String' -Value 'changed'),
            (New-RegOp -Name 'Big' -Kind 'DWord' -Value 7),
            (New-RegOp -Name 'Flags' -Kind 'DWord' -Value '0xFF359AD6'),
            (New-RegOp -Name 'Bytes' -Kind 'Binary' -Value '00FF'),
            (New-RegOp -Name 'List' -Kind 'MultiString' -Value @('three'))
        )
        (Invoke-TestApply $catalog $script:Journal)[0].Failed | Should -Be 0
        (Get-Value 'Flags').Data | Should -Be -13264170
        ((Get-Value 'Bytes').Data -join ',') | Should -Be '0,255'

        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $script:Journal
        (Get-Value 'Expand').Kind | Should -Be 'ExpandString'
        (Get-Value 'Expand').Data | Should -BeExactly '%TEMP%\a'
        (Get-Value 'Big').Kind | Should -Be 'QWord'
        (Get-Value 'Big').Data | Should -Be 5000000000
        (Get-Value 'Flags').Data | Should -Be -1
        ((Get-Value 'Bytes').Data -join ',') | Should -Be '1,2,250'
        ((Get-Value 'List').Data -join ',') | Should -Be 'one,two'
    }

    It 'restores a value that a tweak deleted' {
        Set-Value 'Gone' 'keep me' 'String'
        $catalog = New-TestCatalog @((New-RegOp -Name 'Gone' -Kind 'String' -Value '' -Action 'delete'))
        $null = Invoke-TestApply $catalog $script:Journal
        Get-Value 'Gone' | Should -BeNullOrEmpty
        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $script:Journal
        (Get-Value 'Gone').Data | Should -Be 'keep me'
    }

    It 'keeps the first original when a tweak is applied again' {
        Set-Value 'N' 5 'DWord'
        $catalog = New-TestCatalog @((New-RegOp -Name 'N'))
        $null = Invoke-TestApply $catalog $script:Journal
        Set-Value 'N' 9 'DWord'
        $null = Invoke-TestApply $catalog $script:Journal
        (Get-Value 'N').Data | Should -Be 1
        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $script:Journal
        (Get-Value 'N').Data | Should -Be 5
    }

    It 'uses the new-account journal as original for values that are already in place' {
        Set-Value 'N' 5 'DWord'
        $catalog = New-TestCatalog @((New-RegOp -Name 'N'))
        $template = Join-Path $TestDrive 'default-user.json'
        $null = Invoke-TestApply $catalog $template
        $null = Invoke-TestApply $catalog $script:Journal $template
        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $script:Journal
        (Get-Value 'N').Data | Should -Be 5
    }

    It 'refuses protected values and changes nothing' {
        $catalog = New-TestCatalog @((New-RegOp -Name 'EnableSmartScreen' -Value 0))
        (Invoke-TestApply $catalog $script:Journal)[0].Failed | Should -Be 1
        Get-Value 'EnableSmartScreen' | Should -BeNullOrEmpty
    }

    It 'ignores journal records that its catalog cannot produce' {
        $catalog = New-TestCatalog @((New-RegOp -Name 'N'))
        $null = Invoke-TestApply $catalog $script:Journal
        $data = Read-KrbJson $script:Journal
        $injected = [pscustomobject]@{ type = 'registry'; hive = 'HKCU'; key = $script:TestKey; name = 'Injected'; existed = $true; kind = 'String'; value = 'bad'; createdKeys = @() }
        $data.entries.'test.engine'.ops = @($data.entries.'test.engine'.ops) + $injected
        Write-KrbJson -Path $script:Journal -InputObject $data
        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $script:Journal
        Get-Value 'Injected' | Should -BeNullOrEmpty
        Get-Value 'N' | Should -BeNullOrEmpty
    }

    It 'reports applied, partly applied and not applied' {
        $catalog = New-TestCatalog @((New-RegOp -Name 'A'), (New-RegOp -Name 'B'))
        Get-KrbTweakState -Tweak $catalog.Tweaks[0] -Catalog $catalog | Should -Be 'NotApplied'
        $null = Invoke-TestApply $catalog $script:Journal
        Get-KrbTweakState -Tweak $catalog.Tweaks[0] -Catalog $catalog | Should -Be 'Applied'
        Set-Value 'B' 0 'DWord'
        Get-KrbTweakState -Tweak $catalog.Tweaks[0] -Catalog $catalog | Should -Be 'Partial'
    }
}

Describe 'Policy values (only an administrator can write them in a user hive)' {
    BeforeEach {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\KRB-Tests', $false)
        $script:Journal = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).json"
        Set-Value 'Plain' 5 'DWord'
        $script:Mixed = New-TestCatalog @((New-RegOp -Name 'Plain' -Value 1), (New-RegOp -Name 'Rule' -SubKey 'Policies\Explorer' -Value 1))
    }

    It 'leaves them to the elevated part when applying' {
        $null = Invoke-KrbApply -Tweaks $script:Mixed.Tweaks -Catalog $script:Mixed -Scope User -JournalPath $script:Journal -Policy SkipPolicy
        (Get-Value 'Plain').Data | Should -Be 1
        Get-Value 'Rule' 'Policies\Explorer' | Should -BeNullOrEmpty
        $null = Invoke-KrbApply -Tweaks $script:Mixed.Tweaks -Catalog $script:Mixed -Scope User -JournalPath $script:Journal -Policy PolicyOnly
        (Get-Value 'Rule' 'Policies\Explorer').Data | Should -Be 1
        $null = Invoke-KrbRollback -Catalog $script:Mixed -Scope User -JournalPath $script:Journal
        (Get-Value 'Plain').Data | Should -Be 5
        Get-Value 'Rule' 'Policies\Explorer' | Should -BeNullOrEmpty
    }

    It 'leaves them to the elevated part when rolling back, without a failure' {
        (Invoke-TestApply $script:Mixed $script:Journal)[0].Failed | Should -Be 0
        $results = @(Invoke-KrbRollback -Catalog $script:Mixed -Scope User -JournalPath $script:Journal -Policy SkipPolicy)
        $results[0].Failed | Should -Be 0
        (Get-Value 'Plain').Data | Should -Be 5
        (Get-Value 'Rule' 'Policies\Explorer').Data | Should -Be 1
        $null = Invoke-KrbRollback -Catalog $script:Mixed -Scope User -JournalPath $script:Journal -Policy PolicyOnly
        Get-Value 'Rule' 'Policies\Explorer' | Should -BeNullOrEmpty
        (Read-KrbJournal $script:Journal).Count | Should -Be 0
    }

    It 'knows policy keys by their path' {
        Test-KrbPolicyOperation (New-RegOp -Name 'x' -SubKey 'Policies\Explorer') | Should -BeTrue
        Test-KrbPolicyOperation (New-RegOp -Name 'x' -SubKey 'PoliciesNot') | Should -BeFalse
    }
}

Describe 'Rollback order' {
    It 'restores the lock screen picture before other settings, which Windows may change with it' {
        $journalPath = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).json"
        $catalog = [pscustomobject]@{
            Tweaks = @(
                [pscustomobject]@{ id = 'test.picture'; title = 'p'; profile = 'standard'; operations = @([pscustomobject]@{ type = 'lockScreen'; path = 'C:\x.jpg' }) }
                [pscustomobject]@{ id = 'test.value'; title = 'v'; profile = 'standard'; operations = @((New-RegOp -Name 'V')) }
            )
            Profiles = $script:Real.Profiles; Presets = $script:Real.Presets; Protected = $script:Real.Protected
        }
        $journal = @{ entries = [ordered]@{
                'test.picture' = @{ ops = @(@{ type = 'lockScreen'; path = 'C:\old.jpg' }) }
                'test.value'   = @{ ops = @(@{ type = 'registry'; hive = 'HKCU'; key = $script:TestKey; name = 'V'; existed = $false }) }
            }
        }
        Set-Content -LiteralPath $journalPath -Value ($journal | ConvertTo-Json -Depth 6) -Encoding UTF8
        $global:KrbRestored = New-Object System.Collections.ArrayList
        Mock -ModuleName KrbTweaks Restore-KrbRecord { [void] $global:KrbRestored.Add($Record.type) }
        $null = Invoke-KrbRollback -Catalog $catalog -Scope User -JournalPath $journalPath
        ($global:KrbRestored -join ',') | Should -Be 'lockScreen,registry'
        Remove-Variable -Name KrbRestored -Scope Global
    }
}

Describe 'Visual effects' {
    It 'expands a preset into registry and live settings' {
        $tweak = $script:Real.Tweaks | Where-Object { $_.id -eq 'appearance.minimal-motion' }
        $ops = @(Expand-KrbOperations -Tweak $tweak -Catalog $script:Real -Preset 'Lite')
        @($ops | Where-Object { $_.type -eq 'registry' }).Count | Should -BeGreaterThan 0
        @($ops | Where-Object { $_.type -eq 'spi' }).Count | Should -BeGreaterThan 0
        @($ops | Where-Object { $_.type -eq 'registry' -and $_.hive -ne 'HKCU' }) | Should -BeNullOrEmpty
    }
}
