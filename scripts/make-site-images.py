#!/usr/bin/env python3
"""Prepares the pictures of the showcase page (docs/, published with GitHub Pages).

    python3 scripts/make-site-images.py <window snapshots folder>

The snapshots folder is the content of the branch `ui-snapshots-review` after a run of the
workflow "macOS build" started by hand with "readme_images" ticked: it holds the window snapshots
and the frame sheets (readme-frame-*.jpg) rendered by the CI on macOS.

What it writes in docs/images:
- proof-<photo>-without.jpg / -with.jpg: the predicted print of each test picture without and with
  the correction, as the app's soft proof computes it from the printer profile: without
  correction the photo's pixels are read as the printer's own RGB; with correction they are first
  converted from the photo's profile to the printer profile (Perceptual, black point
  compensation). Both are then shown in sRGB through the printer profile (Relative colorimetric).
  It is a model of the print, not a photograph of one, and the page says so.
- adjusted-<photo>.jpg: the same prediction with the correction, of the photo with the moderate
  adjustments of ADJUSTMENTS, worked out by the app's own colour core. It needs the core built
  (scripts/check-local.sh, or SELPHY_CORE_LIB=<libselphy_core_shared.so>).
- frame-<n>.jpg: one sheet of each frame, scaled down for the frames strip.
- test-sheet.jpg: a test sheet as the app makes it, from the snapshots folder.
- the screenshots the page shows, copied from Documentation/images and the snapshots folder.
- icon.png: the app icon, from Packaging/AppIcon.icns.
"""
import io
import os
import shutil
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageCms

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "images"
SNAP = Path(sys.argv[1]) if len(sys.argv) > 1 else None

# The photo of the page's section on the adjustments, and the values its text names
# (ReadmeAdjustments.example in the tests has the same for the screenshot of the panel).
ADJUSTED = "portrait-leaves"
ADJUSTMENTS = {"exposure": 3, "shadows": 30, "temperature": 15}
TEST_SHEET = "readme-9-test-sheet.jpg"

PHOTOS = ["landscape", "portrait-flowers", "market", "portrait-leaves"]
FRAMES = [
    "01-polaroid-portrait-leaves", "07-stampPostmark-landscape", "09-film-market",
    "13-calendar-landscape", "03-typewriter-portrait-flowers", "08-mat-market",
    "17-greenGold-portrait-leaves", "05-stamp-portrait-flowers", "10-deckle-landscape",
    "18-birthday-portrait-flowers", "11-album-market", "02-classic-landscape",
    "14-holly-landscape", "12-washi-portrait-leaves", "06-stampValue-market",
    "15-snowflakes-portrait-flowers", "04-dateOnly-landscape", "16-candyCane-market",
    "19-valentine-portrait-leaves",
]
SCREENSHOTS = {  # name on the page: (source folder, file)
    "main-window.png": ("doc", "main-window.png"),
    "statistics.png": ("doc", "statistics.png"),
    "photoprism.png": ("doc", "photoprism.png"),
    "immich.png": ("doc", "immich.png"),
    "print-queue.png": ("snap", "11e-print-queue-paper-back.png"),
    "scan-check.png": ("doc", "scan-check.png"),
}


def save_jpeg(image, path, quality=84):
    image.save(path, quality=quality, optimize=True, progressive=True)


def proofs():
    printer = ImageCms.ImageCmsProfile(str(ROOT / "ICC-Profile165-CP1500c.icc"))
    srgb = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB"))
    perceptual = ImageCms.Intent.PERCEPTUAL
    relative = ImageCms.Intent.RELATIVE_COLORIMETRIC
    show = ImageCms.buildTransform(printer, srgb, "RGB", "RGB", relative)
    for name in PHOTOS:
        photo = Image.open(ROOT / "Packaging" / "TestPhotos" / f"{name}.png")
        embedded = photo.info.get("icc_profile")
        source = ImageCms.ImageCmsProfile(io.BytesIO(embedded)) if embedded else srgb
        photo = photo.convert("RGB")
        correct = ImageCms.buildTransform(source, printer, "RGB", "RGB", perceptual,
                                          flags=ImageCms.Flags.BLACKPOINTCOMPENSATION)
        without = ImageCms.applyTransform(photo, show)
        corrected = ImageCms.applyTransform(ImageCms.applyTransform(photo, correct), show)
        for tag, image in (("without", without), ("with", corrected)):
            if image.width > 1500:
                image = image.resize((1500, round(1500 * image.height / image.width)), Image.LANCZOS)
            save_jpeg(image, OUT / f"proof-{name}-{tag}.jpg")


def adjusted(name=ADJUSTED):
    os.environ.setdefault("SELPHY_CORE_LIB", str(ROOT / "build" / "libselphy_core_shared.so"))
    sys.path.insert(0, str(ROOT / "validation"))
    import selphy_core as core

    printer_icc = (ROOT / "ICC-Profile165-CP1500c.icc").read_bytes()
    photo = Image.open(ROOT / "Packaging" / "TestPhotos" / f"{name}.png")
    pixels = np.asarray(photo.convert("RGB"), dtype=np.uint16).reshape(-1, 3) * 257
    working = core.to_working(pixels, photo.info.get("icc_profile"))
    working = core.adjust(working, core.mean_lightness(working), **ADJUSTMENTS)
    device = core.correct(printer_icc, working, source_icc=core.working_profile())
    sheet = Image.fromarray(((device.astype(np.uint32) + 128) // 257).astype(np.uint8).reshape(photo.height, photo.width, 3))
    show = ImageCms.buildTransform(ImageCms.ImageCmsProfile(io.BytesIO(printer_icc)), ImageCms.createProfile("sRGB"),
                                   "RGB", "RGB", ImageCms.Intent.RELATIVE_COLORIMETRIC)
    image = ImageCms.applyTransform(sheet, show)
    if image.width > 1500:
        image = image.resize((1500, round(1500 * image.height / image.width)), Image.LANCZOS)
    save_jpeg(image, OUT / f"adjusted-{name}.jpg")


def test_sheet():
    save_jpeg(Image.open(SNAP / TEST_SHEET).convert("RGB"), OUT / "test-sheet.jpg", 86)


def frames():
    for index, name in enumerate(FRAMES, 1):
        sheet = Image.open(SNAP / f"readme-frame-{name}.jpg").convert("RGB")
        # A landscape photo is laid out on a landscape sheet, which the printer raster turns a
        # quarter turn: turn it back so the photo stands upright (the calendar stays portrait).
        if not name.endswith("portrait-leaves") and "calendar" not in name:
            sheet = sheet.rotate(-90, expand=True)
        height = 700  # the strip shows every sheet at the same height, landscape or portrait
        sheet = sheet.resize((round(height * sheet.width / sheet.height), height), Image.LANCZOS)
        save_jpeg(sheet, OUT / f"frame-{index:02d}.jpg", 82)


def screenshots():
    for target, (folder, name) in SCREENSHOTS.items():
        base = ROOT / "Documentation" / "images" if folder == "doc" else SNAP
        shutil.copyfile(base / name, OUT / target)
    # The box "On the printer" alone, cut out of the inspector.
    inspector = Image.open(SNAP / "06e-printer-settings-on.png").convert("RGB")
    inspector.crop((8, 362, 255, 502)).save(OUT / "on-the-printer.png", optimize=True)


def icon():
    image = Image.open(ROOT / "Packaging" / "AppIcon.icns")
    image.convert("RGBA").resize((256, 256), Image.LANCZOS).save(OUT / "icon.png", optimize=True)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    proofs()
    adjusted()
    icon()
    if SNAP:
        frames()
        test_sheet()
        screenshots()
    else:
        print("No snapshots folder given: frames and screenshots not updated.")
