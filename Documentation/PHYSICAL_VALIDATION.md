# Physical validation procedure (Canon SELPHY CP1500)

Goal: find out, with real prints, whether the pre-correction improves the printed colour, which
intent to make the default, and whether the printer's own **Image Optimize** (automatic brightness/contrast correction, On by default)
is really out of the way when it is switched off on the printer (the only setting that touches the colour).

Evidence level: **scanner-estimated colorimetry** (flatbed scanner + its ICC profile), not a
spectrophotometer. It resolves differences between variants well (same scan chain for all of
them); absolute dE values carry the scanner uncertainty measured in step 2. Photographs are also
judged by eye. This extends section 4 of `VALIDATION_PLAN.md`.

The app has a guided version of this procedure: **Advanced > Print validation assistant** (see
`USER_GUIDE.md`). It produces the same files, measurements and report as the Python tools below,
which remain the reference implementation.

The adjustments of single photos (2.3) are never applied to these sheets: they measure the correction alone.

## What the tools measure
- **Digital chart** (`validation/charts/selphy_chart_v1.png`): 24 ColorChecker colours as sRGB
  numbers, a grey ramp, near-black steps, primaries and secondaries (100 % and 50 %), skin tones,
  nature colours, four mid-greys placed in the corners (sheet uniformity), unprinted paper
  reference areas and four corner marks (the large one is top-left) that make the analysis
  independent of how the print is placed, rotated or scaled. No text on the chart.
- **Intended colour** of every patch = its sRGB numbers converted to Lab (D50, relative).
  **Measured colour** = the scan, converted with your scanner profile and expressed relative to
  the printed paper white. Error = CIEDE2000.
- **Physical ColorChecker Classic**: scanned once, compared with the reference Lab of your chart:
  this bounds the scanner-chain error. It is not printed (it is a pigment chart).

## Variants (10 sheets)
All chart sheets use the same chart file; V1, V2 are produced with the app (output PNG, sRGB tag).

| Variant | File printed | Printer *Image Optimize* | Purpose |
|---|---|---|---|
| V0 | original chart | OFF | baseline: what the printer does alone |
| V1 | chart corrected, Perceptual | OFF | main result |
| V2 | chart corrected, Relative colorimetric, BPC off | OFF | intent choice |
| V3 | same file as V1 | **ON** (printer default) | does the printer-side optimisation act on this route? |
| V4 | same file as V0 | **ON** | control for V3 |

Plus 5 pictures, one sheet each (OFF): the original and the corrected Perceptual copy of the
picture in two halves, top and bottom (left and right for an upright picture), which half is which
drawn at random and kept in the key. Both halves come out of the same ribbon panel, head pass and
paper, so only the correction differs, and they are judged side by side. 5 sheets. Total 10. The
original half is the original converted to sRGB, as printing the original file does; the
corrected half is the corrected copy unchanged. The sheet is the borderless Postcard in printer
dots (1181 x 1748), so the app and macOS do not scale it (for the printer, see *Native raster*). The app includes a set made for this (`Packaging/TestPhotos`, sources and licences in its `CREDITS.md`):

| Picture | What it shows on the print |
|---|---|
| portrait among leaves | light skin and real greens; an Adobe RGB source; a portrait-oriented sheet |
| portrait with flowers | deep skin; saturated reds and pinks |
| landscape (Tuscany) | a sky from storm grey to deep blue, cloud highlights, wheat ochres |
| market | reds, oranges and yellows beyond the printer's gamut |
| pattern | 12 hue ramps from grey to the most saturated colour of each hue (where and how chroma is clipped or compressed, hue drift), skin and sky gradients (banding), a neutral ramp and a 21-step wedge, shadow steps L* 0-15 and highlight steps L* 85-100, the 24 ColorChecker patches to hold next to the real chart; 16-bit linear ProPhoto RGB, `scripts/make-pattern-chart.py` |

The pattern's neutral ramp, wedge and shadow steps settle the open question on neutral rendering
(black-and-white photographs): neutrality against shadow detail.

## Before print day
1. **Tools.** Python 3 with `numpy pillow scipy tifffile`; build the colour core library once:
   `cmake -S . -B build && cmake --build build --target selphy_core_shared`
   (macOS: `brew install cmake`). Without cmake:
   `cc -O2 -shared -fPIC -DHasTHREADS=1 -DHAVE_GMTIME_R=1 -ISources/SELPHYColorCore/include -ISources/CLittleCMS/include -ISources/CLittleCMS/src Sources/SELPHYColorCore/selphy_color_core.c Sources/CLittleCMS/src/*.c -lm -o build/libselphy_core_shared.dylib` (after `mkdir -p build`)
   (tested on Linux only). Check the tools: `python3 -m unittest discover -s validation/tests`.
2. **Scanner chain check.** Scan the ColorChecker with exactly the settings you will use
   for the prints. The reference Lab (D50) of the chart depends on its edition: the published
   values are in `validation/references/` (Classic before November 2014 — the default, the owner's
   chart —, from November 2014, 2005, 1976, BabelColor average; SG before / from November 2014).
   Read, in any image viewer, the pixel coordinates of the centres of dark skin (top-left),
   bluish green (top-right), white (bottom-left), black (bottom-right), chart upright, then:
   `python3 validation/check_scanner.py cc.tif --corners "x,y x,y x,y x,y" --out results`
   (add `--reference validation/references/<edition>.csv` for another edition, or your own file).
   Mean dE00 of a few units is normal for a flatbed; above about 5, suspect that the profile is applied twice
   or not at all, or a profile that cannot reproduce its own patches (see scanning). The assistant in the app does
   this step first, as its own session, with a diagnosis of the settings.
3. **Native raster.** Confirmed on the owner's CP1500 (firmware 1.0.7.0 / 1.39, AirPrint printer
   attributes, December 2026): 300 dpi only, 8-bit sRGB raster (URF / PWG) or JPEG, Postcard
   100 x 148 mm with a border (2.5 mm sides, 3.7 mm top and bottom) or borderless; the borderless
   Postcard is **1181 x 1748** dots, the chart's size. The app sends the chart dot for dot (PrintRaster),
   and since 2.0.2 places it in the printer's own print area of 1248 x 1872 dots: a
   scanned test sheet of that size came out dot for dot. Before, the SELPHY enlarged every borderless sheet by about 7% (measured on
   2026-12-24). The analysis finds the chart by its corner marks, so sheets of both kinds can be measured;
   from another application, do not let macOS/AirPrint rescale, and record it if it must.
4. **Files from the app** (release 0.0.1 or later): load the chart and the photographs, output
   PNG, generate and save the corrected copies: once with Perceptual (V1) and once with
   Relative colorimetric, BPC off (V2, chart only). Keep the originals untouched.
5. **Run plan.** `python3 validation/make_run_plan.py --out Documentation/validation/run-plan.csv`
   gives a random print order with blind codes (P01 ...). Write only the code on the back of each sheet.

## Print session
- One paper/ink pack, same room, no sunlight on the sheets; record temperature, pack, printer firmware and macOS versions.
- **Print route.** The CP1500 has no macOS driver: it is added in System Settings > Printers & Scanners
  (USB or Wi-Fi) and prints through AirPrint (Canon's macOS guide, see Sources). Print the sheets from the
  app's assistant (Print session > Print the sheets): it uses the app's own print path, borderless Postcard,
  sent dot for dot, so what is measured is what the app prints. Record the dialog options.
- **Image Optimize** is a setting *on the printer*: Setup > Print settings > Image Optimize (Canon: it "automatically
  corrects brightness and contrast to suit each image", On by default). Canon states that these settings return to
  default when the printer is switched off, so: set Printer Setup > Auto power off to Off, switch Image Optimize to Off, and
  check it on the printer screen before **every** sheet. OFF for V0, V1, V2 and the photographs; ON (default) only for V3 and V4.
- **Open question this session answers.** Canon documents the Print settings for printing "from memory cards or USB
  flash drives"; the manual does not say whether they apply to AirPrint jobs from a computer. V3 against V1 (same
  file, only the setting differs) shows whether they do: if V3 = V1, the setting has no effect on this route. In that case
  the printer-side optimisation, if any, cannot be switched off from the printer for jobs from the Mac, and the
  question becomes whether AirPrint jobs are optimised at all; optional extra sheet to find out: print the *original* chart
  from an SD card or USB stick with Image Optimize OFF and compare with V0.
- The same paper (borderless Postcard) for every sheet; the assistant records the paper of each sheet and warns if they differ.
- Print in the order of the run plan. Note anything odd (jam, colour cast, banding).

## Scanning
- Let the prints rest at least 24 hours (the overcoat and dyes settle).
- Scanner warmed up (30 minutes). One scan per print, no repeats. The whole print with its four corner marks
  must be in the scan; any orientation or a slight skew is fine.
- Before the prints, scan the ColorChecker again with the settings you will use for them and compare it with the
  scanner check (the assistant does it in the step "ColorChecker again"): two scans with the same settings agree
  within about 1 dE00.
- The same settings as for the ColorChecker, all automatic corrections off (auto levels, colour restoration,
  sharpening, dust/grain), a 48-bit TIFF or PNG, 300 dpi or more (a chart patch is then about 150 px, of which the
  centre 60% is sampled), the output colour space embedded. The scanner profile is applied once.
  Verified route (owner, Canon 8800F, VueScan 9.8, 2026-11-28): VueScan with Scanner color space Built-in, Color
  balance None, Curve low/high 0.25/0.75, brightness 1, Output color space ProPhoto RGB, TIFF profile on; the
  scanner profile made with ArgyllCMS from such a scan of the ColorChecker
  (`scanin -v -dipn cc.tif <ref>/ColorChecker.cht <ref>/ColorChecker.cie`, then `colprof -v -qm -as cc`,
  curves and matrix) and passed with `--scanner-icc` (in the app: chosen as the scanner profile). ColorChecker
  check 2.82 dE00 mean, 3.96 max; VueScan's own conversion alone 3.49. A matrix-only profile (`-am`, linear
  curves) on such gamma-encoded data missed its own patches by about 18 dE00 and the ColorChecker by 8.95.
  VueScan cannot save device RGB, and its raw files skip the colour settings: a profile applied *inside* VueScan
  must be one VueScan made (Profile scanner). Name the files by blind code.
- The chart sheets must be scanned with the print flat under the lid, glossy side down, always the same way.

## Analysis (after de-blinding with the run plan)
```
python3 validation/analyze_scan.py P05.tif --label V1 --out results --scanner-icc scanner.icc   # one per chart variant
python3 validation/report.py --results results --out results/REPORT.md
```
`REPORT.md` has the table of variants (with what the profile's own model predicts for comparison), the
groups, the gates below and the intent comparison. Copy `REPORT.md`, the CSV/JSON results, the run plan with
the key, the dialog screenshot and the filled `Documentation/validation/RUN_RECORD_TEMPLATE.md` into
`Documentation/validation/<date>/`. Do not commit scans or personal photographs.

## Gates (declared before printing)
| Gate | Meaning |
|---|---|
| G1 | V1 mean dE00 < V0 and V1 p95 <= V0 p95; a gain below 1 dE00 counts as "too small to interpret" |
| G1b | no more than a quarter of the patches that improve get worse (by more than 0.5 dE00) |
| G2 | neutral axis of V1: residual chroma C* p95 <= 3 from L* 25 up |
| G3 | V3 (Image Optimize ON) worse than V1 by more than 1 dE00: the printer-side optimisation acts on this route; if V3 = V1 the setting has no visible effect on it |
| G4 | sheet uniformity: the four mid-greys within 1 dE00 (otherwise print/scan non-uniformity limits the conclusions) |

Photographs: compare the two halves of each sheet under neutral light, record skin tones, shadows,
neutral cast, and on the pattern the ramps (clipping, hue drift, banding), the neutral ramp and the
shadow steps (the black-and-white verdict) in the run record.

## Decisions this test drives
- Default intent (the model predicts Relative colorimetric closer on in-gamut colours; confirm with the photographs).
- Wording in the app about the printer's Image Optimize (M4 must tell the user to switch it off, and that it resets at power-off).
- Recommendation for black-and-white photographs.
- Whether 1.0.0 may drop the "experimental" label (see `RELEASE.md`): yes, owner, 2026-12-08.

## Reference: what the model predicts (no print involved)
Mean dE00 on the chart from the profile's own A2B model: V0 about 8.9, V1 about 4.9, V2 about 3.0. A measured
result far from these figures means either the model or the print route (for example the printer's Image Optimize) deserves a closer look.

## Limits
Dye-sublimation prints scanned with a CCD flatbed: metamerism and gloss make absolute dE00 approximate; the
ColorChecker check estimates, but cannot remove, that error. One print per variant: differences under about 1
dE00 are not interpreted.

## Sources (Canon, checked 2026-11-24)
- Printing from macOS over USB (AirPrint, no driver; paper sizes L / Postcard / Card): https://cam.start.canon/en/P001/manual/html/UG-05_Print_USB_0030.html
- Print settings (Image Optimize, Color Adjustment, reset at power-off, scope "memory cards or USB flash drives"): https://cam.start.canon/en/P001/manual/html/UG-06_Set-up_0020.html

