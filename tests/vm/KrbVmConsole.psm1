# Console access to a Hyper-V VM for the boot test: screenshots, OCR (Tesseract), keystrokes and
# mouse clicks, through the Hyper-V WMI provider. Needs an elevated session on a Hyper-V host.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing

$script:Namespace = 'root\virtualization\v2'
$script:Console = $null
# Windows virtual-key codes.
$script:KeyCodes = @{ Enter = 0x0D; Tab = 0x09; Escape = 0x1B; Space = 0x20; Down = 0x28; Alt = 0x12; Windows = 0x5B }

function Initialize-KrbVmConsole {
    param(
        [Parameter(Mandatory)] [string] $VmName,
        [Parameter(Mandatory)] [string] $ResultDirectory,
        [Parameter(Mandatory)] [string] $Tesseract
    )
    if (-not (Test-Path -LiteralPath $Tesseract)) { throw "Tesseract not found: $Tesseract" }
    $screens = Join-Path $ResultDirectory 'screens'
    New-Item -ItemType Directory -Force -Path $screens | Out-Null
    $script:Console = @{
        VmName = $VmName; Screens = $screens; Log = (Join-Path $ResultDirectory 'vm-test.log'); Tesseract = $Tesseract
        Count = 0; LastKey = ''; LastSaved = [datetime]::MinValue; Kept = @{}
    }
}

function Write-KrbVmLog {
    param([string] $Message)
    $line = '{0} {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
    Write-Host $line
    Add-Content -LiteralPath $script:Console.Log -Value $line -Encoding UTF8
}

function Get-KrbVmSystem {
    $system = Get-CimInstance -Namespace $script:Namespace -ClassName Msvm_ComputerSystem -Filter "ElementName='$($script:Console.VmName)'"
    if (-not $system) { throw "VM $($script:Console.VmName) not found." }
    return $system
}

# The VM screen at 1024x768 (the resolution of a Generation 2 VM), or $null when it has none.
function Get-KrbVmScreen {
    $settings = Get-CimAssociatedInstance -InputObject (Get-KrbVmSystem) -ResultClassName Msvm_VirtualSystemSettingData |
        Where-Object { $_.VirtualSystemType -like '*Realized' } | Select-Object -First 1
    $service = Get-CimInstance -Namespace $script:Namespace -ClassName Msvm_VirtualSystemManagementService
    $result = Invoke-CimMethod -InputObject $service -MethodName GetVirtualSystemThumbnailImage -Arguments @{
        TargetSystem = $settings; WidthPixels = [uint16] 1024; HeightPixels = [uint16] 768
    }
    if ($result.ReturnValue -ne 0 -or -not $result.ImageData) { return $null }
    $bytes = [byte[]] $result.ImageData
    $raw = New-Object System.Drawing.Bitmap(1024, 768, [System.Drawing.Imaging.PixelFormat]::Format16bppRgb565)
    $area = New-Object System.Drawing.Rectangle(0, 0, 1024, 768)
    $data = $raw.LockBits($area, [System.Drawing.Imaging.ImageLockMode]::WriteOnly, $raw.PixelFormat)
    [System.Runtime.InteropServices.Marshal]::Copy($bytes, 0, $data.Scan0, [math]::Min($bytes.Length, 1024 * 768 * 2))
    $raw.UnlockBits($data)
    $bitmap = $raw.Clone($area, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $raw.Dispose()
    return $bitmap
}

# Tesseract reads dark text on white best: enlarge twice and invert dark screens first.
# Returns plain text, or with -Words the word positions (TSV, in the enlarged image).
function Invoke-KrbTesseract {
    param([Parameter(Mandatory)] [System.Drawing.Bitmap] $Bitmap, [switch] $Words)
    $sum = 0.0; $count = 0
    for ($y = 8; $y -lt $Bitmap.Height; $y += 32) {
        for ($x = 8; $x -lt $Bitmap.Width; $x += 32) { $sum += $Bitmap.GetPixel($x, $y).GetBrightness(); $count++ }
    }
    $sign = 1.0; $offset = 0.0
    if (($sum / $count) -lt 0.45) { $sign = -1.0; $offset = 1.0 }
    $matrix = New-Object System.Drawing.Imaging.ColorMatrix
    foreach ($column in 0..2) {
        $matrix."Matrix0$column" = [single] (0.299 * $sign)
        $matrix."Matrix1$column" = [single] (0.587 * $sign)
        $matrix."Matrix2$column" = [single] (0.114 * $sign)
        $matrix."Matrix4$column" = [single] $offset
    }
    $attributes = New-Object System.Drawing.Imaging.ImageAttributes
    $attributes.SetColorMatrix($matrix)
    $large = New-Object System.Drawing.Bitmap(($Bitmap.Width * 2), ($Bitmap.Height * 2))
    $graphics = [System.Drawing.Graphics]::FromImage($large)
    $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $target = New-Object System.Drawing.Rectangle(0, 0, $large.Width, $large.Height)
    $graphics.DrawImage($Bitmap, $target, 0, 0, $Bitmap.Width, $Bitmap.Height, [System.Drawing.GraphicsUnit]::Pixel, $attributes)
    $graphics.Dispose()
    $image = Join-Path $env:TEMP 'krb-ocr.png'
    $output = Join-Path $env:TEMP 'krb-ocr'
    $large.Save($image, [System.Drawing.Imaging.ImageFormat]::Png)
    $large.Dispose()
    $arguments = @($image, $output, '--dpi', '192')
    if ($Words) { $arguments += @('-c', 'tessedit_create_tsv=1') }
    # No stderr redirection: in Windows PowerShell 5.1 that would turn a warning into an error.
    & $script:Console.Tesseract $arguments | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Tesseract failed with exit code $LASTEXITCODE." }
    if ($Words) { return [System.IO.File]::ReadAllText("$output.tsv") }
    return (([System.IO.File]::ReadAllText("$output.txt")) -replace '\s+', ' ').Trim()
}

function Save-KrbVmImage {
    param([System.Drawing.Bitmap] $Bitmap, [string] $Name)
    $script:Console.Count++
    $file = Join-Path $script:Console.Screens ('{0:D3}-{1}.jpg' -f $script:Console.Count, $Name)
    $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
    $parameters = New-Object System.Drawing.Imaging.EncoderParameters(1)
    $parameters.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long] 80)
    $Bitmap.Save($file, $codec, $parameters)
}

# Reads the screen text. -SaveAs keeps a picture; otherwise a picture is kept when the text changes.
# -Keep (name = pattern) keeps one picture of a passing screen, the first time its text matches.
function Read-KrbVmScreen {
    param([string] $SaveAs, [hashtable] $Keep = @{})
    $bitmap = Get-KrbVmScreen
    if (-not $bitmap) { return '' }
    try {
        $text = Invoke-KrbTesseract -Bitmap $bitmap
        foreach ($wanted in @($Keep.Keys)) {
            if (-not $SaveAs -and -not $script:Console.Kept.ContainsKey($wanted) -and $text -match $Keep[$wanted]) {
                $script:Console.Kept[$wanted] = $true
                $SaveAs = $wanted
            }
        }
        $key = ($text -replace '[\d\W_]+', '').ToLowerInvariant()
        $changed = $key -ne $script:Console.LastKey -and ((Get-Date) - $script:Console.LastSaved).TotalSeconds -ge 30
        if ($SaveAs -or $changed) {
            $name = 'screen'
            if ($SaveAs) { $name = $SaveAs }
            Save-KrbVmImage -Bitmap $bitmap -Name $name
            Write-KrbVmLog "[$name] $text"
            $script:Console.LastKey = $key
            $script:Console.LastSaved = Get-Date
        }
        return $text
    } finally { $bitmap.Dispose() }
}

function Get-KrbVmKeyboard {
    return Get-CimAssociatedInstance -InputObject (Get-KrbVmSystem) -ResultClassName Msvm_Keyboard | Select-Object -First 1
}

function Invoke-KrbVmKeyboard {
    param([string] $Method, [hashtable] $Arguments)
    $result = Invoke-CimMethod -InputObject (Get-KrbVmKeyboard) -MethodName $Method -Arguments $Arguments
    if ($result.ReturnValue -ne 0) { Write-KrbVmLog "Keyboard $Method returned $($result.ReturnValue)." }
}

function Send-KrbVmKey {
    param([Parameter(Mandatory)] [string[]] $Key)
    foreach ($name in $Key) {
        if (-not $script:KeyCodes.ContainsKey($name)) { throw "Unknown key $name." }
        Invoke-KrbVmKeyboard -Method TypeKey -Arguments @{ keyCode = [uint32] $script:KeyCodes[$name] }
        Start-Sleep -Milliseconds 700
    }
}

# A letter typed while a modifier is held (Windows+R, for example).
function Send-KrbVmChord {
    param(
        [Parameter(Mandatory)] [ValidateSet('Alt', 'Windows')] [string] $Modifier,
        [Parameter(Mandatory)] [ValidatePattern('^[A-Z]$')] [string] $Letter
    )
    Invoke-KrbVmKeyboard -Method PressKey -Arguments @{ keyCode = [uint32] $script:KeyCodes[$Modifier] }
    Invoke-KrbVmKeyboard -Method TypeKey -Arguments @{ keyCode = [uint32] [char] $Letter.ToUpperInvariant() }
    Invoke-KrbVmKeyboard -Method ReleaseKey -Arguments @{ keyCode = [uint32] $script:KeyCodes[$Modifier] }
    Start-Sleep -Milliseconds 700
}

# Alt plus a letter: the underlined shortcut of a button or check box.
function Send-KrbVmShortcut {
    param([Parameter(Mandatory)] [ValidatePattern('^[A-Z]$')] [string] $Letter)
    Send-KrbVmChord -Modifier Alt -Letter $Letter
}

function Send-KrbVmText {
    param([Parameter(Mandatory)] [string] $Text)
    Invoke-KrbVmKeyboard -Method TypeText -Arguments @{ asciiText = $Text }
    Start-Sleep -Seconds 1
}

# The centre, in screen pixels, of the lowest text line that matches the pattern, or $null.
function Find-KrbVmTextPoint {
    param([Parameter(Mandatory)] [System.Drawing.Bitmap] $Bitmap, [Parameter(Mandatory)] [string] $Pattern)
    $tsv = Invoke-KrbTesseract -Bitmap $Bitmap -Words
    $lines = @{}
    foreach ($row in ($tsv -split "`r?`n")) {
        $c = $row -split "`t"
        if ($c.Count -lt 12 -or $c[0] -ne '5' -or -not $c[11].Trim()) { continue }
        $key = $c[1..4] -join '.'
        if (-not $lines.ContainsKey($key)) { $lines[$key] = New-Object System.Collections.ArrayList }
        [void] $lines[$key].Add(@{ Text = $c[11]; Left = [int] $c[6]; Top = [int] $c[7]; Width = [int] $c[8]; Height = [int] $c[9] })
    }
    $target = $null
    foreach ($words in $lines.Values) {
        $line = ''
        $starts = @()
        foreach ($word in $words) { $starts += $line.Length; $line += $word.Text + ' ' }
        $match = [regex]::Match($line, $Pattern, 'IgnoreCase')
        if (-not $match.Success) { continue }
        $found = @(for ($i = 0; $i -lt $words.Count; $i++) {
                if ($starts[$i] + $words[$i].Text.Length -gt $match.Index -and $starts[$i] -lt $match.Index + $match.Length) { $words[$i] }
            })
        $first = $found[0]; $last = $found[$found.Count - 1]
        # The OCR image is twice the screen size.
        $point = @{ X = [int] (($first.Left + $last.Left + $last.Width) / 4); Y = [int] (($first.Top + $first.Height / 2) / 2) }
        if (-not $target -or $point.Y -gt $target.Y) { $target = $point }
    }
    return $target
}

# Clicks the lowest screen text that matches the pattern. Returns $false when nothing matches.
function Invoke-KrbVmClick {
    param([Parameter(Mandatory)] [string] $Pattern)
    $target = $null
    $bitmap = Get-KrbVmScreen
    if ($bitmap) {
        try { $target = Find-KrbVmTextPoint -Bitmap $bitmap -Pattern $Pattern } finally { $bitmap.Dispose() }
    }
    if (-not $target) { Write-KrbVmLog "Nothing on screen matches '$Pattern'."; return $false }
    $mouse = Get-CimAssociatedInstance -InputObject (Get-KrbVmSystem) -ResultClassName Msvm_SyntheticMouse | Select-Object -First 1
    $null = Invoke-CimMethod -InputObject $mouse -MethodName SetAbsolutePosition -Arguments @{ horizontalPosition = [int32] $target.X; verticalPosition = [int32] $target.Y }
    Start-Sleep -Milliseconds 300
    $null = Invoke-CimMethod -InputObject $mouse -MethodName ClickButton -Arguments @{ buttonIndex = [uint32] 1 }
    Write-KrbVmLog "Clicked '$Pattern' at $($target.X),$($target.Y)."
    Start-Sleep -Seconds 1
    return $true
}

# Checks OCR with a drawn screen, so that a problem shows before the long part of the test.
function Test-KrbVmOcr {
    $bitmap = New-Object System.Drawing.Bitmap(1024, 768)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.Clear([System.Drawing.Color]::FromArgb(24, 26, 31))
    $font = New-Object System.Drawing.Font('Segoe UI', 14)
    $graphics.DrawString('I accept the license terms', $font, [System.Drawing.Brushes]::White, 200, 500)
    $graphics.Dispose()
    try {
        $text = Invoke-KrbTesseract -Bitmap $bitmap
        if ($text -notmatch 'accept the license terms') { throw "OCR read '$text' instead of the drawn text." }
        $point = Find-KrbVmTextPoint -Bitmap $bitmap -Pattern 'accept the licen'
        if (-not $point -or $point.X -lt 200 -or $point.X -gt 500 -or $point.Y -lt 500 -or $point.Y -gt 530) {
            throw "OCR word position is wrong: $($point.X),$($point.Y)"
        }
        Write-KrbVmLog "OCR works: text read, word found at $($point.X),$($point.Y)."
    } finally { $bitmap.Dispose(); $font.Dispose() }
}

# Waits until the screen matches one of the patterns (checked in order) and returns its name,
# or 'off' when the VM has turned off.
function Wait-KrbVmScreen {
    param(
        [Parameter(Mandatory)] [string] $Stage,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Pattern,
        [int] $TimeoutMinutes = 5,
        [int] $IntervalSeconds = 5,
        [hashtable] $Keep = @{}
    )
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $text = ''
    while ((Get-Date) -lt $deadline) {
        if ((Get-VM -Name $script:Console.VmName).State -eq 'Off') { return 'off' }
        $text = Read-KrbVmScreen -Keep $Keep
        foreach ($name in @($Pattern.Keys)) {
            if ($text -match $Pattern[$name]) {
                Start-Sleep -Seconds 2
                $null = Read-KrbVmScreen -SaveAs "$Stage-$name"
                return $name
            }
        }
        Start-Sleep -Seconds $IntervalSeconds
    }
    $null = Read-KrbVmScreen -SaveAs "$Stage-timeout"
    throw "Timed out after $TimeoutMinutes minutes at '$Stage'. Screen: $text"
}

Export-ModuleMember -Function Initialize-KrbVmConsole, Write-KrbVmLog, Read-KrbVmScreen, Send-KrbVmKey,
    Send-KrbVmChord, Send-KrbVmShortcut, Send-KrbVmText, Invoke-KrbVmClick, Wait-KrbVmScreen, Test-KrbVmOcr
