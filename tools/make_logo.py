"""Generate the SpellMuter logo without any third-party packages.

Outputs (paths relative to the addon folder):
  media/logo.tga    64x64 32-bit TGA  - in-game icon (## IconTexture)
  art/logo.png      512x512 PNG       - CurseForge project avatar
  art/logo-64.png   64x64 PNG         - preview of the in-game icon

Design: a gold speaker with cat ears (the Miauwware signature) on its cone, a red "muted" cross and a
spell sparkle, on the purple tile with a gold rim shared by the other Miauwware addons. All shapes are
signed distance fields in 0..1 coordinates, so the same design renders crisply at any size.
Original artwork (no Blizzard assets). Must stay readable at 64px: check art/logo-64.png.

Run:  python tools/make_logo.py
"""
import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


# --------------------------------------------------------------------------- SDFs
def sd_circle(x, y, cx, cy, r):
    return math.hypot(x - cx, y - cy) - r


def sd_round_box(x, y, cx, cy, hw, hh, r):
    qx = abs(x - cx) - hw + r
    qy = abs(y - cy) - hh + r
    return math.hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - r


def sd_segment(x, y, ax, ay, bx, by):
    px, py, dx, dy = x - ax, y - ay, bx - ax, by - ay
    h = max(0.0, min(1.0, (px * dx + py * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - dx * h, py - dy * h)


def sd_polygon(x, y, pts):
    d = (x - pts[0][0]) ** 2 + (y - pts[0][1]) ** 2
    s = 1.0
    n = len(pts)
    j = n - 1
    for i in range(n):
        ex, ey = pts[j][0] - pts[i][0], pts[j][1] - pts[i][1]
        wx, wy = x - pts[i][0], y - pts[i][1]
        h = max(0.0, min(1.0, (wx * ex + wy * ey) / (ex * ex + ey * ey)))
        bx, by = wx - ex * h, wy - ey * h
        d = min(d, bx * bx + by * by)
        c1 = y >= pts[i][1]
        c2 = y < pts[j][1]
        c3 = ex * wy > ey * wx
        if (c1 and c2 and c3) or (not c1 and not c2 and not c3):
            s = -s
        j = i
    return s * math.sqrt(d)


def sd_star4(x, y, cx, cy, r):
    # 4-point sparkle: union of two thin diamonds
    dx, dy = abs(x - cx), abs(y - cy)
    a = (dx / (r * 0.28) + dy / r) - 1.0
    b = (dx / r + dy / (r * 0.28)) - 1.0
    return min(a, b) * r * 0.25


# --------------------------------------------------------------------------- colors
def hexc(h, a=1.0):
    h = h.lstrip("#")
    return (int(h[0:2], 16) / 255, int(h[2:4], 16) / 255, int(h[4:6], 16) / 255, a)


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(4))


def clamp01(t):
    return max(0.0, min(1.0, t))


BG_TOP, BG_BOT = hexc("#4b2a7a"), hexc("#1c0f30")
RIM = hexc("#d9ad45")
OUTLINE = hexc("#2a1503")
SHADOW = hexc("#000000", 0.35)
GOLD_LIGHT, GOLD_DARK = hexc("#ffe58a"), hexc("#c98512")
GRILLE = hexc("#8a5a0c")
EAR_INNER = hexc("#f4a6b8")
CROSS = hexc("#ff4d6a")
CROSS_DARK = hexc("#5a0a1a")
SHINE = hexc("#ffffff", 0.55)
SPARKLE = hexc("#fff4c4")
SPARKLE_BLUE = hexc("#9fd8ff")

# ---- speaker (screen frame)
BOX = (0.27, 0.56, 0.085, 0.115, 0.025)              # cx, cy, half w, half h, corner
CONE = [(0.34, 0.45), (0.58, 0.27), (0.58, 0.85), (0.34, 0.67)]
EAR_L = [(0.365, 0.44), (0.375, 0.27), (0.455, 0.37)]
EAR_R = [(0.465, 0.365), (0.515, 0.205), (0.56, 0.31)]
EAR_L_IN = [(0.385, 0.405), (0.39, 0.315), (0.435, 0.37)]
EAR_R_IN = [(0.487, 0.345), (0.513, 0.255), (0.538, 0.315)]
CROSS_C, CROSS_R = (0.775, 0.56), 0.095


def speaker(x, y):
    return min(sd_round_box(x, y, *BOX), sd_polygon(x, y, CONE),
               sd_polygon(x, y, EAR_L) - 0.008, sd_polygon(x, y, EAR_R) - 0.008)


def grille(x, y):
    # two vertical slots on the box
    return min(sd_segment(x, y, 0.245, 0.50, 0.245, 0.62), sd_segment(x, y, 0.295, 0.50, 0.295, 0.62)) - 0.011


def cross(x, y):
    cx, cy = CROSS_C
    r = CROSS_R
    return min(sd_segment(x, y, cx - r, cy - r, cx + r, cy + r), sd_segment(x, y, cx - r, cy + r, cx + r, cy - r))


def speaker_color(x, y):
    return lerp(GOLD_LIGHT, GOLD_DARK, clamp01((x - 0.2) / 0.45 * 0.6 + (y - 0.25) / 0.6 * 0.6))


LAYERS = [
    # tile + rim
    (lambda x, y: sd_round_box(x, y, 0.5, 0.5, 0.47, 0.47, 0.13),
     lambda x, y: lerp(BG_TOP, BG_BOT, y)),
    (lambda x, y: abs(sd_round_box(x, y, 0.5, 0.5, 0.47, 0.47, 0.13) + 0.012) - 0.012,
     lambda x, y: RIM),

    # speaker: shadow, outline, gold, inner ears, grille, shine
    (lambda x, y: speaker(x - 0.014, y - 0.02) - 0.012, lambda x, y: SHADOW),
    (lambda x, y: speaker(x, y) - 0.022, lambda x, y: OUTLINE),
    (speaker, speaker_color),
    (lambda x, y: min(sd_polygon(x, y, EAR_L_IN), sd_polygon(x, y, EAR_R_IN)), lambda x, y: EAR_INNER),
    (grille, lambda x, y: GRILLE),
    (lambda x, y: sd_segment(x, y, 0.37, 0.50, 0.50, 0.405) - 0.012, lambda x, y: SHINE),

    # muted cross: shadow, outline, red
    (lambda x, y: cross(x - 0.012, y - 0.018) - 0.05, lambda x, y: SHADOW),
    (lambda x, y: cross(x, y) - 0.052, lambda x, y: CROSS_DARK),
    (lambda x, y: cross(x, y) - 0.034, lambda x, y: CROSS),

    # spell sparkles
    (lambda x, y: sd_star4(x, y, 0.80, 0.235, 0.085), lambda x, y: SPARKLE),
    (lambda x, y: sd_star4(x, y, 0.695, 0.84, 0.05), lambda x, y: SPARKLE_BLUE),
]


# --------------------------------------------------------------------------- render
def render(size):
    """Returns rows of RGBA bytes (top row first), anti-aliased via the SDF."""
    px = 1.0 / size
    rows = []
    for j in range(size):
        y = (j + 0.5) * px
        row = bytearray()
        for i in range(size):
            x = (i + 0.5) * px
            r = g = b = a = 0.0
            for sdf, color in LAYERS:
                cov = 0.5 - sdf(x, y) / px
                if cov <= 0.0:
                    continue
                cov = min(cov, 1.0)
                cr, cg, cb, ca = color(x, y)
                sa = ca * cov
                # premultiplied "over"
                r = cr * sa + r * (1 - sa)
                g = cg * sa + g * (1 - sa)
                b = cb * sa + b * (1 - sa)
                a = sa + a * (1 - sa)
            if a > 0:
                row += bytes((round(r / a * 255), round(g / a * 255), round(b / a * 255), round(a * 255)))
            else:
                row += b"\0\0\0\0"
        rows.append(bytes(row))
    return rows


def downsample(rows, factor):
    """Box-filter downsample (premultiplied) for a crisp small icon."""
    size = len(rows) // factor
    out = []
    for j in range(size):
        row = bytearray()
        for i in range(size):
            acc = [0.0, 0.0, 0.0, 0.0]
            for dj in range(factor):
                src = rows[j * factor + dj]
                for di in range(factor):
                    k = (i * factor + di) * 4
                    al = src[k + 3] / 255
                    acc[0] += src[k] * al
                    acc[1] += src[k + 1] * al
                    acc[2] += src[k + 2] * al
                    acc[3] += al
            n = factor * factor
            al = acc[3] / n
            if al > 0:
                row += bytes((round(acc[0] / n / al), round(acc[1] / n / al), round(acc[2] / n / al), round(al * 255)))
            else:
                row += b"\0\0\0\0"
        out.append(bytes(row))
    return out


def write_png(path, rows):
    size = len(rows)
    raw = b"".join(b"\0" + r for r in rows)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)


def write_tga(path, rows):
    size = len(rows)
    # uncompressed true-color, 32 bpp, 8 alpha bits, top-left origin (0x28)
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28)
    data = bytearray()
    for r in rows:
        for i in range(0, len(r), 4):
            data += bytes((r[i + 2], r[i + 1], r[i], r[i + 3]))  # BGRA
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(header + data)


if __name__ == "__main__":
    big = render(512)
    write_png(os.path.join(ROOT, "art", "logo.png"), big)
    icon = downsample(render(256), 4)
    write_png(os.path.join(ROOT, "art", "logo-64.png"), icon)
    write_tga(os.path.join(ROOT, "media", "logo.tga"), icon)
    print("wrote art/logo.png, art/logo-64.png, media/logo.tga")
