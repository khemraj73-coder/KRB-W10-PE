# KRB-W10-PE

<p align="center"><img src="assets/branding/krb-logo-512.png" alt="KRB-W10-PE logo" width="320"></p>

**KRB-W10-PE** is a personal, lightweight Windows 10 Pro customization project with its own Liquid Glass visual identity, Nepali language support, a redesigned installation experience, reversible performance tuning, and safe, reproducible builds.

> **Important:** This project does not include Windows binaries, activation keys, Microsoft proprietary assets, or a prebuilt Windows ISO. Build locally from official Microsoft installation media and use a valid license. Windows 10 reached end of support on 14 October 2025; eligible devices should enroll in Microsoft's Extended Security Updates (ESU) or move to a supported Windows release.

## Vision

- A completely reimagined, premium installation experience from the first bootable screen.
- The **Liquid Glass Monogram** identity, with the Nepali language, Bikram Sambat dates, Nepal time and Himalayan wallpapers.
- A modern glass/minimal visual system in black, silver and ice-blue.
- A responsive, low-overhead desktop theme suitable for a 4 GB RAM computer.
- Conservative, reversible system tuning. Security, Windows Update, Defender, Firewall, networking, audio, USB, printing, accessibility, and recovery must remain functional.
- Reproducible scripts, checksums, documentation, and validation in GitHub Actions.

## Quick start

On a Windows 10 or 11 x64 PC with the Windows ADK 2004 and its Windows PE add-on, in Windows
PowerShell **run as administrator**:

    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
    .\scripts\Build-ISO.ps1 -IsoPath C:\ISO\Win10_22H2_English_x64.iso

The ISO, its SHA-256 and a build manifest appear in `out\`. Test it in a virtual machine first.

- [Build guide](docs/BUILD-GUIDE.md): requirements, options and a validation checklist
- [User guide](docs/USER-GUIDE.md) · [नेपाली](docs/USER-GUIDE.ne.md): installing and using KRB
- [Known issues](docs/KNOWN-ISSUES.md) · [Release notes](docs/RELEASE-NOTES.md) · [Design decisions](docs/DECISIONS.md) · [Performance](docs/PERFORMANCE.md) · [Third-party notices](docs/THIRD-PARTY-NOTICES.md) · [Roadmap](docs/ROADMAP.md)

## Current design direction

The primary identity is the owner's **Liquid Glass Monogram**: a translucent silver/ice-blue glass K on a deep-black canvas with `KRB-W10-PE` below it, used as it is from `assets/branding/krb-logo-source.jpg`. See [Visual Identity](docs/VISUAL-IDENTITY.md), [Visual Design System](docs/VISUAL-DESIGN-SYSTEM.md), and [Installer Experience](docs/INSTALLER-EXPERIENCE.md).

## Glass Fluent Hybrid icon pack

Original Glass Fluent Hybrid SVG artwork is in [`assets/icons/glass-fluent/`](assets/icons/glass-fluent/). Build multi-resolution Windows `.ico` files locally with `scripts/Build-IconPack.ps1` (requires ImageMagick). The builder only creates icon files; it does not change registry settings or Windows system files. The KRB build uses the pack's desktop icons (This PC, user folder, network and Recycle Bin). See the icon pack README for details.

## Master implementation prompt

The full implementation brief for AI coding agents is in [MASTER-PROMPT.md](MASTER-PROMPT.md). Treat it as the project source of truth.

## Build approach

The project uses official Windows 10 Pro 22H2 x64 media as its base. Windows ADK/WinPE, DISM, Windows System Image Manager, and supported answer-file/deployment mechanisms should be used where appropriate. A custom WinPE front end may provide the branded first-run experience, then hand off to supported Windows Setup workflows. Do not claim that every native Windows Setup screen can be fully re-skinned if the platform does not support it.

## Repository contents

- `scripts/Build-ISO.ps1` — the one-command ISO builder.
- `scripts/Apply-Profile.ps1`, `Restore-Profile.ps1` — switch the dark glass look on a running PC and back.
- `scripts/Test-System.ps1` — quick read-only system summary (`krb health` checks much more).
- `src/` — builder, Windows PE installer, Control Center and the `krb` command line.
- `config/` — project defaults and safety policy, tweaks, protected items and texts, with JSON schemas.
- `assets/` — the logo, icon pack, generated artwork (`tools/make_assets.py`) and the fonts.
- `tests/` — Pester tests and the VM boot test.
- `.github/workflows/` — checks and tests on Windows, including a VM boot test that builds a throwaway ISO and installs it. No ISO is published.

## Safety and licensing

- Never commit Windows ISO/WIM/ESD files, activation keys, product keys, user data, credentials, or private signing keys.
- Do not bypass activation, licensing, Secure Boot, or security controls.
- Do not silently remove system components or disable security services.
- Test every change in a disposable virtual machine before physical installation.
- Keep rollback and recovery instructions with every system-changing feature.

## Status

Version 1.0.1, plus the installer's opening animation (not yet released). The VM boot test builds
the ISO from a Windows 10 22H2 ISO (made from Microsoft's download), installs it in Hyper-V virtual
machines (UEFI with Secure Boot and 4 GB RAM; legacy BIOS with 8 GB) and checks the opening
animation, desktop, drivers, security settings, undo and Windows recovery. At 4 GB, KRB 1.0.0 ran
16 fewer processes than unchanged Windows 10 Pro and committed less memory
([Performance](docs/PERFORMANCE.md)).

It has **not** been tested on physical computers or from a USB drive; printing, Wi-Fi, Bluetooth and
the "Keep my partitions" and "Standard Windows Setup" routes are untested
([Known issues](docs/KNOWN-ISSUES.md)). Try it in a virtual machine and back up before installing on
a real PC.
