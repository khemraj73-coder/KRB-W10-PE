# Roadmap

Evidence means a passing check in `.github/workflows/tests.yml` (Windows Server 2022), a passing
VM boot test (`.github/workflows/vm-boot.yml`, real Windows 10 in Hyper-V virtual machines) or a
committed asset. Items without it stay unticked. Nothing has been tested on physical hardware.

## Phase 0 — Repository foundation
- [x] Public repository and project identity
- [x] Master implementation brief
- [x] Safety and licensing policy
- [x] Initial configuration and design documentation
- [x] Full script validation on Windows runner (parse and PSScriptAnalyzer, Windows PowerShell 5.1
      and PowerShell 7)

## Phase 1 — Brand system
- [x] Original KRB-W10-PE logo: the Liquid Glass Monogram (it replaced the earlier स्वस्तिक mark)
- [x] Wallpapers and color tokens
- [x] Installer and desktop visual prototypes (screens rendered in CI and seen in VMs)
- [x] Devanagari typography checks (Nepali screens rendered; native-speaker review pending)

## Phase 2 — Safe build pipeline
- [ ] WIM and ESD source inspection (WIM checked on real media; ESD only unit-tested)
- [x] Explicit Pro edition index selection
- [x] ADK/WinPE prerequisite checks (ADK 2004 on the VM test runner; missing ADK unit-tested)
- [x] Reproducible BIOS/UEFI ISO build (repeatable from a clean runner, not bit-for-bit identical)
- [x] Manifest and SHA-256 output

## Phase 3 — Branded installation
- [x] WinPE welcome/front-end (booted in VMs, BIOS and UEFI with Secure Boot)
- [x] Hardware and source validation
- [x] Safe disk-selection confirmation
- [x] Supported Setup handoff
- [ ] Error handling and recovery guidance ("Repair this PC" tested in Windows PE; no Setup failure
      provoked there yet)

## Phase 4 — Desktop experience
- [x] Reversible theme application
- [x] Start/taskbar customization where supported (seen on the VM desktop)
- [x] Wallpapers and original icons
- [x] Reduced-motion/low-memory mode
- [x] Rollback verification

## Phase 5 — Testing and release
- [x] UEFI and BIOS VM tests
- [x] Installation and recovery tests (in VMs)
- [ ] Security and driver compatibility tests (security settings and VM drivers checked; no physical
      hardware)
- [x] 4 GB RAM benchmark ([results](PERFORMANCE.md))
- [x] Release notes, checksums, known issues (the builder writes each ISO's SHA-256; no ISO is
      published)

A checklist item is complete only when implementation and evidence are available.
