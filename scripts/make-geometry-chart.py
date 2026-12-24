#!/usr/bin/env python3
"""The sheet that measures how the SELPHY enlarges, trims and shifts a borderless Postcard.

    python3 scripts/make-geometry-chart.py geometry-chart.png

1181 x 1748 dots (100 x 148 mm at 300 dpi), so an app without BorderlessEnlargement (1.4.0) sends
it dot for dot. Needs pillow and numpy. On the print:
- between the crosses: 80 mm across (three times) and 120 mm along (three times) in the file. The
  distance measured, divided by that, is the printer's enlargement; equal lines mean an even one,
  equal diagonals a sheet that is not skewed;
- the steps at each edge start 0, 0.5, 1 ... mm from the edge of the file: the first with white
  between it and the edge of the paper tells how much of the file was cut off there;
- the patches of lines one and two dots wide are even when printed dot for dot, and show bands when
  they are resampled.
"""
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

W, H = 1181, 1748
MM = 300 / 25.4


def d(mm):
    return round(mm * MM)


def chart():
    im = Image.new("RGB", (W, H), "white")
    draw = ImageDraw.Draw(im)
    font = ImageFont.load_default(size=30)
    small = ImageFont.load_default(size=24)

    def label(x, y, text, turn=0, f=small):
        box = draw.textbbox((0, 0), text, font=f)
        tile = Image.new("RGB", (box[2] + 4, box[3] + 4), "white")
        ImageDraw.Draw(tile).text((2, 0), text, font=f, fill="black")
        tile = tile.rotate(turn, expand=True)
        im.paste(tile, (round(x - tile.width / 2), round(y - tile.height / 2)))

    # Steps at the edges: block i starts i / 2 mm from the edge and ends 9 mm from it.
    end, pitch = d(9), d(4.2)

    def steps(count, length, block):
        start = round((length - count * pitch) / 2)
        for i in range(count):
            a = start + i * pitch
            block(d(i / 2), a + 4, a + pitch - 4, f"{i / 2:g}")

    def top(k, a, b, text):
        draw.rectangle([a, k, b, end], fill="black")
        label((a + b) / 2, end + 20, text)

    def bottom(k, a, b, text):
        draw.rectangle([a, H - 1 - end, b, H - 1 - k], fill="black")
        label((a + b) / 2, H - end - 20, text)

    def left(k, a, b, text):
        draw.rectangle([k, a, end, b], fill="black")
        label(end + 38, (a + b) / 2, text)

    def right(k, a, b, text):
        draw.rectangle([W - 1 - end, a, W - 1 - k, b], fill="black")
        label(W - end - 38, (a + b) / 2, text)

    steps(16, W, top)
    steps(16, W, bottom)
    steps(12, H, left)
    steps(12, H, right)

    # Crosses 80 mm apart across and 120 mm apart along: 3 x 3, in the middle of the sheet.
    xs = [round(W / 2 + s * 40 * MM) for s in (-1, 0, 1)]
    ys = [round(H / 2 + s * 60 * MM) for s in (-1, 0, 1)]
    for y in ys:
        draw.line([xs[0], y, xs[2], y], fill="black", width=1)
    for x in xs:
        draw.line([x, ys[0], x, ys[2]], fill="black", width=1)
    for x in xs:
        for y in ys:
            draw.rectangle([x - 18, y - 1, x + 18, y + 1], fill="black")
            draw.rectangle([x - 1, y - 18, x + 1, y + 18], fill="black")
    for (x, y, name) in [(xs[0] + 34, ys[0] + 30, "A"), (xs[2] - 34, ys[0] + 30, "B"),
                         (xs[2] - 34, ys[2] - 30, "C"), (xs[0] + 34, ys[2] - 30, "D")]:
        label(x, y, name, f=font)
    for y in ys:
        label(W / 2 + d(20), y, "80 mm")
    for x in xs:
        label(x, H / 2 - d(38), "120 mm", 90)

    # Fine lines, one and two dots wide, upright and lying.
    a = np.asarray(im).copy()
    size = d(16)
    for column, width in ((-1, 1), (1, 2)):
        for row, upright in ((-1, True), (1, False)):
            x0 = round(W / 2 + column * d(18) - size / 2)
            y0 = round(H / 2 + row * d(18) - size / 2)
            on = (np.arange(size) // width) % 2 == 0
            tile = np.broadcast_to(on[None, :] if upright else on[:, None], (size, size))
            a[y0:y0 + size, x0:x0 + size] = np.where(tile, 0, 255)[..., None]
    im = Image.fromarray(a)
    return im


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    chart().save(sys.argv[1], dpi=(300, 300))
