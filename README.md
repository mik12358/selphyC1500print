# SELPHY CP1500 Print: true-colour photo printing for your Mac

**Better colour from your Canon SELPHY CP1500, straight from your Mac, your iPhone, your PhotoPrism or your Immich.**

The SELPHY reads every photo as plain sRGB and applies its own fixed colour processing: skies,
greens and skin tones come out different from what you see on screen. SELPHY CP1500 Print uses
the printer's own ICC profile, measured by Farbenwerk, to pre-correct each photo for that
processing, shows you on screen what the print will look like, and prepares each sheet at the
printer's native 300 dpi, borderless or with a white border. **Your photo is resized only once, by the
app, to the printer's own dots.**

[**Download the latest version**](https://github.com/mik12358/selphyC1500print/releases/latest) ·
[Website](https://mik12358.github.io/selphyC1500print/) ·
[User guide](Documentation/USER_GUIDE.md)

<a href="https://buymeacoffee.com/mich12358"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy me a coffee" height="50"></a>

The app is free. If it gives you better prints, a coffee helps keep it going. ☕

![The main window: the predicted print of a landscape without correction (left) and with correction (right)](Documentation/images/main-window.png)

## What you get

- **Colours closer to your photo.** Each photo is converted from its own profile (sRGB,
  Display P3, Adobe RGB, ProPhoto…) through the CP1500's Farbenwerk profile, at 16 bits per
  channel. The profile is included in the app: there is nothing to set up.
- **See the print before you print.** A soft proof shows the expected print without and with
  the correction, side by side or full screen, on a neutral grey; maps show where the colours still
  differ, which shadows the printer cannot reach and which colours it makes duller.
- **Small adjustments, judged on the print.** A photo a little dark, a little cold? Exposure (in EV), contrast,
  highlights, midtones, shadows, temperature, tint and vibrance, photo by photo. While you move a slider the
  preview shows how the *print* is expected to change, not just the picture on your screen. They are
  optional: leave them at 0 and the app corrects the photo for the printer, as always ([how](#adjust-a-photo-or-let-the-paper-decide)).
- **Not sure? Print a test sheet.** Four versions of the same photo on one Postcard, lighter and darker, warmer
  and cooler, each with its number. Choose the best one on paper, press its number in the app, and the photo
  takes those adjustments.
- **Full sharpness: resized once, by the app.** The app fits each photo to the printer's own dots with a
  high-quality filter, and sends the sheet at the exact size the printer works at, so that there is
  nothing left to enlarge. Verified on scanned prints: the SELPHY reproduces a sheet of that size dot for
  dot, and a print made from the app is not resized and comes out in the middle of the paper ([how we checked](#one-resize-checked-on-paper)).
- **No distortion, no blurry surprises.** The proportions of a photo never change. Before you print,
  the app tells you how sharp each photo will be on its place on the sheet, and marks
  *Low resolution* the ones that would be enlarged too much.
- **Photos from other apps and from the iPhone.** Send them from the Share menu of Photos, the
  Finder, Preview or Safari, open them with the app from the Finder, or let the photos you AirDrop
  from the iPhone join the list by themselves (Settings > Files > AirDrop).
- **Your own photo server, right in the sidebar.** Connect your
  [PhotoPrism](https://www.photoprism.app) or, new and experimental, your
  [Immich](https://immich.app), and browse its albums, with their covers and dates, next to your
  prints. Click the photos you want, then *Add to print*: the app fetches the full-resolution
  originals for you, with their title or description, place and date already written in the captions
  and the postmark. A green printer icon shows the photos you have already printed, new photos and
  albums show up by themselves, and nothing on the server is ever changed.
- **It works with your printer, not just through it.** Over Wi-Fi the app reads *Image Optimize* and *Print
  Finish* from the SELPHY and warns you when Image Optimize would change the colours. It tells you exactly what the
  printer needs, a missing cassette even before the photo is sent, and at the end asks the printer whether the
  sheet really came out
  ([how](#the-app-and-the-printer-talk)).
- **Check a print with the scanner.** Scan a photo you have printed: the app finds it in the scan, measures up
  to 16 of its colours and tells you how close they are to those expected, and whether your prints change
  over time ([how it works](#check-a-print-with-the-scanner)).
- **Borderless, or with a white border.** Both are made in the printer's own
  dots: choose the whole paper, or a slightly smaller photo in a white frame.
- **A white margin, as wide as you like.** For one photo per sheet, equal all around or taller at the
  bottom like an exhibition print: the photo stays whole, only smaller.
- **One, two or four photos per sheet, sheet by sheet.** One print can start with a photo on a sheet of its own and
  go on with four on the next. Drag the photos to the place you want; empty places stay white, and the white border
  between them is yours to choose.
- **Print only the photos you want.** Untick a photo and it stays in the list for another time, with its caption,
  frame and crop.
- **Repeat each photo.** One switch, and every photo gets a sheet of its own with two or four
  copies of itself: wallet prints for the family, mini photos to share, in a single go.
- **Frames, captions and dates.** Polaroid and typewriter captions with the date the photo was
  taken, postage stamps with a postmark, gallery mat, film strip, album corners, a month calendar,
  Christmas, birthday and Valentine frames: drawn around the whole photo, which is only made
  smaller, never cropped. Their colours are corrected for the printer too, like the photo's.
- **Pick up where you left off.** Open the app and your list is there again: the photos with their
  adjustments, captions, frames and places, and the number of photos of each sheet.
- **Print later, print again.** Keep sheets in a print queue, find every sheet printed in the
  history and print it again exactly as it was; the app counts the ink and paper left
  (Window > Print Queue and History), and over Wi-Fi asks how many sheets you loaded when you put the paper
  cassette back.
- **Your originals stay untouched.** The app only reads them and writes corrected copies, which
  you can also save as PNG or JPEG.
- **In your language.** English, Italian, German, French and Spanish, month names and calendar
  holidays included.
- **Find the best settings for your own printer.** The *Print validation assistant* prints a test chart and
  photos in a blind order, measures the prints from scanner scans and tells you which settings give the
  most faithful prints.

![Full-screen comparison of a portrait: without correction on the left, with correction on the right](Documentation/images/full-screen-compare.png)

| Each sheet with its own number of photos | Statistics of the colour deviation |
|---|---|
| ![Three photos on two sheets: one alone on the first, two on the second, with the number of photos chosen under each sheet](Documentation/images/sheets.png) | ![Statistics window with the colour deviation of every photo](Documentation/images/statistics.png) |

**A test sheet, before it is printed**: choose what changes, print it, then press the best number.

![The Test sheet window: four versions of a landscape on one Postcard, numbered from 1 to 4, from −0.4 to +0.8 EV](Documentation/images/test-sheet.png)

**Your PhotoPrism albums in the sidebar**: pick the photos, then *Add to print*.

![PhotoPrism in the sidebar: albums with their covers on the left, the photos by day on the right, three of them marked for printing](Documentation/images/photoprism.png)

**Or your Immich albums** (experimental): the same sidebar, and a photo edited in Immich prints as
edited. It needs Immich 3 or later. So far it has been tested only with a small test library: if you use
Immich, [say how it goes](https://github.com/mik12358/selphyC1500print/issues).

![Immich in the sidebar: albums with their covers on the left, the photos by day on the right, two of them marked for printing](Documentation/images/immich.png)

**Nineteen frames to choose from**, from a polaroid caption to Christmas holly: a click puts one
around every photo, a drag puts it around one photo only.

![A gallery of postcards printed with different frames: polaroid, postage stamp with postmark, film strip, month calendar, Christmas, birthday and more](Documentation/images/frames.jpg)

*Screenshots made by the automated tests, with the test pictures of the validation
assistant: "Tuscan Landscape 6" by Martin Falbisoner (CC BY-SA), "Mother Nature, Summer" by Autumn
Goodman (CC0), "Fresh From the Market" by Anne Preble (CC0) and a copyright-free portrait among
leaves (details and licences in `Packaging/TestPhotos/CREDITS.md`). The PhotoPrism and Immich albums are
stand-in servers whose photos are parts of the same pictures; the frames are drawn by the app.*

## Get started

1. **Download** `SELPHY-CP1500-Print-<version>-macOS.zip` from
   [the latest release](https://github.com/mik12358/selphyC1500print/releases/latest) and unzip it. The app needs
   **macOS 27** or later. It is free, signed ad hoc and not notarised, so the first time
   try to open it once, then choose **Open Anyway** in System Settings > Privacy & Security. For macOS 14, 15 or 26 on Apple silicon there is a separate app
   with the same functions,
   [SELPHY CP1500 Print macOS 14-26](https://github.com/mik12358/selphyC1500print/releases/tag/v2.1.2_macos14-26).
2. **Add the printer** in System Settings > Printers & Scanners. It prints through AirPrint over
   USB or Wi-Fi, with no Canon driver. On the printer, switch **Image Optimize** off
   (Setup > Print settings): it would correct the colours a second time.
3. **Add your photos**: drag them in, send them from Photos or the iPhone, or pick them from your
   PhotoPrism or Immich (turn it on in Settings). Check the preview, adjust a photo if you want to, then
   **Generate corrected copies** (⌘R) and **Print…** (⌘P).

The interface is in English, Italian, German, French or Spanish (Settings > General > Language). Everything is explained
step by step in the [user guide](Documentation/USER_GUIDE.md).

## Adjust a photo, or let the paper decide

The correction for the printer is automatic: it brings the print closer to your photo as it is. The adjustments are for
your taste, when you want the photo itself a little different.

**Eight sliders**, at the top of the inspector, for the photo on screen:

| | |
|---|---|
| **Tones** | Exposure (from −1.5 to +1.5 EV), Contrast, Highlights, Midtones, Shadows |
| **Colour** | Temperature, Tint, Vibrance |

- They act on the whole photo, before the conversion for the printer, and the preview follows them with the expected print.
- Hold **Hold: without** to see the photo without them. Double-click a name to put one back to 0, or **Reset all**.
- From the menu beside *Adjustments* you can copy them, paste them on another photo, or apply them to all the photos.
- **Your file is never changed.** The adjustments stay in the app, with the list.

**A display shines, paper does not**, so the version that looks right on the screen is not always the one you
like in your hand. **Test sheet…** prints four versions of the photo on one Postcard:

1. Choose what changes: the exposure, the temperature, or both.
2. Print it, and look at it in good light.
3. Press the best number, from 1 to 4, in *Adjustments*.

It costs one sheet. All the details are in the [user guide](Documentation/USER_GUIDE.md#adjustments).

## Printing

The app prepares each sheet in the printer's own dots, already placed on the paper, at the exact
size the printer works at.

### Borderless or with a border

Choose in the inspector, under **Printing > Paper on the SELPHY**. The paper in the cassette is the
same Postcard.

| | Postcard (borderless), the default | Postcard (with border) |
|---|---|---|
| Printed area | the whole paper, 100 × 148 mm | about 94 × 139 mm, in the middle |
| White border | none, or the one you choose | about 3 mm at the sides, 4 mm above and below |
| What the app sends | 1248 × 1872 dots, the printer's whole print area: a little larger than the paper | 1112 × 1646 dots, in the middle of the paper |
| Choose it for | photos as large as possible, up to the edge | a white frame around the photo |

**Is a borderless photo cut?** Not by this method. To leave no white at the edges, the SELPHY prints
an area a little larger than the paper, by about 3 mm at each side and 5 mm at the top and at the bottom. The app places your photo on the real paper and fills that extra strip by continuing its edges:
what falls outside is the strip, not the photo. The paper can still shift by up to about 1 mm from
one print to the next.

### One resize, checked on paper

Every resize softens a photo a little, and printing without borders usually hides one: a sheet of the
size of the paper is enlarged by the printer, by about 7% on the CP1500, to go past the edges. The app
avoids it by sending the sheet at the exact size of the printer's print area.

We checked how the printer treats sheets of these sizes, on Postcard test sheets with lines one and two
dots wide and marks at known distances, printed on a CP1500 and scanned:

| | Borderless | With a border |
|---|---|---|
| Distance between the marks, across | 79.9 mm, expected 80 | within 0.2% |
| Distance between the marks, along | 120.5 mm, expected 120 | within 0.2% |
| Fine lines | even, without bands, down to one dot (0.085 mm) | even, without bands, down to two dots |

A resized image would show bands in those lines: the printer reproduced both sheets dot for dot.

**Verified on prints made from the app, too.**

- **Borderless**: a sheet of four photos, scanned and measured. The photos have the size the app gave them,
  within 0.5%, and the sheet is in the middle of the paper to 0.1 mm. The app corrects
  the position by the shift measured on earlier prints; the paper itself can still move by up to about 1 mm.
- **With a border**: measured too. The sheet is not resized and comes out in the middle of the paper.

The method is in
[How it works](Documentation/HOW_IT_WORKS.md) (*Scaling*).

### In the print dialog and on the printer

- **On the printer**: switch **Image Optimize** off (Setup > Print settings). It returns to on
  when the printer switches off, so consider setting Auto power off to Off. Over Wi-Fi the inspector
  shows whether it is on.
- **Printer and paper**: keep the **Canon SELPHY CP1500** and the **Postcard (100 × 148 mm)** that
  the app proposes, borderless or with a border as you chose in the inspector. Choose it there and
  not in the dialog: the print dialog of macOS 27 does not show the paper chosen.
- **The preview in the dialog** shows the sheet on the paper, as it will come out. For a borderless
  sheet the app then takes from the dialog the printer, the paper, the copies and black and white.
- **Paper Handling > Scale to fit paper size: off.** This is what made a sheet of four photos
  come out enlarged by 5% and off-centre in 1.2.5. The app turns it off before every print; if it
  is turned on in the dialog, the app turns it off again when printing begins and warns in the
  status line. You do not need it to print borderless: the choice is in the inspector.
- **Layout**: one page per sheet, border *None*. No colour options: the colours are already
  corrected for the printer.
- **Photos per sheet**: the number in the inspector is for all the sheets. To give one sheet its own, open the
  *Postcard layout* view and choose 1, 2 or 4 photos under that sheet. This is done before printing, not in the dialog.
- **Two or four photos per sheet**: the white border at the edge of the sheet stays at least
  2 mm (the default), because the paper shifts a little from print to print. With a border it is
  added to the white the printer leaves.

### The app and the printer talk

A print does not end when the Mac has sent it. The app follows each sheet until it has come out, and on a
SELPHY connected by Wi-Fi it also asks the printer itself:

- **Before printing: is it ready?** If the paper or the ink cassette is missing, or is for another paper size, the
  app says so before it sends the photo. You can still choose *Print anyway*.
- **Before printing: how the printer is set.** The box **On the printer**, in the inspector, shows whether
  *Image Optimize* is on, in orange because it would change the corrected colours, with where to switch it
  off, or off, in green because that is right; and which *Print Finish* is set. When the app can read that Image Optimize is off, the notice before
  printing no longer mentions it. The app only reads these settings: you change them on the printer.
- **While it prints: messages you can trust.** A printer that takes a few seconds to answer is
  *Connecting to the printer…*, not an error; only after half a minute does the app say that it cannot be
  reached. What needs you is said at once, and exactly: *ink used up* is not *ink cassette missing*, and paper of another
  size, paper badly loaded, a cover open, a paper jam or finished prints to take out each have their own message.
- **When you reload: how many sheets?** Take the paper cassette out and put it back while the app is open, and it asks
  how many sheets are in it now, for its count of the paper left: the SELPHY does not tell how many there are. Printing
  never waits for the answer, and you can turn the question off.

  ![The question in the app: The paper cassette is back, how many sheets are in it now? 18 sheets, Count them, Not now, Don't ask again](Documentation/images/sheets-loaded.png)

- **At the end: did the sheet come out?** macOS calls a print "completed" even when it was cancelled on the
  printer, or when the printer was switched off half way. The app asks the SELPHY: a sheet cancelled or stopped there is
  marked *Not printed* in the history, and when the printer does not confirm a sheet, the app tells you to
  check.

Over USB these questions cannot be asked: printing works as usual, and the app goes by what macOS says, which can be less
exact about what is wrong. The first time, macOS asks whether
the app may use the local network: allow it.

The [user guide](Documentation/USER_GUIDE.md) (*5. Printing*) has the details, the print queue and
the history.

## Check a print with the scanner

Are the colours on the paper the ones expected? Has anything changed since the last ink cassette? With a flatbed
scanner the app can measure it on your own photos (**Advanced > Check a Print with the Scanner**).

![Check a Print with the Scanner: the sheet with its numbered areas on the left, the colours expected and printed side by side on the right](Documentation/images/scan-check.png)

*The window with example measurements.*

1. **Before printing, turn on *I will check it with the scanner*** in the inspector. The app chooses up to 16 small
   even areas of the photo, with colours as different as possible, a grey and a skin tone among them when
   there are any, and remembers the colour expected in each: what the printer's profile predicts.
2. **Let the print rest for at least 24 hours**, while its colours settle. Then scan it whole, at 300 dpi,
   with the automatic corrections of the scanning software off.
3. **Open the scan in the app.** It recognises the photo in the scan by itself, even turned or a little crooked. If it cannot,
   you click the four corners of the sheet.
4. **Read the result.** Each area shows the colour expected and the colour printed side by side, with their
   difference (ΔE00: the smaller, the closer), then the mean and what it means in words.
5. **Repeat it later.** Scan the same print again, or a new print of the same sheet, and the app compares the
   two scans area by area and says whether the prints differ.

You can also **print a ColorChecker** and check that, to follow the printer by itself, and **save every check as
a PDF**.

**How far to trust it.** Comparing prints over time is what it does best: with the same scanner and the same
settings, most of the scanner's own error cancels out. A single result is less certain, because the scanner and its
profile can account for differences of up to about 6 ΔE00. The check needs a scanner profile, chosen in
Settings > Colour or embedded in the scan. It never changes a photo or a print. All the steps are in the
[user guide](Documentation/USER_GUIDE.md#check-a-print-with-the-scanner-advanced-menu).

## Good to know

- **Checked on real prints.** Corrected and uncorrected prints were measured with a scanner: the
  correction brings the colours closer to the photo. The preview remains the profile's prediction,
  not a print proof. The evidence is in the [roadmap](Documentation/ROADMAP.md) (track P).
- **The adjustments and the test sheet are new.** The change you see in the preview is what the printer's profile
  predicts: it has not been measured on prints yet, and no test sheet has been printed on a real SELPHY so far. If one of
  them does not look right on paper, [say so](https://github.com/mik12358/selphyC1500print/issues).
- The size and the position of the prints were measured on real prints, borderless and with a border, on one
  CP1500. Another printer may differ a little.
- What the app asks the printer and the scanner check are recent. They were tested with a simulated SELPHY and
  simulated scans, not yet on a real printer and a real scan; of the printer's exact messages, only that of the missing
  paper cassette has been seen on a real SELPHY. If something looks wrong,
  [say so](https://github.com/mik12358/selphyC1500print/issues).
- The app for macOS 14 to 26 is made from the same code, with its own settings, print history and updates. A user reports that
  version 2.0.4 works on macOS 14; the prints we measured were made on macOS 27, so print one sheet first and look at its size and borders.
- For the best results, give the app the photo as it leaves your editor (16 bits, profile
  embedded), judge colours on a calibrated display, and print from the app rather than from
  the saved copies. The adjustments are for a last touch, on the whole photo: they do not replace an editor. More tips in [How it works](Documentation/HOW_IT_WORKS.md).
- The print queue and the history keep each sheet as the printer's raster (a PNG of about
  3–5 MB) in the app's own folder, or in a folder chosen in Settings; the 15 most recent printed
  sheets are kept for printing again (adjustable).
- Nothing about you or your photos is sent over the network. Once a day the app asks GitHub
  whether a new version is out (you can turn it off in Settings > General); if there is one it
  shows what changed and downloads the new zip when you ask. Nothing is installed by itself.
  On your local network the app asks the SELPHY for its settings (*Image Optimize*, *Print Finish*), what it needs
  (paper, ink, covers) and whether your sheets came out.
  If you connect a PhotoPrism or Immich server (in Settings), the app also talks to that server,
  on your local network, and only reads from it; its password or key stays in the macOS Keychain.
- To start with an empty list instead of the last one, hold Shift while opening the app, or turn off
  *Reopen the photos of the last session* in Settings > General.
- The colours of the frames are checked against the printer's profile, not on test prints. The
  German, French and Spanish texts have not been reviewed by native speakers yet, and the user guide
  is in English.

## ☕ Support the project

SELPHY CP1500 Print is free, with no ads and no subscriptions. If it gives you better prints and
you would like to support its development, **[buy me a coffee](https://buymeacoffee.com/mich12358)**.
Thank you!

<a href="https://buymeacoffee.com/mich12358"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy me a coffee" height="50"></a>

## Credits

- **ICC profile provided by https://www.farbenwerk.com.** The Farbenwerk profile of the SELPHY
  CP1500 (`ICC-Profile165-CP1500c.icc`) is included in the app and in this repository with
  Farbenwerk's written permission, for as long as the app is free and not offered commercially. A
  fork that wants to sell the app needs its own agreement with Farbenwerk.
- Colour engine: [LittleCMS](https://www.littlecms.com) 2.20 (MIT), vendored in `Sources/CLittleCMS`.
- Test pictures of the validation assistant: see `Packaging/TestPhotos/CREDITS.md`.

## License

The code of SELPHY CP1500 Print is open source under the [MIT License](LICENSE),
© 2026 Michele Spinolo. These files are **not** covered by it and keep their own terms:

- **`ICC-Profile165-CP1500c.icc`, the Farbenwerk profile of the SELPHY CP1500.** It belongs to
  Farbenwerk and is included only with their written permission, for this app, for as long as it
  is free and not offered commercially. The MIT License grants no rights to it: to use it
  elsewhere, or in a fork that is sold, ask Farbenwerk.
- **LittleCMS** in `Sources/CLittleCMS`: MIT License, © Marti Maria Saguer (its own `LICENSE`
  file).
- **The test pictures** in `Packaging/TestPhotos` and the pictures made from them (README and
  website): the licences listed in `Packaging/TestPhotos/CREDITS.md` (the landscape is
  CC BY-SA).

Canon and SELPHY are trademarks of Canon Inc.; this app is not made or endorsed by Canon.

## For developers

A native SwiftUI app (Swift 6), with a portable colour core in C on LittleCMS that also builds and
is tested on Linux.

```sh
swift build && swift run
SELPHY_TEST_PRINTER_PROFILE="$PWD/ICC-Profile165-CP1500c.icc" swift test
scripts/make-app.sh     # sandboxed, ad-hoc signed .app
```

Building needs Xcode 27.2 (Swift 6.4). For the colour pipeline, the tests, the build and the
files the app writes, see [How it works](Documentation/HOW_IT_WORKS.md). Releases are described
in [RELEASE.md](Documentation/RELEASE.md), and the history is in [CHANGELOG.md](CHANGELOG.md).
