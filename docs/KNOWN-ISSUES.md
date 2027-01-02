# Known issues and limits

## Testing

- Installation has been tested only in Hyper-V virtual machines: UEFI with Secure Boot (4 GB, Lite)
  and legacy BIOS (8 GB, Standard), with Microsoft's English (United States) 22H2 media. Not
  tested: physical computers, booting from a USB drive, printing, Wi-Fi, Bluetooth, and the "Keep my
  partitions" and "Standard Windows Setup" routes. Try it in a VM first, and back up before
  installing on a real computer.
- The unit and integration tests run on Windows Server 2022. The VM boot test makes its own Windows
  10 ISO from the files the Media Creation Tool downloads; it has not used an ISO downloaded from
  Microsoft.

## Installation

- Windows Setup and the first-run screens (licence, region, account) are Microsoft's and keep
  their own look. Windows is installed in English (United States); the KRB installer and Control
  Center also offer Nepali.
- Secure Boot: the ISO boots with the boot files of your source media. A PC whose firmware no
  longer trusts Microsoft's 2011 boot certificate (after the KB5025885 revocations, or on some
  newer hardware) will refuse media signed with it. Microsoft's Make2023BootableMedia.ps1
  (KB5053484) can convert the finished ISO; this has not been tried with KRB media. Do not turn
  Secure Boot off to work around it.
- `-UpdatesPath` adds update packages to Windows and to the Windows PE boot image. Not yet tested in a VM; a package that Windows PE cannot take stops the build.
- In the installer, Devanagari digits have Latin shapes, because the bundled Poppins font draws
  them that way.
- Narrator in the KRB front end is untested. If you do not hear it, choose "Standard Windows
  Setup" and press Windows+Ctrl+Enter there.

## Desktop

- Effects and the lock screen apply at each account's first sign-in; some changes show after
  signing out.
- `krb rollback` reinstalls removed apps with winget when it can. Apps that winget cannot install are listed; use `krb apps restore` later. It does not delete C:\Program Files\KRB.
- Skype, Mail and Calendar, OneNote for Windows 10 and Wallet are no longer offered in the Store.

## Language

- The Nepali text has not been reviewed by a native speaker. Corrections are welcome.
