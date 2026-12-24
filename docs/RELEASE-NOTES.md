# Release notes

## Unreleased

- The installer's text uses Noto Sans Devanagari, so the Nepali digits show their own shapes.
- The opening screen can be turned off with `installer.openingScreen` in `config/profile.json`.
- `krb rollback` reinstalls the apps the build removed (with winget); the ones it cannot install are listed.
- The Setup failure page shows the installer log path and what to try next.
- `-UpdatesPath` also adds the updates to the Windows PE boot image.

## 1.1.0

- The installer opens with an animation: a light runs through the glass K above the name
  `KRB-W10-PE` and a glowing progress bar fills (about five seconds; any key or a click skips it).
- The VM boot test passed with it on UEFI with Secure Boot and on legacy BIOS.

## 1.0.1

- The logo is now the owner's glass K itself, in place of the redrawn mark: wallpaper, installer,
  Control Center and its icon, guide pages and System properties.
- Nothing else in the product changed. The VM boot test ran on 1.0.0 and was not repeated.

## 1.0.0

First version of KRB-W10-PE for Windows 10 Pro 22H2 x64.

- One-command ISO builder for official Microsoft media, with BIOS and UEFI boot, a build manifest
  and SHA-256 checksum.
- Branded installer front end for Windows PE in English and Nepali, with explicit disk erase
  confirmation and Nepal time by default.
- The Liquid Glass Monogram identity: black, silver and ice-blue theme, Liquid Glass and Himalayan
  wallpapers, Glass Fluent desktop icons and a singing-bowl notification chime.
- Reversible Standard and Lite tuning profiles, `krb` command line and KRB Control Center with
  Bikram Sambat date.
- Health check, performance measurement, restore points and reinstallation of removed apps.
- User guides in English and Nepali that open as pages in the browser.

The VM boot test builds the ISO from Microsoft's Windows 10 22H2 files and installs it in Hyper-V
virtual machines, UEFI with Secure Boot and legacy BIOS. It checks the desktop, drivers, security
settings, undo and Windows recovery. It has not been tested on physical computers or from a USB
drive.

The builder writes a SHA-256 file next to each ISO. No ISO is published: build it from your own
media. See KNOWN-ISSUES.md for what has and has not been tested.
