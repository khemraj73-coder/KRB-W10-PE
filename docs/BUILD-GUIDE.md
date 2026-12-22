# Local Build Guide

## Requirements
- Supported Windows 10/11 build workstation with administrator access.
- Official Microsoft Windows 10 22H2 x64 ISO supplied by the user.
- Windows ADK Deployment Tools and Windows PE add-on.
- At least 25 GB free working space.
- Disposable VM for testing.

## Inspect source media
Mount the official ISO in File Explorer. Check for sources/install.wim or sources/install.esd. List image indexes and confirm the Windows 10 Pro index; never assume an index number.

PowerShell examples:
    
    dism /Get-WimInfo /WimFile:D:\sources\install.wim
    dism /Get-WimInfo /WimFile:D:\sources\install.esd

Replace D: with the mounted media drive. Use only the command matching the file present.

## Safety and support
Back up important data. Do not test an unverified image on a primary machine. This repository does not provide Windows media or activation keys. Windows 10 standard support ended 2025-10-14; check Microsoft's ESU guidance or use a supported Windows release.

## Validation checklist
- [ ] Confirm media provenance and SHA-256.
- [ ] Confirm Pro index with DISM.
- [ ] Confirm ADK/oscdimg availability.
- [ ] Build to a separate output directory.
- [ ] Verify ISO checksum.
- [ ] Test UEFI and legacy BIOS boot in a VM.
- [ ] Test install, drivers, networking, updates, Defender, Store, audio, USB, and recovery.

The full custom installer and end-to-end ISO validation are not yet complete.
