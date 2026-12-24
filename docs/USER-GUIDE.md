# KRB-W10-PE user guide

Nepali version: USER-GUIDE.ne.md (Start menu: "KRB User Guide (Nepali)").

KRB-W10-PE is Windows 10 Pro 22H2 with its own black-and-ice-blue look, Nepali language and
Himalayan wallpapers, and careful settings that you can undo. It is built on your own PC from
official Microsoft installation media. It is not a new operating system and is not made or endorsed
by Microsoft. You need your own Windows 10 Pro licence.

## Windows 10 support has ended

Standard support for Windows 10 ended on 14 October 2025. Microsoft offers Extended Security
Updates (ESU) for Windows 10 22H2 until 12 October 2027. After installing, open
Settings > Update & Security > Windows Update and choose "Enroll now". You need the latest
updates, a Microsoft account with administrator rights and Microsoft's preparation update
KB5126256. If your PC can run Windows 11, consider moving to it.

## What you need

- A 64-bit (x64) PC with UEFI or BIOS firmware.
- At least 4 GB of RAM; 8 GB is better.
- A disk of at least 32 GB; 64 GB or more is more comfortable.
- A USB drive of 8 GB or more.
- A backup of your files.

## Make the installation USB drive

Write the KRB ISO to the USB drive with a tool such as Rufus. If the build reports that
install.wim is larger than 4 GB and your tool can only make FAT32 drives, build the ISO again
with -SplitForFat32.

## Install

1. Start the PC from the USB drive (the boot menu key is often F12, F11, F9 or Esc). Press a key
   when the screen asks you to. A short opening animation of the KRB logo plays while the installer
   loads; any key or a click skips it.
2. Welcome: the buttons at the top switch between English and Nepali, change the text size and
   turn on high contrast. Every screen works with the keyboard: Tab moves, Space or Enter
   chooses, and Alt plus the underlined letter is a shortcut.
   - Install KRB-W10-PE: the guided installation described below.
   - Repair this PC: Windows recovery tools.
   - Standard Windows Setup: Microsoft's own screens. KRB settings are still added at the end.
   - Command Prompt, Restart and Shut down.
3. System check: problems are shown before anything changes.
4. Edition and profile: choose Windows 10 Pro and a performance profile.
   - Standard: glass surfaces, no animations.
   - Lite: opaque surfaces and fewer background services, for PCs with 4 GB of RAM.

   You can type your product key now or leave it empty. Choose the keyboard (the Nepali keyboard
   can be added) and the time zone: Nepal (Kathmandu) is preselected.
5. Disk:
   - "Erase one disk and install": everything on the chosen disk is deleted. You must tick the
     box and type ERASE.
   - "Keep my partitions": Windows Setup asks where to install and erases nothing unless you
     choose it there.
   USB drives and the drive you started from cannot be chosen.
6. Windows Setup copies the files and restarts. The licence terms and the first-run screens
   (region, network, account) are Microsoft's own screens.

If something goes wrong, the installer shows the error and can copy the logs to a USB drive.

## After the first sign-in

New accounts get the Liquid Glass wallpaper, dark theme with an ice-blue accent, icons and Start
layout.
Open the KRB Control Center from the Start menu or by right-clicking the desktop.

## KRB Control Center

- Home: memory use, system check, performance measurement, restore point, Windows Update and
  this guide.
- Settings: every KRB change and whether it is on. Apply or undo the ticked ones, or undo all.
- Appearance: visual effects (Glass, Lite or Windows default) and wallpapers (Liquid Glass, Himal
  Dawn, Himal Night, Graphite).
- Apps: reinstall apps that KRB removed.

## The krb command

Open Command Prompt or PowerShell and type:

    krb status                      show every change and whether it is on
    krb apply                       apply the settings of your profile
    krb apply -Profile lite         switch to the Lite profile
    krb rollback                    undo everything KRB changed
    krb effects on|off|windows      Glass, Lite or Windows visual effects
    krb wallpaper glass|dawn|night|graphite
    krb restorepoint                create a System Restore point
    krb apps list                   apps that KRB removed
    krb apps restore <name|all>     reinstall them from the Microsoft Store
    krb measure -Label before       record memory and CPU use
    krb health                      check security, updates, recovery and hardware

Windows asks for administrator approval when a change affects the whole computer.

## Undo KRB changes

`krb rollback` (or "Undo all" in the Control Center) puts back the values that were there before
KRB changed them: settings, services, scheduled tasks and features, for your account, for the
computer and for new accounts. Restart afterwards. Every other existing account can run
`krb rollback` for itself.

Rollback does not reinstall removed apps (use `krb apps restore all`) and does not delete the
folder C:\Program Files\KRB. For bigger problems use System Restore.

## Apps removed from the image

Cortana, MSN Weather, Tips, 3D Viewer, the Office hub, Solitaire Collection, Mixed Reality
Portal, Paint 3D, OneNote for Windows 10, People, Skype, Wallet, Mail and Calendar, Feedback Hub,
Maps and Phone Link. The Microsoft Store, Calculator, Photos, Camera, Notepad and Edge stay.

## What KRB never turns off

Defender, Firewall, Windows Update, SmartScreen, User Account Control, recovery, the Microsoft
Store, Wi-Fi, Bluetooth, audio, USB, printing, drivers and accessibility tools.

## Help

- `krb health` reports on security, updates, recovery, drivers and more.
- Logs: C:\ProgramData\KRB\logs (setup) and %LOCALAPPDATA%\KRB\logs (your account).
- Known limits: KNOWN-ISSUES.md in the same folder as this guide.
