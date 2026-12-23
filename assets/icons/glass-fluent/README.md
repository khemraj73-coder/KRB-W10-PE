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
- The brand mark (the Liquid Glass Monogram) is not repeated across utility icons; only the KRB Control Center icon uses it.

## Status

SVG artwork is committed source. `tools/make_assets.py` renders the desktop icons of the KRB build from this pack: desktop (This PC), home (user folder), network and recycle-bin (empty, plus a full variant with paper). The other icons can be built with `scripts/Build-IconPack.ps1`.
