#!/usr/bin/env python3
"""Generates every original KRB-W10-PE artwork file: logo, wallpapers, icons and notification sound.

All shapes are drawn by this script (no third-party artwork). Text is shaped with HarfBuzz and written
as outlines with the bundled Poppins font, so the SVG files need no installed fonts.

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

GRAPHITE, SURFACE, IVORY, SAFFRON, CALM = "#17191D", "#242830", "#F4F0E7", "#D69A35", "#8CA9B8"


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

def swastik(cx, cy, arm, width, color):
    """The auspicious Nepali svastika: upright, right-facing, soft ends and four dots."""
    a = arm
    lines = [
        f"M{cx} {cy - a}V{cy + a}", f"M{cx - a} {cy}H{cx + a}",
        f"M{cx} {cy - a}H{cx + a}", f"M{cx + a} {cy}V{cy + a}",
        f"M{cx} {cy + a}H{cx - a}", f"M{cx - a} {cy}V{cy - a}",
    ]
    strokes = (f'<path d="{"".join(lines)}" fill="none" stroke="{color}" stroke-width="{width}" '
               f'stroke-linecap="round" stroke-linejoin="round"/>')
    dots = "".join(f'<circle cx="{cx + sx * a / 2}" cy="{cy + sy * a / 2}" r="{width * 0.56}" fill="{color}"/>'
                   for sx in (-1, 1) for sy in (-1, 1))
    return strokes + dots


GOLD_GRADIENT = ('<linearGradient id="gold" x1="0" y1="0" x2="1" y2="1">'
                 '<stop offset="0" stop-color="#F0C163"/><stop offset="0.55" stop-color="#D69A35"/>'
                 '<stop offset="1" stop-color="#B87D22"/></linearGradient>')


def mark(cx, cy, size):
    """Rounded tile with the mark, centred at (cx, cy)."""
    s = size
    tile = (f'<rect x="{cx - s / 2}" y="{cy - s / 2}" width="{s}" height="{s}" rx="{s * 0.22}" fill="{GRAPHITE}"/>'
            f'<rect x="{cx - s * 0.455}" y="{cy - s * 0.455}" width="{s * 0.91}" height="{s * 0.91}" rx="{s * 0.18}" '
            f'fill="none" stroke="{SAFFRON}" stroke-opacity="0.45" stroke-width="{s * 0.012}"/>')
    return tile + swastik(cx, cy, s * 0.25, s * 0.072, "url(#gold)")


def make_logo():
    out = ASSETS / "branding"
    out.mkdir(parents=True, exist_ok=True)
    body = f"<defs>{GOLD_GRADIENT}</defs>" + mark(256, 256, 496)
    logo = svg_doc(512, 512, body)
    (out / "krb-logo.svg").write_text(logo, encoding="utf-8")
    render(logo, 256, 256).save(out / "krb-logo-256.png", optimize=True)
    render(logo, 512, 512).save(out / "krb-logo-512.png", optimize=True)

    bold = Font(ASSETS / "fonts" / "Poppins-SemiBold.ttf")
    regular = Font(ASSETS / "fonts" / "Poppins-Regular.ttf")
    title, title_w = bold.path("KRB-W10-PE", 236, 112, 84, IVORY)
    sub, sub_w = regular.path("Personal Edition  \u00b7  \u0935\u094d\u092f\u0915\u094d\u0924\u093f\u0917\u0924 \u0938\u0902\u0938\u094d\u0915\u0930\u0923",
                              240, 164, 30, CALM)
    width = int(236 + max(title_w, sub_w) + 40)
    body = f"<defs>{GOLD_GRADIENT}</defs>" + mark(104, 104, 188) + title + sub
    wordmark = svg_doc(width, 208, body)
    (out / "krb-wordmark.svg").write_text(wordmark, encoding="utf-8")
    plate = f'<rect width="{width}" height="208" fill="{GRAPHITE}"/>'
    render(svg_doc(width, 208, plate + body), width, 208).convert("RGB").save(out / "krb-wordmark.png", optimize=True)

    mono = svg_doc(512, 512, swastik(256, 256, 150, 40, IVORY))
    (out / "krb-mark-mono.svg").write_text(mono, encoding="utf-8")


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
        color = SAFFRON if i == 0 else CALM
        opacity = 0.6 if i == 0 else 0.27 - i * 0.018 + rng.uniform(-0.01, 0.01)
        lines.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-opacity="{max(opacity, 0.03):.3f}" stroke-width="1.6"/>')
    body = f"<defs>{bg}</defs>" + '<rect width="1920" height="1080" fill="url(#bg)"/>' + "".join(lines)
    return svg_doc(width, height, body)


def setup_svg(width=1024, height=768):
    bg = vertical("bg", [(0, "#171A24"), (0.7, "#262A3D"), (1, "#3A3247")])
    far = displaced(FAR, 26, 4, 11)
    near = displaced(NEAR, 24, 4, 37)
    body = (f"<defs>{bg}</defs>" + '<rect width="1920" height="1080" fill="url(#bg)"/>' + stars(260, 500, 29, 0.6) +
            f'<g transform="translate(0 300)" opacity="0.55">{area(far, "#343A55")}</g>' +
            f'<g transform="translate(0 120)">{area(near, "#1C1F29")}</g>')
    return svg_doc(width, height, body, "240 0 1440 1080")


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
    finish(render(dawn_svg(), 1920, 1080), out / "krb-himal-dawn-1920x1080.jpg", 1)
    finish(render(dawn_svg(width=3840, height=2160), 3840, 2160), out / "krb-himal-dawn-3840x2160.jpg", 2, 86)
    finish(render(night_svg(), 1920, 1080), out / "krb-lock-screen-1920x1080.jpg", 3)
    finish(render(graphite_svg(), 1920, 1080), out / "krb-graphite-1920x1080.jpg", 4)
    finish(render(setup_svg(), 1024, 768), out / "krb-setup-background-1024x768.jpg", 5, 92)


# ------------------------------------------------------------------------------------------ icons

# Ivory parts get a graphite outline so that the icons stay visible on light and dark backgrounds.
EDGE = 'stroke="#242830" stroke-width="7" stroke-linejoin="round"'


def icon_this_pc():
    return (f'<rect x="20" y="36" width="216" height="148" rx="16" fill="#F4F0E7" {EDGE}/>'
            '<rect x="34" y="50" width="188" height="120" rx="6" fill="#242830"/>'
            '<path d="M34 170 L96 104 L124 130 L152 92 L222 170 Z" fill="#8CA9B8"/>'
            '<path d="M138 112 L152 92 L168 110 L158 108 L150 116 Z" fill="#F4F0E7"/>'
            '<circle cx="190" cy="82" r="15" fill="#D69A35"/>'
            f'<path d="M104 184 H152 L160 214 H96 Z" fill="#B9B5AC" {EDGE}/>'
            f'<rect x="68" y="210" width="120" height="18" rx="9" fill="#F4F0E7" {EDGE}/>')


def bin_body(fill_paper):
    paper = ""
    if fill_paper:
        paper = (f'<path d="M76 70 L100 22 L140 44 L122 78 Z" fill="#F4F0E7" {EDGE}/>'
                 f'<path d="M128 76 L158 30 L190 58 L168 82 Z" fill="#D69A35" {EDGE}/>')
    handle = ""
    if not fill_paper:
        handle = ('<rect x="100" y="34" width="56" height="34" rx="10" fill="none" stroke="#242830" stroke-width="22"/>'
                  '<rect x="100" y="34" width="56" height="34" rx="10" fill="none" stroke="#F4F0E7" stroke-width="10"/>')
    return (paper +
            f'<path d="M52 78 H204 L186 222 Q184 236 170 236 H86 Q72 236 70 222 Z" fill="#8CA9B8" {EDGE}/>'
            '<path d="M96 104 L102 208 M128 104 V208 M160 104 L154 208" stroke="#242830" stroke-width="12" '
            'stroke-linecap="round" opacity="0.55"/>' + handle +
            f'<rect x="38" y="60" width="180" height="28" rx="14" fill="#F4F0E7" {EDGE}/>')


def icon_network():
    return ('<circle cx="128" cy="118" r="96" fill="#242830" stroke="#8CA9B8" stroke-width="14"/>'
            '<ellipse cx="128" cy="118" rx="44" ry="96" fill="none" stroke="#8CA9B8" stroke-width="11"/>'
            '<path d="M38 86 H218 M38 150 H218" stroke="#8CA9B8" stroke-width="11" fill="none"/>'
            '<path d="M128 214 V236 M60 236 H196" stroke="#5F7D8D" stroke-width="16" stroke-linecap="round" fill="none"/>'
            f'<circle cx="128" cy="232" r="19" fill="#D69A35" {EDGE}/>')


def icon_user_folder():
    return ('<path d="M18 60 Q18 44 34 44 H96 L118 68 H222 Q238 68 238 84 V204 Q238 220 222 220 H34 Q18 220 18 204 Z" fill="#B87D22"/>'
            '<rect x="18" y="92" width="220" height="128" rx="16" fill="#E3AE4F"/>'
            '<circle cx="128" cy="136" r="28" fill="#242830"/>'
            '<path d="M76 208 Q80 170 128 170 Q176 170 180 208 Z" fill="#242830"/>')


def icon_control_center():
    rows = ((72, 164), (128, 92), (184, 140))
    body = '<rect x="12" y="12" width="232" height="232" rx="52" fill="#242830"/>'
    for y, knob in rows:
        body += (f'<rect x="48" y="{y - 8}" width="160" height="16" rx="8" fill="#8CA9B8"/>'
                 f'<circle cx="{knob}" cy="{y}" r="22" fill="#D69A35" stroke="#F4F0E7" stroke-width="8"/>')
    return body


def icon_guide():
    """An open book, for the user guide."""
    tile = '<rect x="12" y="12" width="232" height="232" rx="52" fill="#242830"/>'
    pages = ('<path d="M128 76 C104 60 70 56 40 62 L40 186 C70 180 104 184 128 200 Z" fill="#F4F0E7"/>'
             '<path d="M128 76 C152 60 186 56 216 62 L216 186 C186 180 152 184 128 200 Z" fill="#E6DFD0"/>'
             '<path d="M128 74 V202" stroke="#D69A35" stroke-width="12" stroke-linecap="round"/>')
    lines = ''.join(f'<path d="M{x1} {y} Q{(x1 + x2) / 2} {y - 6} {x2} {y + 2}" fill="none" stroke="#8CA9B8" '
                    'stroke-width="9" stroke-linecap="round"/>'
                    for y in (100, 126, 152) for x1, x2 in ((58, 108), (148, 198)))
    return tile + pages + lines


def icon_guide_nepali():
    """The same book with the first Devanagari consonant, for the Nepali guide."""
    tile = '<rect x="12" y="12" width="232" height="232" rx="52" fill="#242830"/>'
    page = ('<rect x="56" y="40" width="144" height="176" rx="14" fill="#F4F0E7"/>'
            '<rect x="56" y="40" width="26" height="176" rx="12" fill="#D69A35"/>')
    bold = Font(ASSETS / "fonts" / "Poppins-Bold.ttf")
    glyph, width = bold.path("क", 0, 0, 108, "#242830")
    return tile + page + f'<g transform="translate({141 - width / 2} 162)">{glyph}</g>'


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


def write_ico(path, svg_body, sizes=(16, 20, 24, 32, 40, 48, 64, 128, 256)):
    doc = svg_doc(256, 256, svg_body)
    entries = []
    for size in sizes:
        image = render(doc, size, size)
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
        "this-pc": icon_this_pc(),
        "bin-empty": bin_body(False),
        "bin-full": bin_body(True),
        "network": icon_network(),
        "user-folder": icon_user_folder(),
        "control-center": icon_control_center(),
        "guide": icon_guide(),
        "guide-nepali": icon_guide_nepali(),
    }
    for name, body in icons.items():
        (out / "svg" / f"{name}.svg").write_text(svg_doc(256, 256, body), encoding="utf-8")
        write_ico(out / f"{name}.ico", body)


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
