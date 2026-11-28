#!/usr/bin/env python3
"""Prepares the photographic test pictures of the validation assistant from their originals.

The originals are free photographs on Wikimedia Commons (see Packaging/TestPhotos/CREDITS.md for
authors, sources and licences); they are not kept in the repository. Download the "Original file"
of each page into one folder and run:

    python3 scripts/make-test-photos.py <folder with the originals> [output folder]

Each picture is cropped to 3:2 (the crop below is part of the definition of the test), scaled to
1800 x 1200 pixels (6 x 4 in at 300 ppi) in linear light with a Lanczos filter, and saved as an
8-bit PNG with the sRGB profile of LittleCMS. The originals carry sRGB profiles (IEC 61966-2.1 and
Canon's sRGB v1.31) that agree with it within 0.03 Delta E 2000, so no third-party profile is
redistributed. The pattern picture comes from scripts/make-pattern-chart.py, and the portrait among
leaves (Packaging/TestPhotos/portrait-leaves.png) is used as it is.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageCms

W, H = 1800, 1200
OUT = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parent.parent / "Packaging" / "TestPhotos"

# output name: (original file name, horizontal position of the 3:2 crop, vertical position), 0 to 1
PICTURES = {
    "portrait-flowers.png": ("Mother_Nature,_Summer_(Unsplash).jpg", 0.5, 0.5),
    "landscape.png": ("Tuscan_Landscape_6.jpeg", 0.35, 0.5),
    "market.png": ("Fresh_From_the_Market_(Unsplash).jpg", 0.5, 0.6),
}


def srgb_to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def crop_3_2(image, cx, cy):
    w, h = image.size
    if w / h > 1.5:
        nw, nh = round(h * 1.5), h
    else:
        nw, nh = w, round(w / 1.5)
    x, y = round((w - nw) * cx), round((h - nh) * cy)
    return image.crop((x, y, x + nw, y + nh))


def scale_linear(image):
    """Lanczos in linear light, one float channel at a time."""
    rgb = srgb_to_linear(np.asarray(image.convert("RGB"), dtype=np.float64) / 255)
    channels = [np.asarray(Image.fromarray(rgb[..., i].astype(np.float32), "F").resize((W, H), Image.LANCZOS))
                for i in range(3)]
    return np.clip(np.round(linear_to_srgb(np.stack(channels, -1)) * 255), 0, 255).astype(np.uint8)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    originals = Path(sys.argv[1])
    profile = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (original, cx, cy) in PICTURES.items():
        image = Image.open(originals / original)
        pixels = scale_linear(crop_3_2(image, cx, cy))
        Image.fromarray(pixels, "RGB").save(OUT / name, icc_profile=profile, dpi=(300, 300), optimize=True)
        print("wrote", OUT / name)


if __name__ == "__main__":
    main()
