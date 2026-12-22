# Known issues and limits

## Testing

- The finished ISO has not yet been booted or installed in a virtual machine or on a PC. Test it in
  a VM (UEFI and BIOS) before using it on a real computer, and back up first.
- The automated tests run on Windows Server 2022, not on Windows 10 Pro. They render the
  installer and Control Center screens, apply and roll back the settings and run the setup-time
  scripts, but they do not build an ISO from real media.

## Installation

- Windows Setup and the first-run screens (licence, region, account) are Microsoft's and keep
  their own look. Windows is installed in English (United States); the KRB installer and Control
  Center also offer Nepali.
- Secure Boot: the ISO boots with the boot files of your source media. A PC whose firmware no
  longer trusts Microsoft's 2011 boot certificate (after the KB5025885 revocations, or on some
  newer hardware) will refuse media signed with it. Microsoft's Make2023BootableMedia.ps1
  (KB5053484) can convert the finished ISO; this has not been tried with KRB media. Do not turn
  Secure Boot off to work around it.
- `-UpdatesPath` adds update packages to Windows, not to the Windows PE boot image.
- In the installer, Devanagari digits have Latin shapes, because the bundled Poppins font draws
  them that way.
- Narrator in the KRB front end is untested. If you do not hear it, choose "Standard Windows
  Setup" and press Windows+Ctrl+Enter there.

## Desktop

- Effects and the lock screen apply at each account's first sign-in; some changes show after
  signing out.
- `krb rollback` does not reinstall removed apps or delete C:\Program Files\KRB.
- Skype, Mail and Calendar, OneNote for Windows 10 and Wallet are no longer offered in the Store.

## Language

- The Nepali text has not been reviewed by a native speaker. Corrections are welcome.
