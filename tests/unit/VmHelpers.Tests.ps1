# The VM test takes about 50 minutes; these checks of its helper code fail within seconds instead.

BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\installer\KrbInstall.Core.psm1') -Force -DisableNameChecking

    # Load only the helpers under test, without running the VM test itself.
    $path = Join-Path $script:Repo 'tests\vm\Invoke-KrbVmTest.ps1'
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref] $null, [ref] $null)
    $wanted = 'Add-TestAccountSettings', 'Get-UnattendNamespaces', 'Edit-AnswerFile', 'New-StockAnswerFile'
    foreach ($definition in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
        if ($wanted -contains $definition.Name) { . ([scriptblock]::Create($definition.Extent.Text)) }
    }
    $compare = $ast.Find({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -eq '$compareRollback' }, $true)
    . ([scriptblock]::Create($compare.Extent.Text))

    # What the helpers expect from the VM test ($repo is $script:Repo: PowerShell ignores case).
    $script:user = 'krbtest'
    $script:password = 'test-only'
    function Add-Check {
        param($Name, $Passed)
        $script:Results += @($Passed)
    }
    function Write-KrbVmLog {
        param($Message)
    }
}

Describe 'VM test helpers' {
    It 'writes a baseline answer file without KRB steps' {
        $text = (New-StockAnswerFile).OuterXml
        $text | Should -Not -Match 'Invoke-Krb|FirstLogonCommands|specialize'
        $text | Should -Match '<AcceptEula>true</AcceptEula>'
        $text | Should -Match '<Name>krbtest</Name>'
        $text | Should -Match 'DiskConfiguration'
    }

    It 'adds the test account to the KRB answer file and keeps the KRB steps' {
        $file = Join-Path $TestDrive 'unattend.xml'
        Set-Content -LiteralPath $file -Value (New-KrbUnattend -ImageIndex 1 -DiskNumber 0 -DiskSizeBytes 64GB) -Encoding UTF8
        $script:Results = @()
        Edit-AnswerFile $file
        $text = Get-Content -LiteralPath $file -Raw
        $text | Should -Match 'Invoke-KrbSpecialize'
        $text | Should -Match 'Invoke-KrbFirstLogon'
        $text | Should -Match '<Username>krbtest</Username>'
        $text | Should -Match 'Microsoft-Windows-International-Core'
        $script:Results | Should -Be @($true)
    }

    It 'compares rollback records with the registry' {
        $runtime = Join-Path $TestDrive 'runtime'
        New-Item -ItemType Directory -Path $runtime | Out-Null
        Copy-Item -Path (Join-Path $script:Repo 'src\common\KrbCommon.psm1'), (Join-Path $script:Repo 'src\runtime\KrbTweaks.psm1') -Destination $runtime
        $key = 'Software\KRB-VmTest-' + [guid]::NewGuid().ToString('N')
        New-Item -Path "HKCU:\$key" -Force | Out-Null
        try {
            New-ItemProperty -Path "HKCU:\$key" -Name Same -PropertyType DWord -Value 1 | Out-Null
            New-ItemProperty -Path "HKCU:\$key" -Name Changed -PropertyType String -Value 'new' | Out-Null
            New-ItemProperty -Path "HKCU:\$key" -Name Bytes -PropertyType Binary -Value ([byte[]] (1, 2)) | Out-Null
            $records = @(
                @{ type = 'registry'; hive = 'HKCU'; key = $key; name = 'Same'; existed = $true; kind = 'DWord'; value = 1 }
                @{ type = 'registry'; hive = 'HKCU'; key = $key; name = 'Changed'; existed = $true; kind = 'String'; value = 'old' }
                @{ type = 'registry'; hive = 'HKCU'; key = $key; name = 'Bytes'; existed = $true; kind = 'Binary'; value = '0102' }
                @{ type = 'registry'; hive = 'HKCU'; key = $key; name = 'Absent'; existed = $false; kind = $null; value = $null }
                @{ type = 'spi'; name = 'MouseHoverTime'; value = 400 }
            )
            $journal = @{ entries = @{ 'test.tweak' = @{ ops = $records } } } | ConvertTo-Json -Depth 6
            $result = & $compareRollback @{ User = $journal } $runtime
            $result.Checked | Should -Be 4
            @($result.Skipped).Count | Should -Be 1
            @($result.Mismatches).Count | Should -Be 1
            @($result.Mismatches)[0] | Should -Match 'Changed'
        } finally {
            Remove-Item -Path "HKCU:\$key" -Recurse -Force
        }
    }
}
