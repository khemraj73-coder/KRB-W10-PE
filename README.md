# KRB-W10-PE

**KRB-W10-PE** is a personal, lightweight Windows 10 Pro customization project focused on a distinctive Nepali-inspired visual identity, a redesigned installation experience, reversible performance tuning, and safe, reproducible builds.

> **Important:** This project does not include Windows binaries, activation keys, Microsoft proprietary assets, or a prebuilt Windows ISO. Build locally from official Microsoft installation media and use a valid license. Windows 10 reached end of support on 14 October 2025; eligible devices should enroll in Microsoft's Extended Security Updates (ESU) or move to a supported Windows release.

## Vision

- A completely reimagined, premium installation experience from the first bootable screen.
- A tasteful Nepali cultural identity using the traditional auspicious **Swastika (स्वस्तिक)** motif—not the Nazi Hakenkreuz.
- A modern glass/minimal visual system with deep charcoal, warm ivory, and restrained saffron accents.
- A responsive, low-overhead desktop theme suitable for a 4 GB RAM computer.
- Conservative, reversible system tuning. Security, Windows Update, Defender, Firewall, networking, audio, USB, printing, accessibility, and recovery must remain functional.
- Reproducible scripts, checksums, documentation, and validation in GitHub Actions.

## Current design direction

See [docs/VISUAL-DESIGN-SYSTEM.md](docs/VISUAL-DESIGN-SYSTEM.md) and [docs/INSTALLER-EXPERIENCE.md](docs/INSTALLER-EXPERIENCE.md).

## Glass Fluent Hybrid icon pack

Original Glass Fluent Hybrid SVG artwork is in [`assets/icons/glass-fluent/`](assets/icons/glass-fluent/). Build multi-resolution Windows `.ico` files locally with `scripts/Build-IconPack.ps1` (requires ImageMagick). The builder only creates icon files; it does not change registry settings or Windows system files. See the icon pack README for details.

## Master implementation prompt

The full implementation brief for AI coding agents is in [MASTER-PROMPT.md](MASTER-PROMPT.md). Treat it as the project source of truth.

## Build approach

The project uses official Windows 10 Pro 22H2 x64 media as its base. Windows ADK/WinPE, DISM, Windows System Image Manager, and supported answer-file/deployment mechanisms should be used where appropriate. A custom WinPE front end may provide the branded first-run experience, then hand off to supported Windows Setup workflows. Do not claim that every native Windows Setup screen can be fully re-skinned if the platform does not support it.

## Repository contents

- `config/profile.json` — project defaults and safety policy.
- `docs/` — design, installation UX, roadmap, and build notes.
- `scripts/` — reversible configuration and validation scripts.
- `.github/workflows/` — static validation. ISO generation is local, not performed in GitHub Actions.

## Safety and licensing

- Never commit Windows ISO/WIM/ESD files, activation keys, product keys, user data, credentials, or private signing keys.
- Do not bypass activation, licensing, Secure Boot, or security controls.
- Do not silently remove system components or disable security services.
- Test every change in a disposable virtual machine before physical installation.
- Keep rollback and recovery instructions with every system-changing feature.

## Status

The Glass Fluent Hybrid SVG source icon pack and local ICO builder are committed. The wider installer and desktop-shell transformation remain in development. A script passing static validation is not proof that a Windows ISO installs successfully. Real VM and hardware testing is required before calling a release stable.
