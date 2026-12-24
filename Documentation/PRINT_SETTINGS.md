# Printer settings for the SELPHY CP1500

The settings the app relies on, established from the Canon manual, from the AirPrint attributes of
the owner's CP1500, and checked on real prints (track P in `ROADMAP.md`, 2026-12-07 and
2026-12-08). Farbenwerk supplies the profile only: no separate printer instructions are needed.

## On the printer
- **Image Optimize: off** (Setup > Print settings). It is on by default and turns back on when the
  printer switches off; disabling *Auto power off* in Printer Setup keeps it off longer. Measured
  on print day: with Image Optimize on, the same file prints about 0.4 dE00 further from the target.
- Paper: the **Postcard** (100 x 148 mm) cassette and ribbon.

## In the macOS print dialog
- Keep the **SELPHY** and the **borderless Postcard** the app proposes.
- Leave **scaling off** and every **colour adjustment** off: the app already sends the printer's own
  300 dpi raster (1181 x 1748 dots for the borderless Postcard, made up for the printer's own
  enlargement past the paper), so nothing has to be rescaled or
  converted again.

## In the app
- Rendering intent **Perceptual** (default): kept after print day.
- Print from the app, not from the saved copies in another app: another app prints through the
  macOS scaling instead of the printer's raster.

## Why
The SELPHY reads every job as sRGB and applies its own fixed processing. The app converts each
photo through the Farbenwerk profile and tags the result sRGB, so that this processing gives the
intended colours. Any second conversion or enhancement on the way (Image Optimize, scaling, colour
options) would undo part of the correction.
