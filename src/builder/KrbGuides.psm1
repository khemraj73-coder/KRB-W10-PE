# Turns the Markdown guides into pages that open in the browser, in the KRB colours. Handles the
# Markdown the guides use: headings, paragraphs, nested lists, code blocks, `code`, **bold** and links.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# Documents installed with KRB; mentions of them link to their pages.
$script:Documents = 'USER-GUIDE', 'USER-GUIDE.ne', 'KNOWN-ISSUES', 'RELEASE-NOTES', 'THIRD-PARTY-NOTICES'

$script:Style = @'
body { margin: 0; background: #0E1116; color: #EEF3F8; font: 16px/1.65 Poppins, 'Segoe UI', 'Nirmala UI', sans-serif; }
main { max-width: 46rem; margin: 0 auto; padding: 1.5rem 1.5rem 4rem; }
header { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
header img { width: 56px; height: 56px; }
h1, h2, h3 { color: #9BD0F5; line-height: 1.3; }
h1 { border-bottom: 2px solid #9BD0F5; padding-bottom: .4rem; }
h2 { margin-top: 2.2rem; }
a { color: #9BD0F5; }
code, pre { background: #1A2029; border-radius: 6px; font-family: Consolas, monospace; font-size: .92em; }
code { padding: .1em .35em; }
pre { padding: 1rem; overflow-x: auto; }
pre code { padding: 0; }
li { margin: .35rem 0; }
ol:lang(ne) { list-style-type: devanagari; }
@media print { body { background: #FFF; color: #000; } h1, h2, h3 { color: #000; } code, pre { background: #EEE; } }
'@

function ConvertTo-KrbInlineHtml {
    param([AllowEmptyString()] [string] $Text)
    $names = ($script:Documents | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $html = foreach ($part in ($Text -split '(`[^`]+`)')) {
        if ($part.Length -gt 1 -and $part.StartsWith('`') -and $part.EndsWith('`')) {
            '<code>{0}</code>' -f [System.Net.WebUtility]::HtmlEncode($part.Substring(1, $part.Length - 2))
            continue
        }
        $encoded = [System.Net.WebUtility]::HtmlEncode($part)
        $encoded = [regex]::Replace($encoded, '\*\*(.+?)\*\*', '<strong>$1</strong>')
        $encoded = [regex]::Replace($encoded, '\[([^\]]+)\]\(([^)\s]+)\)', '<a href="$2">$1</a>')
        [regex]::Replace($encoded, "(?<![\w./""-])($names)\.md\b", '<a href="$1.html">$1.html</a>')
    }
    return (@($html) -join '')
}

function ConvertTo-KrbGuideHtml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Markdown,
        [ValidateSet('en', 'ne')] [string] $Language = 'en',
        [string] $Link = ''   # HTML of a link shown at the top, for the other language
    )
    $body = New-Object System.Text.StringBuilder
    $title = 'KRB-W10-PE'
    $paragraph = New-Object System.Collections.ArrayList
    $lists = New-Object System.Collections.Stack
    $code = $null
    $fenced = $false
    $afterBlank = $true

    function Write-Paragraph {
        if ($paragraph.Count) { [void] $body.Append('<p>' + (ConvertTo-KrbInlineHtml ($paragraph -join ' ')) + "</p>`n"); $paragraph.Clear() }
    }
    function Close-List {
        param([int] $DownTo = 0)   # closes lists indented at least this much
        while ($lists.Count -and $lists.Peek().Indent -ge $DownTo) { [void] $body.Append("</li></$($lists.Pop().Tag)>`n") }
    }
    function Write-Code {
        $text = ($code -join "`n").TrimEnd()
        [void] $body.Append('<pre><code>' + [System.Net.WebUtility]::HtmlEncode($text) + "</code></pre>`n")
    }

    foreach ($line in ($Markdown -split "`r?`n")) {
        if ($fenced) {
            if ($line -match '^\s*```') { Write-Code; $code = $null; $fenced = $false }
            else { [void] $code.Add($line) }
            continue
        }
        if ($null -ne $code) {
            if ($line -match '^ {4}(.*)$') { [void] $code.Add($Matches[1]); continue }
            if (-not $line.Trim()) { [void] $code.Add(''); continue }
            Write-Code; $code = $null
        }
        if (-not $line.Trim()) { Write-Paragraph; $afterBlank = $true; continue }
        $blankBefore = $afterBlank
        $afterBlank = $false

        if ($line -match '^\s*```') {
            Write-Paragraph; Close-List
            $code = New-Object System.Collections.ArrayList; $fenced = $true
        } elseif ($line -match '^(#{1,4})\s+(.*)$') {
            Write-Paragraph; Close-List
            $level = $Matches[1].Length
            $text = $Matches[2].Trim()
            if ($level -eq 1) { $title = $text }
            [void] $body.Append("<h$level>" + (ConvertTo-KrbInlineHtml $text) + "</h$level>`n")
        } elseif ($line -match '^(\s*)([-*]|\d+\.)\s+(.*)$') {
            $indent = $Matches[1].Length
            $marker = $Matches[2]
            $text = $Matches[3]   # read before the next -match replaces $Matches
            $tag = 'ul'
            if ($marker -match '\d') { $tag = 'ol' }
            Write-Paragraph
            Close-List -DownTo ($indent + 1)
            if ($lists.Count -and $lists.Peek().Indent -eq $indent -and $lists.Peek().Tag -eq $tag) {
                [void] $body.Append('</li><li>')
            } else {
                if ($lists.Count -and $lists.Peek().Indent -eq $indent) { Close-List -DownTo $indent }
                $lists.Push(@{ Indent = $indent; Tag = $tag })
                $start = ''
                if ($tag -eq 'ol') {
                    $number = 0
                    foreach ($digit in $marker.TrimEnd('.').ToCharArray()) { $number = $number * 10 + [int] [char]::GetNumericValue($digit) }
                    if ($number -ne 1) { $start = " start=`"$number`"" }
                }
                [void] $body.Append("<$tag$start><li>")
            }
            [void] $body.Append((ConvertTo-KrbInlineHtml $text))
        } elseif ($lists.Count) {
            $indent = $line.Length - $line.TrimStart().Length
            if (-not $blankBefore -and ($indent -eq 0 -or $indent -gt $lists.Peek().Indent)) {
                [void] $body.Append(' ' + (ConvertTo-KrbInlineHtml $line.Trim()))
                continue
            }
            # A paragraph of the list item it is indented under.
            Close-List -DownTo $indent
            if ($lists.Count) { [void] $body.Append('<br>' + (ConvertTo-KrbInlineHtml $line.Trim())) }
            else { [void] $paragraph.Add($line.Trim()) }
        } elseif ($blankBefore -and $line -match '^ {4}(.*)$') {
            $code = New-Object System.Collections.ArrayList
            [void] $code.Add($Matches[1])
        } else {
            [void] $paragraph.Add($line.Trim())
        }
    }
    if ($null -ne $code) { Write-Code }
    Write-Paragraph
    Close-List

    return @"
<!DOCTYPE html>
<html lang="$Language">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$([System.Net.WebUtility]::HtmlEncode($title))</title>
<style>
$($script:Style)
</style>
</head>
<body>
<main>
<header><img src="../assets/branding/krb-mark-256.png" alt="KRB-W10-PE logo"><nav>$Link</nav></header>
$($body.ToString())</main>
</body>
</html>
"@
}

# Writes the .html page next to each installed .md document.
function ConvertTo-KrbGuidePages {
    param([Parameter(Mandatory)] [string] $Directory)
    $nepali = '&#x928;&#x947;&#x92A;&#x93E;&#x932;&#x940;'
    $links = @{
        'USER-GUIDE'    = "<a href=`"USER-GUIDE.ne.html`" lang=`"ne`">$nepali</a>"
        'USER-GUIDE.ne' = '<a href="USER-GUIDE.html" lang="en">English</a>'
    }
    foreach ($name in $script:Documents) {
        $source = Join-Path $Directory "$name.md"
        if (-not (Test-Path -LiteralPath $source)) { continue }
        $language = 'en'
        if ($name.EndsWith('.ne')) { $language = 'ne' }
        $html = ConvertTo-KrbGuideHtml -Markdown ([System.IO.File]::ReadAllText($source, [System.Text.Encoding]::UTF8)) -Language $language -Link ([string] $links[$name])
        [System.IO.File]::WriteAllText((Join-Path $Directory "$name.html"), $html, (New-Object System.Text.UTF8Encoding($false)))
    }
}

Export-ModuleMember -Function ConvertTo-KrbGuideHtml, ConvertTo-KrbGuidePages
