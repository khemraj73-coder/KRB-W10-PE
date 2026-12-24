# Local Build Guide

One command builds the KRB-W10-PE ISO on your own PC from official Microsoft media. Nothing is
downloaded by the build, and the source media is never changed.

## Requirements

- A Windows 10 or 11 x64 build PC and an administrator account.
- An official Microsoft Windows 10 22H2 x64 ISO (or a USB drive/folder with its files). `install.wim`
  and `install.esd` both work.
- [Windows ADK for Windows 10, version 2004](https://go.microsoft.com/fwlink/?linkid=2120254)
  (the "Deployment Tools" feature is enough) and its
  [Windows PE add-on](https://go.microsoft.com/fwlink/?linkid=2120253). Other ADK versions are
  refused, because Windows PE must match the 22H2 media.
- At least 25 GB of free space where the repository is (or where `-WorkDirectory` points).
- A disposable virtual machine for testing.

## Build

Open **Windows PowerShell as administrator** in the repository folder:

    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
    .\scripts\Build-ISO.ps1 -IsoPath C:\ISO\Win10_22H2_English_x64.iso

The script shows the images on the media and asks you to confirm the Windows 10 Pro index. It
never assumes an index number. It then builds into `out\`:

- `KRB-W10-PE-1.0.1-x64-en-us.iso`, bootable on UEFI and BIOS PCs;
- the matching `.sha256` checksum and `.manifest.json` (source hash, image version, removed
  apps and tool versions);
- logs in `out\logs\`.

If a build fails or is interrupted, run it again: it first discards any image the previous run
left mounted.

## Options

| Option | Effect |
| --- | --- |
| `-ValidateOnly` | Check the media, ADK and free space, then stop. |
| `-ImageIndex 6 -Yes` | Choose the image without a prompt (the index must be Windows 10 Pro). |
| `-ExpectedSha256 <hash>` | Refuse an ISO file whose SHA-256 differs. |
| `-TweakProfile lite` | Profile for the "Standard Windows Setup" route (the KRB installer asks). |
| `-DriversPath <folder>` | Add drivers to Windows and Windows PE. |
| `-UpdatesPath <folder>` | Add `.msu`/`.cab` updates to Windows and to the Windows PE boot image. |
| `-KeepApps` | Keep all preinstalled Store apps. |
| `-SplitForFat32` | Split a large `install.wim` for FAT32 USB drives. |
| `-OutputIso`, `-WorkDirectory`, `-AdkRoot` | Use other locations. |
| `-Compression fast` | Faster build, larger ISO. |

## Inspect source media yourself

Mount the ISO in File Explorer and list the images (replace `D:`; use the file that exists):

    dism /Get-WimInfo /WimFile:D:\sources\install.wim
    dism /Get-WimInfo /WimFile:D:\sources\install.esd

## Safety and support

Back up important data. Do not test an unverified image on your main computer. This repository
provides no Windows media or activation keys. Windows 10 standard support ended on 14 October
2025; check Microsoft's ESU guidance or use a supported Windows release.

## Validation checklist

Tick these for each ISO you build, before using it on a real PC.

- [ ] Source media came from Microsoft and its SHA-256 is recorded.
- [ ] The build log shows the confirmed Windows 10 Pro image.
- [ ] The ISO's SHA-256 matches its `.sha256` file.
- [ ] Boots in a UEFI virtual machine with Secure Boot on.
- [ ] Boots in a legacy BIOS virtual machine.
- [ ] Installs, and `krb health` shows no unexpected failures.
- [ ] Networking, Windows Update, Defender, Store, audio, USB, printing and recovery work.

See [KNOWN-ISSUES.md](KNOWN-ISSUES.md) for what has and has not been tested so far.
