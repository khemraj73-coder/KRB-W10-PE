<#
.SYNOPSIS
    KRB Control Center: system summary, tweaks, appearance, removed apps and tools.
.DESCRIPTION
    A front end for the 'krb' command: every change runs through krb.ps1, so it is journalled and can
    be undone. -RenderTo saves a screenshot of each page (used for documentation and tests).
#>
[CmdletBinding()]
param(
    [ValidateSet('en', 'ne')] [string] $Language = 'en',
    [string] $RenderTo
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

# Installed: every module sits next to this script. Repository: shared modules are in src\common.
foreach ($name in 'KrbCommon', 'KrbNepaliDate', 'KrbTweaks', 'KrbSystem') {
    $module = Join-Path $PSScriptRoot "$name.psm1"
    if (-not (Test-Path -LiteralPath $module)) { $module = Join-Path $PSScriptRoot "..\common\$name.psm1" }
    Import-Module $module -DisableNameChecking
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not ('Krb.CcNative' -as [type])) {
    Add-Type -Namespace Krb -Name CcNative -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[System.Runtime.InteropServices.DllImport("gdi32.dll")] public static extern int AddFontResourceEx(string file, uint flags, System.IntPtr reserved);
[System.Runtime.InteropServices.DllImport("gdi32.dll")] public static extern bool RemoveFontResourceEx(string file, uint flags, System.IntPtr reserved);
[System.Runtime.InteropServices.DllImport("uxtheme.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern int SetWindowTheme(System.IntPtr hWnd, string appName, string idList);
[System.Runtime.InteropServices.DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr hwnd, int attribute, ref int value, int size);
'@
}
[void][Krb.CcNative]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

Initialize-KrbLog -Path (Join-Path $env:LOCALAPPDATA 'KRB\logs\control-center.log')

$script:Root = Get-KrbRoot
$script:Config = Join-Path $script:Root 'config'
$script:Strings = Read-KrbJson (Join-Path $script:Config 'strings.json')
$script:Calendar = Read-KrbJson (Join-Path $script:Config 'nepali-calendar.json')
$script:Catalog = Get-KrbCatalog -ConfigDirectory $script:Config
$script:Palette = (Read-KrbJson (Join-Path $script:Config 'profile.json')).design.palette
$script:Info = Get-KrbInstallInfo
$script:TweakProfile = Get-KrbProp $script:Info 'profile' 'standard'
$script:Lang = $Language
$script:Page = 'home'
$script:Running = $null
$script:HighContrast = [System.Windows.Forms.SystemInformation]::HighContrast

# An installed KRB system already has them; otherwise load the bundled copies and unload them on exit
# (a loaded font keeps its file locked).
$script:LoadedFonts = @()
if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'Fonts\Poppins-Regular.ttf'))) {
    foreach ($font in @(Get-ChildItem -Path (Join-Path $script:Root 'assets\fonts') -Filter *.ttf -Recurse -ErrorAction SilentlyContinue)) {
        if ([Krb.CcNative]::AddFontResourceEx($font.FullName, 0, [System.IntPtr]::Zero)) { $script:LoadedFonts += $font.FullName }
    }
}
function Remove-CcFont {
    foreach ($path in $script:LoadedFonts) { [void][Krb.CcNative]::RemoveFontResourceEx($path, 0, [System.IntPtr]::Zero) }
}
$families = @((New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object Name)
$script:FontName = @('Poppins', 'Segoe UI', 'Nirmala UI') | Where-Object { $families -contains $_ } | Select-Object -First 1
if (-not $script:FontName) { $script:FontName = [System.Drawing.SystemFonts]::DefaultFont.FontFamily.Name }
# Poppins draws Devanagari digits like Latin ones; Windows' Nirmala UI draws them properly.
$script:NepaliFontName = $script:FontName
if ($families -contains 'Nirmala UI') { $script:NepaliFontName = 'Nirmala UI' }

$graphics = [System.Drawing.Graphics]::FromHwnd([System.IntPtr]::Zero)
$script:Dpi = $graphics.DpiX / 96.0
$graphics.Dispose()

function px { param([double] $Value) return [int][math]::Round($Value * $script:Dpi) }

function T {
    param([string] $Key)
    $value = Get-KrbProp ($script:Strings.($script:Lang)) $Key
    if ($null -eq $value) { $value = Get-KrbProp $script:Strings.en $Key $Key }
    return $value
}

function Get-CcColor {
    param([ValidateSet('background', 'surface', 'text', 'muted', 'accent', 'onAccent', 'calm')] [string] $Role)
    if ($script:HighContrast) {
        return @{ background = [System.Drawing.SystemColors]::Window; surface = [System.Drawing.SystemColors]::Window; text = [System.Drawing.SystemColors]::WindowText
            muted = [System.Drawing.SystemColors]::WindowText; accent = [System.Drawing.SystemColors]::Highlight; onAccent = [System.Drawing.SystemColors]::HighlightText
            calm = [System.Drawing.SystemColors]::WindowText }[$Role]
    }
    $p = $script:Palette
    $hex = @{ background = $p.background; surface = $p.surface; text = $p.text; muted = $p.muted; accent = $p.accent; onAccent = $p.background; calm = $p.calm }[$Role]
    return [System.Drawing.ColorTranslator]::FromHtml($hex)
}

# Dark title bar (Windows 10 2004 and later) and dark scroll bars, except in high contrast.
function Set-CcDarkTheme {
    param($Control)
    if ($script:HighContrast) { return }
    $Control.Add_HandleCreated({
            if ($this -is [System.Windows.Forms.Form]) {
                $dark = 1
                [void][Krb.CcNative]::DwmSetWindowAttribute($this.Handle, 20, [ref] $dark, 4)   # immersive dark mode
            } else {
                [void][Krb.CcNative]::SetWindowTheme($this.Handle, 'DarkMode_Explorer', [NullString]::Value)
            }
        })
}

function Get-CcFont {
    param([double] $Size = 10, [switch] $Bold, [switch] $Nepali)
    $style = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
    $name = $script:FontName
    if ($Nepali -or $script:Lang -eq 'ne') { $name = $script:NepaliFontName }
    return New-Object System.Drawing.Font($name, [single] $Size, $style)
}

function Invoke-Safely {
    param([scriptblock] $Action)
    try { & $Action }
    catch {
        Write-KrbLog $_.Exception.Message 'ERROR'
        [void][System.Windows.Forms.MessageBox]::Show($script:Form, $_.Exception.Message, (T 'ccTitle'), 'OK', 'Error')
    }
}

# ------------------------------------------------------------------------------------------ controls

function New-CcLabel {
    param([string] $Text, [double] $Size = 10, [switch] $Bold, [string] $Role = 'text', [int] $Top = 3, [int] $Bottom = 3, [int] $Width = 640)
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.AutoSize = $true
    $label.MaximumSize = New-Object System.Drawing.Size((px $Width), 0)
    $label.Font = Get-CcFont $Size -Bold:$Bold
    $label.ForeColor = Get-CcColor $Role
    $label.Margin = New-Object System.Windows.Forms.Padding(3, (px $Top), 3, (px $Bottom))
    return $label
}

function New-CcButton {
    param([string] $Text, [scriptblock] $OnClick, [switch] $Primary, [int] $Width = 120)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.AccessibleName = $Text.Replace('&', '')
    $button.Font = Get-CcFont 10
    $button.AutoSize = $true
    $button.MinimumSize = New-Object System.Drawing.Size((px $Width), (px 34))
    $button.Margin = New-Object System.Windows.Forms.Padding((px 3))
    $button.FlatStyle = 'Flat'
    if ($Primary) {
        $button.BackColor = Get-CcColor 'accent'; $button.ForeColor = Get-CcColor 'onAccent'; $button.FlatAppearance.BorderColor = Get-CcColor 'accent'
    } else {
        $button.BackColor = Get-CcColor 'surface'; $button.ForeColor = Get-CcColor 'text'; $button.FlatAppearance.BorderColor = Get-CcColor 'calm'
    }
    $button.Add_Enter({ $this.FlatAppearance.BorderSize = 3 })
    $button.Add_Leave({ $this.FlatAppearance.BorderSize = 1 })
    if ($OnClick) { $button.Add_Click($OnClick) }
    return $button
}

function New-CcFlow {
    param([string] $Direction = 'TopDown', [switch] $Fill)
    $flow = New-Object System.Windows.Forms.FlowLayoutPanel
    $flow.FlowDirection = $Direction
    $flow.AutoSize = -not $Fill
    if ($Direction -eq 'TopDown') { $flow.WrapContents = $false }
    else {
        # A fixed width keeps the measured height right; rows wrap only when they must.
        $flow.MinimumSize = New-Object System.Drawing.Size((px 640), 0)
        $flow.MaximumSize = New-Object System.Drawing.Size((px 640), 0)
    }
    if ($Fill) { $flow.Dock = 'Fill'; $flow.AutoScroll = $true; Set-CcDarkTheme $flow }
    return $flow
}

# ------------------------------------------------------------------------------------------- actions

# Runs a krb command in a visible console window (with UAC where needed) and refreshes afterwards.
function Start-KrbCli {
    param([string[]] $Arguments)
    if ($script:Running -and -not $script:Running.HasExited) { return }
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'krb.ps1')) + $Arguments + @('-Pause')
    $line = (@($all | ForEach-Object { ConvertTo-KrbArgument $_ }) -join ' ')
    Write-KrbLog "krb $($Arguments -join ' ')"
    $script:Running = Start-Process -FilePath $powershell -ArgumentList $line -PassThru
    $script:Watch.Start()
}

function Get-CcMemoryText {
    $os = Get-CimInstance Win32_OperatingSystem
    $total = [double] $os.TotalVisibleMemorySize * 1KB
    $used = $total - [double] $os.FreePhysicalMemory * 1KB
    return ((T 'ccMemory') -f (Format-KrbSize $used), (Format-KrbSize $total))
}

function Get-CcUptimeText {
    $span = (Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    if ($span.Days) { $text = '{0} {1} {2} {3}' -f $span.Days, (T 'ccDays'), $span.Hours, (T 'ccHours') }
    else { $text = '{0} {1} {2} {3}' -f $span.Hours, (T 'ccHours'), $span.Minutes, (T 'ccMinutes') }
    return ((T 'ccUptime') -f $text)
}

function Get-CcStateText {
    param([string] $State)
    return (T "ccState$State")
}

function Update-CcTweakList {
    $list = $script:TweakList
    $checked = @($list.CheckedItems | ForEach-Object { $_.Name })
    $list.BeginUpdate()
    $list.Items.Clear()
    $preset = Get-KrbProfilePreset -Catalog $script:Catalog -TweakProfile $script:TweakProfile
    foreach ($tweak in $script:Catalog.Tweaks) {
        if (Get-KrbProp $tweak 'defaultUserOnly' $false) { continue }
        $item = New-Object System.Windows.Forms.ListViewItem([string] $tweak.title)
        $item.Name = $tweak.id
        $item.Tag = [string] $tweak.description
        [void]$item.SubItems.Add((Get-CcStateText (Get-KrbTweakState -Tweak $tweak -Catalog $script:Catalog -Preset $preset)))
        [void]$item.SubItems.Add([string] $tweak.profile)
        if ($checked -contains $tweak.id) { $item.Checked = $true }
        [void]$list.Items.Add($item)
    }
    $list.EndUpdate()
}

function Get-CcCheckedIds {
    $ids = @($script:TweakList.CheckedItems | ForEach-Object { $_.Name })
    if (-not $ids.Count) { [void][System.Windows.Forms.MessageBox]::Show($script:Form, (T 'ccNothingChecked'), (T 'ccTitle'), 'OK', 'Information') }
    return $ids
}

# --------------------------------------------------------------------------------------------- pages

function New-CcHomePage {
    $page = New-CcFlow -Fill
    $page.Controls.Add((New-CcLabel (Get-CcMemoryText) 12))
    $page.Controls.Add((New-CcLabel (Get-CcUptimeText) 10 -Role muted))
    $profileName = @{ standard = 'Standard'; lite = 'Lite' }[$script:TweakProfile]
    if (-not $profileName) { $profileName = $script:TweakProfile }
    $page.Controls.Add((New-CcLabel ((T 'ccProfile') -f $profileName) 10 -Role muted -Bottom 12))
    $page.Controls.Add((New-CcButton (T 'ccHealth') { Invoke-Safely { Start-KrbCli @('health') } } -Primary -Width 320))
    $page.Controls.Add((New-CcButton (T 'ccMeasure') { Invoke-Safely { Start-KrbCli @('measure', '-Label', 'control-center') } } -Width 320))
    $page.Controls.Add((New-CcButton (T 'ccRestorePoint') { Invoke-Safely { Start-KrbCli @('restorepoint') } } -Width 320))
    $page.Controls.Add((New-CcButton (T 'ccUpdate') { Invoke-Safely { Start-Process 'ms-settings:windowsupdate' } } -Width 320))
    $page.Controls.Add((New-CcButton (T 'ccGuide') {
                Invoke-Safely {
                    $guide = 'USER-GUIDE.html'; if ($script:Lang -eq 'ne') { $guide = 'USER-GUIDE.ne.html' }
                    Start-Process -FilePath (Join-Path $script:Root "docs\$guide")   # opens in the browser
                }
            } -Width 320))
    $page.Controls.Add((New-CcLabel (T 'ccEsu') 9.5 -Role calm -Top 16 -Width 560))
    return $page
}

function New-CcTweaksPage {
    $table = New-Object System.Windows.Forms.TableLayoutPanel
    $table.Dock = 'Fill'
    $table.ColumnCount = 1
    $table.RowCount = 3
    [void]$table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, (px 62))))
    [void]$table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))

    $list = New-Object System.Windows.Forms.ListView
    $list.Dock = 'Fill'
    $list.View = 'Details'
    $list.CheckBoxes = $true
    $list.FullRowSelect = $true
    $list.HideSelection = $false
    $list.MultiSelect = $false
    $list.BorderStyle = 'FixedSingle'
    $list.BackColor = Get-CcColor 'surface'
    $list.ForeColor = Get-CcColor 'text'
    $list.Font = Get-CcFont 10
    $list.AccessibleName = (T 'ccTweaks').Replace('&', '')
    [void]$list.Columns.Add((T 'ccColumnName'), (px 370))
    [void]$list.Columns.Add((T 'ccColumnState'), (px 150))
    [void]$list.Columns.Add((T 'ccColumnProfile'), (px 90))
    $list.Add_SelectedIndexChanged({ if ($this.SelectedItems.Count) { $script:Description.Text = $this.SelectedItems[0].Tag } })
    # The last column takes the rest of the width, so no empty header space is left.
    $list.Add_SizeChanged({
            if ($this.Columns.Count -lt 3) { return }
            $rest = $this.ClientSize.Width - $this.Columns[0].Width - $this.Columns[1].Width
            if ($rest -gt (px 90)) { $this.Columns[2].Width = $rest }
        })
    Set-CcDarkTheme $list
    if (-not $script:HighContrast) { Set-CcHeaderColors $list }
    $script:TweakList = $list
    $script:Description = New-CcLabel '' 9.5 -Role muted -Width 660

    $buttons = New-CcFlow -Direction LeftToRight
    $buttons.Controls.Add((New-CcButton (T 'ccApply') { Invoke-Safely { $ids = Get-CcCheckedIds; if ($ids) { Start-KrbCli @('apply', '-Id', ($ids -join ',')) } } } -Primary))
    $buttons.Controls.Add((New-CcButton (T 'ccUndo') { Invoke-Safely { $ids = Get-CcCheckedIds; if ($ids) { Start-KrbCli @('rollback', '-Id', ($ids -join ',')) } } }))
    $buttons.Controls.Add((New-CcButton (T 'ccUndoAll') {
                Invoke-Safely {
                    $answer = [System.Windows.Forms.MessageBox]::Show($script:Form, (T 'ccUndoAllConfirm'), (T 'ccTitle'), 'YesNo', 'Warning', 'Button2')
                    if ($answer -eq 'Yes') { Start-KrbCli @('rollback') }
                }
            }))
    $buttons.Controls.Add((New-CcButton (T 'ccRefresh') { Invoke-Safely { Update-CcTweakList } }))

    $table.Controls.Add($list, 0, 0)
    $table.Controls.Add($script:Description, 0, 1)
    $table.Controls.Add($buttons, 0, 2)
    Update-CcTweakList
    return $table
}

# Windows draws list column headers white: draw them in the KRB colours.
function Set-CcHeaderColors {
    param($List)
    $List.OwnerDraw = $true
    $List.Add_DrawColumnHeader({
            $brush = New-Object System.Drawing.SolidBrush((Get-CcColor 'surface'))
            $_.Graphics.FillRectangle($brush, $_.Bounds)
            $brush.Dispose()
            $pen = New-Object System.Drawing.Pen((Get-CcColor 'calm'))
            $_.Graphics.DrawLine($pen, $_.Bounds.Left, $_.Bounds.Bottom - 1, $_.Bounds.Right, $_.Bounds.Bottom - 1)
            $pen.Dispose()
            $area = New-Object System.Drawing.Rectangle(($_.Bounds.X + 6), $_.Bounds.Y, ($_.Bounds.Width - 8), $_.Bounds.Height)
            $flags = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, NoPrefix'
            [System.Windows.Forms.TextRenderer]::DrawText($_.Graphics, $_.Header.Text, $this.Font, $area, (Get-CcColor 'muted'), $flags)
        })
    $List.Add_DrawItem({ $_.DrawDefault = $true })
    $List.Add_DrawSubItem({ $_.DrawDefault = $true })
}

function New-CcAppearancePage {
    $page = New-CcFlow -Fill
    $page.Controls.Add((New-CcLabel (T 'ccEffects') 13 -Bold))
    $current = Get-KrbProfilePreset -Catalog $script:Catalog -TweakProfile $script:TweakProfile
    $script:EffectRadios = @{}
    foreach ($choice in @(@('on', 'ccGlass', 'Glass'), @('off', 'ccLite', 'Lite'), @('windows', 'ccWindows', 'Windows'))) {
        $radio = New-Object System.Windows.Forms.RadioButton
        $radio.Text = T $choice[1]
        $radio.AccessibleName = (T $choice[1]).Replace('&', '')
        $radio.Font = Get-CcFont 10
        $radio.ForeColor = Get-CcColor 'text'
        $radio.AutoSize = $true
        $radio.Checked = ($choice[2] -eq $current)
        $script:EffectRadios[$choice[0]] = $radio
        $page.Controls.Add($radio)
    }
    $page.Controls.Add((New-CcButton (T 'ccApplyEffects') {
                Invoke-Safely {
                    foreach ($key in @($script:EffectRadios.Keys)) { if ($script:EffectRadios[$key].Checked) { Start-KrbCli @('effects', $key) } }
                }
            } -Primary))

    $page.Controls.Add((New-CcLabel (T 'ccWallpaper') 13 -Bold -Top 14))
    $row = New-CcFlow -Direction LeftToRight
    foreach ($choice in @(@('glass', 'ccGlassWallpaper', 'krb-liquid-glass-1920x1080.jpg'), @('dawn', 'ccDawn', 'krb-himal-dawn-1920x1080.jpg'), @('night', 'ccNight', 'krb-lock-screen-1920x1080.jpg'), @('graphite', 'ccGraphite', 'krb-graphite-1920x1080.jpg'))) {
        $column = New-CcFlow
        $path = Join-Path $script:Root "assets\wallpapers\$($choice[2])"
        if (Test-Path -LiteralPath $path) {
            $source = [System.Drawing.Image]::FromFile($path)
            $thumb = New-Object System.Windows.Forms.PictureBox
            $thumb.Size = New-Object System.Drawing.Size((px 150), (px 84))
            $thumb.SizeMode = 'Zoom'
            $thumb.Image = New-Object System.Drawing.Bitmap($source, (px 150), (px 84))
            $thumb.AccessibleName = (T $choice[1]).Replace('&', '')
            $source.Dispose()
            $column.Controls.Add($thumb)
        }
        $button = New-CcButton (T $choice[1]) { Invoke-Safely { Start-KrbCli @('wallpaper', $this.Tag) } } -Width 150
        $button.Tag = $choice[0]
        $column.Controls.Add($button)
        $row.Controls.Add($column)
    }
    $page.Controls.Add($row)
    $page.Controls.Add((New-CcButton (T 'ccPersonalize') { Invoke-Safely { Start-Process 'ms-settings:personalization' } } -Width 260))
    return $page
}

function New-CcAppsPage {
    $page = New-CcFlow -Fill
    $page.Controls.Add((New-CcLabel (T 'ccAppsIntro') 10 -Role muted -Bottom 8 -Width 600))
    $list = New-Object System.Windows.Forms.CheckedListBox
    $list.Size = New-Object System.Drawing.Size((px 560), (px 300))
    $list.CheckOnClick = $true
    $list.BorderStyle = 'FixedSingle'
    $list.BackColor = Get-CcColor 'surface'
    $list.ForeColor = Get-CcColor 'text'
    $list.Font = Get-CcFont 10
    $list.AccessibleName = (T 'ccApps').Replace('&', '')
    Set-CcDarkTheme $list
    $script:Apps = @(Get-KrbRemovedApps -ConfigDirectory $script:Config)
    foreach ($app in $script:Apps) {
        $text = [string] $app.title
        if (-not (Get-KrbProp $app 'storeId')) { $text += " ($(T 'ccNotInStore'))" }
        [void]$list.Items.Add($text)
    }
    $script:AppList = $list
    $page.Controls.Add($list)
    $row = New-CcFlow -Direction LeftToRight
    $row.Controls.Add((New-CcButton (T 'ccReinstall') {
                Invoke-Safely {
                    $indices = @($script:AppList.CheckedIndices)
                    if (-not $indices.Count) { [void][System.Windows.Forms.MessageBox]::Show($script:Form, (T 'ccNothingChecked'), (T 'ccTitle'), 'OK', 'Information'); return }
                    foreach ($i in $indices) {
                        $app = $script:Apps[$i]
                        if (Get-KrbProp $app 'storeId') { Start-Process "ms-windows-store://pdp/?ProductId=$($app.storeId)" }
                    }
                }
            } -Primary))
    $row.Controls.Add((New-CcButton (T 'ccReinstallAll') { Invoke-Safely { Start-KrbCli @('apps', 'restore', 'all') } }))
    $page.Controls.Add($row)
    return $page
}

# -------------------------------------------------------------------------------------------- window

function Show-CcPage {
    param([string] $Name)
    $script:Page = $Name
    $script:Content.SuspendLayout()
    $old = @($script:Content.Controls | ForEach-Object { $_ })
    $script:Content.Controls.Clear()
    foreach ($c in $old) { $c.Dispose() }
    $builder = 'New-Cc' + $Name.Substring(0, 1).ToUpper() + $Name.Substring(1) + 'Page'
    $script:Content.Controls.Add((& $builder))
    $script:Content.ResumeLayout($true)
    foreach ($button in $script:Nav.Controls) {
        $active = ($button.Tag -eq $Name)
        $button.BackColor = Get-CcColor $(if ($active) { 'accent' } else { 'surface' })
        $button.ForeColor = Get-CcColor $(if ($active) { 'onAccent' } else { 'text' })
    }
}

function Update-CcChrome {
    $script:Form.Text = (T 'ccTitle')
    $script:Title.Text = (T 'ccTitle')
    $version = Get-KrbProp $script:Info 'version' ''
    $script:Subtitle.Text = ('{0}   KRB-W10-PE {1}' -f (T 'greeting'), $version).Trim()
    $today = Get-Date
    $script:DateLabel.Text = (Format-KrbNepaliDate -Date $today -Calendar $script:Calendar) + "`r`n" + $today.ToString('dddd, d MMMM yyyy', [System.Globalization.CultureInfo]::GetCultureInfo('en-US'))
    $script:LanguageButton.Text = T 'otherLanguage'
    $script:Nav.Controls.Clear()
    foreach ($page in @(@('home', 'ccHome'), @('tweaks', 'ccTweaks'), @('appearance', 'ccAppearance'), @('apps', 'ccApps'))) {
        $button = New-CcButton (T $page[1]) { Invoke-Safely { Show-CcPage $this.Tag } } -Width 150
        $button.Tag = $page[0]
        $button.TextAlign = 'MiddleLeft'
        $script:Nav.Controls.Add($button)
    }
}

function New-CcWindow {
    $form = New-Object System.Windows.Forms.Form
    $form.StartPosition = 'CenterScreen'
    # Never larger than the screen (small laptops with display scaling).
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.MinimumSize = New-Object System.Drawing.Size([math]::Min((px 860), $area.Width), [math]::Min((px 600), $area.Height))
    $form.ClientSize = New-Object System.Drawing.Size([math]::Min((px 900), $area.Width - 16), [math]::Min((px 640), $area.Height - 40))
    $form.BackColor = Get-CcColor 'background'
    Set-CcDarkTheme $form
    $icon = Join-Path $script:Root 'assets\icons\control-center.ico'
    if (Test-Path -LiteralPath $icon) { $form.Icon = New-Object System.Drawing.Icon($icon) }

    $header = New-Object System.Windows.Forms.TableLayoutPanel
    $header.Dock = 'Top'
    $header.Height = px 92
    $header.ColumnCount = 4
    $header.RowCount = 1
    $header.Padding = New-Object System.Windows.Forms.Padding((px 14), (px 10), (px 14), 0)
    [void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, (px 72))))
    [void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $logo = New-Object System.Windows.Forms.PictureBox
    $logo.Size = New-Object System.Drawing.Size((px 60), (px 60))
    $logo.SizeMode = 'Zoom'
    $logo.AccessibleName = 'KRB-W10-PE logo'
    $logoPath = Join-Path $script:Root 'assets\branding\krb-mark-128.png'
    if (Test-Path -LiteralPath $logoPath) { $logo.Image = [System.Drawing.Image]::FromFile($logoPath) }
    $titles = New-CcFlow
    $script:Title = New-CcLabel '' 16 -Bold -Bottom 0
    $script:Subtitle = New-CcLabel '' 9.5 -Role muted -Top 0
    $titles.Controls.Add($script:Title)
    $titles.Controls.Add($script:Subtitle)
    $script:DateLabel = New-CcLabel '' 10.5 -Role accent
    $script:DateLabel.Font = Get-CcFont 11 -Nepali
    $script:DateLabel.TextAlign = 'TopRight'
    $script:LanguageButton = New-CcButton 'L' {
        Invoke-Safely {
            if ($script:Lang -eq 'en') { $script:Lang = 'ne' } else { $script:Lang = 'en' }
            Update-CcChrome
            Show-CcPage $script:Page
        }
    } -Width 90
    $header.Controls.Add($logo, 0, 0)
    $header.Controls.Add($titles, 1, 0)
    $header.Controls.Add($script:DateLabel, 2, 0)
    $header.Controls.Add($script:LanguageButton, 3, 0)

    $script:Nav = New-CcFlow
    $script:Nav.Dock = 'Left'
    $script:Nav.AutoSize = $false
    $script:Nav.Width = px 180
    $script:Nav.Padding = New-Object System.Windows.Forms.Padding((px 12), (px 8), 0, 0)

    $script:Content = New-Object System.Windows.Forms.Panel
    $script:Content.Dock = 'Fill'
    $script:Content.Padding = New-Object System.Windows.Forms.Padding((px 16), (px 8), (px 16), (px 12))

    $form.Controls.Add($script:Content)
    $form.Controls.Add($script:Nav)
    $form.Controls.Add($header)

    $script:Watch = New-Object System.Windows.Forms.Timer
    $script:Watch.Interval = 1000
    $script:Watch.Add_Tick({
            if ($script:Running -and -not $script:Running.HasExited) { return }
            $this.Stop()
            $script:Running = $null
            Invoke-Safely { $script:Info = Get-KrbInstallInfo; $script:TweakProfile = Get-KrbProp $script:Info 'profile' 'standard'; Show-CcPage $script:Page }
        })
    return $form
}

$script:Form = New-CcWindow
Update-CcChrome

try {
    if ($RenderTo) {
        New-Item -ItemType Directory -Force -Path $RenderTo | Out-Null
        $script:Form.ShowInTaskbar = $false
        $script:Form.Show()
        $n = 0
        foreach ($shot in @(@('en', 'home'), @('en', 'tweaks'), @('en', 'appearance'), @('en', 'apps'), @('ne', 'home'), @('ne', 'appearance'))) {
            $n++
            $script:Lang = $shot[0]
            Update-CcChrome
            Show-CcPage $shot[1]
            [System.Windows.Forms.Application]::DoEvents()
            $bitmap = New-Object System.Drawing.Bitmap($script:Form.Width, $script:Form.Height)
            $script:Form.DrawToBitmap($bitmap, (New-Object System.Drawing.Rectangle(0, 0, $script:Form.Width, $script:Form.Height)))
            $file = Join-Path $RenderTo ('cc-{0:D2}-{1}-{2}.png' -f $n, $shot[1], $shot[0])
            $bitmap.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
            $bitmap.Dispose()
            Write-KrbLog "Rendered $file"
        }
        $script:Form.Close()
        return
    }

    $script:Form.Add_Shown({ Invoke-Safely { Show-CcPage 'home' } })
    [System.Windows.Forms.Application]::Run($script:Form)
} finally {
    Remove-CcFont
}
