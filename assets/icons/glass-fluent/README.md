# KRB-W10-PE · Glass Fluent Hybrid Icon Pack

Original project icon artwork: Fluent silhouettes with restrained glass depth, cool blue/cyan highlights, soft edge reflections, and minimal gradients. Designed to stay legible at small sizes and avoid expensive animated effects.

## Source assets

All icons are standalone SVG files in this folder:

- desktop — This PC / desktop
- folder — File Explorer folders
- recycle-bin — Recycle Bin
- settings — Settings
- network — Network
- power — Power
- security — Windows Security
- photos — Photos
- store — Store
- terminal — Terminal
- camera — Camera
- home — Home
- document — Documents

## Build Windows .ico files

1. Install ImageMagick for Windows and ensure `magick.exe` is on PATH.
2. Open PowerShell at the repository root.
3. Run:

```powershell
.\scripts\Build-IconPack.ps1
```

The script writes multi-resolution ICO files to `dist/icons/glass-fluent`. It does not change registry settings or replace Windows system files.

## Design rules

- Default desktop size: 48–64 px; high-DPI sizes are included in the ICO output.
- Hover animation belongs to the desktop shell/theme layer, not the icon file.
- No icon uses a perpetual animation, video, or heavy blur.
- Keep native Windows security and accessibility indicators visible.
- The Nepali cultural mark is reserved for the KRB-W10-PE brand/logo and selected wallpaper elements, not repeated across utility icons.

## Status

SVG artwork is committed source. ICO output is generated locally; no binary Windows icon has been installed on a PC by this repository commit.
