# Installation Experience — Technical Plan

## Goal
Provide a branded first-boot experience while retaining supported Microsoft deployment behavior.

## Architecture
1. User supplies official Microsoft installation media locally.
2. Windows ADK and WinPE add-on provide the preinstallation environment.
3. A KRB-W10-PE WinPE front-end displays welcome, language/keyboard guidance, hardware/source checks, progress, errors, and recovery help.
4. The front-end hands off to supported Windows Setup or DISM deployment workflows.
5. First-run customization applies documented, reversible settings.

## Platform boundary
A WinPE front-end can be branded, but not every native Windows Setup screen supports complete re-skinning. Do not patch protected binaries or claim native screens have been replaced when they have not. Clearly identify custom versus native screens.

## Safety
Never silently wipe a disk. Require explicit confirmation before destructive operations. Validate the selected image/index and preserve EFI, system, and recovery partition requirements. Test BIOS and UEFI in VMs.

## Status
Implemented in `src/installer/`: `winpeshl.ini` in the Windows Setup boot image starts the KRB
front end (opening screen, welcome, system check, edition and profile, disk with typed ERASE
confirmation, install), which writes an answer file and hands off to Windows Setup. Its logic is
unit-tested and its screens are rendered on Windows Server 2022 in CI. The VM boot test boots it in Windows PE on
BIOS and UEFI (Secure Boot), drives the "Erase one disk" route with the keyboard and checks the
installed system. The "Keep my partitions" and "Standard Windows Setup" routes and real hardware
are untested.

## Opening screen
About five seconds on a black screen: the owner's glass K with a light pulse running through the
tube, the name `KRB-W10-PE` in Montserrat and a glowing progress bar. `KrbSplash.cs` draws it at the
screen's own resolution, because Windows PE has no browser or video engine. It runs on its own
thread while the installer reads the hardware and the installation media. It plays at least once;
if the installer is still loading then, the bar stays full and the light keeps circling the K.
Any key or a click skips it. If it cannot be shown,
the installer logs the reason and continues without it. On a PC,
`src\installer\Start-KrbInstaller.ps1 -Preview -PreviewSize 1920x1080` shows it (nothing is
installed).

## Turning the opening screen off

Set `"installer": {"openingScreen": false}` in `config/profile.json` before building. The installer then
goes straight to the welcome page. Default: `true`.
