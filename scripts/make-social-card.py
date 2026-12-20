#!/usr/bin/env python3
"""Draws the preview picture that sites and chats show for a link to the showcase page.

    python3 scripts/make-social-card.py [path/to/Inter folder]

Reads docs/images (made by scripts/make-site-images.py) and writes docs/images/social-card.jpg,
1200 x 630 pixels, the size Open Graph and X/Twitter cards expect. Left: icon, name and tagline;
right: one of the page's predicted prints, half without and half with the correction.
The text uses the Inter typeface (SIL Open Font License); give its folder if it is not in the
default place.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
IMAGES = ROOT / "docs" / "images"
FONTS = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/usr/share/fonts/opentype/inter")

W, H = 1200, 630
BG = (22, 22, 23)
TEXT = (245, 245, 247)
MUTED = (161, 161, 166)
ACCENT = (255, 179, 64)


def font(weight, size):
    return ImageFont.truetype(str(FONTS / f"Inter-{weight}.otf"), size)


def main():
    card = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(card)

    # The predicted print: left half without, right half with the correction.
    pw, ph = 560, 520
    px, py = W - pw - 50, (H - ph) // 2
    halves = []
    for name in ("without", "with"):
        im = Image.open(IMAGES / f"proof-portrait-flowers-{name}.jpg").convert("RGB")
        scale = ph / im.height
        im = im.resize((round(im.width * scale), ph), Image.LANCZOS)
        left = (im.width - pw) // 2
        halves.append(im.crop((left, 0, left + pw, ph)))
    photo = halves[0].copy()
    photo.paste(halves[1].crop((pw // 2, 0, pw, ph)), (pw // 2, 0))
    mask = Image.new("L", (pw, ph), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, pw - 1, ph - 1), radius=22, fill=255)
    card.paste(photo, (px, py), mask)
    draw.line((px + pw // 2, py, px + pw // 2, py + ph - 1), fill=(255, 255, 255), width=3)
    label = font("SemiBold", 18)
    for text, x, anchor in (("Without", px + 16, "ls"), ("With correction", px + pw - 16, "rs")):
        box = draw.textbbox((x, py + ph - 20), text, font=label, anchor=anchor)
        draw.rounded_rectangle((box[0] - 10, box[1] - 7, box[2] + 10, box[3] + 7), radius=8,
                               fill=(0, 0, 0))
        draw.text((x, py + ph - 20), text, font=label, fill=TEXT, anchor=anchor)

    # Icon, name and tagline.
    x = 60
    icon = Image.open(IMAGES / "icon.png").convert("RGBA").resize((96, 96), Image.LANCZOS)
    card.paste(icon, (x, 70), icon)
    draw.text((x, 205), "SELPHY CP1500 Print", font=font("Bold", 42), fill=TEXT)
    y = 270
    for line in ("Prints that look", "like your photos."):
        draw.text((x, y), line, font=font("Bold", 50), fill=ACCENT)
        y += 60
    y += 22
    for line in ("Free Mac app for the Canon SELPHY", "CP1500: colour correction with the", "printer's own ICC profile."):
        draw.text((x, y), line, font=font("Regular", 24), fill=MUTED)
        y += 33
    draw.text((x, H - 62), "mik12358.github.io/selphyC1500print", font=font("SemiBold", 20),
              fill=MUTED)

    card.save(IMAGES / "social-card.jpg", quality=88, optimize=True, progressive=True)


if __name__ == "__main__":
    main()
