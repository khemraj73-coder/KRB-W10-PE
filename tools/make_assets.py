#!/usr/bin/env python3
"""Generates the KRB-W10-PE artwork: logo exports, wallpapers, icons and notification sound.

The logo masters in assets/branding/*.svg are the source of truth for the Liquid Glass Monogram
identity (docs/VISUAL-IDENTITY.md); every logo raster is rendered from them. The desktop icons use the
Glass Fluent pack in assets/icons/glass-fluent. Other shapes are drawn by this script (no third-party
artwork). Text is stored as outlines, so the SVG files need no installed fonts.

Usage (from the repository root):
    python3 -m venv .venv && .venv/bin/pip install pillow numpy uharfbuzz fonttools resvg-py
    .venv/bin/python tools/make_assets.py
"""
import io
import math
import random
import re
import struct
import wave
from pathlib import Path

import numpy as np
import resvg_py
import uharfbuzz as hb
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.ttLib import TTFont
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
BRANDING = ASSETS / "branding"

# Colours of the landscape wallpapers and of the brand (config/profile.json).
GRAPHITE, IVORY, CALM = "#17191D", "#F4F0E7", "#8CA9B8"
ICE = "#9BD0F5"


def render(svg, width, height):
    data = resvg_py.svg_to_bytes(svg_string=svg, width=width, height=height)
    return Image.open(io.BytesIO(bytes(data))).convert("RGBA")


def svg_doc(width, height, body, viewbox=None):
    vb = viewbox or f"0 0 {width} {height}"
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="{vb}">'
            f"{body}</svg>\n")


# ------------------------------------------------------------------------------------------- text

class Font:
    def __init__(self, path):
        blob = hb.Blob.from_file_path(str(path))
        self.hb_font = hb.Font(hb.Face(blob))
        self.tt = TTFont(str(path))
        self.glyphs = self.tt.getGlyphSet()
        self.order = self.tt.getGlyphOrder()
        self.upem = self.tt["head"].unitsPerEm

    def path(self, text, x, y, size, fill):
        """Returns (svg group, advance width) for text with its baseline at (x, y).

        Devanagari and Latin runs are shaped separately, so that conjuncts and vowel signs reorder
        correctly in mixed strings.
        """
        scale = size / self.upem
        pen_x, parts = 0, []
        for run in re.split(r"([\u0900-\u097f\u200c\u200d]+(?: +[\u0900-\u097f\u200c\u200d]+)*)", text):
            if not run:
                continue
            devanagari = "\u0900" <= run[0] <= "\u097f"
            buf = hb.Buffer()
            buf.add_str(run)
            buf.direction = "ltr"
            buf.script = "Deva" if devanagari else "Latn"
            buf.language = "ne" if devanagari else "en"
            hb.shape(self.hb_font, buf)
            for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
                pen = SVGPathPen(self.glyphs)
                self.glyphs[self.order[info.codepoint]].draw(pen)
                d = pen.getCommands()
                if d:
                    parts.append(f'<path transform="translate({pen_x + pos.x_offset} {pos.y_offset})" d="{d}"/>')
                pen_x += pos.x_advance
        group = f'<g fill="{fill}" transform="translate({x} {y}) scale({scale} {-scale})">{"".join(parts)}</g>'
        return group, pen_x * scale


# ------------------------------------------------------------------------------------------- logo

def master(name):
    return (BRANDING / f"{name}.svg").read_text(encoding="utf-8")


def inner_svg(svg):
    """The content of an SVG document, to nest it in another one."""
    return svg[svg.index(">", svg.index("<svg")) + 1:svg.rindex("</svg>")]


MARK_VIEW = "329.5 244.5 540 540"   # the square view box of krb-mark-mono.svg


def small_mark(weight, solid=False):
    """The ribbon with heavier strokes, for small sizes where the thin glass layers would blur."""
    mono = master("krb-mark-mono")
    path = re.search(r'<path d="([^"]+)"', mono).group(1)
    tube = re.search(r'<linearGradient id="tube".*?</linearGradient>', mono, re.S).group(0)

    def stroke(color, width, opacity=1.0):
        return (f'<path d="{path}" fill="none" stroke="{color}" stroke-width="{width:.0f}" '
                f'stroke-linecap="round" stroke-linejoin="round" opacity="{opacity}"/>')

    if solid:
        return stroke("#cfe8fc", weight)
    return (f"<defs>{tube}</defs>" + stroke("#0c1725", weight + 16) + stroke("url(#tube)", weight) +
            stroke("#f4fbff", weight * 0.18, 0.85))


def make_logo():
    """Raster exports of the committed SVG masters (which are not rewritten here)."""
    BRANDING.mkdir(parents=True, exist_ok=True)
    logo = master("krb-logo")
    render(logo, 256, 256).save(BRANDING / "krb-logo-256.png", optimize=True)
    render(logo, 512, 512).save(BRANDING / "krb-logo-512.png", optimize=True)

    wordmark = master("krb-wordmark")
    width, height = map(int, re.search(r'<svg[^>]*?width="(\d+)"[^>]*?height="(\d+)"', wordmark).groups())
    render(wordmark, width, height).convert("RGB").save(BRANDING / "krb-wordmark.png", optimize=True)

    # The mark alone, transparent: installer sidebar and guide pages (full glass), Control Center header
    # (heavier strokes, drawn at about 60 px), and the System properties logo on black.
    render(master("krb-mark-mono"), 256, 256).save(BRANDING / "krb-mark-256.png", optimize=True)
    render(svg_doc(128, 128, small_mark(48), MARK_VIEW), 128, 128).save(BRANDING / "krb-mark-128.png", optimize=True)
    black = f'<rect x="329.5" y="244.5" width="540" height="540" fill="#000"/>'
    oem = svg_doc(240, 240, black + small_mark(44), MARK_VIEW)
    render(oem, 240, 240).convert("RGB").save(BRANDING / "krb-oemlogo.png", optimize=True)


# ------------------------------------------------------------------------------------- wallpapers

def displaced(points, rough, depth, seed):
    """Midpoint displacement between hand-placed summits gives natural ridge lines."""
    rng = random.Random(seed)
    pts = list(points)
    for _ in range(depth):
        nxt = [pts[0]]
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            span = min(1.0, abs(x2 - x1) / 160.0)
            nxt.append(((x1 + x2) / 2 + rng.uniform(-3, 3) * span, (y1 + y2) / 2 + rng.uniform(-rough, rough) * span))
            nxt.append((x2, y2))
        pts = nxt
        rough *= 0.52
    return pts


def area(points, fill, extra=""):
    d = "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in points)
    return f'<path d="{d} L1960 1100 L-40 1100 Z" fill="{fill}" {extra}/>'


def polygon(points, fill, extra=""):
    d = "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in points)
    return f'<path d="{d} Z" fill="{fill}" {extra}/>'


# Far range with a Machapuchare-like twin summit as the focal point (right of centre).
FAR = [(-40, 700), (120, 610), (250, 665), (420, 560), (545, 640), (700, 590), (860, 655), (1000, 565),
       (1120, 620), (1255, 465), (1332, 330), (1357, 352), (1379, 322), (1452, 452), (1545, 545),
       (1650, 500), (1760, 590), (1860, 545), (1960, 610)]
MID = [(-40, 768), (90, 728), (190, 750), (300, 736), (470, 684), (548, 712), (720, 790), (870, 748),
       (1000, 782), (1160, 752), (1250, 706), (1330, 728), (1520, 786), (1690, 700), (1765, 718), (1960, 768)]
NEAR = [(-40, 862), (130, 832), (250, 868), (420, 894), (600, 846), (680, 858), (880, 910), (1080, 866),
        (1300, 906), (1470, 850), (1560, 862), (1760, 898), (1960, 852)]
FRONT = [(-40, 985), (250, 950), (520, 1000), (800, 962), (1100, 1015), (1420, 970), (1700, 1010), (1960, 978)]


def snow_caps(ridge, summits, depth, light, shade, seed):
    """Snow on the chosen summits: follows the ridge, ends in a soft ragged edge with a few gullies."""
    rng = random.Random(seed)
    out = []
    for index, (sx, sy, reach) in enumerate(summits):
        upper = [(x, y) for x, y in ridge if abs(x - sx) <= reach and y <= sy + depth]
        if len(upper) < 3:
            continue
        left, right = upper[0], upper[-1]
        lower = []
        steps = 24
        for i in range(1, steps):
            t = i / steps
            x = right[0] + (left[0] - right[0]) * t
            base = right[1] + (left[1] - right[1]) * t
            belly = math.sin(math.pi * t) * depth * 0.32
            tongue = rng.uniform(8, 18) if i % 4 == 2 else rng.uniform(-6, 2)
            lower.append((x + rng.uniform(-3, 3), base + belly + tongue * math.sin(math.pi * t)))
        cap = upper + lower
        clip = f"cap{seed}-{index}"
        d = "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in cap) + " Z"
        out.append(f'<clipPath id="{clip}"><path d="{d}"/></clipPath>' + polygon(cap, light))
        # Shadowed western face (the sun rises on the right), kept inside the snow.
        west = [p for p in upper if p[0] <= sx]
        if len(west) > 1:
            face = west + [(sx + 4, sy + depth * 0.2), (sx - reach * 0.12, sy + depth * 0.45),
                           (sx - reach * 0.1, sy + depth * 1.4), (sx - reach - 20, sy + depth * 1.4)]
            out.append(polygon(face, shade, f'clip-path="url(#{clip})" opacity="0.85"'))
    return "".join(out)


def stars(count, max_y, seed, peak=0.9):
    rng = random.Random(seed)
    out = []
    for _ in range(count):
        x, y = rng.uniform(0, 1920), rng.uniform(0, max_y)
        r = rng.choice([0.6, 0.8, 1.0, 1.3, 1.7])
        fade = 1 - (y / max_y) ** 2
        out.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r}" fill="{IVORY}" opacity="{rng.uniform(0.2, peak) * fade:.2f}"/>')
    return "".join(out)


def mist(y, height, color, opacity, ident):
    return (f'<linearGradient id="{ident}" x1="0" y1="0" x2="0" y2="1">'
            f'<stop offset="0" stop-color="{color}" stop-opacity="0"/>'
            f'<stop offset="0.6" stop-color="{color}" stop-opacity="{opacity}"/>'
            f'<stop offset="1" stop-color="{color}" stop-opacity="0"/></linearGradient>'
            f'<rect x="0" y="{y}" width="1920" height="{height}" fill="url(#{ident})"/>')


def vertical(ident, stops):
    body = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops)
    return f'<linearGradient id="{ident}" x1="0" y1="0" x2="0" y2="1">{body}</linearGradient>'


def mountains(palette):
    far = displaced(FAR, 26, 4, 11)
    mid = displaced(MID, 30, 5, 23)
    near = displaced(NEAR, 22, 5, 37)
    front = displaced(FRONT, 14, 3, 41)
    summits = [(1365, 322, 150), (420, 560, 80), (1000, 565, 80), (1650, 500, 70), (120, 610, 60)]
    defs = ("<defs>" + vertical("far", palette["far"]) + vertical("mid", palette["mid"]) +
            vertical("near", palette["near"]) + "</defs>")
    return (defs + area(far, "url(#far)") + snow_caps(far, summits, 120, palette["snow"], palette["shade"], 5) +
            mist(560, 200, palette["mist"], 0.35, "mist1") + area(mid, "url(#mid)") +
            mist(690, 180, palette["mist"], 0.18, "mist2") + area(near, "url(#near)") + area(front, palette["front"]))


def dawn_svg(view=None, width=1920, height=1080):
    sky = vertical("sky", [(0, "#141829"), (0.3, "#262B47"), (0.5, "#5C4A68"), (0.62, "#A7656A"),
                           (0.7, "#D69A35"), (0.78, "#EFC27A")])
    glow = ('<radialGradient id="sun" cx="0.5" cy="0.5" r="0.5"><stop offset="0" stop-color="#FFE0A3" stop-opacity="0.95"/>'
            '<stop offset="0.35" stop-color="#F2B35A" stop-opacity="0.45"/><stop offset="1" stop-color="#F2B35A" stop-opacity="0"/>'
            '</radialGradient>')
    body = (f"<defs>{sky}{glow}</defs>" + '<rect width="1920" height="1080" fill="url(#sky)"/>' +
            stars(230, 420, 3, 0.75) + '<ellipse cx="1500" cy="600" rx="620" ry="420" fill="url(#sun)"/>' +
            '<circle cx="1545" cy="520" r="30" fill="#FFE7B8" opacity="0.92"/>' +
            mountains({"far": [(0, "#6E6486"), (1, "#4A4866")], "snow": "#F7E3CF", "shade": "#8C86A8",
                       "mist": "#F2C99A", "mid": [(0, "#444461"), (1, "#2F3147")],
                       "near": [(0, "#2C3040"), (1, "#20232E")], "front": GRAPHITE}))
    return svg_doc(width, height, body, view or "0 0 1920 1080")


def night_svg(width=1920, height=1080):
    sky = vertical("sky", [(0, "#0B0E18"), (0.45, "#141B2D"), (0.75, "#27344C")])
    glow = ('<radialGradient id="moon" cx="0.5" cy="0.5" r="0.5"><stop offset="0" stop-color="#DCE7F2" stop-opacity="0.45"/>'
            '<stop offset="1" stop-color="#DCE7F2" stop-opacity="0"/></radialGradient>')
    body = (f"<defs>{sky}{glow}</defs>" + '<rect width="1920" height="1080" fill="url(#sky)"/>' +
            stars(700, 640, 9, 0.95) + '<circle cx="1630" cy="210" r="150" fill="url(#moon)"/>' +
            f'<circle cx="1630" cy="210" r="34" fill="{IVORY}"/><circle cx="1646" cy="200" r="30" fill="#161D30"/>' +
            mountains({"far": [(0, "#3C4A66"), (1, "#252F45")], "snow": "#C9D6E6", "shade": "#64748F",
                       "mist": "#8CA9B8", "mid": [(0, "#232C40"), (1, "#1A2130")],
                       "near": [(0, "#1A202C"), (1, "#14181F")], "front": "#101216"}))
    return svg_doc(width, height, body)


def graphite_svg(width=1920, height=1080):
    """Calm, nearly flat background with faint mountain contour lines."""
    bg = vertical("bg", [(0, "#1E2127"), (1, GRAPHITE)])
    lines = []
    rng = random.Random(17)
    for i in range(11):
        base = [(x, y + 60 + i * 26) for x, y in FAR]
        ridge = displaced(base, 10, 3, 100 + i)
        d = "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in ridge)
        color = ICE if i == 0 else CALM
        opacity = 0.6 if i == 0 else 0.27 - i * 0.018 + rng.uniform(-0.01, 0.01)
        lines.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-opacity="{max(opacity, 0.03):.3f}" stroke-width="1.6"/>')
    body = f"<defs>{bg}</defs>" + '<rect width="1920" height="1080" fill="url(#bg)"/>' + "".join(lines)
    return svg_doc(width, height, body)


def liquid_glass_svg(width, height, size):
    """The square logo lockup on pure black, as in the reference image; size is its side in pixels."""
    x, y = (width - size) / 2, height * 0.47 - size / 2
    body = (f'<rect width="{width}" height="{height}" fill="#000"/>'
            f'<svg x="{x:.1f}" y="{y:.1f}" width="{size}" height="{size}" viewBox="0 0 1024 1024">'
            f'{inner_svg(master("krb-logo"))}</svg>')
    return svg_doc(width, height, body)


def finish(image, path, seed, quality=90):
    """Adds fine grain (prevents colour banding) and saves a JPEG."""
    rng = np.random.default_rng(seed)
    data = np.asarray(image.convert("RGB"), dtype=np.float32)
    noise = rng.normal(0.0, 1.1, data.shape[:2])[..., None]
    data = np.clip(data + noise, 0, 255).astype(np.uint8)
    Image.fromarray(data).save(path, quality=quality, optimize=True, progressive=True, subsampling=0)


def make_wallpapers():
    out = ASSETS / "wallpapers"
    out.mkdir(parents=True, exist_ok=True)
    # The default wallpaper and the installer background: flat black, so no grain.
    for width, height, size, name in ((1920, 1080, 720, "krb-liquid-glass-1920x1080.jpg"),
                                      (3840, 2160, 1440, "krb-liquid-glass-3840x2160.jpg"),
                                      (1024, 768, 560, "krb-setup-background-1024x768.jpg")):
        image = render(liquid_glass_svg(width, height, size), width, height).convert("RGB")
        image.save(out / name, quality=92, optimize=True, progressive=True, subsampling=0)
    finish(render(dawn_svg(), 1920, 1080), out / "krb-himal-dawn-1920x1080.jpg", 1)
    finish(render(dawn_svg(width=3840, height=2160), 3840, 2160), out / "krb-himal-dawn-3840x2160.jpg", 2, 86)
    finish(render(night_svg(), 1920, 1080), out / "krb-lock-screen-1920x1080.jpg", 3)
    finish(render(graphite_svg(), 1920, 1080), out / "krb-graphite-1920x1080.jpg", 4)


# ------------------------------------------------------------------------------------------ icons

PACK = ASSETS / "icons" / "glass-fluent"


def pack_icon(name):
    return (PACK / f"{name}.svg").read_text(encoding="utf-8")


def icon_bin_full():
    """The pack's recycle bin without its lid handle, with paper sticking out."""
    svg = pack_icon("recycle-bin")
    paper = ('<path d="M82 62 L94 14 L134 26 L124 62 Z" fill="#f4fbff" stroke="#4cb4f0" stroke-width="5" '
             'stroke-linejoin="round"/><path d="M116 62 L150 22 L182 40 L168 62 Z" fill="#bfe9ff" '
             'stroke="#4cb4f0" stroke-width="5" stroke-linejoin="round"/>')
    lid = 'M62 55h132v14H62zm40-20h52l12 20H90z'
    if "</defs>" not in svg or lid not in svg:
        raise ValueError("glass-fluent/recycle-bin.svg changed; update icon_bin_full")
    return svg.replace("</defs>", "</defs>" + paper, 1).replace(lid, "M62 55h132v14H62z")


def icon_control_center(size):
    """The ribbon on a black tile, with heavier strokes at small sizes."""
    mark = small_mark(100, solid=True) if size <= 24 else small_mark(62 if size <= 48 else 46)
    body = ('<rect x="8" y="8" width="240" height="240" rx="54" fill="#05070a"/>'
            '<rect x="8" y="8" width="240" height="240" rx="54" fill="none" stroke="#35506b" stroke-width="4"/>'
            f'<svg x="22" y="22" width="212" height="212" viewBox="{MARK_VIEW}">{mark}</svg>')
    return svg_doc(256, 256, body)


def icon_guide():
    """An open book, for the user guide."""
    tile = '<rect x="12" y="12" width="232" height="232" rx="52" fill="#0E1116"/>'
    pages = ('<path d="M128 76 C104 60 70 56 40 62 L40 186 C70 180 104 184 128 200 Z" fill="#EEF3F8"/>'
             '<path d="M128 76 C152 60 186 56 216 62 L216 186 C186 180 152 184 128 200 Z" fill="#D7E6F4"/>'
             f'<path d="M128 74 V202" stroke="{ICE}" stroke-width="12" stroke-linecap="round"/>')
    lines = ''.join(f'<path d="M{x1} {y} Q{(x1 + x2) / 2} {y - 6} {x2} {y + 2}" fill="none" stroke="#3C8FD0" '
                    'stroke-width="9" stroke-linecap="round"/>'
                    for y in (100, 126, 152) for x1, x2 in ((58, 108), (148, 198)))
    return svg_doc(256, 256, tile + pages + lines)


def icon_guide_nepali():
    """The same book with the first Devanagari consonant, for the Nepali guide."""
    tile = '<rect x="12" y="12" width="232" height="232" rx="52" fill="#0E1116"/>'
    page = ('<rect x="56" y="40" width="144" height="176" rx="14" fill="#EEF3F8"/>'
            f'<rect x="56" y="40" width="26" height="176" rx="12" fill="{ICE}"/>')
    bold = Font(ASSETS / "fonts" / "Poppins-Bold.ttf")
    glyph, width = bold.path("\u0915", 0, 0, 108, "#0E1116")
    return svg_doc(256, 256, tile + page + f'<g transform="translate({141 - width / 2} 162)">{glyph}</g>')


def dib(image):
    """32-bit bitmap entry with AND mask, readable by every Windows icon loader."""
    w, h = image.size
    rgba = np.asarray(image.convert("RGBA"))
    header = struct.pack("<IiiHHIIiiII", 40, w, h * 2, 1, 32, 0, w * h * 4, 0, 0, 0, 0)
    pixels = rgba[::-1, :, [2, 1, 0, 3]].tobytes()
    mask_row = ((w + 31) // 32) * 4
    mask = bytearray()
    for row in rgba[::-1]:
        bits = bytearray(mask_row)
        for x in range(w):
            if row[x][3] == 0:
                bits[x // 8] |= 0x80 >> (x % 8)
        mask += bits
    return header + pixels + bytes(mask)


def write_ico(path, document, sizes=(16, 20, 24, 32, 40, 48, 64, 128, 256)):
    """document is an SVG string, or a function of the pixel size for icons with small-size variants."""
    entries = []
    for size in sizes:
        image = render(document(size) if callable(document) else document, size, size)
        if size >= 256:
            buf = io.BytesIO()
            image.save(buf, format="PNG", optimize=True)
            entries.append((size, buf.getvalue()))
        else:
            entries.append((size, dib(image)))
    offset = 6 + 16 * len(entries)
    directory, blobs = bytearray(), bytearray()
    for size, data in entries:
        directory += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
        blobs += data
    path.write_bytes(struct.pack("<HHH", 0, 1, len(entries)) + bytes(directory) + bytes(blobs))


def make_icons():
    out = ASSETS / "icons"
    (out / "svg").mkdir(parents=True, exist_ok=True)
    icons = {
        "this-pc": pack_icon("desktop"),
        "user-folder": pack_icon("home"),
        "network": pack_icon("network"),
        "bin-empty": pack_icon("recycle-bin"),
        "bin-full": icon_bin_full(),
        "control-center": icon_control_center,
        "guide": icon_guide(),
        "guide-nepali": icon_guide_nepali(),
    }
    for name, document in icons.items():
        source = document(256) if callable(document) else document
        (out / "svg" / f"{name}.svg").write_text(source.rstrip("\n") + "\n", encoding="utf-8")
        write_ico(out / f"{name}.ico", document)


# ------------------------------------------------------------------------------------------ sound

def make_chime():
    """A soft singing-bowl strike: inharmonic partials with slow beating and a gentle decay."""
    out = ASSETS / "sounds"
    out.mkdir(parents=True, exist_ok=True)
    rate, seconds = 44100, 1.8
    t = np.arange(int(rate * seconds)) / rate
    base = 523.25
    partials = [(1.0, 0.55, 2.2, 1.3), (2.71, 0.30, 3.2, 2.1), (5.04, 0.12, 4.8, 3.3), (8.1, 0.05, 7.0, 4.0)]
    signal = np.zeros_like(t)
    for ratio, gain, decay, beat in partials:
        freq = base * ratio
        signal += gain * np.exp(-decay * t) * (np.sin(2 * np.pi * freq * t) + 0.6 * np.sin(2 * np.pi * (freq + beat) * t))
    attack = np.minimum(1.0, t / 0.006)
    release = np.minimum(1.0, (seconds - t) / 0.25)
    signal *= attack * release
    signal *= 0.45 / np.max(np.abs(signal))
    with wave.open(str(out / "krb-chime.wav"), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(rate)
        handle.writeframes((signal * 32767).astype("<i2").tobytes())


if __name__ == "__main__":
    make_logo()
    make_wallpapers()
    make_icons()
    make_chime()
    print("Assets written to", ASSETS)
