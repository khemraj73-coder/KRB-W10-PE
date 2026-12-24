<#
.SYNOPSIS
    KRB-W10-PE installer front end for Windows PE.
.DESCRIPTION
    Opening screen (KrbSplash.cs), welcome, system check, edition, disk selection with explicit erase
    confirmation, then supported Windows Setup with a generated answer file. Also runs on a normal PC
    with -Preview (sample data, never starts Setup) and can save screenshots of every page, and
    frames of the opening screen, with -RenderTo.
#>
[CmdletBinding()]
param(
    [switch] $Preview,
    [string] $RenderTo,
    [ValidateSet('en', 'ne')] [string] $Language = 'en',
    [ValidatePattern('^\d{3,4}x\d{3,4}$')] [string] $PreviewSize = '1024x768'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

# ------------------------------------------------------------------------------------------ setup

$script:Root = $null
foreach ($candidate in @((Split-Path -Parent $PSScriptRoot), (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))) {
    if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'config\strings.json'))) { $script:Root = $candidate; break }
}
if (-not $script:Root) { throw 'KRB installer files are missing (config\strings.json).' }

$common = Join-Path $PSScriptRoot 'KrbCommon.psm1'
if (-not (Test-Path -LiteralPath $common)) { $common = Join-Path $PSScriptRoot '..\common\KrbCommon.psm1' }
Import-Module $common -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'KrbInstall.Core.psm1') -DisableNameChecking

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ('Krb.InstallerNative' -as [type])) {
    Add-Type -Namespace Krb -Name InstallerNative -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr hWnd);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr after, int x, int y, int width, int height, uint flags);
[System.Runtime.InteropServices.DllImport("gdi32.dll")] public static extern int AddFontResourceEx(string file, uint flags, System.IntPtr reserved);
[System.Runtime.InteropServices.DllImport("gdi32.dll")] public static extern bool RemoveFontResourceEx(string file, uint flags, System.IntPtr reserved);
[System.Runtime.InteropServices.DllImport("uxtheme.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern int SetWindowTheme(System.IntPtr hWnd, string appName, string idList);
'@
}
if (-not ('Krb.DarkComboBox' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System.Drawing;
using System.Windows.Forms;
namespace Krb {
    // A drop-down list whose button matches the dark theme: Windows draws it in light system colours.
    public class DarkComboBox : ComboBox {
        public Color Button = Color.Black;
        public Color Arrow = Color.White;
        public Color Border = Color.Gray;
        protected override void WndProc(ref Message m) {
            base.WndProc(ref m);
            if (m.Msg != 0x000F || !IsHandleCreated) return;   // WM_PAINT
            int width = SystemInformation.VerticalScrollBarWidth + 1;
            Rectangle area = new Rectangle(Width - width - 1, 1, width, Height - 2);
            int x = area.Left + area.Width / 2, y = area.Top + area.Height / 2;
            using (Graphics g = Graphics.FromHwnd(Handle)) {
                using (Brush b = new SolidBrush(Button)) g.FillRectangle(b, area);
                using (Brush b = new SolidBrush(Arrow)) g.FillPolygon(b, new Point[] { new Point(x - 4, y - 2), new Point(x + 5, y - 2), new Point(x, y + 3) });
                using (Pen p = new Pen(Border)) g.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
            }
        }
    }
}
'@
}
[void][Krb.InstallerNative]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

$logDir = Join-Path $env:TEMP 'KRB-Installer'
if (-not $Preview -and (Test-Path -LiteralPath 'X:\')) { $logDir = 'X:\krb\logs' }
Initialize-KrbLog -Path (Join-Path $logDir 'installer.log')
Write-KrbLog "KRB installer started (preview=$([bool]$Preview))" 'STEP'

$script:Strings = Read-KrbJson (Join-Path $script:Root 'config\strings.json')
$profileConfig = Read-KrbJson (Join-Path $script:Root 'config\profile.json')
$script:Palette = $profileConfig.design.palette

# Fonts: Poppins (bundled, covers Devanagari) with Segoe UI as fallback.
# An installed KRB system already has them; otherwise load the bundled copies and unload them on exit
# (a loaded font keeps its file locked).
$script:LoadedFonts = @()
if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'Fonts\Poppins-Regular.ttf'))) {
    foreach ($font in @(Get-ChildItem -Path (Join-Path $script:Root 'assets\fonts') -Filter *.ttf -Recurse -ErrorAction SilentlyContinue)) {
        if ([Krb.InstallerNative]::AddFontResourceEx($font.FullName, 0, [System.IntPtr]::Zero)) { $script:LoadedFonts += $font.FullName }
    }
}
# Noto Sans Devanagari draws the Nepali digits; Poppins draws them with Latin shapes. It is loaded
# only for the installer and never installed into Windows.
foreach ($font in @(Get-ChildItem -Path (Join-Path $script:Root 'assets\installer-font') -Filter *.ttf -ErrorAction SilentlyContinue)) {
    if ([Krb.InstallerNative]::AddFontResourceEx($font.FullName, 0, [System.IntPtr]::Zero)) { $script:LoadedFonts += $font.FullName }
}
function Remove-KrbInstallerFont {
    foreach ($path in $script:LoadedFonts) { [void][Krb.InstallerNative]::RemoveFontResourceEx($path, 0, [System.IntPtr]::Zero) }
}
$installed = @((New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object Name)
$script:FontName = @('Noto Sans Devanagari', 'Poppins', 'Segoe UI', 'Nirmala UI', 'Microsoft Sans Serif') | Where-Object { $installed -contains $_ } | Select-Object -First 1
if (-not $script:FontName) { $script:FontName = [System.Drawing.SystemFonts]::DefaultFont.FontFamily.Name }
Write-KrbLog "UI font: $($script:FontName)"

$script:State = @{
    Lang         = $Language
    Scale        = 1.0
    Contrast     = $false
    Page         = 'welcome'
    Source       = $null
    Images       = @()
    ImageIndex   = $null
    Checks       = @()
    Disks        = @()
    RamBytes     = 0
    Firmware     = 'UEFI'
    TweakProfile = 'standard'
    ProductKey   = ''
    Keyboard     = '0409:00000409'
    TimeZone     = Get-KrbDefaultTimeZone
    Mode         = 'erase'
    DiskNumber   = $null
    Acknowledged = $false
    Typed        = ''
    Progress     = @{}
    Message      = ''
    ExitCode     = 0
    ErrorLines   = @()
}

# ---------------------------------------------------------------------------------- strings/theme

function T {
    param([string] $Key)
    $table = $script:Strings.($script:State.Lang)
    $value = Get-KrbProp $table $Key
    if ($null -eq $value) { $value = Get-KrbProp $script:Strings.en $Key $Key }
    return $value
}

function Get-KrbColor {
    param([ValidateSet('background', 'surface', 'text', 'muted', 'accent', 'calm', 'danger', 'success', 'onAccent', 'side', 'disabled')] [string] $Role)
    if ($script:State.Contrast) {
        $hex = @{ background = '#000000'; surface = '#000000'; text = '#FFFFFF'; muted = '#FFFFFF'; accent = '#FFD400'; calm = '#8EE7FF'; danger = '#FF8A80'; success = '#7CFC9A'; onAccent = '#000000'; side = '#000000'; disabled = '#A6A6A6' }[$Role]
    } else {
        $p = $script:Palette
        $hex = @{ background = $p.background; surface = $p.surface; text = $p.text; muted = $p.muted; accent = $p.accent; calm = $p.calm; danger = '#FF8A7A'; success = '#8FD3A2'; onAccent = $p.background; side = $p.side; disabled = '#8793A0' }[$Role]
    }
    return [System.Drawing.ColorTranslator]::FromHtml($hex)
}

function Get-KrbFont {
    param([double] $Size, [switch] $Bold)
    $style = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
    return New-Object System.Drawing.Font($script:FontName, [single]($Size * $script:State.Scale), $style)
}

function px { param([double] $Value) return [int][math]::Round($Value * $script:State.Scale) }

# --------------------------------------------------------------------------------------- controls

function Invoke-Safely {
    param([scriptblock] $Action)
    try { & $Action }
    catch {
        Write-KrbLog $_.Exception.Message 'ERROR'
        Write-KrbLog $_.ScriptStackTrace 'ERROR'
        [void][System.Windows.Forms.MessageBox]::Show($script:Form, $_.Exception.Message, (T 'errorTitle'), 'OK', 'Error')
    }
}

function New-KrbLabel {
    param([string] $Text, [double] $Size = 10.5, [switch] $Bold, [string] $Role = 'text', [int] $Top = 4, [int] $Bottom = 4)
    $label = New-Object System.Windows.Forms.Label
    $label.AutoSize = $true
    $label.MaximumSize = New-Object System.Drawing.Size($script:ContentWidth, 0)
    $label.Font = Get-KrbFont $Size -Bold:$Bold
    $label.ForeColor = Get-KrbColor $Role
    $label.Text = $Text
    $label.UseMnemonic = $true
    $label.Margin = New-Object System.Windows.Forms.Padding(3, (px $Top), 3, (px $Bottom))
    return $label
}

function New-KrbButton {
    param([string] $Text, [scriptblock] $OnClick, [switch] $Primary, [int] $Width = 0)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.AccessibleName = $Text.Replace('&', '')
    $button.Font = Get-KrbFont 10.5 -Bold:$Primary
    $button.AutoSize = $true
    $button.AutoSizeMode = 'GrowAndShrink'
    $button.MinimumSize = New-Object System.Drawing.Size(([math]::Min((px ([math]::Max($Width, 110))), $script:ContentWidth)), (px 38))
    $button.Padding = New-Object System.Windows.Forms.Padding((px 10), 0, (px 10), 0)
    $button.Margin = New-Object System.Windows.Forms.Padding((px 4))
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 1
    if ($Primary) {
        $button.BackColor = Get-KrbColor 'accent'
        $button.ForeColor = Get-KrbColor 'onAccent'
        $button.FlatAppearance.BorderColor = Get-KrbColor 'accent'
    } else {
        $button.BackColor = Get-KrbColor 'surface'
        $button.ForeColor = Get-KrbColor 'text'
        $button.FlatAppearance.BorderColor = Get-KrbColor 'calm'
    }
    # A clear focus ring for keyboard users.
    $button.Add_Enter({ $this.FlatAppearance.BorderSize = 3; $this.FlatAppearance.BorderColor = Get-KrbColor 'text' })
    $button.Add_Leave({
            $this.FlatAppearance.BorderSize = 1
            if ($this.BackColor.ToArgb() -eq (Get-KrbColor 'accent').ToArgb()) { $this.FlatAppearance.BorderColor = Get-KrbColor 'accent' }
            else { $this.FlatAppearance.BorderColor = Get-KrbColor 'calm' }
        })
    if ($Primary) {
        # A disabled primary button loses its fill, so it never looks ready to press.
        $button.Add_EnabledChanged({
                $role = 'surface'; $border = 'disabled'
                if ($this.Enabled) { $role = 'accent'; $border = 'accent' }
                $this.BackColor = Get-KrbColor $role
                $this.FlatAppearance.BorderColor = Get-KrbColor $border
            })
        # Windows draws disabled text too dark to read on these colours.
        $button.Add_Paint({
                if ($this.Enabled) { return }
                $inner = New-Object System.Drawing.Rectangle(2, 2, ($this.Width - 4), ($this.Height - 4))
                $brush = New-Object System.Drawing.SolidBrush($this.BackColor)
                $_.Graphics.FillRectangle($brush, $inner)
                $brush.Dispose()
                $flags = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, HidePrefix'
                [System.Windows.Forms.TextRenderer]::DrawText($_.Graphics, $this.Text, $this.Font, $inner, (Get-KrbColor 'disabled'), $flags)
            })
    }
    if ($OnClick) { $button.Add_Click($OnClick) }
    return $button
}

function New-KrbChoice {
    param([ValidateSet('Radio', 'Check')] [string] $Kind, [string] $Text, [bool] $Checked)
    if ($Kind -eq 'Radio') { $c = New-Object System.Windows.Forms.RadioButton } else { $c = New-Object System.Windows.Forms.CheckBox }
    $c.Text = $Text
    $c.AccessibleName = $Text.Replace('&', '')
    $c.Font = Get-KrbFont 10.5
    $c.ForeColor = Get-KrbColor 'text'
    # Auto-sized radio buttons and check boxes clip long text instead of wrapping it: size them here.
    $room = New-Object System.Drawing.Size(($script:ContentWidth - (px 26)), [int]::MaxValue)
    $measured = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $c.Font, $room, [System.Windows.Forms.TextFormatFlags]::WordBreak)
    $c.Size = New-Object System.Drawing.Size($script:ContentWidth, ([math]::Max($measured.Height + (px 6), (px 24))))
    $c.Checked = $Checked
    $c.Margin = New-Object System.Windows.Forms.Padding(3, (px 4), 3, (px 4))
    return $c
}

function New-KrbTextBox {
    param([string] $Text, [string] $Name, [int] $Width = 360)
    $box = New-Object System.Windows.Forms.TextBox
    $box.Text = $Text
    $box.AccessibleName = $Name.Replace('&', '')
    $box.Font = Get-KrbFont 11
    $box.Width = [math]::Min((px $Width), $script:ContentWidth)
    $box.BorderStyle = 'FixedSingle'
    $box.BackColor = Get-KrbColor 'surface'
    $box.ForeColor = Get-KrbColor 'text'
    return $box
}

function New-KrbList {
    param([string] $Name, [string[]] $Items, [int] $Selected = -1, [int] $Height = 120)
    $list = New-Object System.Windows.Forms.ListBox
    $list.AccessibleName = $Name.Replace('&', '')
    $list.Font = Get-KrbFont 10.5
    $list.Width = $script:ContentWidth
    $list.Height = px $Height
    $list.BorderStyle = 'FixedSingle'
    $list.BackColor = Get-KrbColor 'surface'
    $list.ForeColor = Get-KrbColor 'text'
    $list.IntegralHeight = $false
    Set-KrbItemColors $list
    $list.HorizontalScrollbar = $true
    foreach ($item in $Items) { [void]$list.Items.Add($item) }
    $list.HorizontalExtent = (Get-KrbTextWidth -Items $Items -Font $list.Font) + (px 8)
    Set-KrbDarkScrollBars $list
    if ($Selected -ge 0 -and $Selected -lt $list.Items.Count) { $list.SelectedIndex = $Selected }
    return $list
}

function New-KrbCombo {
    param([string] $Name, [string[]] $Items, [int] $Selected = 0, [int] $Width)
    $combo = New-Object Krb.DarkComboBox
    $combo.DropDownStyle = 'DropDownList'
    $combo.FlatStyle = 'Flat'
    $combo.Font = Get-KrbFont 10.5
    $combo.Width = $Width
    $combo.BackColor = Get-KrbColor 'surface'
    $combo.ForeColor = Get-KrbColor 'text'
    $combo.Button = $combo.BackColor
    $combo.Arrow = $combo.ForeColor
    $combo.Border = Get-KrbColor 'calm'
    $combo.AccessibleName = $Name.Replace('&', '')
    Set-KrbItemColors $combo
    foreach ($item in $Items) { [void]$combo.Items.Add($item) }
    # Ten items at most; long names stay readable in the open list.
    $combo.IntegralHeight = $false
    $combo.DropDownHeight = $combo.ItemHeight * [math]::Min($Items.Count, 10) + 2
    $widest = (Get-KrbTextWidth -Items $Items -Font $combo.Font) + [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth + (px 8)
    $combo.DropDownWidth = [math]::Max($Width, [math]::Min($widest, $script:ContentWidth))
    Set-KrbDarkScrollBars $combo
    if ($Selected -ge 0 -and $Selected -lt $combo.Items.Count) { $combo.SelectedIndex = $Selected }
    return $combo
}

function Get-KrbTextWidth {
    param([string[]] $Items, $Font)
    $widest = 0
    foreach ($item in $Items) { $widest = [math]::Max($widest, [System.Windows.Forms.TextRenderer]::MeasureText($item, $Font).Width) }
    return $widest
}

# Draws list and drop-down items in the KRB colours, with the selection in the accent colour.
function Set-KrbItemColors {
    param($Control)
    $Control.DrawMode = 'OwnerDrawFixed'
    $Control.ItemHeight = [System.Windows.Forms.TextRenderer]::MeasureText('Ag', $Control.Font).Height + (px 2)
    $Control.Add_DrawItem({
            if ($_.Index -lt 0) { return }
            $back = Get-KrbColor 'surface'; $fore = Get-KrbColor 'text'
            if ($_.State -band [System.Windows.Forms.DrawItemState]::Selected) { $back = Get-KrbColor 'accent'; $fore = Get-KrbColor 'onAccent' }
            $brush = New-Object System.Drawing.SolidBrush($back)
            $_.Graphics.FillRectangle($brush, $_.Bounds)
            $brush.Dispose()
            $flags = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, NoPrefix'
            [System.Windows.Forms.TextRenderer]::DrawText($_.Graphics, [string] $this.Items[$_.Index], $this.Font, $_.Bounds, $fore, $flags)
        })
}

# Dark scroll bars where Windows has them (Windows PE keeps light ones).
function Set-KrbDarkScrollBars {
    param($Control)
    $Control.Add_HandleCreated({ [void][Krb.InstallerNative]::SetWindowTheme($this.Handle, 'DarkMode_Explorer', [NullString]::Value) })
}

function Add-KrbContent { param($Control) $script:Content.Controls.Add($Control) }

function Add-KrbFooter { param($Control, [switch] $Left) if ($Left) { $script:FooterLeft.Controls.Add($Control) } else { $script:FooterRight.Controls.Add($Control) } }

# ------------------------------------------------------------------------------------------ data

function Initialize-KrbData {
    if ($Preview) {
        $script:State.Source = [pscustomobject]@{ Root = 'D:\'; ImagePath = 'D:\sources\install.wim'; SetupPath = 'D:\setup.exe' }
        $script:State.Images = @([pscustomobject]@{ Index = 1; Name = 'Windows 10 Pro'; EditionId = 'Professional'; Version = '10.0.19045.3803' })
        $script:State.RamBytes = 3.9GB
        $script:State.Firmware = 'UEFI'
        $parts = @(
            [pscustomobject]@{ Number = 1; Type = 'System'; Letter = $null; Label = 'System'; FileSystem = 'FAT32'; SizeBytes = 100MB; UsedBytes = 40MB; HasWindows = $false }
            [pscustomobject]@{ Number = 3; Type = 'Basic'; Letter = 'C'; Label = 'Windows'; FileSystem = 'NTFS'; SizeBytes = 237GB; UsedBytes = 92GB; HasWindows = $true }
        )
        $script:State.Disks = @(
            [pscustomobject]@{ Number = 0; Name = 'Sample SATA SSD 256GB'; SizeBytes = 238.5GB; BusType = 'SATA'; SerialNumber = 'S1234'; UniqueId = 'U0'; PartitionStyle = 'GPT'; IsReadOnly = $false; IsOffline = $false; IsMediaDisk = $false; Partitions = $parts }
            [pscustomobject]@{ Number = 1; Name = 'Sample USB Drive'; SizeBytes = 29.3GB; BusType = 'USB'; SerialNumber = 'USB1'; UniqueId = 'U1'; PartitionStyle = 'MBR'; IsReadOnly = $false; IsOffline = $false; IsMediaDisk = $true; Partitions = @() }
        )
    } else {
        $script:State.Source = Find-KrbInstallSource
        $script:State.Images = @()
        if ($script:State.Source) {
            foreach ($image in @(Get-WindowsImage -ImagePath $script:State.Source.ImagePath)) {
                $detail = Get-WindowsImage -ImagePath $script:State.Source.ImagePath -Index $image.ImageIndex
                $script:State.Images += [pscustomobject]@{ Index = $image.ImageIndex; Name = $image.ImageName; EditionId = [string]$detail.EditionId; Version = [string]$detail.Version }
            }
        }
        $script:State.RamBytes = [double](Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
        if ((Get-KrbFirmwareType) -eq 1) { $script:State.Firmware = 'BIOS' } else { $script:State.Firmware = 'UEFI' }
        $mediaRoot = $null
        if ($script:State.Source) { $mediaRoot = $script:State.Source.Root }
        $script:State.Disks = @(Get-KrbDiskInventory -MediaRoot $mediaRoot)
        foreach ($d in $script:State.Disks) { Write-KrbLog ("Disk {0}: {1} {2} {3} media={4}" -f $d.Number, $d.Name, (Format-KrbSize $d.SizeBytes), $d.BusType, $d.IsMediaDisk) }
    }
    $script:TimeZones = @(Get-KrbTimeZoneChoices)
    Write-KrbLog "Time zones offered: $($script:TimeZones.Count)"
    $pro = @($script:State.Images | Where-Object { $_.EditionId -eq 'Professional' })
    if ($pro.Count) { $script:State.ImageIndex = $pro[0].Index }
    elseif ($script:State.Images.Count) { $script:State.ImageIndex = $script:State.Images[0].Index }
    if ($script:State.RamBytes -lt 6GB) { $script:State.TweakProfile = 'lite' }
    Update-KrbChecks
}

function Get-KrbSecureBootText {
    if ($Preview) { return @('pass', (T 'on')) }
    try {
        if (Confirm-SecureBootUEFI) { return @('pass', (T 'on')) }
        return @('warn', (T 'off'))
    } catch { return @('warn', (T 'notAvailable')) }
}

function Update-KrbChecks {
    $ramState = 'pass'
    $ramText = Format-KrbSize $script:State.RamBytes
    if ($script:State.RamBytes -lt 2GB) { $ramState = 'fail' } elseif ($script:State.RamBytes -lt 3.4GB) { $ramState = 'warn'; $ramText += ' - ' + (T 'ramLow') }
    $secure = Get-KrbSecureBootText
    $sourceState = 'fail'; $sourceText = T 'missing'
    if ($script:State.Source -and $script:State.Images.Count) {
        $sourceState = 'pass'
        $sourceText = '{0} - {1}' -f (T 'found'), $script:State.Source.ImagePath
    }
    $bigDisk = @($script:State.Disks | Where-Object { $_.SizeBytes -ge 32GB -and -not $_.IsMediaDisk })
    $diskState = 'fail'; $diskText = T 'missing'
    if ($bigDisk.Count) { $diskState = 'pass'; $diskText = (($bigDisk | ForEach-Object { '{0} {1} ({2})' -f (T 'disk'), $_.Number, (Format-KrbSize $_.SizeBytes) }) -join ', ') }
    $cpu = 'fail'
    if ([Environment]::Is64BitOperatingSystem) { $cpu = 'pass' }
    $script:State.Checks = @(
        [pscustomobject]@{ Name = 'chkCpu'; State = $cpu; Detail = 'x64' }
        [pscustomobject]@{ Name = 'chkRam'; State = $ramState; Detail = $ramText }
        [pscustomobject]@{ Name = 'chkFirmware'; State = 'pass'; Detail = $script:State.Firmware }
        [pscustomobject]@{ Name = 'chkSecureBoot'; State = $secure[0]; Detail = $secure[1] }
        [pscustomobject]@{ Name = 'chkSource'; State = $sourceState; Detail = $sourceText }
        [pscustomobject]@{ Name = 'chkDisk'; State = $diskState; Detail = $diskText }
    )
}

function Get-KrbSelectedDisk {
    return @($script:State.Disks | Where-Object { $_.Number -eq $script:State.DiskNumber }) | Select-Object -First 1
}

function Format-KrbDiskLine {
    param($Disk)
    $line = '{0} {1}: {2}  |  {3}  |  {4}' -f (T 'disk'), $Disk.Number, $Disk.Name, (Format-KrbSize $Disk.SizeBytes), $Disk.BusType
    $eligibility = Get-KrbDiskEligibility $Disk
    if (-not $eligibility.Eligible) { $line += '  |  ' + (T 'notUsable') }
    if (@($Disk.Partitions | Where-Object HasWindows).Count) { $line += '  |  ' + (T 'hasWindows') }
    return $line
}

function Format-KrbDiskDetails {
    param($Disk)
    $lines = @()
    if (-not $Disk.Partitions.Count) { $lines += (T 'diskEmpty') }
    else {
        $lines += (T 'diskContains') + ':'
        foreach ($p in $Disk.Partitions) {
            $name = @(@($(if ($p.Letter) { "$($p.Letter):" }), $p.Label) | Where-Object { $_ }) -join ' '
            if (-not $name) { $name = $p.Type }
            $text = '   - {0}  {1}  {2}' -f $name, (Format-KrbSize $p.SizeBytes), $p.FileSystem
            if ($p.UsedBytes) { $text += ' ({0} {1})' -f (Format-KrbSize $p.UsedBytes), (T 'used') }
            if ($p.HasWindows) { $text += ' - ' + (T 'hasWindows') }
            $lines += $text
        }
    }
    $eligibility = Get-KrbDiskEligibility $Disk
    if (-not $eligibility.Eligible) {
        $reasonKey = @{ media = 'reasonMedia'; usb = 'reasonUsb'; small = 'reasonSmall'; readonly = 'reasonReadonly' }[$eligibility.Reason]
        $lines += '{0}: {1}' -f (T 'notUsable'), (T $reasonKey)
    }
    return ($lines -join "`r`n")
}

# ------------------------------------------------------------------------------------------ pages

function Add-KrbWelcomePage {
    Add-KrbContent (New-KrbLabel (T 'welcomeTitle') 22 -Bold)
    Add-KrbContent (New-KrbLabel (T 'greeting') 14 -Role accent -Bottom 10)
    Add-KrbContent (New-KrbLabel (T 'welcomeBody') 11)
    Add-KrbContent (New-KrbLabel (T 'keyboardHelp') 9.5 -Role muted -Bottom 14)
    $install = New-KrbButton (T 'install') { Invoke-Safely { Show-KrbPage 'check' } } -Primary -Width 340
    Add-KrbContent $install
    Add-KrbContent (New-KrbButton (T 'repair') { Invoke-Safely { Start-KrbRepair } } -Width 340)
    Add-KrbContent (New-KrbButton (T 'standardSetup') { Invoke-Safely { Start-KrbStandardSetup } } -Width 340)
    Add-KrbContent (New-KrbButton (T 'commandPrompt') { Invoke-Safely { Start-Process cmd.exe } } -Width 340)
    Add-KrbFooter (New-KrbButton (T 'shutdown') { Invoke-Safely { Stop-KrbMachine -Shutdown } })
    Add-KrbFooter (New-KrbButton (T 'restart') { Invoke-Safely { Stop-KrbMachine } })
    # Accessibility tools, offered when this Windows PE image has them.
    if (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\Narrator.exe')) {
        Add-KrbFooter (New-KrbButton (T 'narrator') { Invoke-Safely { Start-KrbTool 'Narrator.exe' } }) -Left
    }
    if (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\osk.exe')) {
        Add-KrbFooter (New-KrbButton (T 'onScreenKeyboard') { Invoke-Safely { Start-KrbTool 'osk.exe' } }) -Left
    }
    $script:Form.AcceptButton = $install
    $script:FocusControl = $install
}

function Add-KrbCheckPage {
    Add-KrbContent (New-KrbLabel (T 'checkTitle') 20 -Bold)
    Add-KrbContent (New-KrbLabel (T 'checkIntro') 10.5 -Role muted -Bottom 12)
    $failed = $false
    foreach ($check in $script:State.Checks) {
        $role = @{ pass = 'success'; warn = 'accent'; fail = 'danger' }[$check.State]
        if ($check.State -eq 'fail') { $failed = $true }
        $mark = @{ pass = (T 'pass'); warn = (T 'warn'); fail = (T 'fail') }[$check.State]
        $row = New-KrbLabel ('[{0}]  {1}:  {2}' -f $mark, (T $check.Name), $check.Detail) 11 -Role $role
        $row.AccessibleName = '{0}: {1}, {2}' -f (T $check.Name), $check.Detail, $mark
        Add-KrbContent $row
    }
    $next = New-KrbButton (T 'next') { Invoke-Safely { Show-KrbPage 'edition' } } -Primary
    $next.Enabled = -not $failed
    Add-KrbFooter $next
    Add-KrbFooter (New-KrbButton (T 'back') { Invoke-Safely { Show-KrbPage 'welcome' } })
    Add-KrbFooter (New-KrbButton (T 'recheck') { Invoke-Safely { Invoke-KrbBusy { Initialize-KrbData }; Show-KrbPage 'check' } }) -Left
    $script:Form.AcceptButton = $next
    $script:FocusControl = $next
}

function Add-KrbEditionPage {
    Add-KrbContent (New-KrbLabel (T 'editionTitle') 20 -Bold)
    Add-KrbContent (New-KrbLabel (T 'editionIntro') 10 -Role muted)
    $items = @($script:State.Images | ForEach-Object { '{0}.  {1}   ({2})' -f $_.Index, $_.Name, $_.Version })
    $selected = 0
    for ($i = 0; $i -lt $script:State.Images.Count; $i++) { if ($script:State.Images[$i].Index -eq $script:State.ImageIndex) { $selected = $i } }
    # One image is the usual case: keep the list short so the whole page fits on 800x600.
    $list = New-KrbList -Name (T 'editionTitle') -Items $items -Selected $selected -Height $(if ($items.Count -gt 1) { 58 } else { 32 })
    $list.Add_SelectedIndexChanged({ if ($this.SelectedIndex -ge 0) { $script:State.ImageIndex = $script:State.Images[$this.SelectedIndex].Index } })
    Add-KrbContent $list

    Add-KrbContent (New-KrbLabel (T 'profileTitle') 12 -Bold -Top 10)
    $recommended = '  - ' + (T 'recommended')
    $standardText = T 'profileStandard'
    $liteText = T 'profileLite'
    if ($script:State.RamBytes -lt 6GB) { $liteText += $recommended } else { $standardText += $recommended }
    $standard = New-KrbChoice Radio $standardText ($script:State.TweakProfile -eq 'standard')
    $standard.Add_CheckedChanged({ if ($this.Checked) { $script:State.TweakProfile = 'standard' } })
    $lite = New-KrbChoice Radio $liteText ($script:State.TweakProfile -eq 'lite')
    $lite.Add_CheckedChanged({ if ($this.Checked) { $script:State.TweakProfile = 'lite' } })
    Add-KrbContent $standard
    Add-KrbContent $lite

    Add-KrbContent (New-KrbLabel (T 'productKey') 10.5 -Top 10 -Bottom 0)
    $key = New-KrbTextBox -Text $script:State.ProductKey -Name (T 'productKey')
    $key.CharacterCasing = 'Upper'
    $key.MaxLength = 29
    $key.Add_TextChanged({ $script:State.ProductKey = $this.Text })
    Add-KrbContent $key
    Add-KrbContent (New-KrbLabel (T 'productKeyHint') 9 -Role muted)

    # Keyboard and time zone side by side when there is room, so the page fits on 800x600.
    $columns = 1
    if ($script:ContentWidth -ge (px 500)) { $columns = 2 }
    $fieldWidth = [math]::Min((px 360), [int](($script:ContentWidth - (px 24)) / $columns))
    $script:KeyboardChoices = @(
        @{ Text = 'English (US)'; Value = '0409:00000409' }
        @{ Text = 'English (US) + Nepali'; Value = '0409:00000409;0461:00000461' }
        @{ Text = 'English (United Kingdom)'; Value = '0809:00000809' }
        @{ Text = 'English (India)'; Value = '4009:00004009' }
    )
    $selectedKeyboard = 0
    for ($i = 0; $i -lt $script:KeyboardChoices.Count; $i++) { if ($script:KeyboardChoices[$i].Value -eq $script:State.Keyboard) { $selectedKeyboard = $i } }
    $keyboard = New-KrbCombo -Name (T 'keyboardLabel') -Items @($script:KeyboardChoices | ForEach-Object { $_.Text }) -Selected $selectedKeyboard -Width $fieldWidth
    $keyboard.Add_SelectedIndexChanged({ $script:State.Keyboard = $script:KeyboardChoices[$this.SelectedIndex].Value })
    $selectedZone = 0
    for ($i = 0; $i -lt $script:TimeZones.Count; $i++) { if ($script:TimeZones[$i].Id -eq $script:State.TimeZone) { $selectedZone = $i } }
    $zone = New-KrbCombo -Name (T 'timeZoneLabel') -Items @($script:TimeZones | ForEach-Object { $_.Name }) -Selected $selectedZone -Width $fieldWidth
    $zone.Add_SelectedIndexChanged({ $script:State.TimeZone = $script:TimeZones[$this.SelectedIndex].Id })

    $fields = New-Object System.Windows.Forms.TableLayoutPanel
    $fields.AutoSize = $true
    $fields.AutoSizeMode = 'GrowAndShrink'
    $fields.Margin = New-Object System.Windows.Forms.Padding(0)
    $fields.ColumnCount = $columns
    $fields.RowCount = 4 / $columns
    # Label then box, in tab order: Alt plus the label's letter moves to its box.
    $controls = @((New-KrbLabel (T 'keyboardLabel') 10.5 -Top 8 -Bottom 0), $keyboard, (New-KrbLabel (T 'timeZoneLabel') 10.5 -Top 8 -Bottom 0), $zone)
    for ($i = 0; $i -lt $controls.Count; $i++) {
        if ($controls[$i] -is [System.Windows.Forms.Label]) { $controls[$i].MaximumSize = New-Object System.Drawing.Size($fieldWidth, 0) }
        if ($columns -eq 2) { $fields.Controls.Add($controls[$i], [int][math]::Floor($i / 2), $i % 2) }
        else { $fields.Controls.Add($controls[$i], 0, $i) }
    }
    Add-KrbContent $fields

    $next = New-KrbButton (T 'next') {
        Invoke-Safely {
            if (-not (Test-KrbProductKeyFormat $script:State.ProductKey)) { throw (T 'productKeyInvalid') }
            Show-KrbPage 'disk'
        }
    } -Primary
    $next.Enabled = [bool]$script:State.ImageIndex
    Add-KrbFooter $next
    Add-KrbFooter (New-KrbButton (T 'back') { Invoke-Safely { Show-KrbPage 'check' } })
    $script:Form.AcceptButton = $next
    $script:FocusControl = $next
}

function Update-KrbDiskPage {
    $disk = Get-KrbSelectedDisk
    $erase = $script:State.Mode -eq 'erase'
    $script:DiskList.Enabled = $erase
    $script:DiskDetails.Text = ''
    $ok = -not $erase
    if ($erase -and $disk) {
        $script:DiskDetails.Text = Format-KrbDiskDetails $disk
        $ok = (Get-KrbDiskEligibility $disk).Eligible
        $script:DiskDetails.ForeColor = Get-KrbColor $(if ($ok) { 'muted' } else { 'danger' })
    }
    $script:NextButton.Enabled = $ok
}

function Add-KrbDiskPage {
    Add-KrbContent (New-KrbLabel (T 'diskTitle') 20 -Bold -Bottom 8)
    $erase = New-KrbChoice Radio (T 'modeErase') ($script:State.Mode -eq 'erase')
    $erase.Add_CheckedChanged({ if ($this.Checked) { $script:State.Mode = 'erase'; Update-KrbDiskPage } })
    $manual = New-KrbChoice Radio (T 'modeManual') ($script:State.Mode -eq 'manual')
    $manual.Add_CheckedChanged({ if ($this.Checked) { $script:State.Mode = 'manual'; $script:State.DiskNumber = $null; $script:DiskList.ClearSelected(); Update-KrbDiskPage } })
    Add-KrbContent $erase
    Add-KrbContent $manual
    Add-KrbContent (New-KrbLabel (T 'diskList') 10 -Role muted -Top 8 -Bottom 2)
    $items = @($script:State.Disks | ForEach-Object { Format-KrbDiskLine $_ })
    $selected = -1
    for ($i = 0; $i -lt $script:State.Disks.Count; $i++) { if ($script:State.Disks[$i].Number -eq $script:State.DiskNumber) { $selected = $i } }
    $script:DiskList = New-KrbList -Name (T 'diskList') -Items $items -Selected $selected -Height 110
    $script:DiskList.Add_SelectedIndexChanged({
            if ($this.SelectedIndex -ge 0) { $script:State.DiskNumber = $script:State.Disks[$this.SelectedIndex].Number; $script:State.Acknowledged = $false; $script:State.Typed = '' }
            Update-KrbDiskPage
        })
    Add-KrbContent $script:DiskList
    if (-not $script:State.Disks.Count) { Add-KrbContent (New-KrbLabel (T 'noDisk') 10 -Role danger) }
    $script:DiskDetails = New-KrbLabel '' 10 -Role muted -Top 8
    Add-KrbContent $script:DiskDetails

    $script:NextButton = New-KrbButton (T 'next') { Invoke-Safely { $script:State.Acknowledged = $false; $script:State.Typed = ''; Show-KrbPage 'confirm' } } -Primary
    Add-KrbFooter $script:NextButton
    Add-KrbFooter (New-KrbButton (T 'back') { Invoke-Safely { Show-KrbPage 'edition' } })
    Update-KrbDiskPage
    $script:Form.AcceptButton = $script:NextButton
    $script:FocusControl = $script:DiskList
    if ($script:State.Mode -eq 'manual') { $script:FocusControl = $manual }
}

function Update-KrbConfirm {
    $script:StartButton.Enabled = ($script:State.Mode -eq 'manual') -or (Test-KrbEraseConfirmation -Acknowledged $script:State.Acknowledged -Typed $script:State.Typed)
}

function Add-KrbConfirmPage {
    Add-KrbContent (New-KrbLabel (T 'confirmTitle') 20 -Bold -Bottom 8)
    $image = @($script:State.Images | Where-Object { $_.Index -eq $script:State.ImageIndex }) | Select-Object -First 1
    $profileText = @{ standard = 'Standard'; lite = 'Lite' }[$script:State.TweakProfile]
    Add-KrbContent (New-KrbLabel ('{0}: {1}' -f (T 'summaryEdition'), $(if ($image) { $image.Name })) 11)
    $zoneName = @($script:TimeZones | Where-Object { $_.Id -eq $script:State.TimeZone } | ForEach-Object { $_.Name }) | Select-Object -First 1
    Add-KrbContent (New-KrbLabel ('{0}: {1}   |   {2}: {3}' -f (T 'summaryProfile'), $profileText, (T 'summaryTimeZone'), $zoneName) 11)
    $focus = $null
    if ($script:State.Mode -eq 'erase') {
        $disk = Get-KrbSelectedDisk
        Add-KrbContent (New-KrbLabel (T 'eraseWarning') 12 -Bold -Role danger -Top 10)
        Add-KrbContent (New-KrbLabel ('{0}: {1}   {2}   {3}' -f (T 'summaryDisk'), (Format-KrbDiskLine $disk), $disk.SerialNumber, $disk.PartitionStyle) 11 -Role danger)
        Add-KrbContent (New-KrbLabel (Format-KrbDiskDetails $disk) 9.5 -Role muted)
        $ack = New-KrbChoice Check (T 'acknowledge') $script:State.Acknowledged
        $ack.Add_CheckedChanged({ $script:State.Acknowledged = $this.Checked; Update-KrbConfirm })
        Add-KrbContent $ack
        Add-KrbContent (New-KrbLabel (T 'typeErase') 10.5 -Top 6 -Bottom 0)
        $typed = New-KrbTextBox -Text $script:State.Typed -Name (T 'typeErase') -Width 200
        $typed.Add_TextChanged({ $script:State.Typed = $this.Text; Update-KrbConfirm })
        Add-KrbContent $typed
        $focus = $ack
    } else {
        Add-KrbContent (New-KrbLabel (T 'manualNote') 11 -Role accent -Top 10)
    }
    Add-KrbContent (New-KrbLabel (T 'licenceNote') 9.5 -Role muted -Top 10)
    $script:StartButton = New-KrbButton (T 'start') { Invoke-Safely { Start-KrbInstallation } } -Primary
    Add-KrbFooter $script:StartButton
    $back = New-KrbButton (T 'back') { Invoke-Safely { Show-KrbPage 'disk' } }
    Add-KrbFooter $back
    Update-KrbConfirm
    # No Enter shortcut here: starting must be a deliberate action.
    $script:Form.AcceptButton = $null
    if (-not $focus) { $focus = $back }
    $script:FocusControl = $focus
}

function Add-KrbInstallPage {
    Add-KrbContent (New-KrbLabel (T 'installTitle') 20 -Bold -Bottom 10)
    foreach ($step in 'stepVerify', 'stepAnswer', 'stepSetup') {
        $state = Get-KrbProp $script:State.Progress $step 'waiting'
        $mark = @{ waiting = '   '; running = '>> '; done = 'OK '; failed = 'X  ' }[$state]
        $role = @{ waiting = 'muted'; running = 'accent'; done = 'success'; failed = 'danger' }[$state]
        Add-KrbContent (New-KrbLabel ($mark + (T $step)) 12 -Role $role)
    }
    Add-KrbContent (New-KrbLabel (T 'setupRunning') 10.5 -Role muted -Top 14)
}

function Add-KrbDonePage {
    Add-KrbContent (New-KrbLabel (T 'doneTitle') 22 -Bold)
    Add-KrbContent (New-KrbLabel (T 'greeting') 14 -Role accent -Bottom 10)
    Add-KrbContent (New-KrbLabel (T 'doneBody') 11)
    $script:CountdownLabel = New-KrbLabel ((T 'restartIn') -f 60) 11 -Role muted -Top 12
    Add-KrbContent $script:CountdownLabel
    $restart = New-KrbButton (T 'restartNow') { Invoke-Safely { Stop-KrbMachine } } -Primary
    Add-KrbFooter $restart
    Add-KrbFooter (New-KrbButton (T 'shutdown') { Invoke-Safely { $script:Countdown.Stop(); Stop-KrbMachine -Shutdown } })
    $script:Form.AcceptButton = $restart
    $script:FocusControl = $restart
    $script:SecondsLeft = 60
    if (-not $RenderTo) {
        $script:Countdown = New-Object System.Windows.Forms.Timer
        $script:Countdown.Interval = 1000
        $script:Countdown.Add_Tick({
                $script:SecondsLeft--
                if ($script:State.Page -ne 'done') { $this.Stop(); return }
                $script:CountdownLabel.Text = (T 'restartIn') -f $script:SecondsLeft
                if ($script:SecondsLeft -le 0) { $this.Stop(); Invoke-Safely { Stop-KrbMachine } }
            })
        $script:Countdown.Start()
    }
}

function Add-KrbFailPage {
    Add-KrbContent (New-KrbLabel (T 'failTitle') 22 -Bold -Role danger)
    Add-KrbContent (New-KrbLabel ((T 'failBody') -f (Format-KrbExitCode $script:State.ExitCode)) 12)
    if ($script:State.Mode -eq 'erase') { Add-KrbContent (New-KrbLabel (T 'failUnchanged') 10.5 -Role muted) }
    Add-KrbContent (New-KrbLabel (T 'failNext') 10.5 -Role muted)
    if ($script:State.ErrorLines.Count) {
        $box = New-Object System.Windows.Forms.TextBox
        $box.Multiline = $true
        $box.ReadOnly = $true
        $box.ScrollBars = 'Vertical'
        $box.WordWrap = $true
        Set-KrbDarkScrollBars $box
        $box.Width = $script:ContentWidth
        $box.Height = px 160
        $box.Font = New-Object System.Drawing.Font('Consolas', 9)
        $box.BackColor = Get-KrbColor 'surface'
        $box.ForeColor = Get-KrbColor 'text'
        $box.Text = $script:State.ErrorLines -join "`r`n"
        $box.AccessibleName = 'Setup error log'
        Add-KrbContent $box
    }
    if ($script:State.Message) { Add-KrbContent (New-KrbLabel $script:State.Message 10 -Role accent) }
    $retry = New-KrbButton (T 'retry') { Invoke-Safely { $script:State.Message = ''; Invoke-KrbBusy { Initialize-KrbData }; Show-KrbPage 'disk' } } -Primary
    Add-KrbFooter $retry
    Add-KrbFooter (New-KrbButton (T 'restart') { Invoke-Safely { Stop-KrbMachine } })
    Add-KrbFooter (New-KrbButton (T 'commandPrompt') { Invoke-Safely { Start-Process cmd.exe } }) -Left
    Add-KrbFooter (New-KrbButton (T 'copyLogs') { Invoke-Safely { Save-KrbLogs; Show-KrbPage 'fail' } }) -Left
    $script:Form.AcceptButton = $retry
    $script:FocusControl = $retry
}

# ----------------------------------------------------------------------------------------- actions

function Invoke-KrbBusy {
    param([scriptblock] $Action)
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try { & $Action } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Start-KrbTool {
    param([string] $Name)
    Start-Process -FilePath (Join-Path $env:SystemRoot "System32\$Name")
}

function Stop-KrbMachine {
    param([switch] $Shutdown)
    Write-KrbLog "Leaving installer (shutdown=$([bool]$Shutdown))"
    if ($Preview) { $script:Form.Close(); return }
    $verb = if ($Shutdown) { 'shutdown' } else { 'reboot' }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wpeutil.exe') -ArgumentList $verb -WindowStyle Hidden
    $script:Form.Close()
    Start-Sleep -Seconds 60
}

function Start-KrbRepair {
    $recovery = Join-Path $env:SystemDrive 'sources\recovery\recenv.exe'
    if (Test-Path -LiteralPath $recovery) { Start-Process -FilePath $recovery; return }
    Start-KrbStandardSetup
}

function Get-KrbSetupPath {
    foreach ($candidate in @((Join-Path $env:SystemDrive 'sources\setup.exe'), (Join-Path $env:SystemDrive 'setup.exe'),
            $(if ($script:State.Source) { $script:State.Source.SetupPath }))) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    throw 'Windows Setup was not found.'
}

# Runs Windows Setup while keeping this window out of its way. Calls $OnExit with the exit code.
function Invoke-KrbSetup {
    param([string[]] $Arguments, [scriptblock] $OnExit)
    $path = Get-KrbSetupPath
    Write-KrbLog "Starting $path $($Arguments -join ' ')" 'STEP'
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $path
    $info.Arguments = (@($Arguments | ForEach-Object { ConvertTo-KrbArgument $_ }) -join ' ')
    $info.UseShellExecute = $false
    $script:SetupProcess = [System.Diagnostics.Process]::Start($info)
    $script:SetupExit = $OnExit
    $script:SetupStarted = Get-Date
    $script:Form.Hide()
    $script:SetupTimer = New-Object System.Windows.Forms.Timer
    $script:SetupTimer.Interval = 2000
    $script:SetupTimer.Add_Tick({
            if (-not $script:SetupProcess.HasExited) { return }
            $running = @(Get-Process -Name setup, setuphost, setupprep -ErrorAction SilentlyContinue)
            if ($running.Count) { return }
            $this.Stop()
            $code = $script:SetupProcess.ExitCode
            Write-KrbLog "Windows Setup exited with $(Format-KrbExitCode $code) after $([int]((Get-Date) - $script:SetupStarted).TotalSeconds) s" 'STEP'
            $script:Form.Show()
            Set-KrbKeyboardFocus
            Invoke-Safely { & $script:SetupExit $code }
        })
    $script:SetupTimer.Start()
}

function Start-KrbStandardSetup {
    Invoke-KrbSetup -Arguments @() -OnExit { param($code) Show-KrbPage 'welcome' }
}

function Set-KrbProgress {
    param([string] $Step, [string] $State)
    $script:State.Progress[$Step] = $State
    Show-KrbPage 'install'
    [System.Windows.Forms.Application]::DoEvents()
}

function Start-KrbInstallation {
    $script:State.Progress = @{}
    $erase = $script:State.Mode -eq 'erase'
    if ($erase -and -not (Test-KrbEraseConfirmation -Acknowledged $script:State.Acknowledged -Typed $script:State.Typed)) { return }
    Set-KrbProgress 'stepVerify' 'running'

    $arguments = @{ TweakProfile = $script:State.TweakProfile; ImageIndex = $script:State.ImageIndex; InputLocale = $script:State.Keyboard; TimeZone = $script:State.TimeZone; Firmware = $script:State.Firmware; ProductKey = $script:State.ProductKey.Trim() }
    if ($erase) {
        $expected = Get-KrbSelectedDisk
        if (-not $Preview) {
            $current = @(Get-KrbDiskInventory -MediaRoot $script:State.Source.Root | Where-Object { $_.Number -eq $expected.Number }) | Select-Object -First 1
            if (-not (Test-KrbSameDisk -Expected $expected -Current $current) -or -not (Get-KrbDiskEligibility $current).Eligible) {
                Initialize-KrbData
                $script:State.DiskNumber = $null
                $script:State.Typed = ''; $script:State.Acknowledged = $false
                [void][System.Windows.Forms.MessageBox]::Show($script:Form, (T 'diskChanged'), (T 'errorTitle'), 'OK', 'Warning')
                Show-KrbPage 'disk'
                return
            }
        }
        $arguments.DiskNumber = $expected.Number
        $arguments.DiskSizeBytes = $expected.SizeBytes
        Write-KrbLog ("User confirmed ERASE of disk {0} ({1}, {2}, serial {3})" -f $expected.Number, $expected.Name, (Format-KrbSize $expected.SizeBytes), $expected.SerialNumber) 'STEP'
    }
    Set-KrbProgress 'stepVerify' 'done'
    Set-KrbProgress 'stepAnswer' 'running'
    $unattend = New-KrbUnattend @arguments
    $path = Join-Path $logDir 'unattend.xml'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
    [System.IO.File]::WriteAllText($path, $unattend, (New-Object System.Text.UTF8Encoding($false)))
    Set-KrbProgress 'stepAnswer' 'done'
    Set-KrbProgress 'stepSetup' 'running'
    if ($Preview) { Set-KrbProgress 'stepSetup' 'done'; Show-KrbPage 'done'; return }

    Invoke-KrbSetup -Arguments @("/unattend:$path", '/noreboot') -OnExit {
        param($code)
        if ($code -eq 0) { $script:State.Progress.stepSetup = 'done'; Copy-KrbInstallerLog; Show-KrbPage 'done'; return }
        $script:State.ExitCode = $code
        $logs = @("$env:SystemDrive\Windows\Panther\setuperr.log", "$env:SystemDrive\`$WINDOWS.~BT\Sources\Panther\setuperr.log", "$env:SystemDrive\Windows\Panther\setupact.log")
        foreach ($drive in @(Get-PSDrive -PSProvider FileSystem | ForEach-Object Root)) { $logs += (Join-Path $drive '$WINDOWS.~BT\Sources\Panther\setuperr.log') }
        $script:State.ErrorLines = @(Get-KrbSetupErrorSummary -Candidates $logs -Lines 12)
        Show-KrbPage 'fail'
    }
}

# Windows PE is lost at restart: keep the installer's log with the new installation.
function Copy-KrbInstallerLog {
    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if (-not $drive.IsReady -or $drive.Name.TrimEnd('\') -eq $env:SystemDrive) { continue }
        try {
            # Only the installation made now has a new KRB answer file.
            $answer = [System.IO.Path]::Combine($drive.Name, 'Windows\Panther\unattend.xml')
            if (-not [System.IO.File]::Exists($answer) -or [System.IO.File]::GetLastWriteTime($answer) -lt $script:SetupStarted.AddMinutes(-5)) { continue }
            if (-not [System.IO.File]::ReadAllText($answer).Contains('Invoke-KrbSpecialize')) { continue }
            $folder = [System.IO.Path]::Combine($drive.Name, 'ProgramData\KRB\logs')
            [void][System.IO.Directory]::CreateDirectory($folder)
            Write-KrbLog "Saving the installer log to $folder"
            [System.IO.File]::Copy((Get-KrbLogPath), [System.IO.Path]::Combine($folder, 'installer.log'), $true)
        } catch { Write-KrbLog "Cannot save the installer log on $($drive.Name): $($_.Exception.Message)" 'WARN' }
    }
}

function Save-KrbLogs {
    $targets = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveType -eq 'Removable' -and $_.DriveLetter } | ForEach-Object { "$($_.DriveLetter):\" })
    if ($script:State.Source) { $targets += $script:State.Source.Root }
    foreach ($drive in $targets) {
        $folder = Join-Path $drive ('KRB-logs-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        try {
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            Copy-Item -Path (Join-Path $logDir '*') -Destination $folder -Force -ErrorAction SilentlyContinue
            foreach ($panther in @("$env:SystemDrive\Windows\Panther", "$env:SystemDrive\`$WINDOWS.~BT\Sources\Panther")) {
                if (Test-Path -LiteralPath $panther) { Copy-Item -Path "$panther\*.log" -Destination $folder -Force -ErrorAction SilentlyContinue }
            }
            # Never copy the answer file: it may contain the product key.
            Remove-Item -LiteralPath (Join-Path $folder 'unattend.xml') -Force -ErrorAction SilentlyContinue
            $script:State.Message = (T 'logsSaved') -f $folder
            return
        } catch { Write-KrbLog "Cannot write logs to ${drive}: $($_.Exception.Message)" 'WARN' }
    }
    $script:State.Message = T 'logsFailed'
}

# ------------------------------------------------------------------------------------------ window

# In Windows PE the console that started the installer has the keyboard. Take it while the console is
# still in front (Windows allows that), then hide the console; otherwise keys do nothing until a click.
function Set-KrbKeyboardFocus {
    $handle = $script:Form.Handle
    [void][Krb.InstallerNative]::SetForegroundWindow($handle)
    $script:Form.Activate()
    [void][Krb.InstallerNative]::ShowWindow([Krb.InstallerNative]::GetConsoleWindow(), 0)
    if ([Krb.InstallerNative]::GetForegroundWindow() -ne $handle) {
        # Restoring a minimised window activates it.
        [void][Krb.InstallerNative]::ShowWindow($handle, 6)
        [void][Krb.InstallerNative]::ShowWindow($handle, 9)
        [void][Krb.InstallerNative]::SetForegroundWindow($handle)
    }
    Write-KrbLog "Installer has the keyboard: $([Krb.InstallerNative]::GetForegroundWindow() -eq $handle)"
}

function Set-KrbSidebar {
    $script:Sidebar.Controls.Clear()
    $script:Sidebar.BackColor = Get-KrbColor 'side'
    # Narrower on small screens, to leave room for the pages.
    $script:Sidebar.Width = px $(if ($script:Form.ClientSize.Width -lt 900) { 190 } else { 230 })
    $logoPath = Join-Path $script:Root 'assets\branding\krb-mark-256.png'
    if (Test-Path -LiteralPath $logoPath) {
        $logo = New-Object System.Windows.Forms.PictureBox
        $logo.Image = [System.Drawing.Image]::FromFile($logoPath)
        $logo.SizeMode = 'Zoom'
        # Large text on a small screen: a smaller logo keeps all the steps visible.
        $logoSize = px $(if ($script:Form.ClientSize.Height -lt (px 520)) { 64 } else { 120 })
        $logo.Size = New-Object System.Drawing.Size($logoSize, $logoSize)
        $logo.Margin = New-Object System.Windows.Forms.Padding((px 4), 0, 0, (px 8))
        $logo.AccessibleName = 'KRB-W10-PE logo'
        $script:Sidebar.Controls.Add($logo)
    }
    $name = New-KrbLabel 'KRB-W10-PE' 17 -Bold -Bottom 0
    $script:Sidebar.Controls.Add($name)
    $tag = New-KrbLabel (T 'tagline') 9 -Role muted -Bottom 18
    $tag.MaximumSize = New-Object System.Drawing.Size(($script:Sidebar.Width - (px 30)), 0)
    $script:Sidebar.Controls.Add($tag)
    $order = 'welcome', 'check', 'edition', 'disk', 'confirm', 'install'
    $current = $script:State.Page
    if (@('done', 'fail') -contains $current) { $current = 'install' }
    for ($i = 0; $i -lt $order.Count; $i++) {
        $key = 'step' + $order[$i].Substring(0, 1).ToUpper() + $order[$i].Substring(1)
        $role = 'muted'
        $prefix = "$($i + 1).  "
        if ($order[$i] -eq $current) { $role = 'accent'; $prefix = "$($i + 1)>  " }
        $script:Sidebar.Controls.Add((New-KrbLabel ($prefix + (T $key)) 11 -Role $role -Bold:($order[$i] -eq $current)))
    }
}

function Set-KrbTopBar {
    $script:TopBar.Controls.Clear()
    $language = New-KrbButton (T 'otherLanguage') {
        Invoke-Safely {
            if ($script:State.Lang -eq 'en') { $script:State.Lang = 'ne' } else { $script:State.Lang = 'en' }
            Update-KrbChecks
            Show-KrbPage $script:State.Page
        }
    }
    $size = New-KrbButton (T 'textSize') {
        Invoke-Safely {
            $script:State.Scale = @{ '1' = 1.2; '1.2' = 1.4; '1.4' = 1.0 }[[string]$script:State.Scale]
            Show-KrbPage $script:State.Page
        }
    }
    $contrast = New-KrbButton (T 'contrast') { Invoke-Safely { $script:State.Contrast = -not $script:State.Contrast; Show-KrbPage $script:State.Page } }
    foreach ($b in $language, $size, $contrast) { $b.MinimumSize = New-Object System.Drawing.Size(0, (px 30)); $b.Font = Get-KrbFont 9; $script:TopBar.Controls.Add($b) }
}

# Narrow screens or large text: the secondary buttons move to a second row instead of being cut off.
function Set-KrbFooterRows {
    $room = $script:Form.ClientSize.Width - $script:Sidebar.Width - $script:Footer.Padding.Horizontal
    $width = 0
    foreach ($panel in $script:FooterLeft, $script:FooterRight) {
        $panel.WrapContents = $false
        $panel.MaximumSize = [System.Drawing.Size]::Empty
        $width += $panel.PreferredSize.Width
    }
    $stack = $width -gt $room
    foreach ($panel in $script:FooterLeft, $script:FooterRight) {
        if ($stack) { $panel.WrapContents = $true; $panel.MaximumSize = New-Object System.Drawing.Size($room, 0) }
        $script:Footer.SetColumnSpan($panel, $(if ($stack) { 2 } else { 1 }))
    }
    $script:Footer.RowCount = $(if ($stack) { 2 } else { 1 })
    $script:Footer.SetCellPosition($script:FooterRight, (New-Object System.Windows.Forms.TableLayoutPanelCellPosition($(if ($stack) { 0 } else { 1 }), 0)))
    $script:Footer.SetCellPosition($script:FooterLeft, (New-Object System.Windows.Forms.TableLayoutPanelCellPosition(0, $(if ($stack) { 1 } else { 0 }))))
}

# Names of buttons and page controls that the current layout cuts off (checked while rendering).
function Get-KrbCutOffControl {
    foreach ($panel in $script:FooterLeft, $script:FooterRight) {
        foreach ($c in $panel.Controls) {
            $onForm = $script:Form.RectangleToClient($panel.RectangleToScreen($c.Bounds))
            if (-not $panel.ClientRectangle.Contains($c.Bounds) -or -not $script:Form.ClientRectangle.Contains($onForm)) { "$($c.GetType().Name) $($c.Text)" }
        }
    }
    foreach ($c in $script:Content.Controls) { if ($c.Right -gt $script:Content.ClientSize.Width) { "$($c.GetType().Name) $($c.Text)" } }
    foreach ($c in $script:Sidebar.Controls) { if ($c.Bottom -gt $script:Sidebar.ClientSize.Height) { "$($c.GetType().Name) $($c.Text)" } }
}

function Show-KrbPage {
    param([string] $Name)
    $script:State.Page = $Name
    $script:Form.SuspendLayout()
    foreach ($panel in $script:Content, $script:FooterLeft, $script:FooterRight) {
        $old = @($panel.Controls | ForEach-Object { $_ })
        $panel.Controls.Clear()
        foreach ($c in $old) { $c.Dispose() }
    }
    $script:Form.BackColor = Get-KrbColor 'background'
    $script:Content.BackColor = Get-KrbColor 'background'
    $script:Footer.BackColor = Get-KrbColor 'background'
    $script:TopBar.BackColor = Get-KrbColor 'background'
    Set-KrbSidebar
    Set-KrbTopBar
    $script:ContentWidth = [math]::Max(360, $script:Form.ClientSize.Width - $script:Sidebar.Width - (px 90))
    $script:FocusControl = $null
    $builder = 'Add-Krb' + $Name.Substring(0, 1).ToUpper() + $Name.Substring(1) + 'Page'
    & $builder
    Set-KrbFooterRows
    $script:Form.ResumeLayout($true)
    if ($script:FocusControl) { $script:Form.ActiveControl = $script:FocusControl }
    Write-KrbLog "Page: $Name"
}

# The whole screen, or the -PreviewSize area at its top left corner.
function Get-KrbScreenBounds {
    if (-not $Preview) { return [System.Windows.Forms.Screen]::PrimaryScreen.Bounds }
    $width, $height = $PreviewSize -split 'x'
    return New-Object System.Drawing.Rectangle(0, 0, ([int] $width), ([int] $height))
}

function New-KrbWindow {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'KRB-W10-PE Setup'
    $form.AccessibleName = 'KRB-W10-PE Setup'
    $form.FormBorderStyle = 'None'
    $form.StartPosition = 'Manual'
    $form.Bounds = Get-KrbScreenBounds
    $form.KeyPreview = $true
    $form.AutoScaleMode = 'None'

    $script:Content = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:Content.Dock = 'Fill'
    $script:Content.FlowDirection = 'TopDown'
    $script:Content.WrapContents = $false
    $script:Content.AutoScroll = $true
    $script:Content.Padding = New-Object System.Windows.Forms.Padding(36, 8, 24, 8)
    Set-KrbDarkScrollBars $script:Content

    $script:Footer = New-Object System.Windows.Forms.TableLayoutPanel
    $script:Footer.Dock = 'Bottom'
    $script:Footer.AutoSize = $true
    $script:Footer.ColumnCount = 2
    $script:Footer.RowCount = 1
    [void]$script:Footer.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$script:Footer.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $script:Footer.Padding = New-Object System.Windows.Forms.Padding(30, 6, 24, 18)
    $script:FooterRight = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:FooterRight.FlowDirection = 'RightToLeft'
    $script:FooterRight.Dock = 'Fill'
    $script:FooterRight.AutoSize = $true
    $script:FooterRight.WrapContents = $false
    $script:FooterLeft = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:FooterLeft.AutoSize = $true
    $script:FooterLeft.WrapContents = $false
    # Right-hand (primary) buttons come first in the tab order.
    $script:Footer.Controls.Add($script:FooterRight, 1, 0)
    $script:Footer.Controls.Add($script:FooterLeft, 0, 0)

    $script:TopBar = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:TopBar.Dock = 'Top'
    $script:TopBar.FlowDirection = 'RightToLeft'
    $script:TopBar.AutoSize = $true
    $script:TopBar.Padding = New-Object System.Windows.Forms.Padding(0, 10, 18, 0)

    $script:Sidebar = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:Sidebar.Dock = 'Left'
    $script:Sidebar.FlowDirection = 'TopDown'
    $script:Sidebar.WrapContents = $false
    $script:Sidebar.Padding = New-Object System.Windows.Forms.Padding(18, 28, 8, 8)

    # Docking is applied from the last control to the first.
    $form.Controls.Add($script:Content)
    $form.Controls.Add($script:Footer)
    $form.Controls.Add($script:TopBar)
    $form.Controls.Add($script:Sidebar)

    $form.Add_KeyDown({
            if ($_.KeyCode -eq 'Escape') {
                # Escape first closes an open drop-down list.
                $active = $script:Form.ActiveControl
                if ($active -is [System.Windows.Forms.ComboBox] -and $active.DroppedDown) { return }
                $previous = @{ check = 'welcome'; edition = 'check'; disk = 'edition'; confirm = 'disk' }[$script:State.Page]
                if ($previous) { $_.Handled = $true; Invoke-Safely { Show-KrbPage $previous } }
            }
        })
    return $form
}

# --------------------------------------------------------------------------------- opening screen

# KrbSplash.cs draws the animation on its own thread, so the installer loads behind it. When it
# cannot be shown, that is logged and the installer goes on without it.
function Get-KrbSplashArguments {
    if (-not ('Krb.SplashWindow' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'KrbSplash.cs') -ReferencedAssemblies System.Windows.Forms, System.Drawing -IgnoreWarnings
    }
    return (Join-Path $script:Root 'assets\branding\krb-logo-source.jpg'), (Join-Path $script:Root 'assets\splash\Montserrat-Regular.ttf')
}

function Start-KrbSplash {
    try {
        $logo, $font = Get-KrbSplashArguments
        $splash = New-Object Krb.SplashWindow($logo, $font)
        $splash.Show((Get-KrbScreenBounds), (-not $Preview))
        return $splash
    } catch {
        Write-KrbLog "Opening screen not shown: $($_.Exception.Message)" 'ERROR'
        return $null
    }
}

# Lets the animation finish: it plays at least once, unless a key or a click skips it.
function Wait-KrbSplash {
    if (-not $script:Splash) { return }
    if (-not $script:Splash.Finish(30000)) { Write-KrbLog 'The opening screen did not finish in time' 'ERROR' }
    if ($script:Splash.Error) { Write-KrbLog "Opening screen failed: $($script:Splash.Error)" 'ERROR' }
    else {
        $how = 'played'
        if ($script:Splash.Skipped) { $how = 'skipped' }
        Write-KrbLog ('Opening screen {0} after {1:0.0} s: {2} frames, {3:0.0} ms to draw each, had the keyboard: {4}' -f $how, $script:Splash.Seconds, $script:Splash.Frames, $script:Splash.DrawMilliseconds, $script:Splash.HadKeyboard)
    }
}

function Close-KrbSplash {
    if ($script:Splash) { $script:Splash.Close(); $script:Splash = $null }
}

# Frames of the animation as pictures, for review (-RenderTo).
function Save-KrbSplashFrames {
    param([string] $Folder, [int] $Width, [int] $Height)
    $logo, $font = Get-KrbSplashArguments
    New-Item -ItemType Directory -Force -Path $Folder | Out-Null
    $renderer = New-Object Krb.SplashRenderer($logo, $font, $Width, $Height)
    # The last frame is from the wait for a slow installer.
    foreach ($milliseconds in 100, 900, 1900, 2700, 3600, 5040, 6500) {
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $renderer.Render($milliseconds / 1000)
        Write-KrbLog ('Opening screen at {0} ms drawn in {1:0} ms' -f $milliseconds, $watch.Elapsed.TotalMilliseconds)
        $bitmap = $renderer.ToBitmap()
        $bitmap.Save((Join-Path $Folder ('splash-{0:0000}.png' -f $milliseconds)), [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
    }
}

# ------------------------------------------------------------------------------------------- main

# config/profile.json "installer": {"openingScreen": false} turns the animation off.
$script:Splash = $null
$openingScreenOn = $true
if ($profileConfig.PSObject.Properties['installer'] -and $profileConfig.installer.PSObject.Properties['openingScreen']) {
    $openingScreenOn = [bool] $profileConfig.installer.openingScreen
}
if (-not $RenderTo -and $openingScreenOn) { $script:Splash = Start-KrbSplash }
$script:Form = New-KrbWindow
$script:ContentWidth = 600
# Windows PE has no display scaling: start with larger text on tall screens ("Text size" changes it).
$startHeight = $script:Form.ClientSize.Height
if ($Preview) { $startHeight = [int] ($PreviewSize -split 'x')[1] }
if ($startHeight -ge 1000) { $script:State.Scale = 1.2 }
$startScale = $script:State.Scale

try { Initialize-KrbData }
catch {
    Write-KrbLog "Data collection failed: $($_.Exception.Message)" 'ERROR'
    Update-KrbChecks
}

try {
    if ($RenderTo) {
        New-Item -ItemType Directory -Force -Path $RenderTo | Out-Null
        $script:Form.Show()
        if ($Preview) {
            # Windows limits a window to the screen size; SWP_NOSENDCHANGING skips that limit, so
            # large screen sizes can be rendered on a small build machine.
            $width, $height = $PreviewSize -split 'x'
            [void][Krb.InstallerNative]::SetWindowPos($script:Form.Handle, [System.IntPtr]::Zero, 0, 0, [int] $width, [int] $height, 0x0416)
        }
        $script:State.DiskNumber = 0
        $shots = @(
            @{ Page = 'welcome' }, @{ Page = 'check' }, @{ Page = 'edition' }, @{ Page = 'disk' }, @{ Page = 'confirm'; Typed = 'ERASE'; Ack = $true },
            @{ Page = 'install' }, @{ Page = 'done' }, @{ Page = 'fail' },
            @{ Page = 'welcome'; Lang = 'ne' }, @{ Page = 'disk'; Lang = 'ne' }, @{ Page = 'confirm'; Lang = 'ne' },
            @{ Page = 'check'; Contrast = $true; Scale = 1.4 }
        )
        $script:State.Progress = @{ stepVerify = 'done'; stepAnswer = 'done'; stepSetup = 'running' }
        $script:State.ExitCode = -1073741819
        $script:State.ErrorLines = @('Sample error line for preview.')
        $n = 0
        $cutOff = 0
        foreach ($shot in $shots) {
            $n++
            $script:State.Lang = $(if ($shot.ContainsKey('Lang')) { $shot.Lang } else { $Language })
            $script:State.Contrast = $shot.ContainsKey('Contrast')
            $script:State.Scale = $(if ($shot.ContainsKey('Scale')) { $shot.Scale } else { $startScale })
            $script:State.Typed = $(if ($shot.ContainsKey('Typed')) { $shot.Typed } else { '' })
            $script:State.Acknowledged = $shot.ContainsKey('Ack')
            Update-KrbChecks
            Show-KrbPage $shot.Page
            [System.Windows.Forms.Application]::DoEvents()
            foreach ($text in @(Get-KrbCutOffControl)) { Write-KrbLog "Cut off on page $($shot.Page): $text" 'ERROR'; $cutOff++ }
            $bitmap = New-Object System.Drawing.Bitmap($script:Form.Width, $script:Form.Height)
            $script:Form.DrawToBitmap($bitmap, (New-Object System.Drawing.Rectangle(0, 0, $script:Form.Width, $script:Form.Height)))
            $file = Join-Path $RenderTo ('{0:D2}-{1}-{2}.png' -f $n, $shot.Page, $script:State.Lang)
            $bitmap.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
            $bitmap.Dispose()
            Write-KrbLog "Rendered $file"
        }
        Save-KrbSplashFrames -Folder (Join-Path $RenderTo 'splash') -Width $script:Form.Width -Height $script:Form.Height
        $script:Form.Close()
        if ($cutOff) { exit 2 }
        return
    }

    Wait-KrbSplash
    $script:Form.Add_Shown({
            Invoke-Safely {
                # The opening screen stays on top until the first page is ready and has the keyboard.
                try {
                    Show-KrbPage 'welcome'
                    if (-not $Preview) { Set-KrbKeyboardFocus }
                } finally { Close-KrbSplash }
            }
        })
    [System.Windows.Forms.Application]::Run($script:Form)
} finally {
    Close-KrbSplash
    Remove-KrbInstallerFont
}
