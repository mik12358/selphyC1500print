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
  printer's own dots, at the exact size it works at, so there is nothing left to rescale.
- The dialog's preview shows the sheet on the paper. For a borderless sheet the app takes the printer,
  the paper, the copies and black and white from the dialog, and sends the sheet itself.

## Borderless and with a border
| | Borderless (default) | With a border |
|---|---|---|
| Sheet sent | 1248 x 1872 dots, the printer's print area | 1112 x 1646 dots |
| Test sheet of this size, printed and scanned | reproduced dot for dot | reproduced dot for dot |
| Print made from the app | scanned: not resized, in the middle of the paper to 0.1 mm | measured: not resized, in the middle of the paper |
| Outside the paper | a strip of about 3 mm at each side and 5 mm above and below, filled by continuing the edges | nothing |
| On paper | the whole Postcard, 100 x 148 mm, within about 1 mm | about 94 x 139 mm, white 3 mm at the sides, 4 mm above and below |

Based on test sheets printed on the owner's CP1500 and scanned on 2026-12-24 (with a border) and
2026-12-25 (borderless), and on prints made from the app: borderless, four photos, scanned and measured on
2026-12-26; with a border, measured by the owner (confirmed on 2026-12-27). Details in
`HOW_IT_WORKS.md` (*Scaling*).

## In the app
- Rendering intent **Perceptual** (default): kept after print day.
- Print from the app, not from the saved copies in another app: another app prints through the
  macOS scaling instead of the printer's raster.

## Why
The SELPHY reads every job as sRGB and applies its own fixed processing. The app converts each
photo through the Farbenwerk profile and tags the result sRGB, so that this processing gives the
intended colours. Any second conversion or enhancement on the way (Image Optimize, scaling, colour
options) would undo part of the correction.
