# TEMPORARY: inspects official Microsoft media on the runner. Removed before release.
param([string]$LogDir = "$env:RUNNER_TEMP\probe")
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory -Force $LogDir | Out-Null
$log = Join-Path $LogDir 'probe.log'
function Say([string]$m) { Add-Content -Path $log -Value $m; Write-Host $m }
function Section($name, [scriptblock]$body) {
    Say "=== $name"
    try { & $body } catch { Say "ERROR in ${name}: $($_.Exception.Message)`n$($_.ScriptStackTrace)" }
}

Section 'catalog' {
    New-Item -ItemType Directory -Force D:\catalog\x | Out-Null
    curl.exe -sSL -o D:\catalog\download.cab 'https://go.microsoft.com/fwlink/?LinkId=841361'
    Say ((expand.exe D:\catalog\download.cab -F:* D:\catalog\x) -join ' | ')
    $f = Get-ChildItem D:\catalog\x -File -Recurse -Force | Select-Object -First 1
    if (-not $f) { throw 'expand produced no file' }
    $head = -join [char[]]([IO.File]::ReadAllBytes($f.FullName)[0..59])
    Say "inner $($f.Name) $($f.Length) head=$head"
    [xml]$x = Get-Content -LiteralPath $f.FullName -Raw
    $files = @($x.MCT.Catalogs.Catalog.PublishedMedia.Files.File)
    Say "files=$($files.Count) catalog-version=$($x.MCT.Catalogs.Catalog.version)"
    $pick = @($files | Where-Object { $_.FileName -match '^19045\..*CLIENTCONSUMER_RET_x64FRE_en-us\.esd$' })
    Say "candidates=$($pick.Count)"
    $pick | Select-Object -First 1 | ForEach-Object {
        Say "FileName=$($_.FileName)"; Say "Sha1=$($_.Sha1)"; Say "Size=$($_.Size)"; Say "FilePath=$($_.FilePath)"
        Say "Edition=$($_.Edition) Architecture=$($_.Architecture) LanguageCode=$($_.LanguageCode)"
        $script:pick = $_
    }
    Say "editions for that file: $(($pick | ForEach-Object Edition) -join ',')"
}

Section 'download' {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    curl.exe -sSL -o D:\install.esd $script:pick.FilePath
    Say "curl exit $LASTEXITCODE size $((Get-Item D:\install.esd).Length) in $([int]$sw.Elapsed.TotalSeconds)s"
    $h = (Get-FileHash D:\install.esd -Algorithm SHA1).Hash
    Say "sha1 $h matches=$($h -eq $script:pick.Sha1.ToUpper())"
}

Section 'images' {
    foreach ($i in Get-WindowsImage -ImagePath D:\install.esd) {
        $d = Get-WindowsImage -ImagePath D:\install.esd -Index $i.ImageIndex
        Say "[$($i.ImageIndex)] $($i.ImageName) edition=$($d.EditionId) ver=$($d.Version) arch=$($d.Architecture) lang=$($d.Languages) type=$($d.InstallationType)"
    }
}

Section 'media' {
    New-Item -ItemType Directory -Force D:\media | Out-Null
    Expand-WindowsImage -ImagePath D:\install.esd -Index 1 -ApplyPath D:\media | Out-Null
    Get-ChildItem D:\media -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring(9)
        if ($rel -match '(?i)^(boot\\etfsboot\.com|efi\\microsoft\\boot\\efisys|efi\\boot|sources\\(setup\.exe|.*\.(rtf|clg|cfg|bmp|jpg))|setup\.exe|autorun|bootmgr|support)' ) { Say "  $rel $($_.Length)" }
    }
    Say "media files: $((Get-ChildItem D:\media -Recurse -File).Count); sources: $((Get-ChildItem D:\media\sources -File).Count)"
}

Section 'setup-bootwim' {
    Export-WindowsImage -SourceImagePath D:\install.esd -SourceIndex 3 -DestinationImagePath D:\boot.wim -CompressionType max -CheckIntegrity -Setbootable | Out-Null
    Say "boot.wim from index 3: $((Get-Item D:\boot.wim).Length)"
    New-Item -ItemType Directory -Force D:\bootmnt | Out-Null
    Mount-WindowsImage -ImagePath D:\boot.wim -Index 1 -Path D:\bootmnt -ReadOnly | Out-Null
    Say "root: $((Get-ChildItem D:\bootmnt -Force).Name -join ', ')"
    foreach ($p in 'setup.exe', 'sources\setup.exe', 'sources\setuphost.exe', 'sources\recovery\recenv.exe', 'Windows\System32\winpeshl.ini', 'Windows\System32\winpeshl.exe', 'Windows\System32\startnet.cmd', 'Windows\System32\setup.bmp', 'Windows\System32\winpe.jpg', 'sources\background.bmp', 'sources\background_cli.bmp', 'Windows\System32\usp10.dll', 'Windows\System32\lpk.dll', 'Windows\Fonts\segoeui.ttf', 'Windows\Fonts\Nirmala.ttf', 'Windows\Fonts\Nirmala.ttc', 'Windows\Fonts\mangal.ttf', 'Windows\System32\narrator.exe', 'Windows\System32\Utilman.exe', 'Windows\System32\license.rtf', 'Windows\System32\en-US\license.rtf') {
        $full = Join-Path D:\bootmnt $p
        if (Test-Path -LiteralPath $full) { Say "  yes $p $((Get-Item -LiteralPath $full).Length)" } else { Say "  no  $p" }
    }
    foreach ($ini in 'D:\bootmnt\Windows\System32\winpeshl.ini', 'D:\bootmnt\Windows\System32\startnet.cmd') {
        if (Test-Path $ini) { Say "--- $ini"; Get-Content $ini | ForEach-Object { Say "  $_" } }
    }
    Say "license files: $((Get-ChildItem D:\bootmnt\sources -Recurse -Filter license*.rtf -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring(11) }) -join ', ')"
    reg.exe load HKLM\KRBPROBE D:\bootmnt\Windows\System32\config\SYSTEM | Out-Null
    $s = Get-ItemProperty 'HKLM:\KRBPROBE\Setup'
    Say "Setup CmdLine=$($s.CmdLine) SetupType=$($s.SetupType) SystemSetupInProgress=$($s.SystemSetupInProgress)"
    [gc]::Collect(); [gc]::WaitForPendingFinalizers()
    reg.exe unload HKLM\KRBPROBE | Out-Null
    Say "packages: $((Get-WindowsPackage -Path D:\bootmnt | ForEach-Object { ($_.PackageName -split '~')[0] }) -join ', ')"
    Dismount-WindowsImage -Path D:\bootmnt -Discard | Out-Null
}

Section 'pro-image' {
    $pro = Get-WindowsImage -ImagePath D:\install.esd | Where-Object ImageName -eq 'Windows 10 Pro' | Select-Object -First 1
    Say "pro index $($pro.ImageIndex)"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Export-WindowsImage -SourceImagePath D:\install.esd -SourceIndex $pro.ImageIndex -DestinationImagePath D:\pro.wim -CompressionType fast | Out-Null
    Say "export fast in $([int]$sw.Elapsed.TotalSeconds)s size $((Get-Item D:\pro.wim).Length)"
    New-Item -ItemType Directory -Force D:\promnt | Out-Null
    $sw.Restart()
    Mount-WindowsImage -ImagePath D:\pro.wim -Index 1 -Path D:\promnt | Out-Null
    Say "mount in $([int]$sw.Elapsed.TotalSeconds)s"
    Say "appx:"; Get-AppxProvisionedPackage -Path D:\promnt | Sort-Object DisplayName | ForEach-Object { Say "  $($_.DisplayName) $($_.Version)" }
    foreach ($f in 'MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2', 'NetFx3', 'SMB1Protocol', 'Internet-Explorer-Optional-amd64', 'Printing-XPSServices-Features', 'WorkFolders-Client') {
        $o = Get-WindowsOptionalFeature -Path D:\promnt -FeatureName $f -ErrorAction SilentlyContinue
        Say "feature $f = $($o.State)"
    }
    foreach ($p in 'Windows\Fonts\Nirmala.ttf', 'Windows\Fonts\segoeui.ttf', 'Windows\Fonts\seguisb.ttf', 'Windows\Web\Screen\img100.jpg', 'Windows\Web\Wallpaper\Windows\img0.jpg', 'Program Files (x86)\Microsoft\Edge\Application\msedge.exe', 'Windows\SysWOW64\OneDriveSetup.exe', 'Windows\System32\Recovery\winre.wim', 'Windows\System32\oobe\info', 'Windows\Resources\Themes\aero.theme') {
        $full = Join-Path D:\promnt $p
        if (Test-Path -LiteralPath $full) { Say "  yes $p $((Get-Item -LiteralPath $full -Force).Length)" } else { Say "  no  $p" }
    }
    $layouts = 'D:\promnt\Users\Default\AppData\Local\Microsoft\Windows\Shell'
    if (Test-Path $layouts) { Get-ChildItem $layouts -File -Force | ForEach-Object { Say "--- $($_.Name) $($_.Length)"; if ($_.Extension -eq '.xml' -and $_.Length -lt 20000) { Get-Content $_.FullName | ForEach-Object { Say "  $_" } } } } else { Say "no Default Shell folder" }
    reg.exe load HKLM\KRBDEF D:\promnt\Users\Default\NTUSER.DAT | Out-Null
    reg.exe query HKLM\KRBDEF\Software\Microsoft\Windows\CurrentVersion\Run 2>&1 | ForEach-Object { Say "  run $_" }
    reg.exe unload HKLM\KRBDEF | Out-Null
    reg.exe load HKLM\KRBSYS D:\promnt\Windows\System32\config\SYSTEM | Out-Null
    foreach ($svc in 'MapsBroker', 'TrkWks', 'SysMain', 'WSearch', 'DiagTrack', 'WinDefend', 'Spooler', 'bthserv', 'WlanSvc', 'Audiosrv') {
        $v = Get-ItemProperty "HKLM:\KRBSYS\ControlSet001\Services\$svc" -ErrorAction SilentlyContinue
        Say "service $svc Start=$($v.Start) Delayed=$($v.DelayedAutostart)"
    }
    [gc]::Collect(); [gc]::WaitForPendingFinalizers()
    reg.exe unload HKLM\KRBSYS | Out-Null
    reg.exe load HKLM\KRBSW D:\promnt\Windows\System32\config\SOFTWARE | Out-Null
    $cv = Get-ItemProperty 'HKLM:\KRBSW\Microsoft\Windows NT\CurrentVersion'
    Say "ProductName=$($cv.ProductName) EditionID=$($cv.EditionID) build=$($cv.CurrentBuild).$($cv.UBR) display=$($cv.DisplayVersion)"
    [gc]::Collect(); [gc]::WaitForPendingFinalizers()
    reg.exe unload HKLM\KRBSW | Out-Null
    Say "tasks:"
    foreach ($t in 'Microsoft\Windows\Customer Experience Improvement Program\Consolidator', 'Microsoft\Windows\Customer Experience Improvement Program\UsbCeip', 'Microsoft\Windows\Feedback\Siuf\DmClient', 'Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload', 'Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser') {
        Say "  $t exists=$(Test-Path -LiteralPath (Join-Path 'D:\promnt\Windows\System32\Tasks' $t))"
    }
    Dismount-WindowsImage -Path D:\promnt -Discard | Out-Null
}
Say '=== done'
