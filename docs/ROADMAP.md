# Roadmap

Evidence means a passing check in `.github/workflows/tests.yml` (Windows Server 2022, not Windows
10) or a committed asset. Items without it stay unticked.

## Phase 0 — Repository foundation
- [x] Public repository and project identity
- [x] Master implementation brief
- [x] Safety and licensing policy
- [x] Initial configuration and design documentation
- [x] Full script validation on Windows runner (parse and PSScriptAnalyzer, Windows PowerShell 5.1
      and PowerShell 7)

## Phase 1 — Brand system
- [x] Original KRB-W10-PE logo and traditional Nepali स्वस्तिक mark
- [x] Wallpapers and color tokens
- [x] Installer and desktop visual prototypes (screens rendered in CI)
- [x] Devanagari typography checks (Nepali screens rendered; native-speaker review pending)

## Phase 2 — Safe build pipeline
- [ ] WIM and ESD source inspection (implemented; not yet run on real media)
- [x] Explicit Pro edition index selection
- [ ] ADK/WinPE prerequisite checks (implemented; only the missing-ADK case is tested)
- [ ] Reproducible BIOS/UEFI ISO build (implemented; no ISO built yet)
- [ ] Manifest and SHA-256 output (implemented; not yet produced by a real build)

## Phase 3 — Branded installation
- [ ] WinPE welcome/front-end (implemented; not yet booted in Windows PE)
- [ ] Hardware and source validation (implemented; not yet run in Windows PE)
- [x] Safe disk-selection confirmation
- [ ] Supported Setup handoff (answer files tested; Setup not yet run with them)
- [ ] Error handling and recovery guidance (implemented; not yet exercised in Windows PE)

## Phase 4 — Desktop experience
- [x] Reversible theme application
- [ ] Start/taskbar customization where supported (not yet checked on Windows 10)
- [x] Wallpapers and original icons
- [x] Reduced-motion/low-memory mode
- [x] Rollback verification

## Phase 5 — Testing and release
- [ ] UEFI and BIOS VM tests
- [ ] Installation and recovery tests
- [ ] Security and driver compatibility tests
- [ ] 4 GB RAM benchmark
- [ ] Release notes, checksums, known issues (notes and known issues written; checksums come with
      a built ISO)

A checklist item is complete only when implementation and evidence are available.
