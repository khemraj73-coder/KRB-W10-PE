BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\installer\KrbInstall.Core.psm1') -Force -DisableNameChecking

    function New-FakeDisk {
        param([int] $Number = 1, [int] $SizeGB = 256, [string] $Bus = 'SATA', [switch] $Media, [switch] $ReadOnly)
        return [pscustomobject]@{
            Number = $Number; Name = "Disk $Number"; SizeBytes = [long] ($SizeGB * 1GB); BusType = $Bus
            SerialNumber = "SN$Number"; UniqueId = "UID$Number"; IsReadOnly = [bool] $ReadOnly; IsMediaDisk = [bool] $Media
        }
    }
    function Get-Unattend {
        param([string] $Text)
        $document = [xml] $Text
        $ns = New-Object System.Xml.XmlNamespaceManager($document.NameTable)
        $ns.AddNamespace('u', 'urn:schemas-microsoft-com:unattend')
        return @{ Document = $document; Ns = $ns }
    }
    function Get-NodeText {
        param($Unattend, [string] $XPath)
        $node = $Unattend.Document.SelectSingleNode($XPath, $Unattend.Ns)
        if ($node) { return $node.InnerText }
        return $null
    }
}

Describe 'Disk safety' {
    It 'offers an internal disk' {
        (Get-KrbDiskEligibility (New-FakeDisk)).Eligible | Should -BeTrue
    }

    It 'refuses <Case>' -ForEach @(
        @{ Case = 'the disk that holds the installation files'; Arguments = @{ Media = $true }; Reason = 'media' }
        @{ Case = 'USB disks'; Arguments = @{ Bus = 'USB' }; Reason = 'usb' }
        @{ Case = 'disks smaller than 32 GB'; Arguments = @{ SizeGB = 16 }; Reason = 'small' }
        @{ Case = 'read-only disks'; Arguments = @{ ReadOnly = $true }; Reason = 'readonly' }
    ) {
        $result = Get-KrbDiskEligibility (New-FakeDisk @Arguments)
        $result.Eligible | Should -BeFalse
        $result.Reason | Should -Be $Reason
    }

    It 'notices when another disk has taken the same number' {
        $confirmed = New-FakeDisk
        $now = New-FakeDisk
        Test-KrbSameDisk -Expected $confirmed -Current $now | Should -BeTrue
        $now.SerialNumber = 'different'
        Test-KrbSameDisk -Expected $confirmed -Current $now | Should -BeFalse
        Test-KrbSameDisk -Expected $confirmed -Current $null | Should -BeFalse
    }

    It 'erases only when the box is ticked and ERASE is typed exactly' {
        Test-KrbEraseConfirmation -Acknowledged $true -Typed 'ERASE' | Should -BeTrue
        Test-KrbEraseConfirmation -Acknowledged $false -Typed 'ERASE' | Should -BeFalse
        Test-KrbEraseConfirmation -Acknowledged $true -Typed 'erase' | Should -BeFalse
        Test-KrbEraseConfirmation -Acknowledged $true -Typed '' | Should -BeFalse
        Test-KrbEraseConfirmation -Acknowledged $true -Typed $null | Should -BeFalse
    }
}

Describe 'Partition plan' {
    It 'fits a <Firmware> disk, with Windows on partition <Windows> and recovery last' -ForEach @(
        @{ Firmware = 'UEFI'; Count = 4; Windows = 3 }
        @{ Firmware = 'BIOS'; Count = 3; Windows = 2 }
    ) {
        $plan = @(Get-KrbPartitionPlan -Firmware $Firmware -DiskSizeBytes 64GB)
        $plan.Count | Should -Be $Count
        ($plan | Where-Object { $_.Letter -eq 'C' }).Id | Should -Be $Windows
        $plan[-1].Label | Should -Be 'Recovery'
        $plan[-1].SizeMB | Should -BeNullOrEmpty
        $fixed = ($plan | Where-Object { $_.SizeMB } | Measure-Object -Property SizeMB -Sum).Sum
        ($fixed + 1024) | Should -BeLessOrEqual (64GB / 1MB)
    }

    It 'refuses a disk that is too small' {
        { Get-KrbPartitionPlan -Firmware UEFI -DiskSizeBytes 20GB } | Should -Throw '*too small*'
    }
}

Describe 'Answer files' {
    It 'for standard Setup only adds KRB settings: no disk, edition or language choices' {
        $xml = New-KrbUnattend -TweakProfile lite
        $xml | Should -Not -Match 'DiskConfiguration|ImageInstall|WillWipeDisk|windowsPE'
        $xml | Should -Match 'Invoke-KrbSpecialize\.ps1&quot; -TweakProfile lite'
        $xml | Should -Match 'Invoke-KrbFirstLogon\.ps1'
    }

    It 'keeps the specialize command within the 259 character limit of Windows Setup' {
        $u = Get-Unattend (New-KrbUnattend -TweakProfile standard)
        (Get-NodeText $u '//u:RunSynchronousCommand/u:Path').Length | Should -BeLessThan 260
    }

    It 'selects the edition without touching any disk' {
        $u = Get-Unattend (New-KrbUnattend -ImageIndex 1)
        Get-NodeText $u '//u:InstallFrom/u:MetaData/u:Value' | Should -Be '1'
        Get-NodeText $u '//u:DiskConfiguration' | Should -BeNullOrEmpty
    }

    It 'erases only the confirmed disk and installs to partition <Partition> (<Firmware>)' -ForEach @(
        @{ Firmware = 'UEFI'; Partition = '3' }
        @{ Firmware = 'BIOS'; Partition = '2' }
    ) {
        $u = Get-Unattend (New-KrbUnattend -ImageIndex 1 -DiskNumber 2 -DiskSizeBytes 128GB -Firmware $Firmware -ProductKey 'aaaaa-bbbbb-ccccc-ddddd-eeeee')
        Get-NodeText $u '//u:DiskConfiguration/u:Disk/u:DiskID' | Should -Be '2'
        Get-NodeText $u '//u:InstallTo/u:PartitionID' | Should -Be $Partition
        Get-NodeText $u '//u:ProductKey/u:Key' | Should -BeExactly 'AAAAA-BBBBB-CCCCC-DDDDD-EEEEE'
    }

    It 'rejects a disk without an image, a malformed key and a malformed keyboard' {
        { New-KrbUnattend -DiskNumber 0 } | Should -Throw
        { New-KrbUnattend -ImageIndex 1 -ProductKey 'not-a-key' } | Should -Throw
        { New-KrbUnattend -InputLocale 'en-US' } | Should -Throw
    }

    It 'sets Nepal time unless another zone is chosen' {
        $zone = "//u:settings[@pass='specialize']/u:component[@name='Microsoft-Windows-Shell-Setup']/u:TimeZone"
        Get-NodeText (Get-Unattend (New-KrbUnattend)) $zone | Should -Be 'Nepal Standard Time'
        Get-NodeText (Get-Unattend (New-KrbUnattend -ImageIndex 1 -TimeZone 'W. Europe Standard Time')) $zone | Should -Be 'W. Europe Standard Time'
        { New-KrbUnattend -TimeZone 'x</TimeZone>' } | Should -Throw
    }
}

Describe 'Time zones' {
    It 'offers the zones Windows knows, Nepal among them' {
        $zones = @(Get-KrbTimeZoneChoices)
        @($zones | Where-Object { $_.Id -eq 'Nepal Standard Time' }).Count | Should -Be 1
    }

    It 'falls back to common zones when Windows PE cannot list them' {
        $partial = @([pscustomobject]@{ Id = 'UTC'; DisplayName = '(UTC) Coordinated Universal Time' })
        foreach ($systemZones in @(, @()) + @(, $partial)) {
            $zones = @(Get-KrbTimeZoneChoices -SystemZones $systemZones)
            $zones.Count | Should -BeGreaterThan 10
            @($zones | ForEach-Object Id) | Should -Contain 'Nepal Standard Time'
        }
    }
}

Describe 'Installation source' {
    It 'finds the drive with the Windows installation image' {
        $media = Join-Path $TestDrive 'usb'
        New-Item -ItemType File -Force -Path (Join-Path $media 'sources\install.wim') | Out-Null
        $source = Find-KrbInstallSource -Roots @((Join-Path $TestDrive 'empty'), $media)
        $source.Root | Should -Be $media
        $source.SetupPath | Should -BeLike '*setup.exe'
    }
}
