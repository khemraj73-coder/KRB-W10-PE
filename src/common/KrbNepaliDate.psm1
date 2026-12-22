# Bikram Sambat (Nepali) dates from the month table in config\nepali-calendar.json.
# The script is ASCII; all Nepali text comes from the UTF-8 data file.

Set-StrictMode -Version 2.0
# Module functions do not inherit the caller's preference variables.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Returns Year, Month, Day and Weekday (0 = Sunday), or $null outside the table's range.
function ConvertTo-KrbNepaliDate {
    param([Parameter(Mandatory)] [datetime] $Date, [Parameter(Mandatory)] $Calendar)
    $epoch = [datetime]::ParseExact($Calendar.epoch.ad, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
    $days = [int] ($Date.Date - $epoch).TotalDays
    if ($days -lt 0) { return $null }
    foreach ($year in @($Calendar.years.PSObject.Properties | Sort-Object { [int] $_.Name })) {
        $month = 0
        foreach ($length in @($year.Value)) {
            $month++
            if ($days -lt $length) {
                return [pscustomobject]@{ Year = [int] $year.Name; Month = $month; Day = $days + 1; Weekday = [int] $Date.DayOfWeek }
            }
            $days -= $length
        }
    }
    return $null
}

function ConvertTo-KrbNepaliDigits {
    param([Parameter(Mandatory)] [string] $Text, [Parameter(Mandatory)] $Calendar)
    $digits = [string] $Calendar.digits
    return (-join ($Text.ToCharArray() | ForEach-Object { if ($_ -ge '0' -and $_ -le '9') { $digits[[int]$_ - [int][char]'0'] } else { $_ } }))
}

# Example output: day, month name, year and weekday in Devanagari.
function Format-KrbNepaliDate {
    param([Parameter(Mandatory)] [datetime] $Date, [Parameter(Mandatory)] $Calendar)
    $bs = ConvertTo-KrbNepaliDate -Date $Date -Calendar $Calendar
    if (-not $bs) { return '' }
    $text = '{0} {1} {2}, {3}' -f $bs.Day, $Calendar.monthNames[$bs.Month - 1], $bs.Year, $Calendar.weekdayNames[$bs.Weekday]
    return (ConvertTo-KrbNepaliDigits -Text $text -Calendar $Calendar)
}

Export-ModuleMember -Function ConvertTo-KrbNepaliDate, ConvertTo-KrbNepaliDigits, Format-KrbNepaliDate
