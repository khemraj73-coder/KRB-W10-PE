BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $script:Repo 'src\common\KrbCommon.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:Repo 'src\common\KrbNepaliDate.psm1') -Force -DisableNameChecking
    $script:Calendar = Read-KrbJson (Join-Path $script:Repo 'config\nepali-calendar.json')
    function ConvertTo-Text {
        param([string] $Date)
        $value = [datetime]::ParseExact($Date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $bs = ConvertTo-KrbNepaliDate -Date $value -Calendar $script:Calendar
        return ('{0}-{1}-{2}' -f $bs.Year, $bs.Month, $bs.Day)
    }
}

Describe 'Bikram Sambat dates' {
    It 'converts <Date> to <Expected>' -ForEach @(
        @{ Date = '1943-04-14'; Expected = '2000-1-1' }
        @{ Date = '2015-04-25'; Expected = '2072-1-12' }
        @{ Date = '2023-04-14'; Expected = '2080-1-1' }
        @{ Date = '2026-04-14'; Expected = '2083-1-1' }
        @{ Date = '2026-12-22'; Expected = '2083-9-7' }
    ) {
        ConvertTo-Text $Date | Should -Be $Expected
    }

    It 'returns nothing outside the calendar table' {
        ConvertTo-KrbNepaliDate -Date ([datetime] '1900-01-01') -Calendar $script:Calendar | Should -BeNullOrEmpty
    }

    It 'writes Devanagari digits and names' {
        ConvertTo-KrbNepaliDigits -Text '2083' -Calendar $script:Calendar | Should -Be ([string][char]0x0968 + [char]0x0966 + [char]0x096E + [char]0x0969)
        (Format-KrbNepaliDate -Date ([datetime] '2026-04-14') -Calendar $script:Calendar) | Should -Match ([string][char]0x0968)
    }
}
