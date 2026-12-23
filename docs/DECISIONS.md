# Design decisions

## Build on the owner's PC from official media

KRB-W10-PE is a customisation of official Windows 10 22H2 x64 media, not a redistributed Windows.
The repository contains only original code and artwork, the Poppins fonts and calendar data (see
THIRD-PARTY-NOTICES.md). `scripts/Build-ISO.ps1` runs on the owner's PC, needs administrator
rights, DISM and the Windows ADK 2004 (10.0.19041, matching the 22H2 media) with the WinPE add-on,
and never modifies the source media. `config/profile.json` sets `buildOnGithubActions: false`:
releases are never built on GitHub, and Windows files are never stored there. The one exception to
building in CI is the VM boot test below.

## VM boot test on CI

Approved by the owner on 2026-12-22. The "VM boot test" workflow checks what unit and integration
tests cannot: on a temporary runner it downloads Windows 10 22H2 from Microsoft (the files the Media
Creation Tool uses), builds a test ISO, installs it in a Hyper-V VM with no network adapter and
checks the installed system. Windows files are never uploaded, cached or committed; only
screenshots, logs and check results leave the runner, which is discarded after the job. To get past
Microsoft's account screens, the test adds a local account to the answer file on the VM's disk; the
product's own answer file is unchanged.

It runs three installations: KRB on UEFI with 4 GB (Lite profile), KRB on legacy BIOS with 8 GB
(Standard profile) and unchanged Windows 10 Pro with 4 GB as the memory baseline. A NAT network is
connected only for the network and Windows Update checks.

## Identity: Liquid Glass

On 2026-12-22 the owner replaced the earlier gold स्वस्तिक mark with the Liquid Glass Monogram
(docs/VISUAL-IDENTITY.md). The interface uses the same black, silver and ice-blue, and the desktop
icons come from the owner's Glass Fluent pack. The Nepali character stays in the language, the
Bikram Sambat date, Nepal time and the Himalayan wallpapers.

The logo is the owner's image, assets/branding/krb-logo-source.jpg, used as it is. An earlier SVG
redraw did not match it and was removed; the raster files are now cut and resized from the image.

## Installer: a front end, then Microsoft's Setup

The Windows Setup boot image runs `winpeshl.ini`, which starts the KRB front end instead of the
Setup screen. The front end collects choices, writes an answer file and starts Windows Setup, which
does the installation with Microsoft's supported mechanisms. If the front end fails, the
standard Setup starts. Native Setup and first-run screens are not restyled; no protected binaries
are patched. Only image files (winpe.jpg, setup.bmp, background.bmp) are replaced.

"Standard Windows Setup" still adds the KRB settings, because the media root has an
`autounattend.xml` with only post-install commands: no disk, edition or language choices.

## Disk safety

A disk is erased only after the owner chooses "Erase one disk", ticks the acknowledgement and
types ERASE. USB disks, the installation drive, read-only disks and disks under 32 GB are never
offered. The chosen disk's size, name, serial number and unique id are checked again immediately
before Setup starts. The recovery partition is placed after Windows, as Microsoft recommends.

## Reversible tweaks

Every setting is data in `config/tweaks.json`. Before a value changes, its previous state is
written to a journal, so `krb rollback` restores the exact previous values, including "did not
exist". Items in `config/protected.json` (security, updates, firewall, Store, audio, networking,
printing and more) are refused by the engine, and CI fails if a configuration file names one.
Rollback only restores what the current catalogue could have changed.

## Profiles

Standard is the KRB look plus conservative tuning. Lite adds opaque surfaces and fewer background
services for 4 GB PCs. The Glass transparency tweak is marked `manual`: the effects preset of the
profile controls transparency.

## The telemetry service stays on

Diagnostic data is set to "Required", the lowest level on Windows 10 Pro. The Connected User
Experiences and Telemetry service (DiagTrack) stays enabled, because enrolling in Extended
Security Updates depends on it.

## New accounts

The look for new accounts comes from reversible settings: the theme registry value
(`InstallTheme`), the default profile's registry and Start layout, and a one-time first sign-in
step. The answer file's `Themes` section was not used because it cannot be undone.

## Removed apps

Only optional, consumer or retired Store apps are removed, as provisioned packages
(`config/apps.json`). Most can be reinstalled with `krb apps restore`.

## Line endings and encodings

PowerShell files are ASCII so that Windows PowerShell 5.1 reads them correctly. Nepali text lives
in UTF-8 JSON files.
