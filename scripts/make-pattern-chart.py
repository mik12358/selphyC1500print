#!/usr/bin/env python3
"""Renders the pattern test picture: a wide-gamut source that shows, on the print, how the
correction handles what the printer cannot reach and where gradations break.

Everything is defined in CIE Lab (D50) and written as a 16-bit PNG in linear ProPhoto RGB, 1800 x
1200 pixels (6 x 4 in at 300 ppi). The profile is written by this script (ICC v2, matrix and
identity curves, ROMM RGB primaries, D50), so the picture depends on no third-party file.

Contents, top to bottom:
  - 12 hue ramps from neutral grey to the most saturated real colour of that hue (chroma up to
    the ProPhoto boundary, capped at 100): the print shows where and how chroma is clipped or
    compressed, and whether the hue drifts on the way (blue turning purple, red turning orange);
  - a skin-tone gradient and a sky gradient: banding where it shows most;
  - a smooth neutral ramp and a 21-step wedge (5 L* steps): casts and tone curve;
  - shadow steps (L* 0 to 15) and highlight steps (L* 85 to 100): what the printer separates;
  - the 24 patches of the ColorChecker Classic (X-Rite values for charts from November 2014):
    the print can be held next to the physical chart under the same light.

    python3 scripts/make-pattern-chart.py [output.png]   (default: Packaging/TestPhotos/pattern.png)
"""
import json
import struct
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

W, H = 1800, 1200
ROOT = Path(__file__).resolve().parent.parent
COLORCHECKER = ROOT / "validation" / "references" / "classic-after-2014.csv"
D50 = np.array([0.9642, 1.0, 0.8249])
# XYZ (D50) -> linear ProPhoto (ROMM RGB) primaries, D50 white.
XYZ_TO_PROPHOTO = np.array([[1.3459433, -0.2556075, -0.0511118],
                            [-0.5445989, 1.5081673, 0.0205351],
                            [0.0000000, 0.0000000, 1.2118128]])
# Rows scaled so that the D50 white is exactly (1, 1, 1): neutrals have equal R, G and B.
XYZ_TO_PROPHOTO = XYZ_TO_PROPHOTO / (XYZ_TO_PROPHOTO @ D50)[:, None]


def lab_to_xyz(lab):
    lab = np.asarray(lab, float)
    fy = (lab[..., 0] + 16) / 116
    fx = fy + lab[..., 1] / 500
    fz = fy - lab[..., 2] / 200
    def inv(t):
        return np.where(t > 6 / 29, t ** 3, 3 * (6 / 29) ** 2 * (t - 4 / 29))
    return np.stack([inv(fx), inv(fy), inv(fz)], -1) * D50


def lab_to_prophoto(lab):
    return lab_to_xyz(lab) @ XYZ_TO_PROPHOTO.T


def lch(L, C, h_deg):
    h = np.radians(h_deg)
    return np.stack(np.broadcast_arrays(L, C * np.cos(h), C * np.sin(h)), -1).astype(float)


def max_chroma(L, h_deg, cap=100.0):
    """Largest chroma at this L* and hue that ProPhoto can encode (bisection), capped."""
    lo, hi = 0.0, cap
    if np.all((lab_to_prophoto(lch(L, cap, h_deg)) >= 0) & (lab_to_prophoto(lch(L, cap, h_deg)) <= 1)):
        return cap
    for _ in range(40):
        mid = (lo + hi) / 2
        rgb = lab_to_prophoto(lch(L, mid, h_deg))
        if np.all((rgb >= 0) & (rgb <= 1)):
            lo = mid
        else:
            hi = mid
    return lo


# Hue (CIELAB degrees) and the lightness at which that hue reaches far: one ramp each.
HUES = [("red", 30, 48), ("orange", 55, 62), ("yellow", 92, 86), ("lime", 115, 75),
        ("green", 140, 58), ("teal", 180, 60), ("cyan", 215, 66), ("azure", 245, 52),
        ("blue", 285, 32), ("violet", 305, 38), ("magenta", 330, 50), ("rose", 5, 52)]

LEFT, TOP, RIGHT = 150, 24, 24
GAP = 6


def s15f16(v):
    return struct.pack(">i", int(round(v * 65536)))


def linear_prophoto_icc():
    """A minimal ICC v2 display profile: linear ProPhoto (ROMM) RGB, D50."""
    colorants = np.linalg.inv(XYZ_TO_PROPHOTO)            # columns: XYZ of R, G and B
    def xyz(v):
        return b"XYZ " + b"\0" * 4 + b"".join(s15f16(c) for c in v)
    def desc(text):
        ascii_ = text.encode("ascii") + b"\0"
        return (b"desc" + b"\0" * 4 + struct.pack(">I", len(ascii_)) + ascii_
                + b"\0" * 4 + b"\0" * 4 + b"\0" * 2 + b"\0" + b"\0" * 67)
    def text(t):
        return b"text" + b"\0" * 4 + t.encode("ascii") + b"\0"
    curve = b"curv" + b"\0" * 4 + struct.pack(">I", 0)       # no entries: identity
    tags = [(b"desc", desc("Linear ProPhoto RGB")), (b"cprt", text("No copyright, use freely")),
            (b"wtpt", xyz(D50)), (b"rXYZ", xyz(colorants[:, 0])), (b"gXYZ", xyz(colorants[:, 1])),
            (b"bXYZ", xyz(colorants[:, 2])), (b"rTRC", curve), (b"gTRC", curve), (b"bTRC", curve)]
    offset = 128 + 4 + 12 * len(tags)
    table, body = b"", b""
    for signature, data in tags:
        while (offset + len(body)) % 4:
            body += b"\0"
        table += signature + struct.pack(">II", offset + len(body), len(data))
        body += data
    size = offset + len(body)
    header = (struct.pack(">I", size) + b"\0" * 4 + bytes([2, 0x10, 0, 0]) + b"mntrRGB XYZ "
              + struct.pack(">6H", 2026, 1, 1, 0, 0, 0) + b"acsp" + b"\0" * 4 + struct.pack(">I", 0)
              + b"\0" * 4 + b"\0" * 4 + b"\0" * 8 + struct.pack(">I", 0) + b"".join(s15f16(c) for c in D50)
              + b"\0" * 4 + b"\0" * 16 + b"\0" * 28)
    assert len(header) == 128
    return header + struct.pack(">I", len(tags)) + table + body


def write_png16(path, rgb16, icc):
    """16-bit RGB PNG with an iCCP chunk (Pillow cannot write 16-bit colour PNGs)."""
    h, w, _ = rgb16.shape
    raw = b"".join(b"\x00" + rgb16[y].astype(">u2").tobytes() for y in range(h))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 16, 2, 0, 0, 0))
    png += chunk(b"iCCP", b"Linear ProPhoto RGB\x00\x00" + zlib.compress(icc, 9))
    ppm = round(300 / 0.0254)
    png += chunk(b"pHYs", struct.pack(">IIB", ppm, ppm, 1))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    Path(path).write_bytes(png)


def main():
    icc = linear_prophoto_icc()
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "Packaging" / "TestPhotos" / "pattern.png"
    cc_csv = COLORCHECKER

    lab = np.zeros((H, W, 3))
    lab[..., 0] = 100.0                         # paper-white background
    labels = []                                 # (y centre, text)
    frames = []                                 # (y0, y1, x0, x1) outlined in mid grey
    regions = {}                                # name -> [x0, y0, x1, y1], for the tests
    width = W - LEFT - RIGHT
    x = np.linspace(0, 1, width)
    y = TOP

    # 1. Hue ramps
    row = 40
    for name, hue, L in HUES:
        cmax = max_chroma(L, hue)
        lab[y:y + row, LEFT:LEFT + width] = lch(np.full(width, L), x * cmax, hue)[None]
        labels.append((y + row // 2, name))
        regions[f"ramp {name}"] = [LEFT, y, LEFT + width, y + row]
        y += row + GAP
    y += 8

    # 2. Skin and sky gradients
    skin = np.stack([30 + 55 * x, 12 + 12 * x, 10 + 10 * x], -1)   # deep to light skin
    lab[y:y + row, LEFT:LEFT + width] = skin[None]
    labels.append((y + row // 2, "skin"))
    y += row + GAP
    sky = lch(45 + 45 * x, 42 - 32 * x, 260 - 25 * x)                # deep blue to pale haze
    lab[y:y + row, LEFT:LEFT + width] = sky[None]
    labels.append((y + row // 2, "sky"))
    y += row + GAP + 8

    # 3. Neutral smooth ramp and 21-step wedge
    lab[y:y + row, LEFT:LEFT + width, 0] = (100 * x)[None]
    lab[y:y + row, LEFT:LEFT + width, 1:] = 0
    frames.append((y, y + row, LEFT, LEFT + width))
    labels.append((y + row // 2, "neutral"))
    regions["neutral ramp"] = [LEFT, y, LEFT + width, y + row]
    y += row + GAP
    steps = np.minimum((x * 21).astype(int), 20) * 5.0
    lab[y:y + row, LEFT:LEFT + width, 0] = steps[None]
    lab[y:y + row, LEFT:LEFT + width, 1:] = 0
    frames.append((y, y + row, LEFT, LEFT + width))
    labels.append((y + row // 2, "21 steps"))
    regions["wedge"] = [LEFT, y, LEFT + width, y + row]
    y += row + GAP + 8

    # 4. Shadow and highlight steps, side by side
    shadows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 15]
    highlights = [85, 88, 90, 92, 94, 95, 96, 97, 98, 99, 100]
    tones = shadows + highlights
    sw = width / (len(tones) + 1)
    patch = 70
    for i, L in enumerate(tones):
        x0 = LEFT + int(round((i + (1 if i >= len(shadows) else 0)) * sw))
        x1 = LEFT + int(round((i + 1 + (1 if i >= len(shadows) else 0)) * sw))
        lab[y:y + patch, x0:x1] = (L, 0, 0)
        if i == len(shadows):
            hx0 = x0
    frames.append((y, y + patch, hx0, x1))
    labels.append((y + patch // 2, "black · white"))
    y += patch + GAP + 10

    # 5. ColorChecker Classic, two rows of twelve
    if cc_csv:
        rows = [line.split(",") for line in Path(cc_csv).read_text().splitlines()[1:] if line.strip()]
        values = [(float(r[2]), float(r[3]), float(r[4])) for r in rows]
        cw = width / 12
        ch = min(int(cw), (H - 24 - y - GAP) // 2)
        for i, v in enumerate(values):
            r, c = divmod(i, 12)
            x0 = LEFT + int(round(c * cw)) + 2
            x1 = LEFT + int(round((c + 1) * cw)) - 2
            y0 = y + r * (ch + GAP)
            lab[y0:y0 + ch, x0:x1] = v
        labels.append((y + ch // 2, "ColorChecker"))
        labels.append((y + ch + GAP + ch // 2, "(2014)"))

    for (fy0, fy1, fx0, fx1) in frames:
        lab[fy0 - 2:fy0, fx0 - 2:fx1 + 2] = (60, 0, 0)
        lab[fy1:fy1 + 2, fx0 - 2:fx1 + 2] = (60, 0, 0)
        lab[fy0:fy1, fx0 - 2:fx0] = (60, 0, 0)
        lab[fy0:fy1, fx1:fx1 + 2] = (60, 0, 0)

    rgb = np.clip(lab_to_prophoto(lab), 0, 1)

    # Labels in mid grey (L* 45), drawn as a mask so they stay exactly neutral.
    mask = Image.new("L", (W, H), 0)
    draw = ImageDraw.Draw(mask)
    font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 17)
    for yc, text in labels:
        draw.text((16, yc), text, fill=255, font=font, anchor="lm")
    small = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 13)
    draw.text((W - RIGHT, H - 8), "SELPHY CP1500 Print · pattern v1 · linear ProPhoto RGB, 16 bit",
              fill=255, font=small, anchor="rd")
    m = np.asarray(mask, float)[..., None] / 255
    grey = lab_to_prophoto(np.array([45.0, 0, 0]))
    rgb = rgb * (1 - m) + grey * m

    write_png16(out, np.round(rgb * 65535).astype(np.uint16), icc)
    # Where things are, so that tests read the picture without hard-coded coordinates.
    layout = Path(out).with_name(Path(out).stem + "-layout.json")
    layout.write_text(json.dumps({"width": W, "height": H, "regions": regions}, indent=1) + "\n")
    print("wrote", out)


if __name__ == "__main__":
    main()
