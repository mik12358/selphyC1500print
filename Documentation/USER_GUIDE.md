# SELPHY CP1500 Print — user guide

SELPHY CP1500 Print prepares photos for the Canon SELPHY CP1500 using the printer's ICC profile
from Farbenwerk: it converts each photo into the RGB numbers that, after the printer's own fixed
colour processing, should give the colours the photo is meant to have. The corrected copies are
ordinary sRGB-tagged files that you print as usual.

> The correction follows the profile's own model and was checked on real prints measured with a
> scanner: it brings the printed colours closer to the photo. The *Print validation assistant*
> (menu **Advanced**) lets you check it on your own printer.

## 1. Install and first launch

1. Download `SELPHY-CP1500-Print-<version>-macOS.zip` from the GitHub Releases page and unzip it.
2. The app is signed ad hoc and not notarised: the first time, try to open it once, then choose
   **Open Anyway** in System Settings > Privacy & Security (or run `xattr -dr com.apple.quarantine "SELPHY CP1500 Print.app"` in Terminal).
3. The Farbenwerk profile of the CP1500 (`ICC-Profile165-CP1500c.icc`) is **included in the app**
   and used from the first launch: there is nothing to choose. **ICC profile provided by
   https://www.farbenwerk.com.** In **Settings** (⌘,) you can choose another profile with
   **Choose another profile…** or by dragging an `.icc` file onto the profile row; the app
   remembers it, and **Use the built-in profile** goes back to the included one. The report under
   the name tells you whether it looks like a printer profile with the tables the correction needs.

Requirements: macOS 27.0 or later. The printer is added in System Settings > Printers & Scanners;
it prints through AirPrint (USB or Wi-Fi), without a Canon driver.

For macOS 14, 15 or 26 (Apple silicon) there is a separate app with the same functions,
[SELPHY CP1500 Print macOS 14-26](https://github.com/mik12358/selphyC1500print/releases/tag/v2.1.2_macos14-26),
with its own settings, print history and updates. A user reports that version 2.0.4 works on macOS 14. The prints we measured
were made on macOS 27: on an older one, print one sheet first and look at its size and borders. It is opened the
first time in the same way.

## 2. The main window

Until there is something to preview, the window shows the three steps of the work — choose the
printer profile, add the photos, generate then print or save — with the one to do now in
evidence. Then it has three columns:

- **Photos** (left; hide or show it with the sidebar button or ⌃⌘S): add JPEG, JPEG XL, HEIC (as an iPhone
  takes them), AVIF, WebP, PNG or TIFF files with **+**, **File > Add Photos…** (⌘O) or by dragging them in, or send
  them from other apps (see *Photos from other apps and from the iPhone* below) or pick them from
  your own photo server (*Photos from PhotoPrism*, *Photos from Immich*); ↑ and ↓ move through
  the list, ⌫ removes a photo (the trash button at the foot removes them all). Originals are never
  modified. To print only some of the photos, untick the others: they stay in the list, dimmed, with their
  caption, frame and crop, but are not converted, saved or printed until you tick them again. With 2 or 4
  photos per sheet the others close up (see also *A different number on each sheet*, in *5. Printing*). The button with the ticks at the foot of the list turns all of
  them on or off, and the top of the list says how many are not printed. Once the copies are made, each photo says *Copy ready*, *Settings
  changed* when the rendering intent, BPC or the profile changed after they were made, or *Copy to update* when only its
  adjustments did. A small sliders icon beside the name marks the photos that have adjustments.
- **Preview** (centre): choose what to look at in the view menu:
  - *Original* — the file as it is, with its own colours (wide-gamut files keep their gamut), always without
    your adjustments; all the other views show the photo as adjusted;
  - *Without correction* — the expected print if the photo is sent without the printer's correction;
  - *With correction* — the expected print of the corrected copy;
  - *Correction by ΔE* — the photo before the correction, with a ΔE00 slider that starts at the photo's largest
    ΔE00: lowering it replaces, worst first, the pixels whose ΔE00 is above it with the expected
    print with correction (at 0 the whole photo is the corrected print). Beside the slider, the
    share of pixels replaced. The ΔE00 comes from the reduced analysis copy, so the replaced areas
    have soft edges rather than following single pixels;
  - *Compare* — the two expected prints with a draggable divider;
  - *ΔE map* — where the corrected print still deviates (adjustable scale);
  - *Dark zones* — shadows darker than the printer's deepest black;
  - *Out of gamut* — colours the print makes duller;
  - *Postcard layout* — the corrected copy on the 100 × 148 mm sheet; with two or four photos on a
    sheet, every sheet as it will print, each with its own number of photos (see *5. Printing*).
  Zoom with the zoom control; the line under the image reads the colour under the pointer.
- **Inspector** (right; toolbar button or ⌥⌘I): the adjustments of the photo on screen (see *Adjustments* below), the rendering intent (*Perceptual* by default;
  *Relative colorimetric* keeps in-gamut colours more exactly), the output format of the
  copies you save (PNG lossless by default, or JPEG; prints are always made from the lossless copies), how many photos go on a sheet and the placement on the Postcard, the preview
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

### Adjustments

The correction for the printer is automatic and needs none of this. The adjustments are for your own taste, when you want a
photo a little lighter, warmer or livelier. They are at the top of the inspector, for the photo on screen; a click on
*Adjustments* hides or shows them.

![The Adjustments panel: exposure +0.3 EV, shadows +30, temperature +15, the others at 0](images/adjustments.png)

| Slider | To the right | To the left |
|---|---|---|
| **Exposure** (−1.5 to +1.5 EV) | more light on the whole photo; white stays white | less light, white included |
| **Contrast** | lights and darks further apart, around the photo's own mean lightness | closer together |
| **Highlights** | lighter light tones | brings back detail in skies and light clothes |
| **Midtones** | brighter middle tones; white and black stay where they are | darker middle tones |
| **Shadows** | opens up the dark tones | deeper dark tones |
| **Temperature** | warmer (yellower) | colder (bluer) |
| **Tint** | towards magenta | towards green, both to remove a colour cast |
| **Vibrance** | livelier colours, the dull ones most, skin and greys least | duller colours |

All but the exposure go from −100 to +100.

- **Set a value**: move the slider, or click the number and type it. **Double-click the name**, or press the small arrow, to
  go back to 0; **Reset all** puts them all back.
- **Compare**: keep **Hold: without** pressed to see the photo without its adjustments. *Original*, in the view menu, shows the file.
- **Other photos**: the menu with the three dots has *Copy the adjustments*, *Paste the adjustments* and *Apply to all the
  photos*, which asks first if other photos have adjustments of their own.
- **The preview** shows the expected print while a slider moves. The checks, the maps and the statistics follow when it stops.
- **After the copies are made**, a photo you adjust says *Copy to update*. *Print*, *Save* and *Add to print queue* make
  those copies again first, and only those, then go on; **Cancel** meanwhile stops both.
- **What is kept**: the file is never changed. The adjustments stay with the list, and are there again when the app
  opens; a photo removed from the list loses them.

Good to know:

- **White stays the white of the paper.** The SELPHY cannot print anything lighter than its paper, so very light skies and snow
  warm up only a little with *Temperature*.
- **Start with the exposure, then the shadows.** Often nothing else is needed. Several sliders at their ends together flatten
  the tones.
- If a photo looks right on the screen but the print seems dark, try a [test sheet](#test-sheet) before you adjust every photo.

### Photos from other apps and from the iPhone

- **Share menu.** In Photos, the Finder, Preview, Safari (an image, not a page) and the other apps
  with a **Share** button or menu, choose **SELPHY CP1500 Print**: the app opens (or comes to the
  front) with the photos added to the list, as if they had been dropped on it. The photos arrive
  exactly as the sharing app hands them over (Photos gives the original, HEIC included, unless
  its own sharing options say otherwise); the app never changes them. If the entry is missing,
  turn it on in **System Settings > General > Login Items & Extensions > Sharing** (it appears
  after the app has been opened once from the Applications folder).
- **Open With and the Dock.** In the Finder, **right-click a photo > Open With > SELPHY CP1500
  Print**, or drop photos on the app's icon in the Dock. The app is only offered: it never becomes
  the default app for your photos.
- **AirDrop from the iPhone.** The photos AirDrop receives go to the **Downloads** folder (macOS
  does not let you change that). To have them added by themselves, turn on **Settings > Files > AirDrop >
  Add the photos received with AirDrop** and choose Downloads once: while the app is open, every
  photo that arrives there *with AirDrop* joins the list within a couple of seconds. The other
  downloads and the files already there are left alone, and nothing in the folder is moved or
  deleted. With the option off (the default), or with the app closed, open them from Downloads:
  the Finder shows them selected, so **Share > SELPHY CP1500 Print**, Open With, the Dock icon or
  a drag into the window.
- The status line says how many photos were added, and how many files were left out because they
  are not photos the app reads.
- Originals stay read-only. A photo that another app only lends for a moment (Photos and the Share
  menu hand over temporary files) is copied first into the app's own folder of received photos,
  where it stays as long as it is in the list; a photo in your folders (Downloads, Pictures, a disk)
  is used where it is.

### Photos from PhotoPrism

If you keep your photos in [PhotoPrism](https://www.photoprism.app) on your local network, the app
can browse it and download the photos to print. It is off until you turn on **Settings > PhotoPrism
> Use PhotoPrism** (already on if you had connected a server with an earlier version). While it is
off, the sidebar is only the list of photos to print, and the app makes no request to a server and
never reads the Keychain. Turning it off again keeps the address, the app password and the photos
already in the list.

- **Connect once.** In PhotoPrism open *Settings > Account > Apps and Devices* and create an
  **app password with full access** (one limited to WebDAV cannot list the albums). In the app,
  **Settings > PhotoPrism**, turn on **Use PhotoPrism**, write the address as in the browser (e.g.
  `http://192.168.1.110:2342`), paste the app password and press **Test and Save**. The password is
  kept in the macOS Keychain; **Forget** removes address and password. Only addresses on your local network are accepted
  (192.168.x.x, 10.x.x.x, 172.16–31.x.x, a `.local` name...), over plain HTTP or HTTPS. The
  first time, macOS asks whether the app may find devices on the local network: allow it.
- **Browse.** At the top of the sidebar choose **PhotoPrism** (back with **To print**). The sidebar
  lists *All photos*, *Marked photos* and your albums with their cover, date and number of
  photos. **Search albums** finds an album by any word of its title (case and accents ignored);
  the arrows button sorts them **by date** (the day of their newest photo, newest first: albums
  in PhotoPrism have no date of their own, so the app reads it once and remembers it) or **by
  name**. Drag the sidebar's edge to make it wider. The photos of the album fill the window, by
  the day they were taken, **newest first** (as in PhotoPrism) or **oldest first**; the slider
  changes their size. A large album shows its first photos at once while the rest are read
  (*reading…* beside the number of photos); after an error, **Try Again** reads them again.
- **New photos appear by themselves.** While PhotoPrism is shown, the app looks for photos and
  albums added, changed or removed every two minutes and whenever you come back to the app, and
  reads again only what changed: the album list, the dates of the albums changed, and the photos
  on screen if their album (or, in *All photos*, the library) changed. The grid stays where it
  is and the marks stay. The button with the circular arrows at the bottom of the sidebar reads
  everything again at once. Photos copied by hand into PhotoPrism's originals folder appear only
  after PhotoPrism has indexed them.
- **Mark the photos to print.** A click marks a photo (a tick and a blue border) or takes the mark
  off; **Mark the day** marks every photo of a day. The marks are a temporary tag for this
  session: they stay while you browse other albums, **Only marked** shows only the marked photos
  of the album, and *Marked photos* in the sidebar gathers them all. **Show larger** (right-click)
  opens a photo larger, with the arrow keys to go through them and the space bar to mark.
- Each picture says whether it prints softer: **ppi** in orange under 200 pixels per inch with the
  current photos per sheet, placement and frame; **RAW** when the original is a RAW file (then
  PhotoPrism's JPEG of it is printed); a lock when it is private in PhotoPrism.
- **Add to print** downloads the **originals** of the marked photos (full resolution, colour
  profile kept; HEIC and JPEG XL as they are), three at a time, into the app's own folder (at every
  launch those no longer in the list are removed),
  adds them to the list in the order they were taken and goes back to *To print*. A marked photo
  that was deleted on the server meanwhile is left out, and a message says so. The app never
  changes anything in PhotoPrism.
- **What PhotoPrism knows goes into the frames.** A photo added from PhotoPrism arrives with its
  **caption** already written when you gave it a title in PhotoPrism (or, without a title of yours,
  a caption: its first line), and with its **place** for the postmark: the town, else the region,
  else the country. Titles PhotoPrism makes by itself ("Beach / Rome / 2025") and cameras'
  descriptions ("OLYMPUS DIGITAL CAMERA") are left out. Its **date** is PhotoPrism's when
  PhotoPrism knows it (read from the file, typed or corrected in PhotoPrism), not when it only
  guessed it. Everything stays editable in the inspector, and what you typed is never replaced.
- **Already printed.** A green printer mark on a photo (and *Printed on…* in its larger view)
  says it is on a sheet sent to the printer, from the print history; sheets only queued or that
  did not print do not count. Only photos added to the list from PhotoPrism are known, not the same
  photo dragged in from a folder.

### Photos from Immich (experimental)

The app can browse your own [Immich](https://immich.app) server in the same way. This is
**experimental**: it is tested against the official Immich server (versions 3.4 and 4.0) with a small
test library, not yet with a real one. If you use it, please say how it goes in an
[issue](https://github.com/mik12358/selphyC1500print/issues). It is off until you turn on
**Settings > Immich > Use Immich**, and it works beside PhotoPrism: with both on, the sidebar has
a place for each.

- **Connect once.** You need Immich **version 3 or later**. In Immich open *Account Settings > API
  Keys* and create a key with only these permissions: `album.read`, `asset.read`, `asset.view`,
  `asset.download`. In the app, **Settings > Immich**, turn on **Use Immich**, write the address as
  in the browser (e.g. `http://192.168.1.20:2283`), paste the key and press **Test and Save**. The
  key is kept in the macOS Keychain (**Forget** removes it with the address); only addresses on your
  local network are accepted.
- **Browse, mark and add to print** as described above for PhotoPrism. *All photos* is Immich's
  timeline (archived and locked photos are not in it; those partners show in your timeline are);
  the albums are yours and those shared with you.
- **A photo edited in Immich prints as edited** (badge **Edited**). Of a **RAW** original Immich's
  JPEG is printed; unless Immich is set to make full-size pictures it is a smaller preview
  (1440 pixels on the short side), and the app can say how sharp it prints only once it is in the
  list. Every other photo is downloaded as the original.
- **Captions, place and date.** The caption is the first line of the photo's description in
  Immich, the place its town, else the region, else the country (in English, as Immich writes
  them). A photo without a date of its own arrives without one: Immich shows the file's date
  there, which is not when it was taken.
- The automatic check notices photos added or removed; a photo of *All photos* only edited in
  Immich shows the change after the button with the circular arrows.
- **Already printed** photos carry the same green printer mark.
- The app never changes anything in Immich.

### The list is there again

When the app opens, it finds the list as you left it: the photos in their order, the one on
screen, their adjustments and last test sheets, captions and places, the frames of single photos, the part of the photo chosen with *Fill
the paper*, the number of photos on each sheet, the places on the sheets and the photos left out of the print. The corrected copies are not kept: generate them again.

- The photos downloaded from PhotoPrism or Immich are there too, without asking the server again.
- A photo moved or renamed on the same disk is found again. One that was deleted, is in the Trash
  or is on a disk not connected is left out of the list, and the status line says how many.
- To start with an empty list, press **Clear**, or hold **Shift** while opening the app.
- If you close the main window while another one stays open, **Window > Main Window** (⌘0) opens it again
  with its list.
- To turn it off: *Settings > General > Reopen the photos of the last session*.

## 3. Full-screen view

Toolbar button with four arrows, **View > Full-screen view** or **⇧⌘F**. The photo is shown at full
resolution on darktable's middle grey (L* 50); the reduced preview appears at once and is replaced
when the full resolution is ready (the view on screen is computed first). Except in *Original*, the photo has its adjustments,
as they were when you opened the view or moved to that photo.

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

Toolbar button with the bar chart. A separate window that follows the photo in the preview. On
the left, the loaded photos, each with its median ΔE00 and a small box plot on a scale shared by
the list (box: the middle half of the pixels with a line at the median; whisker: up to the 95th
percentile; dot: the largest deviation; a tick at ΔE00 3), so the worst ones stand out:
click one to show it here and in the main window. At the top, four views, one at a time (the
window remembers the last one):

- **Summary** — the key numbers in large tiles (mean, median, 95th and 99th percentile, maximum
  ΔE00, and the share of pixels above 3; the pointer over a tile explains it), the histogram
  coloured like the ΔE map, the deviation by lightness zone, and the three rendering intents
  compared on the selected photo, with a suggestion and **Use**;
- **Distribution** — a waveform-like plot of the deviation along the image width or height, or
  against lightness L* (which tones print worst) or hue (which colours); hovering a strip in the
  width/height plots marks it on the photo under the plot and on the main preview;
- **Gamut** — the a*-b* outline of what the printer can reach against sRGB, with the photo's
  colours and the ones the print makes duller. Seen from above, lightness is flattened; **click a
  hue** (or choose it with the slider) to see the **slice at that hue**: lightness against chroma,
  with the printer's and sRGB's boundaries and the photo's colours of that hue, so that you see
  whether a colour is out of reach because it is too saturated, too light or too dark. **Arrows**
  lead from a colour to the one the model predicts in print, with or without the correction: with
  the Perceptual intent the colours move a little everywhere, with Relative colorimetric only the
  ones outside. The selected hue — and, if you **drag over the slice**, a region of lightness and
  chroma — stays bright on the photo right of the plots and on the main window's preview while
  the rest is dimmed. The main window's preview is dimmed only while the *Gamut* view of the Statistics window can be seen on
  the screen, and a label over the photo says why; behind the main window, or on another view, the photo is shown normally.
  The badge on the preview, **Clear selection** or closing the Statistics window clears the selection. *How to read these plots* explains them when the pointer rests on it;
- **All photos** — a sortable table of every loaded photo over the whole window (click a row to
  preview it).

CSV / PDF export is at the top right in every view, once all the photos are analysed.

For a photo with adjustments, the deviation is that of the print from the photo **as adjusted**, not from the file: a change you
asked for is not an error of the print. While a slider moves the figures wait for it to stop.

All figures are predictions of the profile's model computed on a reduced copy, not measurements.

## 5. Printing

**Print…** opens the macOS print dialog for the corrected copies. The app proposes the SELPHY and its
**Postcard (100 × 148 mm)**, borderless or with a border as chosen in the inspector (see below), and
remembers the printer you choose for the next time (on another printer, the paper too).

Leave scaling and any colour option off, and in particular *Paper Handling > Scale to fit paper
size*: the app turns it off before every print, and if it is turned on in the dialog the app turns it
off again and says so, because macOS would enlarge the sheet and move it towards one corner. On the
printer, switch **Image Optimize** off (Setup > Print settings): it is on by default and **returns to
on when the printer switches off**, so consider setting Auto power off to Off. Measured on the
owner's printer, it does act on the photos the app sends, and makes their colours slightly worse.

### On the printer: Image Optimize and Print Finish

Under *Paper on the SELPHY*, the inspector shows two settings of the printer's own menu:

- **Image Optimize**: *Off* is shown in green, with a tick, because it is right. *On* is shown in orange, because it changes the corrected colours.
- **Print Finish**: Glossy, Semi-gloss or Satin. It is not verified yet whether the finish chosen there
  also applies to prints from the Mac.

The app only reads them; change them on the printer (Setup > Print settings). They are read again every
ten seconds, and when you come back to the app. The first time, macOS asks whether the app may find
devices on the local network: allow it. **Not available** means that the printer is off, asleep or
connected by USB, or that the permission was refused; printing works all the same.

When the setting can be read, the notice before printing speaks of Image Optimize only if it is on. If
you turned that notice off, only the inspector tells you.

### Test sheet

A display shines and paper does not, so the version you prefer on the screen may not be the one you prefer in your
hand. A test sheet puts **four versions of the photo on one Postcard**, each with its number and its values.

![The Test sheet window: what changes at the top, the sheet with the four numbered versions, and the buttons to print it or add it to the queue](images/test-sheet.png)

1. In *Adjustments*, press **Test sheet…**
2. Choose **What changes**. The versions start from the adjustments the photo has now, which are always one of the four:
   - **Exposure**: 0.4 EV less, as it is now, 0.4 and 0.8 EV more;
   - **Temperature**: 50 less, as it is now, 50 and 100 more;
   - **Both**: as it is now, 0.4 EV lighter, 50 warmer, and lighter and warmer together.

   Near the end of a slider the steps go the other way. They are wide on purpose: smaller ones would be lost among the small differences
   between one corner of a sheet and the other.
3. Press **Print…**, or **Add to Print Queue**. It is printed on the paper chosen under *Paper on the SELPHY*, and counts as one sheet.
4. Look at it in good light, best by daylight, and press the best number (**1** to **4**) in *Adjustments*. The photo takes **all**
   the adjustments of that version. You can change your mind: the numbers stay there until you make another test sheet of that photo.

- If you change the rendering intent, the black point compensation or the printer profile afterwards, the app says that the photo will
  not print as on the test sheet: make a new one.
- If you choose the lighter version nearly every time, your display is probably too bright: lower it, and the preview will be
  closer to your prints.
- A test sheet is not a print of the photo: it does not mark it as printed in PhotoPrism or Immich, and it is not checked with the scanner.

### Borderless or with a border

Choose under **Printing > Paper on the SELPHY** in the inspector. The paper in the cassette is the
same; the **Postcard layout** view, the resolution and the queue follow the choice.

- **Postcard (borderless)**, the default: the photo can reach the edge of the paper. To leave no
  white, the SELPHY prints an area a little larger than the paper: about 3 mm more at each side,
  5 mm more at the top and at the bottom. The app sends the sheet at the exact size of that area, so
  the printer has nothing to enlarge. Your photo is placed on the real paper, as the Postcard layout
  view shows it, and the strip outside is filled by continuing the edges: the strip is lost, not the
  photo. The paper can still shift by up to about 1 mm from one print to the next: keep nothing
  important right at the edge. Verified on a scanned print made from the app: the sheet is not resized
  and comes out in the middle of the paper.
- **Postcard (with border)**: the sheet takes about 94 × 139 mm in the middle of the paper, so
  photos are about 6% smaller, with a white border of about 3 mm at the sides and 4 mm above and
  below. The border chosen for two or four photos is added to it. Verified by measuring
  prints: the sheet is not resized and comes out in the middle of the paper.

**The preview in the macOS print dialog** shows the sheet on the paper, as it will come out. When you
press *Print*, the app sends the borderless sheet itself through the printer's queue. Of what the
dialog offers it takes the printer, the paper, the number of copies and black and white; the other
options do not apply. If the print system does not take the sheet, the app says so and prints nothing
another way. **Save as PDF** sends nothing to the printer: the sheet is not counted as printed, and with
several sheets the dialog comes back for each of them, one file at a time.

Choose the paper in the inspector, not in the print dialog, which in macOS 27 does not show the paper
chosen. The app proposes the Postcard of the inspector at every print. If a sheet still goes to the SELPHY on another paper, the app
says so until printing ends: its borders and sizes are not those of the preview. Set the same paper in both and print it again.
A paper the SELPHY does not have, such as an A4 or a 4 × 6 in left from another printer, is never used on it: the app
goes back to the Postcard of the inspector. Copies and black and white hold for one print: the next starts from one copy in colour.

Sheets kept in the queue or the history by earlier versions were made for the printer to enlarge: the
app now enlarges them, once, and they come out at the same place and size as before. For the full
sharpness make them again from the photos.

**Resolution on the sheet.** The inspector (Printing) shows how many of the photo's pixels fall on
each inch of the sheet, for the place it will print on now (photos per sheet, white border, *Fit*
or *Fill*, its frame). The SELPHY prints 300 dots per inch: at 300 or more the photo is as sharp as
the printer prints; below it is enlarged and a little softer. Under 200 pixels per inch (enlarged
more than 1.5 times) the inspector warns and the photo's row in the list says *Low resolution*.

**The photo is resized once, by the app.** The SELPHY prints at 300 dpi only, so the
app makes each copy into the dots of its place on the paper, 1181 × 1748 for a whole borderless Postcard
and 1112 × 1646 for the one with a border, placed on whole dots. It resamples a photo only when its size
differs, and only once (with Lanczos in linear light); a landscape picture is turned a quarter turn
without resampling. The sheet leaves at the exact size the printer works at: on scanned test sheets of these
sizes the SELPHY reproduced it dot for dot, without resizing it. A borderless print made from the app,
scanned and measured, confirms it.
A photo is never stretched: *Fit the whole image* (default) leaves white margins where its
proportions differ from the paper's; *Fill the paper* covers the sheet by cropping the edges.
A 2:3 photo, as most cameras take them, is slightly longer than the paper: borderless, *Fit the whole
image* leaves about 0.7 mm of white along its long sides, and *Fill the paper* leaves none.
With *Fill the paper*, drag the photo in the **Postcard layout** view to choose which part stays
on the sheet (the dimmed part is cut off); **Centre** puts the crop back in the middle. Only the
crop moves: the photo keeps its size and proportions. The position is kept for each photo until
it is removed from the list, and the print uses it.

**White margin around the photo**, the third choice of *Image placement*, prints one photo per sheet
as for an exhibition: whole, on white paper. Two values appear under it in the inspector: **Margin** (2 to
30 mm, 10 at first) and **More below the photo** (0 to 20 mm, 0 at first), for a margin taller at the
bottom, as mounts have it. The margin is measured from the edge of the paper, also on the Postcard with
a border, where the white the printer leaves is part of it. The photo keeps its proportions, so the
margin is the least white there is: with 10 mm a 2:3 photo comes out at 80 × 120 mm, with 10 mm at the
sides and 14 above and below. The inspector says what comes out for the photo on screen. A landscape photo
has its taller margin below it as you look at it, not at the short side of the sheet. The
margin goes with *No frame* only, and the paper can still shift by about 1 mm in the printer.

**Photos per sheet** (inspector): 1, 2 or 4, for all the sheets; a single sheet can also have a number of its own (see
*A different number on each sheet* below). With two or four, the photos of the list go on the
sheets in order (a last sheet with fewer photos leaves its other places white). The **Postcard
layout** view (shown by itself once the corrected copies are generated) then shows every sheet as it will print; drag a photo onto another place to swap
them, also between sheets, or onto an empty place to move it there — the sheets print as shown,
in that order. **Back to the list order** undoes it. Once you have moved photos, one removed from the list leaves its
place empty (unless it was left out of the print), and a photo added takes the first empty place. Each is scaled whole
into its part of the sheet — turned if it lies the other way, never cropped or stretched — with a
white border between the photos and around them (2 mm each by default: set **Between photos**, 0 to 10 mm, and **At the edge**, 2 to 10 mm, in the inspector under Photos per sheet; a wider border only makes the photos smaller; at least 2 mm stays at the edge, because the paper shifts by about 1 mm from print to print); *Image placement* applies to one photo per
sheet only, and not to a photo with a frame. For the sharpest result, give each photo at least the dots of its place: 1133 × 838
with two per sheet, 554 × 838 with four, 1181 × 1748 for a whole borderless Postcard (with a border:
1064 × 787, 520 × 787 and 1112 × 1646).

**A different number on each sheet.** For example, the best photo alone on the first sheet and four small ones on the
second. In the **Postcard layout** view, choose 1, 2 or 4 photos in the menu under a sheet. With one photo per sheet, that view shows
only the sheet of the photo on screen: with more photos in the print, choose **All the sheets** at the top to see them all, and **This sheet** to go back.
- The number in the inspector is for all the sheets without a number of their own, and for new ones. When you change it, a sheet with
  its own number keeps it, with its photos; only the others are laid out again.
- **Fewer photos on a sheet**: those that no longer fit move on to the next sheet, before the photos already there. None is lost.
- **More photos on a sheet**: the new places stay empty, and white. Drag photos onto them, or press **Back to the list
  order**, which fills the empty places in the order of the list and keeps the number of each sheet.
- A sheet whose photos are all removed from the list, or all left out of the print, goes away with its number, and the other sheets stay
  as they are. If the photos were only left out, sheet and number come back with them.
- A sheet with its own number always keeps its own photos, also when you remove or leave out some of those of another sheet. The
  other sheets close up only as far as the next sheet with its own number, so one of them can keep an empty
  place: **Back to the list order** fills it.
- **Same number on every sheet** goes back to the number in the inspector for all of them.
- The white borders are one choice for all the sheets with two or four photos; *Image placement*, with its white margin,
  is one for all the sheets with one photo.
- The resolution of a photo, and *Low resolution* in the list, follow the sheet it is on.

**Repeat each photo** (inspector, under Photos per sheet, and at the top of the Postcard layout
view; off by default): with two or four photos per sheet, every sheet holds copies of one photo,
two or four of the same, with the same white borders, frames and captions: one sheet per photo,
in the order of the list. The menu under a sheet then chooses the copies of that photo, and the number stays with the
photo. While it is on the places cannot be moved; turned off, the arrangement
you had chosen comes back.

### Frames, captions and dates

In the **Postcard layout** view, a strip of cards shows every frame, by group, with its name
(*No frame* by default): either the photo on screen in each frame, as it prints, or a simple
drawing of each frame (its mark and colours), as chosen under *Settings > General > Frame pictures*.
**Click** a picture to give that frame to every photo; with two or four photos per sheet,
**drag** a picture onto one photo of a sheet to give that photo a frame of its own (a small frame
badge marks it; right-click the photo and choose *Use the frame of all photos* to undo it, and a
click on a picture gives every photo the same frame again). Photos with different frames share a
sheet: each part of the sheet takes the background of its own frame, and the white border you
set stays the same. A photo's own frame prints also with one photo per sheet: the preview then
shows a label *Its own frame* in its corner, and the same right-click lets it go. Own frames are
kept with the list, like the captions. The frames:
- **Captions and dates**: *Polaroid* (handwritten caption and date on a wide bottom band),
  *Classic* (serif italic caption, month and year), *Typewriter*, *Discreet date* (date only).
- **Stamps** on a light backdrop: *Classic*, *With value* (caption and year), *With postmark*
  (place and date; with two or four photos per sheet a smaller postmark, beside the stamp or under
  it, and the photo a little smaller to make room). A portrait photo becomes a portrait stamp; two
  or four photos a sheet of stamps.
- **Classic frames**: *Gallery mat* (caption and year), *35 mm film*, *Deckle-edged print* (month in the border),
  *Album corners*, *Washi tape*.
- **Calendar**: the month chosen under the photo, Sundays and holidays in red. The month
  and day names and the national holidays follow the interface language (Italy also with English).
- **Christmas** (*Holly*, *Snowflakes*, *Candy cane*, *Green and gold*, with the greeting in the
  interface language) and **Occasions** (*Birthday* with "Happy Birthday!", *Valentine's Day*).

For the frames that use them (the frame of the selected photo), write a **caption** and a **place** for the selected photo; the
**date** is the one the photo was taken (EXIF), shown below them, and is left out when the photo
has none. A caption or a place too long for its line is written smaller, down to half size, and then cut with an ellipsis (…).
The texts are kept with the list. With a frame the photo is always
printed whole, only made smaller (*Fill the paper* does not apply), with its colours and pixels
exactly as without one; the preview shows every sheet as it prints, each photo in its frame
(drawn from the thumbnails), and the photos can still be dragged between places and sheets. The
colours of the frame, the caption and the postmark are corrected for the printer like the photo,
with the same profile and rendering intent, and white stays paper white. With one photo per sheet
the preview shows them as they are expected to print; the frame pictures and the sheets of two and
four photos show the frame's own colours.

Before printing, the app looks at the printer's queue and, over Wi-Fi, asks the SELPHY itself: a paused queue, no
paper, no ink or a missing cassette, as far as they are known by then, are reported before the photo is sent, and you can still
print anyway (see *What the printer needs* below). If you ask for more
copies in the dialog than the ink or paper left, it asks again. While it prints,
a printer that does not answer yet is *Connecting to the printer…*: over Wi-Fi that lasts a few seconds and
is nothing to worry about; only after half a minute does the app say that it cannot be reached. After
sending, the status line follows each sheet until it has come out, or says why it stopped; it counts sheets
of paper, so three copies chosen in the print dialog are three sheets. A new
print does not stop the app from following the earlier one: the history still records how each of
its sheets ended, also when the app was closed before the end. macOS calls a job completed even when it was cancelled on the printer or the printer was switched off, so
over the network the app also asks the SELPHY. When the printer does not confirm a sheet, the app says to check whether it came
out: the sheet stays *Sent* in the history. If the state of the queue cannot be read, printing works as before, without
these checks.

### What the printer needs

Over Wi-Fi the app asks the SELPHY itself, before and during a print. **Before the photo is sent** it says if the paper or the ink
cassette is missing, or is for another paper size; **Print anyway** is always there. The printer finds out other
problems, such as an empty cassette, only when it starts to print: the app then says them at once in the status line, and
the message goes a moment after you have put things right.

| The app says | What to do |
|---|---|
| No paper: put paper in the cassette. | load paper |
| The paper cassette is missing: put it back. | put it back in the printer |
| The paper cassette in the printer is for another paper size. | use the Postcard cassette |
| The paper in the cassette is of another size. | load Postcard paper |
| The paper is not loaded properly: take the cassette out and put the paper in again. | as it says |
| The paper cover is open: close it. | as it says |
| Paper jam: follow the instructions on the printer's screen. | as it says |
| The ink cassette is used up: put in a new one. | then choose **New ink cassette** in the *Print Queue and History* window, for the count |
| The ink cassette is missing: put it in. | as it says |
| The ink cassette in the printer is for another paper size. | use the ink cassette for Postcard paper |
| The printer does not recognise the ink cassette: take it out and check it. | as it says |
| The paper cassette and the ink cassette are missing: put them in. | as it says |
| The paper cassette and the ink cassette are for different sizes. | use both for Postcard paper |
| Take the finished prints out of the printer. | as it says |
| The printer's battery is flat: connect the power supply. | as it says |
| The printer could not read the picture. | print the sheet again; if it happens again, say so in an [issue](https://github.com/mik12358/selphyC1500print/issues) |
| The printer reports a problem: look at its screen. | the app does not know this one: the printer's screen says more |

Over USB, or when the SELPHY does not answer over the network, the app has only what macOS says: some of these cases then
share one sentence, and a missing cassette is known only after the print has started.

### Print queue, history, ink and paper

**Window > Print Queue and History** (⇧⌘P, or the tray button in the toolbar) keeps what you
print and what you want to print later.

- **Queue.** With the corrected copies ready, **File > Add to Print Queue** (⌥⌘P, or *Add to print
  queue* in the banner of the copies) keeps the sheets as they would print now: the printer's own
  raster, made with the current settings (adjustments, intent, BPC, photos per sheet, placement) for the
  printer and paper the print dialog would propose. They stay in the queue across launches, also
  after the temporary copies are removed; the window stays usable while they are made. Change
  their order with the arrows, print one, or **Print n sheets…** to print them all in order
  (while the queue prints, its sheets cannot be moved or removed). A sheet does not follow what you change later: if you adjust
  its photo again, the queue says so (until the app is closed) and the sheet prints as it was. To print the new version, remove it and add the photo again.
- **History.** Every sheet printed from the main window or from the queue is listed with its
  photos, settings and adjustments, printer, paper and time, and whether it came out (*Printed*), did not
  (*Not printed*, with the reason) or could not be followed (*Sent*). **Print again…** sends the
  same sheet again, exactly as it was: nothing is converted, corrected, cropped or rescaled again. The
  15 most recent sheets are kept for printing again (about 3–5 MB each; from 1 to 200 in
  Settings); older ones stay listed.
  *Add to the queue again* puts a copy of a sheet back in the queue.
- **On another paper.** A kept sheet is made for one paper (normally the borderless Postcard).
  If you choose another paper in the print dialog, the whole sheet is fitted into it, proportions
  kept, and the status line says so.
- **Ink and paper left.** Tell the app when you load a **new ink cassette** (36 prints for
  KP-36IP and KP-108IN, 54 for RP-54 and RP-108, 18 for the Card-size label sets) and how many
  sheets you put in the **paper cassette** (up to 18). Over Wi-Fi, when you take the paper cassette
  out and put it back while the app is open, it asks: *The paper cassette is back: how many sheets are in it now?* Set the number (18 is
  proposed) and press **Count them**, or **Not now**; printing never waits for the answer. **Don't ask again** turns the question
  off, and *Settings > General* turns it on again. A cassette taken out and put back within a few seconds may not be noticed. The app then counts one print and one sheet
  for every sheet it sends (for each copy, when you ask for several in the print dialog), gives them back when a sheet did not
  print, and warns before printing more sheets than are left. Sheets printed from other apps or
  from the printer itself are not counted: correct the count with the small arrows. Validation
  sheets printed by the assistant are counted too.
- **What the printer reports.** The window also shows the ink and paper levels the printer
  itself reports over AirPrint, if it reports any (many photo printers do not).

The queue and the history are kept in the app's own folder (inside the app's sandbox:
`~/Library/Containers/it.spinolo.selphycp1500print/Data/Library/Application Support/SELPHY CP1500 Print/Print records`).
In **Settings > Files > Print queue and history** you can choose another folder: the app then keeps them
in a subfolder named "SELPHY CP1500 Print records" inside it, and moves what it already has there
(a list found there from an earlier choice is kept and merged). *Use the app's folder* moves them
back. If the chosen folder cannot be reached at launch (a disk or network share not connected:
the app does not connect it by itself, so that it never waits for it), the app's own
folder is used until it is back, and the window says so; the sheets queued or printed meanwhile
return to the chosen folder at the next launch that reaches it. If a line of the stored list
cannot be read, only that line is left out (the old file is kept aside and the window says so). In the same section, choose how many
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

The assistant never uses the adjustments: its sheets measure the correction alone.

1. **Introduction** — with a flatbed scanner (measured) or without (visual comparison).

*Session 1 · Scanner, any day before printing*

2. **Reference chart** — the edition of your physical ColorChecker: Classic made before November
   2014 (default), from November 2014, the 2005 and 1976 data, the BabelColor average, ColorChecker
   SG before / from November 2014, or your own values (CSV or CGATS; those of an SG named A1 to N10 can be
   in any order).
3. **Scanner check** — scan the ColorChecker, click its four corner patches. The error of the
   scanner chain sets how small a difference between prints can be trusted. The assistant also
   says what the patches tell about the settings (a cast in the greys, white and black too light
   or too dark, colours too saturated or too dull, clipped channels, an 8-bit file), lists every
   patch, and checks the scanner profile itself: an ArgyllCMS profile carries the patches it was
   made from, and one that cannot reproduce them (such as a matrix-only profile made from a TIFF)
   is flagged. **How to set up the scanning software** gives the settings for VueScan 9.8 and the
   ArgyllCMS commands for the profile. The scanner profile you choose is remembered and proposed
   in every new session (it can also be chosen or removed in **Settings > Colour**); the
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
   one of yours (**Replace…**); a new session starts with the test pictures already chosen; **Don't print** leaves a sheet out. The sheets are exported with
   blind codes (P01, P02, …) in random order, plus the print order and a sealed key.
5. **Print session** — **Print the sheets…** prints them from the assistant one at a time, P01
   first, each prepared exactly as the Print button of the main window prints a photo. Before each
   sheet a prompt says how to set Image Optimize on the printer (and when it changes) and, when the
   printer can be read over Wi-Fi, whether it is already set like that; before the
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
   by code; the charts carry their code, small, in the bottom margin); the corner marks are found
   automatically, whatever the orientation. A scan saved differently from the ColorChecker scan
   (bit depth, embedded profile) is flagged. The resolution written in the file is not compared:
   scanning software derives it from its "printed size" (VueScan: *Output > Printed size*), not from
   the scan; the assistant measures the real resolution from the corner marks instead and flags a
   scan below 150 dpi. After **Analyse**, *Details* under each sheet shows, still without naming the
   variant: mean, median, 95th percentile and maximum ΔE00 with a plain verdict (below 2 very close,
   2–4 close, 4–6 clearly visible, above 6 far; these include the scanner's own error), the mean and
   maximum per patch group, the five patches furthest from their intended colour (intended and
   measured side by side), neutrality of the greys, near-black steps told apart, sheet uniformity,
   paper white and resolution; **Show the alignment** draws the marks found and the measured area
   of every patch on the scan.
8. **Photographs** — which half of each sheet looks closer to the screen. Each photo is shown in
   the step on the preview's middle grey (#777777); **Full screen on grey** opens it on the whole
   screen, on the same grey.
9. **Report** — first a **summary**: the settings for the most faithful prints (pre-correction,
   rendering intent, the printer's Image Optimize), each with its numbers, and what limits the
   measurements (the scanner's error, the shadows it cannot see, the difference from the
   profile's own prediction, given only while the profile chosen in Settings is the one the sheets
   were made with, sheet uniformity). The comparisons are made **patch by patch between
   two sheets** (the scanner's own error largely cancels), on the patches the scanner can measure:
   those darker than its floor plus 4 L\* are left out. Then the tables of the variants with what
   the model predicted, the pass/fail criteria declared beforehand (G1–G4), and **In depth**: the
   paired comparisons, the measurements against the profile's prediction, the mean per patch
   group, sheet uniformity and the worst patches of each sheet. Export as `REPORT.md` with results
   in the format of the Python tools in `validation/`. **For an AI**: one Markdown file
   (`SELPHY validation for AI.md`, also written by the export) with everything an AI needs to
   interpret the session on its own — what to answer (first a summary with the settings for the
   most faithful prints, then a detailed report), the context and the key of the print order,
   the method, the rules for reading the numbers, the app's own conclusions to be checked, and
   every measurement (each patch of each sheet with its intended, measured and predicted colour,
   the two ColorChecker checks, the photos' verdicts and the session notes). Numbers only: no
   scans, photographs or names of your pictures. Save it or copy it and give it to the AI.

Scan settings that matter: all automatic corrections off, a 48-bit (16 bits per channel) TIFF or
PNG, 300 dpi (150 at least; more brings nothing for a dye-sublimation print), the output colour space embedded, and the scanner profile applied once. The
route checked on the owner's scanner (Canon 8800F, VueScan 9.8): VueScan with Scanner color space
**Built-in**, Color balance **None**, Output color space **ProPhoto RGB** embedded; the scanner profile
made with ArgyllCMS from such a scan (`colprof -as`) and chosen in the assistant (ColorChecker
check 2.8 ΔE00). A profile applied inside VueScan works only if VueScan made it (Profile scanner).
Let prints rest 24 hours before scanning.
The prints are made by dye sublimation and the scanner profile on a target with other colorants, so the
colours read on them may not be exact: comparing one sheet with another is more reliable than the figures of
a single one.

### Check a print with the scanner (Advanced menu)

For one of your own photos instead of a test chart, and mainly to **see whether your prints change over
time**, for example after a new ink cassette. It is optional and needs a flatbed scanner, with its profile
if you have one (*Settings > Colour*), or with a scanning program that embeds a profile in the scan.

1. Before printing (or adding to the queue), turn on **I will check it with the scanner** in the inspector,
   under Printing. The app chooses up to 16 even squares on the sheet with **colours as different as
   possible**, always with a grey and a skin tone when the photo has them (told by the colour alone: wood or
   sand can pass for skin). They are 5 mm wide, down to 2.5 mm for a colour found only in small
   surfaces. It keeps them with the sheet in the history. If the photo has few of them (much detail,
   few plain surfaces) it says so, and you can print anyway or cancel. It turns itself off after that print.
2. Let the print rest **at least 24 hours**, then scan it whole with the settings above. Those you noted
   beside the scanner profile (*Settings > Colour*) are shown in the window. It may lie turned
   or a little crooked.
3. Open **Advanced > Check a Print with the Scanner**, choose the print and then the scan. The app finds
   the sheet in the scan by the photo itself; if it cannot, it asks you to click the four corners of the sheet.
4. For each area you see the colour expected and the colour printed side by side, with the difference
   (ΔE00), then the mean and what it means. *Expected* is what the printer's profile predicts for the photo with its adjustments, not the
   photo itself: where the two differ, because the SELPHY cannot reach the colour or the rendering intent moves it, the area says so. Very dark areas are shown
   but left out of the mean, because a flatbed hardly tells them apart.

**Save as PDF…** keeps the check: the sheet with its numbered areas, the result, the colours expected and
printed side by side with their values, the settings of the print and of the scan, and what to keep in mind.

**Print a ColorChecker…**, in the same window, prints the published colours of a ColorChecker on one
Postcard, to check the printer by itself instead of a photo: its even patches are read more reliably. You
can choose the edition: the Classic (before November 2014, the default; from November 2014; the 2005 data;
the BabelColor average) or the SG with 140 smaller patches (before or from November 2014). The edition is written on the sheet and
matters only if you put the print beside a real ColorChecker. Each colour is printed as near as the SELPHY
gets to it, always in the same way whatever intent is chosen for the photos; those of the SG it cannot reach
are marked. Once printed, the sheet is scanned, measured and compared over time like a photo.

Scan the same print again, or print the same sheet again from the history (*Print again…*) and scan that: the
new scan is **compared with the earlier ones** of that sheet, area by area. With the same scanner and
settings most of the scanner's error cancels out, so this says more than the difference from the expected
colours. The app reports a change from 1.5 ΔE00 on average, or 3 in one area.

What to keep in mind: the scan is of a dye-sublimation print, so the colours read may not be exact; up to
about 6 ΔE00 may come from the scanner or the profile as much as from the print. On a sheet with no bare paper the
white cannot be measured and is taken from the printer's profile: a print with a white margin is measured
better. The check never changes a photo or a print. A sheet of the history not marked before printing can be
checked too, as long as it is still kept (*Check another sheet of the history*); without the original photo, the app
cannot say where even a perfect print differs from it. The sheets to check are kept beyond the number set in *Settings > Files*,
until you choose *Forget this check…*, which asks first: all its measurements are deleted.

## 7. Settings

Five tabs:

- **Colour**: the printer profile (the included Farbenwerk one, or another you choose), rendering
  intent and black point compensation (BPC is always on for Perceptual and Saturation with a v4
  profile, as the ICC specification requires), and the scanner profile of the validation assistant
  and of *Check a Print with the Scanner*. Under it, **Scanner settings to remember** is free text for
  the settings the profile was made with: the app shows it wherever it asks for a scan, and
  writes it in the PDF of a check. Each profile has its own text.
- **Files**: the folder for the temporary copies (the system one by default; a chosen folder gets
  a subfolder "SELPHY CP1500 Print temporary", and only the app's own sessions older than 24 hours
  are ever removed from it), the folder of the print queue and history and how many printed sheets
  are kept (see *Print queue, history, ink and paper*), and the photos received with AirDrop (off by
  default; see *Photos from other apps and from the iPhone*).
- **PhotoPrism**: *Use PhotoPrism* (off by default), the address of your PhotoPrism server and its
  app password (see *Photos from PhotoPrism*).
- **Immich**: *Use Immich* (experimental, off by default), the address of your Immich server and
  its API key (see *Photos from Immich*).
- **General**: language (English, Italiano, Deutsch, Français, Español), interface theme (**neutral grey**, the default —
  darktable's grey, recommended when judging colours — light or dark), the neutral grey behind the
  photo in the preview, **Frame pictures** (the selected photo in each frame, as it prints, or
  simple drawings of the frames), *Reopen the photos of the last session* (on by default; see *The
  list is there again*), the reminder shown before printing, *Ask how many sheets are loaded when the paper cassette is put
  back* (on by default), and **Updates**: the daily check for a
  new version (on by default) and *Check Now*.

### Updates

Once a day, when the app starts, it asks GitHub whether a new version has been published (only
the list of releases is requested; nothing about you or your photos is sent). You can also ask at
any time with **SELPHY CP1500 Print > Check for Updates…** or **Check Now** in Settings > General.
When there is a new version, a window shows its number and what changed (the release notes, in
English). **Download** saves the new zip to your Downloads folder, checked against its published
checksum; **Show in Finder** then shows it. Nothing is installed by itself: quit the app, open the
zip and move the new app to Applications, replacing the old one (your settings are kept; the first
time, try to open it once, then choose **Open Anyway** in System Settings > Privacy & Security). **Skip This Version** stops the daily check from
showing that version again; **Later** asks again the next day. To stop the daily check, switch it
off in Settings > General.

## 8. Limits

- The colour model is the profile's own prediction; prints can differ (paper batch, ink ribbon,
  printer unit, ageing). Only the validation tells how close it gets on your printer.
- The size and the position of the prints were measured on the Postcard, borderless and with a border, on one CP1500.
  Another printer may differ a little: if the borders come out clearly uneven, say so in an [issue](https://github.com/mik12358/selphyC1500print/issues).
- The adjustments act on the whole photo: there are no local areas, filters or retouching, and no *Undo* (put a slider
  back to 0, or type the value it had).
- What the adjustments do to the print is the profile's prediction. It has not been measured on prints yet, and no test sheet
  has been printed on a real SELPHY so far: if something looks wrong on paper, say so in an [issue](https://github.com/mik12358/selphyC1500print/issues).
- What the app asks the printer over the network (its settings, what it needs, how a sheet ended) and *Check a print with the
  scanner* were tested with a simulated SELPHY and simulated scans, not yet on a real printer and a real scan. Of the printer's exact messages, only
  that of the missing paper cassette has been seen on a real SELPHY. If
  something looks wrong, say so in an [issue](https://github.com/mik12358/selphyC1500print/issues).
- The preview depends on your display's profile; an uncalibrated screen limits what it can show.
- Copies are 8-bit files (the printer receives 8 bits); conversions run at 16 bits.
- The app reads photos of up to 100 megapixels: a larger one is refused, with a message. Export it smaller first.
- Very large photos take a few seconds at full resolution (full-screen view, export).
- PhotoPrism and Immich are reached only on your local network, not over the internet. Immich is
  experimental: tested with a small test library, not yet with a real one.
- The ink and paper count is the app's own: the SELPHY does not say how much is left. It does not know about sheets
  printed elsewhere, and a sheet that jams may have used its print anyway.

## 9. Troubleshooting

| Problem | What to do |
|---|---|
| "can't be opened because Apple cannot check it" | System Settings > Privacy & Security > **Open Anyway**, or the `xattr` command above |
| no preview, message about the profile | the profile you chose may have moved: choose it again, or **Use the built-in profile** in Settings |
| thumbnails stay grey | the file cannot be decoded by macOS; check it opens in Preview |
| *SELPHY CP1500 Print* missing from the Share menu | open the app once from the Applications folder, then turn it on in System Settings > General > Login Items & Extensions > Sharing |
| PhotoPrism or Immich missing from the sidebar | turn it on in Settings > PhotoPrism or Settings > Immich |
| "The server cannot be reached" | check that the server is running and that its address opens in the browser of this Mac; allow the app in System Settings > Privacy & Security > Local Network |
| PhotoPrism refuses the app password, or refuses access (403) | create a new app password with **full access**, not WebDAV only |
| Immich refuses access (403) | the API key needs all four permissions: `album.read`, `asset.read`, `asset.view`, `asset.download` |
| "version 3 or later is needed" | update the Immich server |
| photos missing from the list when the app opens | they were moved to another disk, deleted, or are on a disk not connected: connect it and add them again |
| borderless: a white border is thinner on one side, or the edge of the photo is cut a little | up to about 1 mm is the paper shifting in the printer; if it is more, check *Scale to fit paper size* in the dialog, and that the sheet was not made with version 1.4 or earlier |
| "The print system did not take the sheet" | nothing was printed: check in System Settings > Printers & Scanners that the printer is there and not paused, then print again |
| *On the printer* says "Not available" | wake the printer and check that it is on the same Wi-Fi network; allow the app in System Settings > Privacy & Security > Local Network (from macOS 15 on; macOS 14 has no such page). Over USB these settings cannot be read |
| on macOS 15, *SELPHY CP1500 Print macOS 14-26* quits when you print | update it to version 2.1.0 or later |
| the print shows only a corner of the photo, much enlarged | update to version 2.0.4 or later: earlier ones could keep the paper of another printer, such as A4 |
| "… is not set up with the SELPHY's papers" | nothing was printed: in System Settings > Printers & Scanners remove the printer and add it again, choosing AirPrint under *Use*; then quit the app and open it again |
| "The printer did not confirm…" | the printer needed something, or stopped answering, before the end: look whether the sheet came out, and use *Print again…* in the history if it did not |
| prints look too dark, or too light | check first that *Image Optimize* is off on the printer; then print a [test sheet](#test-sheet) and choose the best version. If it is always the lighter one, lower the brightness of the display |
| "The photos or the settings changed while the copies were being made" | nothing was printed or saved: give the command again |
| prints look washed out or too contrasty | check Image Optimize on the printer (it turns itself back on) |
| scanner check far above 5 ΔE00 | read the findings under the result: profile applied twice / not at all, a profile that misses its own patches, wrong chart edition, an automatic scan correction on |
| *Connecting to the printer…* for more than a few seconds | wake the printer; after half a minute the app says that it cannot be reached |
| Check a Print with the Scanner: the sheet is not recognised | check that it is the right print, whole and in focus, at 150 dpi or more; then click its four corners as asked |
| "ColorChecker again" differs from the scanner check | a setting of the scanning software changed: compare it with the help in the scanner check before scanning the prints |
