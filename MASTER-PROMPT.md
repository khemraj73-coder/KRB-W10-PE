# KRB-W10-PE — Master Development Prompt

## Mission
Create a distinctive, lightweight Windows 10 Pro personal-edition experience with its own Liquid Glass identity and Nepali language support. Redesign the bootable installation experience, first-run setup, branding, desktop presentation, wallpapers, icons, and reversible tuning. This is a customization/deployment project built on official Microsoft media, not a new operating system.

## Fixed decisions
- Base: Windows 10 Pro 22H2 x64; detect and confirm the image index, never assume it.
- Minimum target: 4 GB RAM; 8 GB recommended.
- Visual direction: Modern Glass + Minimal.
- Priority: stability, performance, accessibility, then effects.
- Tools: PowerShell, DISM, Windows ADK/WinPE, oscdimg, supported deployment mechanisms.
- Repository is public. Never commit proprietary Windows media, activation keys, credentials, or personal data.

## Liquid Glass visual identity
The primary mark is the Liquid Glass Monogram: the owner's glass K, one continuous translucent tube in silver and ice-blue on pure black, with `KRB-W10-PE` below it. `assets/branding/krb-logo-source.jpg` and `docs/VISUAL-IDENTITY.md` define it. Wallpapers, iconography (the Glass Fluent pack), installer identity and desktop theme follow it. Do not use militaristic or hate-associated imagery. Do not imply Microsoft endorsement.

Use black, silver and ice-blue (values in `config/profile.json`). Support Nepali Devanagari and English, and keep the Nepali character through the Bikram Sambat date, Nepal time and Himalayan wallpapers. Glass effects must be subtle and have a low-memory/opaque fallback.

## Installation experience
Build a branded WinPE front-end using supported ADK/WinPE components. Provide welcome, language/keyboard guidance, hardware/source checks, edition confirmation, installation progress, error handling, and recovery guidance. Hand off to supported Windows Setup/deployment workflows. Not every native Windows Setup screen supports full re-skinning; disclose this limitation. Never patch protected binaries. Never format or repartition a disk without explicit confirmation.

## Desktop experience
Implement supported theme settings, wallpaper, accent, icons, and taskbar/Start presentation where technically supported. Do not replace protected shell binaries or make unsupported hacks the default. Respect accessibility settings.

## Performance and compatibility
Target responsive operation on 4 GB RAM; recommend 8 GB. Keep startup impact low. Preserve Defender, Firewall, Windows Update, SmartScreen, UAC, recovery, Store, Wi-Fi, Bluetooth, audio, USB, printing, accessibility, and drivers. Do not silently remove services or components. Provide reversible changes and rollback.

## Build and release
Use official Microsoft ISO media supplied locally by the user. Detect WIM/ESD and list indexes before selection. Validate ADK tools. Build BIOS/UEFI media using tested deployment tooling. Emit a manifest and SHA-256. ISO/WIM/ESD files must never be uploaded to GitHub or CI artifacts.

## Security and licensing
No activation bypass or licensing circumvention. Do not commit secrets or signing keys. Windows 10 standard support ended 2025-10-14; document ESU eligibility and supported-Windows alternatives. Require VM testing before physical installation.

## Definition of done
1. Scripts pass syntax/static checks.
2. Source media and Pro index are validated.
3. ISO builds reproducibly on a supported Windows host with ADK.
4. BIOS and UEFI boot are tested in a VM.
5. Install, drivers, network, updates, Defender, Store, audio, USB, recovery, and rollback are tested.
6. Installer and desktop are visually reviewed at common resolutions.
7. 4 GB RAM performance is measured and documented.
8. Release notes, checksums, limitations, and licensing notices are published.

AI agents: inspect before modifying, preserve working features, implement real functionality rather than mockups, use reviewable commits, and never claim tests passed without evidence.
