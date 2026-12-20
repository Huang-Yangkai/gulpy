#!/usr/bin/env python3
"""Draws everything visual for the default pet "果冻" (the jelly).

  Sources/DesktopPet/Resources/Characters/jelly/spritesheet.png      12 poses in a 6x2 grid: the body only
  Sources/DesktopPet/Resources/Characters/jelly/details.png           the same grid: face, blush and highlights
  Sources/DesktopPet/Resources/Characters/jelly/pet.json             which grid cells belong to which state
  Sources/DesktopPet/Resources/StatusBar/StatusBarIcon[@2x|@3x].png  menu-bar template image
  Support/AppIcon.icns                                               the app icon

This is original artwork; none of it comes from OceanPet. The shapes are simple on purpose (one
gradient dome and a minimal face) so that they stay clean when drawn in code.

Requires python3 and rsvg-convert (Homebrew: librsvg); the app icon also needs macOS's iconutil.
Run from anywhere:  python3 scripts/art/make_jelly.py
"""
import json
import os
import shutil
import subprocess
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
# One frame of the sheet. The artwork was designed on a 384x512 square, of which a frame keeps the
# lower part (see CELL_TOP): the top of that square is empty and would only cost memory.
CELL_W, CELL_H, COLS, ROWS = 384, 317, 6, 2
CELL_TOP = 512 - CELL_H
# The sheet is rasterised at 1.75x so that the largest size offered in the menu stays sharp on
# Retina screens, even though the body is drawn small in its cell (see DRAWING_SCALE).
SHEET_RESOLUTION = 1.75

INK = "#123B2E"          # eyes and mouth
BLUSH = "#FF7F98"
# The body is drawn as a piece of translucent glass: light passes through the top, the material
# looks thicker towards the bottom, light grazes the rim and is focused into a bright spot near
# the base. BODY_* are the colours of that material, from top to bottom.
BODY_TOP, BODY_MIDDLE, BODY_LOW, BODY_BOTTOM = "#A6F2D0", "#6FE4BA", "#3FCE9E", "#22B584"
BODY_DEPTH, BODY_EDGE = "#07674D", "#0A6B52"
ICON_TILE_TOP, ICON_TILE_BOTTOM = "#4ADEA0", "#059669"

# The artwork is drawn in two layers that share one grid. The body layer, glass and all, can be
# recoloured at runtime without touching the face and blush, which live in the details layer.
# "tintBaseColor" in the manifest is the body's typical colour, as #RRGGBB.
TINT_BASE_COLOR = "#7CE6BB"

# The dome, in the pet's own coordinates: 304 wide, its base on y = 440.
BODY = ("M40 392 C40 296 108 236 192 236 C276 236 344 296 344 392 "
        "C344 424 326 440 300 440 L84 440 C58 440 40 424 40 392 Z")
BODY_CENTER = (192.0, 192.0)   # x of the body's middle, y of its base
BASE_Y = 440.0

# How the pet sits in a 384x512 cell. The body is drawn at 0.8 of the size it was designed at,
# so that a good margin of empty space is left around it. The app draws the cell larger to
# compensate (see "body" in the manifest), so the pet looks the same size on screen, but being
# soft it has room to be squashed and thrown about without running into the edge of its cell.
DRAWING_SCALE = 0.8
# After shrinking, the body is also moved down by BASE_DROP so that its base keeps its distance
# from the bottom edge of the cell, as a fraction of the body's own height, as it always had:
# the app draws the cell larger to compensate, and the pet should stand where it used to.
BASE_DROP = 20
# The body's base, from the top of the 384x512 square, once shrunk and dropped.
BASE_IN_SQUARE = BASE_Y * DRAWING_SCALE + BASE_Y * (1 - DRAWING_SCALE) + BASE_DROP
PLACE = '<g transform="translate(%.1f %.1f) scale(%.1f)">%%s</g>' % (
    BODY_CENTER[0] * (1 - DRAWING_SCALE), BASE_IN_SQUARE - BASE_Y * DRAWING_SCALE - CELL_TOP, DRAWING_SCALE)

# Where the body is in the cell, as fractions of the cell from its bottom-left corner.
def body_rect():
    width = 304 * DRAWING_SCALE / CELL_W
    height = 204 * DRAWING_SCALE / CELL_H
    return {"x": (BODY_CENTER[0] - 152 * DRAWING_SCALE) / CELL_W,
            "y": (CELL_H - (BASE_IN_SQUARE - CELL_TOP)) / CELL_H, "width": width, "height": height}

STATE_FRAMES = {
    "idle": [0] * 12 + [1],          # a blink every three seconds
    "talking": [2, 0, 2, 0],
    "happy": [3],
    "walkLeft": [4, 5],
    "walkRight": [6, 7],
    "confused": [8],
    "sleepy": [9],
    "hungry": [10],
    "bored": [11],
}


def n(v):
    if isinstance(v, float):
        s = f"{v:.2f}".rstrip("0").rstrip(".")
        return "0" if s in ("-0", "") else s
    return str(v)


def ell(cx, cy, rx, ry, fill, extra=""):
    return f'<ellipse cx="{n(cx)}" cy="{n(cy)}" rx="{n(rx)}" ry="{n(ry)}" fill="{fill}"{extra}/>'


def pth(d, fill="none", stroke=None, sw=0.0, extra=""):
    st = ""
    if stroke:
        st = f' stroke="{stroke}" stroke-width="{n(sw)}" stroke-linecap="round" stroke-linejoin="round"'
    return f'<path d="{d}" fill="{fill}"{st}{extra}/>'


def stop(offset, colour, opacity):
    return f'<stop offset="{offset}" stop-color="{colour}" stop-opacity="{opacity}"/>'


DEFS = (
    # The material itself: nearly clear at the top, where light enters, thick at the bottom.
    f'<linearGradient id="j-base" gradientUnits="userSpaceOnUse" x1="0" y1="236" x2="0" y2="440">'
    + stop(0, BODY_TOP, 0.6) + stop(0.42, BODY_MIDDLE, 0.72) + stop(0.8, BODY_LOW, 0.86)
    + stop(1, BODY_BOTTOM, 0.95) + '</linearGradient>'
    # Thickness: the lower part sits in its own shadow.
    f'<linearGradient id="j-depth" gradientUnits="userSpaceOnUse" x1="0" y1="340" x2="0" y2="440">'
    + stop(0, BODY_DEPTH, 0) + stop(1, BODY_DEPTH, 0.42) + '</linearGradient>'
    # Light grazing the rim: bright where the light comes from (upper left), faint at the far side.
    f'<linearGradient id="j-rim" gradientUnits="userSpaceOnUse" x1="70" y1="250" x2="320" y2="430">'
    + stop(0, "#FFFFFF", 0.9) + stop(0.5, "#FFFFFF", 0.38) + stop(1, "#FFFFFF", 0.12) + '</linearGradient>'
    '<radialGradient id="gloss"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.78"/>'
    '<stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/></radialGradient>'
    '<linearGradient id="j-streak" x1="0" y1="0" x2="1" y2="0">'
    '<stop offset="0" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="0.25" stop-color="#FFFFFF" stop-opacity="0.95"/>'
    '<stop offset="0.7" stop-color="#FFFFFF" stop-opacity="0.9"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>'
    '</linearGradient>'
    # Light that went through the glass, focused near the base.
    f'<radialGradient id="j-caustic"><stop offset="0" stop-color="#F2FFF8" stop-opacity="0.6"/>'
    '<stop offset="1" stop-color="{BODY_TOP}" stop-opacity="0"/></radialGradient>'
    f'<clipPath id="j-clip"><path d="{BODY}"/></clipPath>'
)


def outline_stroke(width, paint, opacity):
    """The body's outline as a stroke, to be clipped to the body: an inner band along the edge."""
    return (f'<path d="{BODY}" fill="none" stroke="{paint}" stroke-width="{width}" '
            f'stroke-opacity="{opacity}" stroke-linejoin="round"/>')


def inside(*parts):
    return f'<g clip-path="url(#j-clip)">{"".join(parts)}</g>'


# The body as a material: glass with light playing on it.
BODY_SVG = (
    pth(BODY, "url(#j-base)")
    + inside(
        # Thickness, then the light that comes through at the bottom.
        pth(BODY, "url(#j-depth)"),
        '<ellipse cx="192" cy="419" rx="84" ry="24" fill="url(#j-caustic)"/>',
        ell(196, 430, 118, 8, "#FFFFFF", ' opacity="0.2"'),
        # Reflections: one broad and soft, one long and bright, two small and sharp.
        '<ellipse cx="140" cy="298" rx="74" ry="46" fill="url(#gloss)" transform="rotate(-18 140 298)"/>',
        '<ellipse cx="122" cy="280" rx="38" ry="11" fill="url(#j-streak)" transform="rotate(-27 122 280)" opacity="0.95"/>',
        ell(238, 266, 7.5, 6, "#FFFFFF", ' opacity="0.92"'),
        ell(252, 260, 3.2, 2.6, "#FFFFFF", ' opacity="0.6"'),
        # A faint second reflection on the far side, where the room is mirrored in the glass.
        pth("M306 318 Q 330 352 322 394", "none", "#FFFFFF", 7, extra=' opacity="0.3"'),
        # The rim: lit, then a trace of shadow so that the outline holds on light backgrounds too.
        outline_stroke(20, "url(#j-rim)", 0.6),
        outline_stroke(6, BODY_EDGE, 0.24),
    )
)

EYE_Y, EYE_L, EYE_R, EYE_RX, EYE_RY = 344.0, 156.0, 228.0, 10.5, 16.0
MOUTH_X, MOUTH_Y = 192.0, 374.0


# ----------------------------------------------------------------------------------------------
# Face
# ----------------------------------------------------------------------------------------------

def eye_open(cx, dx=0.0, rx=EYE_RX, ry=EYE_RY, pleading=False):
    x = cx + dx
    if pleading:
        rx, ry = rx * 1.2, ry * 1.14
    s = ell(x, EYE_Y, rx, ry, INK)
    s += ell(x - rx * 0.34, EYE_Y - ry * 0.42, rx * (0.36 if pleading else 0.3), ry * (0.26 if pleading else 0.22), "#FFFFFF")
    if pleading:
        s += ell(x + rx * 0.32, EYE_Y + ry * 0.4, rx * 0.17, ry * 0.13, "#FFFFFF", ' opacity="0.85"')
    return s


def eyes(kind, dx=0.0):
    if kind == "open":
        return eye_open(EYE_L, dx) + eye_open(EYE_R, dx)
    if kind == "pleading":
        return eye_open(EYE_L, dx, pleading=True) + eye_open(EYE_R, dx, pleading=True)
    if kind == "wobble":   # confused: wide on one side, half-closed on the other
        return (ell(EYE_L, EYE_Y, EYE_RX * 1.15, EYE_RY * 1.2, INK)
                + ell(EYE_L - 4, EYE_Y - 7, 3.2, 2.6, "#FFFFFF")
                + half_lid(EYE_R))
    curves = {
        "blink": (-EYE_RX, 0.0, 4.0, EYE_RX, 0.0, 6.0),     # a lid closing: almost straight
        "happy": (-EYE_RX, 4.0, -12.0, EYE_RX, 4.0, 6.5),   # ^ ^
        "sleepy": (-EYE_RX, -3.0, 9.0, EYE_RX, -3.0, 6.0),  # u u
    }[kind]
    x1, y1, bend, x2, y2, sw = curves
    return (pth(f"M{n(EYE_L + x1 + dx)} {n(EYE_Y + y1)} Q{n(EYE_L + dx)} {n(EYE_Y + bend)} {n(EYE_L + x2 + dx)} {n(EYE_Y + y2)}",
                "none", INK, sw)
            + pth(f"M{n(EYE_R + x1 + dx)} {n(EYE_Y + y1)} Q{n(EYE_R + dx)} {n(EYE_Y + bend)} {n(EYE_R + x2 + dx)} {n(EYE_Y + y2)}",
                  "none", INK, sw))


def half_lid(cx):
    return pth(f"M{n(cx - EYE_RX)} {n(EYE_Y - 2)} L{n(cx + EYE_RX)} {n(EYE_Y - 2)} "
               f"A{EYE_RX} {EYE_RY} 0 0 1 {n(cx - EYE_RX)} {n(EYE_Y - 2)} Z", INK)


def mouth(kind, dx=0.0):
    x, y, w = MOUTH_X + dx, MOUTH_Y, 24.0
    if kind == "smile":
        return pth(f"M{n(x - w / 2)} {n(y)} Q{n(x)} {n(y + w * 0.55)} {n(x + w / 2)} {n(y)}", "none", INK, 5.5)
    if kind == "open":
        w = 30.0
        return pth(f"M{n(x - w / 2)} {n(y - 2)} Q{n(x)} {n(y + w * 1.2)} {n(x + w / 2)} {n(y - 2)} Z", INK)
    if kind == "small":
        return ell(x, y + 3, 5.5, 6.5, INK)
    if kind == "flat":
        return pth(f"M{n(x - w / 2 + 3)} {n(y + 3)} L{n(x + w / 2 - 3)} {n(y + 3)}", "none", INK, 5.5)
    if kind == "wavy":
        return pth(f"M{n(x - w / 2 - 2)} {n(y + 1)} q{n(w / 4)} -7 {n(w / 2)} 0 q{n(w / 4)} 7 {n(w / 2)} 0", "none", INK, 5.5)
    raise ValueError(kind)


def blush(opacity=0.5):
    return (ell(130, 368, 17, 9.5, BLUSH, f' opacity="{opacity}"')
            + ell(254, 368, 17, 9.5, BLUSH, f' opacity="{opacity}"'))


def floating_marks(expr):
    """Small signs next to the pet: "z z" when sleepy, "?" when confused. Drawn as paths, no fonts."""
    if expr == "sleepy":
        def zed(cx, cy, size, sw):
            h = size / 2
            return pth(f"M{n(cx - h)} {n(cy - h)} h{size} l{-size} {size} h{size}", "none", INK, sw, extra=' opacity="0.7"')
        return zed(316, 208, 24, 6.5) + zed(344, 184, 16, 5.5)
    if expr == "confused":
        cx, cy = 318, 204
        return pth(f"M{n(cx - 9)} {n(cy - 9)} a9 9 0 1 1 11 10.5 q-2 2.2 -2 7", "none", INK, 6.5, extra=' opacity="0.75"') \
            + ell(cx, cy + 10, 3.4, 3.4, INK, ' opacity="0.75"')
    return ""


FACES = {
    "idle": ("open", "smile"),
    "blink": ("blink", "smile"),
    "talking": ("open", "open"),
    "happy": ("happy", "open"),
    "confused": ("wobble", "small"),
    "sleepy": ("sleepy", "small"),
    "hungry": ("pleading", "wavy"),
    "bored": ("half", "flat"),
}


def face(expr, look=0.0):
    eyes_kind, mouth_kind = FACES[expr]
    if eyes_kind == "half":
        e = half_lid(EYE_L + look) + half_lid(EYE_R + look)
    else:
        e = eyes(eyes_kind, look)
    return e + mouth(mouth_kind, look * 0.7) + blush(0.65 if expr == "happy" else 0.5)


# ----------------------------------------------------------------------------------------------
# One pose in a 384x512 cell
# ----------------------------------------------------------------------------------------------

def jelly(expr="idle", squash=(1.0, 1.0), lift=0.0, look=0.0, layer="all"):
    """One pose. `squash` stretches the body around its base, `lift` raises it off the ground,
    `look` slides the face sideways (negative = to the left). `layer` picks the body, the
    details, or both."""
    sx, sy = squash
    s = ""
    inner = ""
    if layer != "details":
        # No ground shadow here: the app draws it itself, so that it can stay behind while the pet
        # hops or is picked up.
        inner += BODY_SVG
    if layer != "body":
        inner += face(expr, look)
    s += (f'<g transform="translate(192 {n(BASE_Y - lift)}) scale({sx:.3f} {sy:.3f}) translate(-192 -440)">'
          + inner + "</g>")
    if layer != "body":
        s += floating_marks(expr)
    return PLACE % s


def mirror(svg):
    return f'<g transform="translate({CELL_W} 0) scale(-1 1)">{svg}</g>'


def sheet_svg(layer="all"):
    hop_up = dict(squash=(0.90, 1.10), lift=18, look=-7)
    hop_down = dict(squash=(1.10, 0.90), look=-7)
    poses = [
        jelly("idle", layer=layer), jelly("blink", layer=layer), jelly("talking", layer=layer),
        jelly("happy", layer=layer),
        jelly("idle", layer=layer, **hop_up), jelly("idle", layer=layer, **hop_down),
        mirror(jelly("idle", layer=layer, **hop_up)), mirror(jelly("idle", layer=layer, **hop_down)),
        jelly("confused", layer=layer), jelly("sleepy", layer=layer), jelly("hungry", layer=layer),
        jelly("bored", layer=layer, squash=(1.04, 0.96)),
    ]
    cells = "".join(
        f'<g transform="translate({i % COLS * CELL_W} {i // COLS * CELL_H})">{pose}</g>'
        for i, pose in enumerate(poses)
    )
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{COLS * CELL_W}" height="{ROWS * CELL_H}" '
            f'viewBox="0 0 {COLS * CELL_W} {ROWS * CELL_H}"><defs>{DEFS}</defs>{cells}</svg>')


# ----------------------------------------------------------------------------------------------
# Silhouette for the menu bar and the app icon (256 x 256)
# ----------------------------------------------------------------------------------------------

DOME = ("M20 178 C20 92 78 40 128 40 C178 40 236 92 236 178 "
        "C236 204 220 218 198 218 L58 218 C36 218 20 204 20 178 Z")
EYES_NORMAL = "M91 152 A9 14 0 1 0 91.1 152 Z M165 152 A9 14 0 1 0 165.1 152 Z"
EYES_LARGE = "M90 150 A13 17 0 1 0 90.1 150 Z M166 150 A13 17 0 1 0 166.1 150 Z"   # small-size cut


def silhouette(eyes, color):
    return pth(f"{DOME} {eyes}", color, extra=' fill-rule="evenodd"')


def svg_256(inner):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">{inner}</svg>'


def app_icon_svg(pixels):
    """The white jelly on an emerald tile, laid out on Apple's 1024 grid (824 pt tile, 10 % margin)."""
    small = pixels <= 64
    mark = silhouette(EYES_LARGE if small else EYES_NORMAL, "#FFFFFF")
    tile, margin, radius = 824.0, 100.0, 184.0
    s = (0.80 if small else 0.72) * tile / 256.0
    off = margin + (tile - 256 * s) / 2
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
        f'<defs><linearGradient id="tile" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{ICON_TILE_TOP}"/><stop offset="1" stop-color="{ICON_TILE_BOTTOM}"/>'
        f'</linearGradient></defs>'
        f'<rect x="{margin:.0f}" y="{margin:.0f}" width="{tile:.0f}" height="{tile:.0f}" rx="{radius:.0f}" fill="url(#tile)"/>'
        f'<g transform="translate({off:.2f} {off - 8:.2f}) scale({s:.4f})">{mark}</g></svg>'
    )


# ----------------------------------------------------------------------------------------------
# Rendering
# ----------------------------------------------------------------------------------------------

def need(program):
    if shutil.which(program) is None:
        raise SystemExit(f"需要 {program}，但没有找到。" + ("" if program != "rsvg-convert" else "可以用 Homebrew 装：brew install librsvg"))


def render(svg, out, width=None, height=None):
    cmd = ["rsvg-convert", "-o", out]
    if width:
        cmd += ["-w", str(width), "-h", str(height or width)]
    subprocess.run(cmd, input=svg.encode("utf-8"), check=True)


def write(path, svg, **size):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    render(svg, path, **size)
    print("wrote", os.path.relpath(path, ROOT))


def build():
    need("rsvg-convert")
    pet_dir = os.path.join(ROOT, "Sources/DesktopPet/Resources/Characters/jelly")
    sheet_size = dict(width=int(COLS * CELL_W * SHEET_RESOLUTION), height=int(ROWS * CELL_H * SHEET_RESOLUTION))
    write(os.path.join(pet_dir, "spritesheet.png"), sheet_svg(layer="body"), **sheet_size)
    write(os.path.join(pet_dir, "details.png"), sheet_svg(layer="details"), **sheet_size)
    manifest = {
        "id": "jelly",
        "displayName": "果冻",
        "spriteSheet": "spritesheet.png",
        "detailsSheet": "details.png",
        "tintBaseColor": TINT_BASE_COLOR,
        "body": body_rect(),
        "pixelArt": False,
        "grid": {"columns": COLS, "rows": ROWS},
        "stateFrames": STATE_FRAMES,
        "frameDuration": 0.24,
        "walkFrameDuration": 0.30,
    }
    os.makedirs(pet_dir, exist_ok=True)
    with open(os.path.join(pet_dir, "pet.json"), "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    print("wrote", os.path.relpath(os.path.join(pet_dir, "pet.json"), ROOT))

    bar_dir = os.path.join(ROOT, "Sources/DesktopPet/Resources/StatusBar")
    template = svg_256(silhouette(EYES_LARGE, "#000000"))
    for scale, suffix in ((1, ""), (2, "@2x"), (3, "@3x")):
        write(os.path.join(bar_dir, f"StatusBarIcon{suffix}.png"), template, width=18 * scale)

    if shutil.which("iconutil") is None:
        print("跳过应用图标：没有找到 iconutil（需要 macOS）。")
        return
    iconset = os.path.join(tempfile.mkdtemp(prefix="DesktopPet-"), "AppIcon.iconset")
    os.makedirs(iconset)
    try:
        for points in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                name = f"icon_{points}x{points}" + ("@2x" if scale == 2 else "") + ".png"
                write(os.path.join(iconset, name), app_icon_svg(points * scale), width=points * scale)
        out = os.path.join(ROOT, "Support/AppIcon.icns")
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out], check=True)
        print("wrote", os.path.relpath(out, ROOT))
    finally:
        shutil.rmtree(iconset, ignore_errors=True)


if __name__ == "__main__":
    build()
