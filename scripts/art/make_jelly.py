#!/usr/bin/env python3
"""Draws everything visual for the default pet "果冻" (the jelly).

  Sources/DesktopPet/Resources/Characters/jelly/spritesheet.png      18 poses in a 6x3 grid: the body only
  Sources/DesktopPet/Resources/Characters/jelly/details.png           the same grid: face, blush and highlights
  Sources/DesktopPet/Resources/Characters/jelly/glass.png             the same grid: the body's surface alone (highlights), for real glass
  Sources/DesktopPet/Resources/Characters/jelly/lens.png              the same grid at half size: how each pose bends light
  Sources/DesktopPet/Resources/Characters/jelly/pet.json             which grid cells belong to which state
  Sources/DesktopPet/Resources/StatusBar/StatusBarIcon[@2x|@3x].png  menu-bar template image
  Support/AppIcon.icns                                               the app icon

This is original artwork; none of it comes from OceanPet. The shapes are simple on purpose (one
gradient dome and a minimal face) so that they stay clean when drawn in code.

Requires python3, numpy and Pillow for the lens sheet, and rsvg-convert (Homebrew: librsvg); the
app icon also needs macOS's iconutil.
Run from anywhere:  python3 scripts/art/make_jelly.py
"""
import json
import math
import os
import re
import shutil
import subprocess
import tempfile

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
# One frame of the sheet. The artwork was designed on a 384x512 square, of which a frame keeps the
# lower part (see CELL_TOP): the top of that square is empty and would only cost memory.
CELL_W, CELL_H, COLS, ROWS = 384, 317, 6, 3
CELL_TOP = 512 - CELL_H
# The sheet is rasterised at 1.75x so that the largest size offered in the menu stays sharp on
# Retina screens, even though the body is drawn small in its cell (see DRAWING_SCALE).
SHEET_RESOLUTION = 1.75
# The lens sheet holds smooth data (see `lens_sheet`), so half of that is enough for it.
LENS_RESOLUTION = SHEET_RESOLUTION / 2
LENS_CELL_W, LENS_CELL_H = round(CELL_W * LENS_RESOLUTION), round(CELL_H * LENS_RESOLUTION)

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
# The drawing's move into the cell: x and y of the move, then the scale (see `PLACE`).
PLACE_X = BODY_CENTER[0] * (1 - DRAWING_SCALE)
PLACE_Y = BASE_IN_SQUARE - BASE_Y * DRAWING_SCALE - CELL_TOP
PLACE = '<g transform="translate(%.1f %.1f) scale(%.1f)">%%s</g>' % (PLACE_X, PLACE_Y, DRAWING_SCALE)

# Where the body is in the cell, as fractions of the cell from its bottom-left corner.
def body_rect():
    width = 304 * DRAWING_SCALE / CELL_W
    height = 204 * DRAWING_SCALE / CELL_H
    return {"x": (BODY_CENTER[0] - 152 * DRAWING_SCALE) / CELL_W,
            "y": (CELL_H - (BASE_IN_SQUARE - CELL_TOP)) / CELL_H, "width": width, "height": height}

STATE_FRAMES = {
    # Blinking is left to the app, at moments of its own (see BLINK_FRAME).
    "idle": [0],
    "talking": [2, 0, 2, 0],
    "happy": [3],
    "walkLeft": [4, 5],
    "walkRight": [6, 7],
    "confused": [8],
    "sleepy": [9],
    "hungry": [10],
    "bored": [11],
    "carried": [12],
    "dizzy": [13],
    "petted": [14],
    "annoyed": [15],
    "yawning": [16],
    "eating": [17],
    # Chewing: cheeks up and down between two faces that are there already.
    "chewing": [14, 1],
}
# The cell the app shows for a moment, now and then, while the pet is idle: the eyes shut.
BLINK_FRAME = 1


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


# The body as a material: glass with light playing on it. It comes in two pieces. The material is
# the glass itself: its colour, thickness and the light it focuses. The highlights are what is
# mirrored on its surface. The app draws the material itself when it can refract the desktop behind
# the pet (`layer="glass"` below); otherwise both are baked into the sheet.
BODY_MATERIAL = (
    pth(BODY, "url(#j-base)")
    + inside(
        # Thickness, then the light that comes through at the bottom.
        pth(BODY, "url(#j-depth)"),
        '<ellipse cx="192" cy="419" rx="84" ry="24" fill="url(#j-caustic)"/>',
        ell(196, 430, 118, 8, "#FFFFFF", ' opacity="0.2"'),
    )
)
BODY_HIGHLIGHTS = inside(
    # Reflections: one broad and soft, one long and bright, two small and sharp.
    '<ellipse cx="140" cy="298" rx="74" ry="46" fill="url(#gloss)" transform="rotate(-18 140 298)"/>',
    '<ellipse cx="122" cy="280" rx="38" ry="11" fill="url(#j-streak)" transform="rotate(-27 122 280)" opacity="0.95"/>',
    ell(238, 266, 7.5, 6, "#FFFFFF", ' opacity="0.92"'),
    ell(252, 260, 3.2, 2.6, "#FFFFFF", ' opacity="0.6"'),
    # A faint second reflection on the far side, where the room is mirrored in the glass.
    pth("M306 318 Q 330 352 322 394", "none", "#FFFFFF", 7, extra=' opacity="0.3"'),
)
# The rim: lit, then a trace of shadow so that the outline holds on light backgrounds too.
BODY_RIM = inside(outline_stroke(20, "url(#j-rim)", 0.6))
BODY_EDGE = inside(outline_stroke(6, BODY_EDGE, 0.24))
BODY_SVG = BODY_MATERIAL + BODY_HIGHLIGHTS + BODY_RIM + BODY_EDGE
# For real glass: the surface only. The rim is drawn live by the app, following the light.
GLASS_SVG = BODY_HIGHLIGHTS + BODY_EDGE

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
    if kind == "wide":     # surprised: round eyes, a little higher up
        rx, ry = EYE_RX * 1.22, EYE_RY * 1.12
        return "".join(ell(cx + dx, EYE_Y - 3, rx, ry, INK)
                       + ell(cx + dx - rx * 0.32, EYE_Y - 3 - ry * 0.4, rx * 0.34, ry * 0.24, "#FFFFFF")
                       for cx in (EYE_L, EYE_R))
    if kind == "squeeze":  # screwed shut: > <
        return (pth(f"M{n(EYE_L - 11 + dx)} {n(EYE_Y - 9)} L{n(EYE_L + 9 + dx)} {n(EYE_Y)} L{n(EYE_L - 11 + dx)} {n(EYE_Y + 9)}", "none", INK, 5.5)
                + pth(f"M{n(EYE_R + 11 + dx)} {n(EYE_Y - 9)} L{n(EYE_R - 9 + dx)} {n(EYE_Y)} L{n(EYE_R + 11 + dx)} {n(EYE_Y + 9)}", "none", INK, 5.5))
    if kind == "spiral":   # dizzy: a swirl in each eye, turning opposite ways
        return spiral(EYE_L + dx, 1) + spiral(EYE_R + dx, -1)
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


def spiral(cx, turn, radius=16.0, turns=2.25, steps=60):
    points = []
    for i in range(steps + 1):
        t = i / steps
        angle = turn * t * turns * 2 * math.pi
        points.append((cx + radius * t * math.cos(angle), EYE_Y + radius * t * math.sin(angle)))
    d = "M" + " L".join(f"{n(x)} {n(y)}" for x, y in points)
    return pth(d, "none", INK, 4.6)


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
    if kind == "pout":     # cheeks puffed, lips pushed out
        return pth(f"M{n(x - 9)} {n(y + 6)} Q{n(x)} {n(y - 4)} {n(x + 9)} {n(y + 6)}", "none", INK, 5.5)
    if kind == "yawn":     # wide open, a tall oval
        return ell(x, y + 9, 13, 18, INK) + ell(x, y + 18, 8, 7, "#E8707F")
    if kind == "gape":     # as wide as it goes, for something to be put in
        return ell(x, y + 9, 25, 23, INK) + ell(x, y + 22, 15, 9, "#E8707F")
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
    if expr == "annoyed":
        # The cross-shaped vein of a cartoon temper, in four short arcs.
        cx, cy, r = 306, 226, 15
        arcs = "".join(pth(f"M{n(cx + a * 5)} {n(cy + b * r)} Q{n(cx + a * 5)} {n(cy + b * 5)} {n(cx + a * r)} {n(cy + b * 5)}",
                           "none", "#E2475C", 6.5)
                       for a, b in ((1, 1), (-1, 1), (1, -1), (-1, -1)))
        return arcs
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
    "surprised": ("wide", "small"),
    "dizzy": ("spiral", "wavy"),
    "petted": ("happy", "smile"),
    "annoyed": ("squeeze", "pout"),
    "yawning": ("blink", "yawn"),
    "eating": ("wide", "gape"),
}


def face(expr, look=0.0):
    eyes_kind, mouth_kind = FACES[expr]
    if eyes_kind == "half":
        e = half_lid(EYE_L + look) + half_lid(EYE_R + look)
    else:
        e = eyes(eyes_kind, look)
    return e + mouth(mouth_kind, look * 0.7) + blush({"happy": 0.65, "petted": 0.9, "annoyed": 0.95}.get(expr, 0.5))


# ----------------------------------------------------------------------------------------------
# One pose in a 384x512 cell
# ----------------------------------------------------------------------------------------------

def jelly(expr="idle", squash=(1.0, 1.0), lift=0.0, look=0.0, layer="all"):
    """One pose. `squash` stretches the body around its base, `lift` raises it off the ground,
    `look` slides the face sideways (negative = to the left). `layer` picks what is drawn:
    "all", the body with its material and the face; "body" and "details", those two apart; and
    "glass", the surface of the body alone, for when the app draws the material itself."""
    sx, sy = squash
    # The face belongs to the details alone. The sheet of "glass" is laid under them, and a face
    # drawn into it as well would be a second face: one that does not follow the cursor.
    has_face = layer in ("all", "details")
    inner = ""
    if layer != "details":
        # No ground shadow here: the app draws it itself, so that it can stay behind while the pet
        # hops or is picked up.
        inner += GLASS_SVG if layer == "glass" else BODY_SVG
    if has_face:
        inner += face(expr, look)
    s = (f'<g transform="translate(192 {n(BASE_Y - lift)}) scale({sx:.3f} {sy:.3f}) translate(-192 -440)">'
         + inner + "</g>")
    if has_face:
        s += floating_marks(expr)
    return PLACE % s


def mirror(svg):
    return f'<g transform="translate({CELL_W} 0) scale(-1 1)">{svg}</g>'


# squash, lift and look are `jelly`'s; mirror is whether the pet faces right.
HOP_UP = dict(squash=(0.90, 1.10), lift=18, look=-7)
HOP_DOWN = dict(squash=(1.10, 0.90), look=-7)
POSES = [
    (dict(expr="idle"), False), (dict(expr="blink"), False), (dict(expr="talking"), False),
    (dict(expr="happy", squash=(0.96, 1.05)), False),        # perked up
    (dict(expr="idle", **HOP_UP), False), (dict(expr="idle", **HOP_DOWN), False),
    (dict(expr="idle", **HOP_UP), True), (dict(expr="idle", **HOP_DOWN), True),
    (dict(expr="confused"), False),
    (dict(expr="sleepy", squash=(1.12, 0.85)), False),       # melting into a puddle
    (dict(expr="hungry", squash=(0.94, 0.93)), False),       # gone a little flat and thin
    (dict(expr="bored", squash=(1.07, 0.92)), False),        # slumped
    # Picked up; spun round until dizzy; stroked, and pressed a little flatter by the hand.
    (dict(expr="surprised"), False), (dict(expr="dizzy"), False),
    (dict(expr="petted", squash=(1.05, 0.95)), False),
    # Poked once too often: puffed up. A yawn: stretched up tall.
    (dict(expr="annoyed", squash=(1.06, 0.96)), False), (dict(expr="yawning", squash=(0.95, 1.07)), False),
    # Its mouth wide open for a file.
    (dict(expr="eating", squash=(0.97, 1.04)), False),
]


def sheet_svg(layer="all"):
    cells = "".join(
        f'<g transform="translate({i % COLS * CELL_W} {i // COLS * CELL_H})">'
        + (mirror(jelly(layer=layer, **pose)) if flipped else jelly(layer=layer, **pose)) + "</g>"
        for i, (pose, flipped) in enumerate(POSES)
    )
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{COLS * CELL_W}" height="{ROWS * CELL_H}" '
            f'viewBox="0 0 {COLS * CELL_W} {ROWS * CELL_H}"><defs>{DEFS}</defs>{cells}</svg>')


# ----------------------------------------------------------------------------------------------
# Lens sheet
# ----------------------------------------------------------------------------------------------

# How wide the rounded rim of the glass is, in pixels of a 384x317 cell: the glass has no thickness
# at the edge of the body and its full thickness this far in.
RIM = 42.0
# The lens sheet stores how fast the glass thickens towards the middle (see below). Its steepest
# value is 1.5 * LENS_CELL_W / (RIM * LENS_RESOLUTION); the stored byte is 128 + value * LENS_SCALE_UP.
LENS_SCALE_UP = 64.0


def outline_points(curve_steps=40):
    """The body's outline as a closed polyline in the drawing's own coordinates."""
    tokens = re.findall(r"[MCLZ]|-?\d+(?:\.\d+)?", BODY)
    points, command, index = [], None, 0
    current = start = np.zeros(2)
    while index < len(tokens):
        if tokens[index].isalpha():
            command, index = tokens[index], index + 1
            if command == "Z":
                continue
        if command == "M":
            current = np.array([float(tokens[index]), float(tokens[index + 1])])
            index += 2
            start, command = current, "L"
            points.append(current)
        elif command == "L":
            current = np.array([float(tokens[index]), float(tokens[index + 1])])
            index += 2
            points.append(current)
        elif command == "C":
            control = np.array([float(v) for v in tokens[index:index + 6]]).reshape(3, 2)
            index += 6
            for t in np.linspace(0, 1, curve_steps)[1:]:
                points.append((1 - t) ** 3 * current + 3 * (1 - t) ** 2 * t * control[0]
                              + 3 * (1 - t) * t * t * control[1] + t ** 3 * control[2])
            current = control[2]
    return np.array(points + [start])


def to_cell(points, squash=(1.0, 1.0), lift=0.0, flipped=False):
    """Where points of the drawing land in a cell, in pixels from the cell's top-left corner.
    The same moves as `jelly` and `PLACE` make."""
    sx, sy = squash
    x = BODY_CENTER[0] + sx * (points[:, 0] - BODY_CENTER[0])
    y = (BASE_Y - lift) + sy * (points[:, 1] - BASE_Y)
    x, y = PLACE_X + DRAWING_SCALE * x, PLACE_Y + DRAWING_SCALE * y
    if flipped:
        x = CELL_W - x
    return np.stack([x / CELL_W * LENS_CELL_W, y / CELL_H * LENS_CELL_H], axis=1)


def gaussian_blur(array, sigma=2.0, radius=5):
    """Blurs a float array with a Gaussian, keeping its size (Pillow's blur works on bytes only)."""
    offsets = np.arange(-radius, radius + 1)
    weights = np.exp(-0.5 * (offsets / sigma) ** 2)
    weights /= weights.sum()
    height, width = array.shape
    blurred = np.zeros((height, width))
    for offset, weight in zip(offsets, weights):        # blur rows into columns
        blurred += weight * np.pad(array, radius, mode="edge")[radius:radius + height, radius + offset:radius + offset + width]
    array, blurred = blurred, np.zeros((height, width))
    for offset, weight in zip(offsets, weights):        # blur columns into rows
        blurred += weight * np.pad(array, radius, mode="edge")[radius + offset:radius + offset + height, radius:radius + width]
    return blurred


def lens_cell(pose, flipped):
    """One cell of the lens sheet, as floats from 0 to 1.

    R, G: how fast the glass thickens from this point towards the middle of the body, in cell units
          for each cell unit gone (x to the right, y up). Zero in the middle, where it is as thick
          as it gets, and at the rim, where it starts.
    B:   how close to the rim the point is: 1 at the rim, 0 further in than RIM.
    A:   how much of the point the body covers.
    """
    outline = to_cell(outline_points(), **{k: v for k, v in pose.items() if k in ("squash", "lift")}, flipped=flipped)
    # Coverage from a fourfold oversampled fill, averaged down.
    fine = Image.new("L", (LENS_CELL_W * 4, LENS_CELL_H * 4), 0)
    ImageDraw.Draw(fine).polygon([tuple(p) for p in outline * 4], fill=255)
    coverage = np.asarray(fine.resize((LENS_CELL_W, LENS_CELL_H), Image.BOX), dtype=np.float64) / 255

    rim = RIM * LENS_RESOLUTION
    low = np.fmax(np.floor(outline.min(axis=0) - rim - 6), 0).astype(int)
    high = np.fmin(np.ceil(outline.max(axis=0) + rim + 6), [LENS_CELL_W, LENS_CELL_H]).astype(int)
    xs, ys = np.arange(low[0], high[0]) + 0.5, np.arange(low[1], high[1]) + 0.5
    sample = np.stack(np.meshgrid(xs, ys), axis=-1).reshape(-1, 2)

    # Distance to the outline, for every sample near it.
    best = np.full(len(sample), np.inf)
    for first in range(0, len(outline), 48):
        a, b = outline[first:first + 48], np.roll(outline, -1, axis=0)[first:first + 48]
        ab = b - a
        along = np.clip(((sample @ ab.T) - (a * ab).sum(axis=1)) / np.maximum((ab * ab).sum(axis=1), 1e-9), 0, 1)
        close = a[np.newaxis, :, :] + along[:, :, np.newaxis] * ab[np.newaxis, :, :]
        distance = ((sample[:, np.newaxis, :] - close) ** 2).sum(axis=2)
        best = np.minimum(best, distance.min(axis=1))

    inside = coverage[low[1]:high[1], low[0]:high[0]].reshape(-1) >= 0.5
    # How far into the rim each point is, measured from the edge and negative outside the body.
    # It is smoothed before being differentiated: the raw distance has kinks where the nearest
    # point of the outline jumps, e.g. from the base to a corner, which would show as a crease.
    depth = np.sqrt(best).reshape(high[1] - low[1], high[0] - low[0]) / rim
    phi = np.where(coverage[low[1]:high[1], low[0]:high[0]] >= 0.5, depth, -depth).astype(np.float32)
    smoothed = gaussian_blur(phi)
    # The gradient points away from the edge, towards the middle.
    inward_y, inward_x = np.gradient(smoothed)
    phi = np.clip(phi, 0, 1)
    slope = 6 * phi * (1 - phi)                 # how fast the thickness grows there
    band = np.zeros((high[1] - low[1], high[0] - low[0], 4))

    def put(values, channel):
        band.reshape(-1, 4)[:, channel] = values.reshape(-1)

    # So light bends towards the thick middle; cell y goes up.
    put(0.5 + slope * inward_x * LENS_CELL_W / LENS_SCALE_UP, 0)
    put(0.5 - slope * inward_y * LENS_CELL_H / LENS_SCALE_UP, 1)
    put(1 - phi, 2)
    put(coverage[low[1]:high[1], low[0]:high[0]], 3)

    cell = np.zeros((LENS_CELL_H, LENS_CELL_W, 4))
    cell[low[1]:high[1], low[0]:high[0]] = band
    return cell


def lens_sheet():
    cells = [lens_cell(pose, flipped) for pose, flipped in POSES]
    cells += [np.zeros_like(cells[0])] * (COLS * ROWS - len(cells))
    rows = [np.concatenate(cells[row * COLS:(row + 1) * COLS], axis=1) for row in range(ROWS)]
    return (np.concatenate(rows, axis=0) * 255 + 0.5).astype(np.uint8)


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
    write(os.path.join(pet_dir, "glass.png"), sheet_svg(layer="glass"), **sheet_size)
    lens_path = os.path.join(pet_dir, "lens.png")
    Image.fromarray(lens_sheet()).save(lens_path, optimize=True)
    print("wrote", os.path.relpath(lens_path, ROOT))
    manifest = {
        "id": "jelly",
        "displayName": "果冻",
        "spriteSheet": "spritesheet.png",
        "detailsSheet": "details.png",
        "glassSheet": "glass.png",
        "lensSheet": "lens.png",
        "tintBaseColor": TINT_BASE_COLOR,
        "body": body_rect(),
        "pixelArt": False,
        "grid": {"columns": COLS, "rows": ROWS},
        "stateFrames": STATE_FRAMES,
        "blinkFrame": BLINK_FRAME,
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
