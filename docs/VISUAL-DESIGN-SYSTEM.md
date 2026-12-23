# Visual Design System

## Art direction
Premium, calm Modern Glass + Minimal. The product should feel like a coherent personal OS identity, not a superficial icon pack.

## Palette
- Graphite background: #17191D
- Elevated surface: #242830
- Warm ivory: #F4F0E7
- Saffron/gold accent: #D69A35
- Muted blue-grey: #8CA9B8

Use accents sparingly and maintain readable contrast. Avoid text over busy wallpaper.

## Brand identity
The primary logo is the **Liquid Glass Monogram**: an original continuous glass-ribbon mark with a cool silver/ice-blue finish, on a deep black canvas. The exact wordmark is `KRB-W10-PE`. Do not reintroduce the previous gold cultural-symbol logo into primary branding. See [VISUAL-IDENTITY.md](VISUAL-IDENTITY.md) for asset usage and placement rules.

## Effects and typography
Use subtle translucency, fine borders, soft shadows, and restrained transitions. Provide opaque surfaces and reduced motion on low-memory or accessibility-sensitive systems. Avoid live video wallpaper and GPU-heavy blur. Use legible fonts with Devanagari support.

## Glass Fluent Hybrid icon system
Use Fluent-style silhouettes as the base, with restrained translucent glass depth, soft edge highlights, and a blue/cyan primary palette. Keep icon geometry simple enough to remain recognizable at 16–32 px. Hover feedback belongs to the desktop shell and should use a short opacity/scale transition with reduced-motion support. Never animate the SVG continuously. The original pack lives in `assets/icons/glass-fluent/`; `scripts/Build-IconPack.ps1` converts it to multi-resolution `.ico` files using ImageMagick. This conversion step does not apply icons to Windows or modify the registry.

## Deliverables
Original logo SVG/PNG, wallpaper variants, installer screens, desktop previews, icon guidelines, and color tokens. Commit only original or properly licensed assets.
