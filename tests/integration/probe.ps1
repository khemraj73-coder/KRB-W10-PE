param([Parameter(Mandatory)] [string] $LogDir)
$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory -Force $LogDir | Out-Null
$log = Join-Path $LogDir 'probe.log'
function Say($m) { Write-Host $m; Add-Content -Path $log -Value $m }
function Section($name, [scriptblock] $body) {
    Say "=== $name"
    try { & $body } catch { Say "ERROR in ${name}: $($_.Exception.Message)"; Say $_.ScriptStackTrace; Write-Host "::warning::$name failed: $($_.Exception.Message)" }
}

Section 'catalog' {
    $ErrorActionPreference = 'Stop'
    Set-Location D:\
    curl.exe -sSL --fail -o products.cab 'https://go.microsoft.com/fwlink/?LinkId=841361'
    Say "curl exit $LASTEXITCODE size $((Get-Item products.cab).Length)"
    New-Item -ItemType Directory -Force D:\catalog | Out-Null
    Say ((expand.exe D:\products.cab -F:* D:\catalog) -join ' | ')
    Say ('extracted: ' + ((Get-ChildItem D:\catalog -Recurse -File | ForEach-Object { "$($_.FullName) $($_.Length)" }) -join ' ; '))
    $xmlFile = Get-ChildItem D:\catalog -Filter *.xml -Recurse | Select-Object -First 1
    if (-not $xmlFile) {
        $inner = Get-ChildItem D:\catalog -Filter *.cab -Recurse | Select-Object -First 1
        New-Item -ItemType Directory -Force D:\catalog2 | Out-Null
        Say ((expand.exe $inner.FullName -F:* D:\catalog2) -join ' | ')
        Say ('inner: ' + ((Get-ChildItem D:\catalog2 -Recurse -File | ForEach-Object { "$($_.Name) $($_.Length)" }) -join ' ; '))
        $xmlFile = Get-ChildItem D:\catalog2 -Filter *.xml -Recurse | Select-Object -First 1
    }
    Say "catalog xml: $($xmlFile.FullName)"
    [xml]$x = Get-Content $xmlFile.FullName -Raw
    $files = @($x.MCT.Catalogs.Catalog.PublishedMedia.Files.File)
    Say "entries: $($files.Count)"
    $files | Where-Object { $_.FileName -like '19045*x64FRE_en-us.esd' } | ForEach-Object { "$($_.FileName) $($_.Edition) $($_.Size)" } | Sort-Object -Unique | ForEach-Object { Say $_ }
    $script:pick = $files | Where-Object { $_.FileName -like '19045*CLIENTCONSUMER_RET_x64FRE_en-us.esd' } | Select-Object -First 1
    Say "pick=$($script:pick.FileName) sha1=$($script:pick.Sha1) url=$($script:pick.FilePath)"
}

Section 'download' {
    $ErrorActionPreference = 'Stop'
    $t = Measure-Command { curl.exe -sSL --fail --retry 3 -o D:\install.esd $script:pick.FilePath }
    Say "download exit $LASTEXITCODE in $([int]$t.TotalSeconds)s size $((Get-Item D:\install.esd).Length)"
    Say "sha1 match: $((Get-FileHash D:\install.esd -Algorithm SHA1).Hash -eq $script:pick.Sha1)"
}

Section 'images' {
    $ErrorActionPreference = 'Stop'
    $imgs = Get-WindowsImage -ImagePath D:\install.esd
    foreach ($i in $imgs) {
        $d = Get-WindowsImage -ImagePath D:\install.esd -Index $i.ImageIndex
        Say "$($i.ImageIndex): $($i.ImageName) | EditionId=$($d.EditionId) Arch=$($d.Architecture) Version=$($d.Version) SPBuild=$($d.SPBuild) InstallationType=$($d.InstallationType) Lang=$($d.Languages -join ',') Size=$($d.ImageSize)"
    }
}

Section 'bootwim' {
    $ErrorActionPreference = 'Stop'
    New-Item -ItemType Directory -Force D:\media\sources, D:\mnt | Out-Null
    Expand-WindowsImage -ImagePath D:\install.esd -Index 1 -ApplyPath D:\media | Out-Null
    Export-WindowsImage -SourceImagePath D:\install.esd -SourceIndex 3 -DestinationImagePath D:\media\sources\boot-setup.wim -CompressionType fast | Out-Null
    Mount-WindowsImage -ImagePath D:\media\sources\boot-setup.wim -Index 1 -Path D:\mnt | Out-Null
    Say ('boot root: ' + ((Get-ChildItem D:\mnt -Force).Name -join ' '))
    Say ('sources: ' + ((Get-ChildItem D:\mnt\sources -File).Name -join ' '))
    foreach ($f in 'Windows\System32\winpeshl.ini','Windows\System32\startnet.cmd','Windows\System32\winpeshl.exe','Windows\System32\Narrator.exe','Windows\System32\winpe.jpg','Windows\System32\setup.bmp','Windows\System32\WindowsPowerShell\v1.0\powershell.exe','setup.exe','sources\setup.exe','sources\recovery\recenv.exe','Windows\System32\Speech_OneCore','Windows\System32\bootsect.exe','Windows\System32\bcdboot.exe','Windows\System32\diskpart.exe','Windows\System32\reagentc.exe') {
        Say "$f exists=$(Test-Path (Join-Path D:\mnt $f))"
    }
    foreach ($f in 'Windows\System32\winpeshl.ini','Windows\System32\startnet.cmd') {
        if (Test-Path "D:\mnt\$f") { Say "--- $f"; Get-Content "D:\mnt\$f" | ForEach-Object { Say "  $_" } }
    }
    Say ('fonts: ' + ((Get-ChildItem D:\mnt\Windows\Fonts).Name -join ' '))
    reg load HKLM\PROBESYS D:\mnt\Windows\System32\config\SYSTEM | Out-Null
    reg load HKLM\PROBESW D:\mnt\Windows\System32\config\SOFTWARE | Out-Null
    Say ('Setup key: ' + ((reg query HKLM\PROBESYS\Setup) -join ' | '))
    $cv = Get-ItemProperty 'HKLM:\PROBESW\Microsoft\Windows NT\CurrentVersion'
    Say "boot DisplayVersion=$($cv.DisplayVersion) Build=$($cv.CurrentBuild) UBR=$($cv.UBR) EditionID=$($cv.EditionID) ProductName=$($cv.ProductName)"
    Remove-Variable cv; [gc]::Collect(); [gc]::WaitForPendingFinalizers(); Start-Sleep 2
    reg unload HKLM\PROBESYS | Out-Null; Say "unload sys $LASTEXITCODE"
    reg unload HKLM\PROBESW | Out-Null; Say "unload sw $LASTEXITCODE"
    Say ('packages: ' + ((Get-WindowsPackage -Path D:\mnt | ForEach-Object { $_.PackageName.Split('~')[0] } | Where-Object { $_ -match 'WinPE|Setup|Narrator|Speech|Font|Access' }) -join ' '))
    Dismount-WindowsImage -Path D:\mnt -Discard | Out-Null
    Say ('media root: ' + ((Get-ChildItem D:\media -Force).Name -join ' '))
    Say ('media boot files: ' + ((Get-ChildItem D:\media\boot, D:\media\efi\microsoft\boot, D:\media\efi\boot -File).Name -join ' '))
}

Section 'adk' {
    $ErrorActionPreference = 'Stop'
    curl.exe -sSL --fail -o D:\adksetup.exe 'https://go.microsoft.com/fwlink/?linkid=2120254'
    curl.exe -sSL --fail -o D:\adkwinpesetup.exe 'https://go.microsoft.com/fwlink/?linkid=2120253'
    $t = Measure-Command { $p = Start-Process D:\adksetup.exe -ArgumentList '/quiet /norestart /ceip off /features OptionId.DeploymentTools' -Wait -PassThru; Say "adksetup exit $($p.ExitCode)" }
    Say "adk deployment tools in $([int]$t.TotalSeconds)s"
    $t = Measure-Command { $p = Start-Process D:\adkwinpesetup.exe -ArgumentList '/quiet /norestart /ceip off /features OptionId.WindowsPreinstallationEnvironment' -Wait -PassThru; Say "winpesetup exit $($p.ExitCode)" }
    Say "winpe add-on in $([int]$t.TotalSeconds)s"
    $kits = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots').KitsRoot10
    $osc = Join-Path $kits 'Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe'
    Say "oscdimg $(Test-Path $osc) $((Get-Item $osc).VersionInfo.FileVersion)"
    $oc = Join-Path $kits 'Assessment and Deployment Kit\Windows Preinstallation Environment\amd64\WinPE_OCs'
    Say ('ocs: ' + ((Get-ChildItem $oc -Filter *.cab).BaseName -join ' '))
    New-Item -ItemType Directory -Force D:\oc | Out-Null
    expand.exe (Join-Path $oc 'WinPE-WMI.cab') -F:update.mum D:\oc | Out-Null
    Say ('WinPE-WMI update.mum: ' + ((Select-String -Path D:\oc\update.mum -Pattern 'assemblyIdentity' | Select-Object -First 1).Line.Trim()))
    $dism = Join-Path $kits 'Assessment and Deployment Kit\Deployment Tools\amd64\DISM\dism.exe'
    Say "ADK DISM $((Get-Item $dism).VersionInfo.FileVersion)"
}

Section 'store' {
    foreach ($id in '9NBLGGH42THS','9WZDNCRFHWD2','9WZDNCRD29V9','9WZDNCRDTBJJ','9NBLGGH4R32N','9NMPJ99VJBWV','9NBLGGH10PG8','9NG1H8B3ZC7M','9NBLGGH5FV99','9NFFX4SZZ23L','9WZDNCRFJ364','9WZDNCRFJ3Q2','9WZDNCRDTBVB') {
        try {
            $r = Invoke-RestMethod -UseBasicParsing "https://storeedgefd.dsx.mp.microsoft.com/v9.0/products/$($id)?market=US&locale=en-us&deviceFamily=Windows.Desktop"
            Say "$id -> $($r.Payload.Title) | $($r.Payload.PublisherName)"
        } catch { Say "$id -> ERROR $($_.Exception.Message)" }
    }
}

Section 'hyperv-wmi' {
    $ms = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_VirtualSystemManagementService
    Say "VSMS: $([bool]$ms)"
    $vm = New-VM -Name krbprobe2 -Generation 2 -MemoryStartupBytes 1GB
    Start-VM krbprobe2; Start-Sleep 8
    $cs = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_ComputerSystem -Filter "ElementName='krbprobe2'"
    $vssd = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_VirtualSystemSettingData | Where-Object VirtualSystemType -like '*Realized'
    $r = Invoke-CimMethod -InputObject $ms -MethodName GetVirtualSystemThumbnailImage -Arguments @{ TargetSystem = $vssd; WidthPixels = [uint16]1024; HeightPixels = [uint16]768 }
    Say "thumbnail rc=$($r.ReturnValue) bytes=$($r.ImageData.Length)"
    $kb = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_Keyboard
    Say "keyboard: $([bool]$kb) $(if ($kb) { (Invoke-CimMethod -InputObject $kb -MethodName TypeKey -Arguments @{ keyCode = [uint32]13 }).ReturnValue })"
    Stop-VM krbprobe2 -TurnOff -Force; Remove-VM krbprobe2 -Force
}

Section 'hyperv' {
    Say "Hyper-V module: $((Get-Module -ListAvailable Hyper-V | Select-Object -First 1).Version)"
    Import-Module Hyper-V -ErrorAction Stop
    $vm = New-VM -Name krbprobe -Generation 2 -MemoryStartupBytes 1GB -ErrorAction Stop
    Say "VM created: $($vm.Name) gen=$($vm.Generation)"
    Set-VMFirmware -VMName krbprobe -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -ErrorAction Stop
    Set-VMProcessor -VMName krbprobe -Count 2 -ErrorAction SilentlyContinue
    Start-VM -Name krbprobe -ErrorAction Stop
    Start-Sleep 10
    Say "VM state after start: $((Get-VM krbprobe).State)"
    Stop-VM -Name krbprobe -TurnOff -Force
    Remove-VM -Name krbprobe -Force
}

Section 'host' {
    Say "DISM $((Get-Item $env:SystemRoot\System32\Dism.exe).VersionInfo.ProductVersion) PS $($PSVersionTable.PSVersion) pwsh=$((Get-Command pwsh -ErrorAction SilentlyContinue).Version)"
    Say "Pester: $((Get-Module -ListAvailable Pester | ForEach-Object Version) -join ',') PSSA: $((Get-Module -ListAvailable PSScriptAnalyzer | ForEach-Object Version) -join ',')"
    $q = Get-Command qemu-system-x86_64 -ErrorAction SilentlyContinue
    Say "qemu preinstalled: $([bool]$q)"
}
