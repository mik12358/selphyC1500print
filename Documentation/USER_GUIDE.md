# SELPHY CP1500 Print — user guide

SELPHY CP1500 Print prepares photos for the Canon SELPHY CP1500 using the printer's ICC profile
from Farbenwerk: it converts each photo into the RGB numbers that, after the printer's own fixed
colour processing, should give the colours the photo is meant to have. The corrected copies are
ordinary sRGB-tagged files that you print as usual.

> **Status: experimental pre-release (0.0.x).** The correction follows the vendor's
> documentation and the profile's own model; it has not yet been confirmed with measured prints.
> The *Print validation assistant* (menu **Advanced**) is the way to check it on your printer.

## 1. Install and first launch

1. Download `SELPHY-CP1500-Print-<version>-macOS.zip` from the GitHub Releases page and unzip it.
2. The app is signed ad hoc and not notarised: the first time, right-click it and choose **Open**
   (or run `xattr -dr com.apple.quarantine "SELPHY CP1500 Print.app"` in Terminal).
3. Open **Settings** (⌘,) and choose the Farbenwerk profile (`.icc`) with **Choose profile…**, or
   drag the file onto the profile row. The app remembers it. The report under the name tells you
   whether it looks like a printer profile with the tables the correction needs.

Requirements: macOS 27.0 or later. The printer is added in System Settings > Printers & Scanners;
it prints through AirPrint (USB or Wi-Fi), without a Canon driver.

## 2. The main window

Until there is something to preview, the window shows the three steps of the work — choose the
printer profile, add the photos, generate then print or save — with the one to do now in
evidence. Then it has three columns:

- **Photos** (left; hide or show it with the sidebar button or ⌃⌘S): add JPEG, JPEG XL, HEIC (as an iPhone
  takes them), AVIF, WebP, PNG or TIFF files with **+**, **File > Add Photos…** (⌘O) or by dragging them in; ↑ and ↓ move through
  the list, ⌫ removes a photo (the trash button at the foot removes them all). Originals are never
  modified. Once the copies are made, each photo says *Copy ready*, or *Settings
  changed* when the rendering intent, the format or the profile changed after they were made.
- **Preview** (centre): choose what to look at in the view menu:
  - *Original* — the photo with its own colours (wide-gamut files keep their gamut);
  - *Without correction* — the expected print if the photo is sent as it is;
  - *With correction* — the expected print of the corrected copy;
  - *Compare* — the two expected prints with a draggable divider;
  - *ΔE map* — where the corrected print still deviates (adjustable scale);
  - *Dark zones* — shadows darker than the printer's deepest black;
  - *Out of gamut* — colours the print makes duller;
  - *Postcard layout* — the corrected copy on the 100 × 148 mm sheet; with two or four photos per
    sheet, the photo on screen in the first place and the places the next photos of the list fill.
  Zoom with the zoom control; the line under the image reads the colour under the pointer.
- **Inspector** (right; toolbar button or ⌥⌘I): the rendering intent (*Perceptual* by default;
  *Relative colorimetric* keeps in-gamut colours more exactly), the output format (PNG lossless by
  default, or JPEG), how many photos go on a sheet and the placement on the Postcard, the preview
  options and what the model predicts for the photo on screen.

The toolbar holds the work: **Generate corrected copies** (⌘R) converts every photo in the list
(the originals are not touched); **Print…** (⌘P) and **Save** (⌘S) act on the copies. A banner
under the preview says how the copies were made and that they are temporary (removed after 24
hours unless saved); Save goes to the remembered folder, and the banner offers another folder or
forgetting it. The line at the bottom of the window reports what is happening, with the progress
of a conversion and its **Cancel** button. **Help** opens this guide, the release notes and the
page to report a problem.

The preview is a soft proof: it uses the printer profile's model and your display's profile.
*Simulate paper white* and *Monitor black* (inspector) make it closer to the look of a print on
paper; they change only what you see, not the copies. *Neutral grey behind the photo* (inspector,
or Settings > General; on by default) keeps the same middle grey (L* 50) around the photo in every
theme.

**Themes** (Settings > General): *Neutral grey* is the default — mid-grey panels and a middle grey
(L* 50) around the photo, controls without the accent colour, so that colours and brightness are
judged against a neutral surround, as in darktable. *Light* and *Dark* follow the system's
colours; the photo keeps the middle grey around it, but the light or dark window around the preview
still changes how its colours look, so judge them in the neutral grey theme or in the full-screen
view.

## 3. Full-screen view

Toolbar button with four arrows, **View > Full-screen view** or **⇧⌘F**. The photo is shown at full
resolution on darktable's middle grey (L* 50); the reduced preview appears at once and is replaced
when the full resolution is ready (the view on screen is computed first).

| Key | Action |
|---|---|
| 1 / 2 / 3 / 4 | Original / Without correction / With correction / Compare |
| S | compare side by side |
| Z | fit ↔ 100 % (one image pixel per screen pixel) |
| + / − , pinch | zoom; drag or scroll to move |
| ← / → | previous / next photo (or click a thumbnail at the bottom) |
| I | hide / show the indications |
| Esc | close |

## 4. Statistics

Toolbar button with the bar chart. A separate window that follows the photo in the preview:

- deviation statistics (mean, median, 95th and 99th percentile, maximum ΔE00) with a histogram
  coloured like the ΔE map, and the deviation by lightness zone;
- **ΔE00 distribution** — a waveform-like plot of the deviation along the image width or height,
  or against lightness L* (which tones print worst) or hue (which colours); hovering a strip in
  the width/height plots marks it on the preview;
- **colours and printer gamut** — the a*-b* outline of what the printer can reach against sRGB,
  with the photo's colours and the ones the print makes duller. Seen from above, lightness is
  flattened; **click a hue** (or choose it with the slider) to see the **slice at that hue**:
  lightness against chroma, with the printer's and sRGB's boundaries and the photo's colours of
  that hue, so that you see whether a colour is out of reach because it is too saturated, too
  light or too dark. **Arrows** lead from a colour to the one the model predicts in print, with
  or without the correction: with the Perceptual intent the colours move a little everywhere,
  with Relative colorimetric only the ones outside. The selected hue — and, if you **drag over
  the slice**, a region of lightness and chroma — stays bright on the main window's preview while
  the rest is dimmed; the badge on the preview, **Clear selection** or closing the Statistics
  window clears it;
- the three rendering intents compared on the selected photo, with a suggestion and **Use**;
- a sortable table of all loaded photos (click a row to preview it) and CSV / PDF export.

All figures are predictions of the profile's model computed on a reduced copy, not measurements.

## 5. Printing

**Print…** opens the macOS print dialog for the corrected copies. The app proposes the SELPHY and
its **borderless Postcard (100 × 148 mm)**, and remembers the printer and paper you choose there
for the next time; leave scaling and any colour option off. On the printer, switch **Image
Optimize** off (Setup > Print settings): it is on by default and **returns to on when the printer
switches off**, so consider setting Auto power off to Off. Whether Image Optimize acts on AirPrint
jobs at all is one of the questions the validation assistant answers.

What the app sends is the printer's own raster: the SELPHY prints at 300 dpi only, so each copy is
made into 1181 × 1748 dots for the borderless Postcard (fewer with a border), placed on whole dots,
and only resampled when its size differs (once, with Lanczos in linear light); a landscape picture
is turned a quarter turn without resampling. macOS then has nothing left to scale or convert.
A photo is never stretched: *Fit the whole image* (default) leaves white margins where its
proportions differ from the paper's; *Fill the paper* covers the sheet by cropping the edges.

**Photos per sheet** (inspector): 1, 2 or 4. With two or four, the photos of the list go on the
sheets in order (a last sheet with fewer photos leaves its other places white). The **Postcard
layout** view (shown by itself once the corrected copies are generated) then shows every sheet as it will print; drag a photo onto another place to swap
them, also between sheets, or onto an empty place to move it there — the sheets print as shown,
in that order. **Back to the list order** undoes it; a photo removed from the list leaves its
place empty, and a photo added takes the first empty place. Each is scaled whole
into its part of the sheet — turned if it lies the other way, never cropped or stretched — with a
2 mm white border between the photos and around them; *Image placement* applies to one photo per
sheet only. For the sharpest result, give each photo at least the dots of its place: 1133 × 838
with two per sheet, 554 × 838 with four (1181 × 1748 for a whole borderless Postcard).

Before printing, the app looks at the printer's queue: a paused queue, no paper, an empty ink
cassette or a printer that cannot be reached are reported, and you can still print anyway. After
sending, the status line follows each copy until it has come out, or says why it stopped. If the
state of the queue cannot be read, printing works as before, without these checks.

### Print queue, history, ink and paper

**Window > Print Queue and History** (⇧⌘P, or the tray button in the toolbar) keeps what you
print and what you want to print later.

- **Queue.** With the corrected copies ready, **File > Add to Print Queue** (⌥⌘P, or *Add to print
  queue* in the banner of the copies) keeps the sheets as they would print now: the printer's own
  raster, made with the current settings (intent, BPC, photos per sheet, placement) for the
  printer and paper the print dialog would propose. They stay in the queue across launches, also
  after the temporary copies are removed. Change their order with the arrows, print one, or
  **Print n sheets…** to print them all in order.
- **History.** Every sheet printed from the main window or from the queue is listed with its
  photos, settings, printer, paper and time, and whether it came out (*Printed*), did not
  (*Not printed*, with the reason) or could not be followed (*Sent*). **Print again…** sends the
  same sheet again, dot for dot: nothing is converted, corrected, cropped or rescaled again. The
  15 most recent sheets are kept for printing again (about 3–5 MB each; from 1 to 200 in
  Settings); older ones stay listed.
  *Add to the queue again* puts a copy of a sheet back in the queue.
- **On another paper.** A kept sheet is made for one paper (normally the borderless Postcard).
  If you choose another paper in the print dialog, the whole sheet is fitted into it, proportions
  kept, and the status line says so.
- **Ink and paper left.** Tell the app when you load a **new ink cassette** (36 prints for
  KP-36IP and KP-108IN, 54 for RP-54 and RP-108, 18 for the Card-size label sets) and how many
  sheets you put in the **paper cassette** (up to 18). The app then counts one print and one sheet
  for every sheet it sends, gives them back when the print system reports that a sheet did not
  print, and warns before printing more sheets than are left. Sheets printed from other apps or
  from the printer itself are not counted: correct the count with the small arrows. Validation
  sheets printed by the assistant are counted too.
- **What the printer reports.** The window also shows the ink and paper levels the printer
  itself reports over AirPrint, if it reports any (many photo printers do not).

The queue and the history are kept in the app's own folder (inside the app's sandbox:
`~/Library/Containers/it.spinolo.selphycp1500print/Data/Library/Application Support/SELPHY CP1500 Print/Print records`).
In **Settings > Print queue and history** you can choose another folder: the app then keeps them
in a subfolder named "SELPHY CP1500 Print records" inside it, and moves what it already has there
(a list found there from an earlier choice is kept and merged). *Use the app's folder* moves them
back. If the chosen folder cannot be reached at launch (a disk not connected), the app's own
folder is used until it is back, and the window says so. In the same section, choose how many
printed sheets are kept for printing again (15 by default); lowering the number deletes the
oldest kept sheets at once. Deleting a line or clearing the history deletes only the sheets kept
there, never the originals or the copies you saved.

## 6. Print validation assistant (Advanced menu)

A guided version of [`PHYSICAL_VALIDATION.md`](PHYSICAL_VALIDATION.md), for anyone who wants to
check the correction on their own printer. It takes three sessions, on different days if you like:
the scanner, the printing, and the measuring at least 24 hours after printing (without a scanner:
printing and comparing). The sidebar groups the steps by session, and a saved session reopens at
its first open step; if the saved session ever cannot be read, it is kept aside (not overwritten)
and the assistant says so.

1. **Introduction** — with a flatbed scanner (measured) or without (visual comparison).

*Session 1 · Scanner, any day before printing*

2. **Reference chart** — the edition of your physical ColorChecker: Classic made before November
   2014 (default), from November 2014, the 2005 and 1976 data, the BabelColor average, ColorChecker
   SG before / from November 2014, or your own values (CSV or CGATS).
3. **Scanner check** — scan the ColorChecker, click its four corner patches. The error of the
   scanner chain sets how small a difference between prints can be trusted. The assistant also
   says what the patches tell about the settings (a cast in the greys, white and black too light
   or too dark, colours too saturated or too dull, clipped channels, an 8-bit file), lists every
   patch, and checks the scanner profile itself: an ArgyllCMS profile carries the patches it was
   made from, and one that cannot reproduce them (such as a matrix-only profile made from a TIFF)
   is flagged. **How to set up the scanning software** gives the settings for VueScan 9.8 and the
   ArgyllCMS commands for the profile. The scanner profile you choose is remembered and proposed
   in every new session (it can also be chosen or removed in **Settings > Scanner profile**); the
   report records its name and SHA-256, so that it is clear which profile measured the prints.

*Session 2 · Printing*

4. **Files to print** — the step says how many sheets you will print and what each is for.
   The **test chart**, measured from the scans: V0 as it is (the starting point), V1 corrected
   Perceptual (the main result), V2 corrected Relative colorimetric (which intent works better),
   V3 corrected Perceptual with Image Optimize ON (whether the printer's own processing still acts)
   and V4 as it is with Image Optimize ON (the control for V3); without a scanner only V0 and V1,
   compared by eye. Then up to five **photographs**, one sheet each, with the original and the copy
   corrected Perceptual side by side (which half is which is drawn at random and kept in the key):
   each has a role — what it tests — and is either the test picture that comes with the app or
   one of yours (**Replace…**); **Don't print** leaves a sheet out. The sheets are exported with
   blind codes (P01, P02, …) in random order, plus the print order and a sealed key.
5. **Print session** — **Print the sheets…** prints them from the assistant one at a time, P01
   first, each prepared exactly as the Print button of the main window prints a photo. Before each
   sheet a prompt says how to set Image Optimize on the printer (and when it changes); before the
   first one it also asks to set Auto power off to Off and to use one paper and ink pack; after
   each one it tells you to write its code, and nothing else, on its back. It goes on only once
   the sheet has come out; an interrupted session continues from the first sheet not printed.
   The borderless Postcard is always proposed. If a sheet comes out on another paper (such as the
   Postcard with a border), you choose to go on with that paper — the measurements are not
   affected as long as every sheet is on the same paper, and the report notes it — or to print it
   again on the borderless Postcard; sheets on different papers stop the printing. When the sheets
   are printed, **Print the selected sheets again** reprints any that came out wrong (streaks, a
   jam, Image Optimize set wrong). The step also says until when the prints must rest before
   scanning, and keeps a free record of the conditions for the report.

*Session 3 · Measuring, 24 h after printing* (at least 24 hours)

6. **ColorChecker again** — the same chart scanned again before the prints, with the settings you
   will use for them: compared with the scanner check, it shows whether a setting of the scanning
   software, or the scanner, has changed since.
7. **Chart scans** — choose the scan of each chart print, TIFF or PNG (or a folder with files named
   by code); the corner marks are found automatically, whatever the orientation. A scan saved
   differently from the ColorChecker scan (bit depth, embedded profile, resolution) is flagged.
8. **Photographs** — which print of each pair looks closer to the screen, chosen by code.
9. **Report** — table of the variants with what the model predicted, the pass/fail criteria
   declared beforehand (G1–G4), the intent choice, the photos' verdicts, the two ColorChecker
   checks; export as `REPORT.md` with results in the format of the Python tools in `validation/`.

Scan settings that matter: all automatic corrections off, a 48-bit (16 bits per channel) TIFF or
PNG, 300 dpi or more, the output colour space embedded, and the scanner profile applied once. The
route checked on the owner's scanner (Canon 8800F, VueScan 9.8): VueScan with Scanner color space
**Built-in**, Color balance **None**, Output color space **ProPhoto RGB** embedded; the scanner profile
made with ArgyllCMS from such a scan (`colprof -as`) and chosen in the assistant (ColorChecker
check 2.8 ΔE00). A profile applied inside VueScan works only if VueScan made it (Profile scanner).
Let prints rest 24 hours before scanning.

## 7. Settings

Profile, rendering intent and black point compensation (BPC is always on for Perceptual and
Saturation with a v4 profile, as the ICC specification requires), the folder for the temporary
copies (the system one by default; a chosen folder gets a subfolder "SELPHY CP1500 Print
temporary", and only the app's own sessions older than 24 hours are ever removed from it), the
scanner profile of the validation assistant, language (English / Italiano), interface theme
(**neutral grey**, the default — darktable's grey, recommended when judging colours — light or
dark), the neutral grey behind the photo in the preview, and the reminder shown before printing.

## 8. Limits

- The colour model is the profile's own prediction; prints can differ (paper batch, ink ribbon,
  printer unit, ageing). Only the validation tells how close it gets on your printer.
- The preview depends on your display's profile; an uncalibrated screen limits what it can show.
- Copies are 8-bit files (the printer receives 8 bits); conversions run at 16 bits.
- Very large photos take a few seconds at full resolution (full-screen view, export).
- The ink and paper count is the app's own: it does not know about sheets printed elsewhere,
  and a sheet that jams may have used its print anyway.

## 9. Troubleshooting

| Problem | What to do |
|---|---|
| "can't be opened because Apple cannot check it" | right-click → Open, or the `xattr` command above |
| no preview, message about the profile | choose the profile in Settings again (the file may have moved) |
| thumbnails stay grey | the file cannot be decoded by macOS; check it opens in Preview |
| prints look washed out or too contrasty | check Image Optimize on the printer (it turns itself back on) |
| scanner check far above 5 ΔE00 | read the findings under the result: profile applied twice / not at all, a profile that misses its own patches, wrong chart edition, an automatic scan correction on |
| "ColorChecker again" differs from the scanner check | a setting of the scanning software changed: compare it with the help in the scanner check before scanning the prints |
