# The README's gallery of frames (Documentation/images/frames.jpg), put together from the sheets
# that the window snapshots render (readme-frame-*.jpg, WindowTests; CI run by hand with "readme_images"): python3 scripts/make-readme-frames.py <snapshots folder> <out.jpg>
import sys, random
from PIL import Image, ImageFilter, ImageDraw
src, out = sys.argv[1], sys.argv[2]
def card(name, turn):
    im = Image.open(f"{src}/readme-frame-{name}.jpg").convert("RGB")
    return im.rotate(-90, expand=True) if turn else im
rows = [
    [("01-polaroid-portrait-leaves", 0), ("13-calendar-landscape", 0), ("07-stampPostmark-portrait-leaves", 0), ("17-greenGold-portrait-leaves", 0)],
    [("09-film-market", 1), ("14-holly-landscape", 1), ("18-birthday-portrait-flowers", 1)],
    [("12-washi-landscape", 1), ("15-snowflakes-portrait-flowers", 1), ("11-album-market", 1)],
]
W, gap, margin = 1600, 44, 56
bg = (58, 58, 60)
random.seed(7)
placed = []
y = margin
for row in rows:
    cards = [card(n, t) for n, t in row]
    ratios = [c.width / c.height for c in cards]
    h = (W - 2 * margin - gap * (len(cards) - 1)) / sum(ratios)
    x = margin
    for c, r in zip(cards, ratios):
        w = int(round(h * r)); hh = int(round(h))
        placed.append((c.resize((w, hh), Image.LANCZOS), x, y, random.uniform(-1.6, 1.6)))
        x += w + gap
    y += int(round(h)) + gap
H = y - gap + margin
canvas = Image.new("RGB", (W, H), bg)
for im, x, y, angle in placed:
    pad = 40
    shadow = Image.new("L", (im.width + 2 * pad, im.height + 2 * pad), 0)
    ImageDraw.Draw(shadow).rectangle([pad, pad + 6, pad + im.width, pad + im.height + 6], fill=150)
    shadow = shadow.rotate(angle, resample=Image.BICUBIC).filter(ImageFilter.GaussianBlur(12))
    canvas.paste((0, 0, 0), (x - pad, y - pad), shadow)
    rgba = im.convert("RGBA")
    big = Image.new("RGBA", (im.width + 2 * pad, im.height + 2 * pad), (0, 0, 0, 0))
    big.paste(rgba, (pad, pad))
    big = big.rotate(angle, resample=Image.BICUBIC)
    canvas.paste(big, (x - pad, y - pad), big)
canvas.save(out, quality=86, optimize=True, progressive=True)
print(canvas.size)
