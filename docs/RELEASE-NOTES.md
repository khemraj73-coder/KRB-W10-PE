# Release notes

## 1.0.0 (not yet released)

First version of KRB-W10-PE for Windows 10 Pro 22H2 x64.

- One-command ISO builder for official Microsoft media, with BIOS and UEFI boot, a build manifest
  and SHA-256 checksum.
- Branded installer front end for Windows PE in English and Nepali, with explicit disk erase
  confirmation.
- Original KRB-W10-PE artwork: logo with a traditional Nepali swastika (स्वस्तिक), wallpapers,
  icons, notification chime and dark theme.
- Reversible Standard and Lite tuning profiles, `krb` command line and KRB Control Center with
  Bikram Sambat date.
- Health check, performance measurement, restore points and reinstallation of removed apps.

The builder writes a SHA-256 file next to each ISO. No ISO is published: build it from your own
media. See KNOWN-ISSUES.md for what has and has not been tested.
