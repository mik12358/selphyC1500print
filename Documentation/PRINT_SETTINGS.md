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
- Keep the **SELPHY** and the **Postcard** the app proposes. Borderless or with a border is chosen in
  the app's inspector (*Printing > Paper on the SELPHY*), not in the dialog, which does not show it.
- Leave **scaling off** and every **colour adjustment** off: the app already sends the sheet at the
  printer's 300 dpi, so macOS has nothing to rescale or convert.
- The dialog's preview of a borderless sheet shows wider white borders than the paper will have: the
  printer enlarges the sheet.

## Borderless and with a border
| | Borderless (default) | With a border |
|---|---|---|
| Sheet sent | 1181 x 1748 dots | 1054 x 1558 dots |
| What the SELPHY does | enlarges it by 6.9% across and 7.5% along, and cuts off what goes past the paper | nothing: a dot sent is a dot printed |
| What the app does | makes the sheet smaller by as much | puts the sheet in the middle of the paper |
| On paper | the whole Postcard, 100 x 148 mm, within about 1 mm | about 89 x 132 mm, white 5.5 mm at the sides, 8 mm above and below |

Measured on 2026-12-24 on test sheets printed on the owner's CP1500 and scanned. Sheets of photos made
with these values are still to be checked on paper (M3.5 in `ROADMAP.md`).

## In the app
- Rendering intent **Perceptual** (default): kept after print day.
- Print from the app, not from the saved copies in another app: another app prints through the
  macOS scaling instead of the printer's raster.

## Why
The SELPHY reads every job as sRGB and applies its own fixed processing. The app converts each
photo through the Farbenwerk profile and tags the result sRGB, so that this processing gives the
intended colours. Any second conversion or enhancement on the way (Image Optimize, scaling, colour
options) would undo part of the correction.
