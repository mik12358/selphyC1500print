# Changelog

Versioning: `0.0.x` pre-releases while verification is incomplete; `1.0.0` only once the
checklist in `Documentation/RELEASE.md` is fully ticked.

## [Unreleased]

### Documentation
- The website has a *What's new* section, with the new features version by version. It is made from the *Highlights* of this
  file by `scripts/make-whats-new.py`.

## [2.2.0 for macOS 14-26] - 2027-01-03

SELPHY CP1500 Print for Macs with Apple silicon and macOS 14, 15 or 26. If your Mac has macOS 27, use the normal 2.2.0. The same news: photos per sheet chosen sheet by sheet, exact messages from the printer, how many sheets are loaded, and many fixes.

### Good to know
- The sizes and borders of the prints were measured on macOS 27. On an older macOS, print one sheet first and look at
  its size and borders; if something is off, [say so](https://github.com/mik12358/selphyC1500print/issues) with your
  macOS version.

### What it is
- **The same app as 2.2.0**, with everything new in it (see [its notes](https://github.com/mik12358/selphyC1500print/releases/tag/v2.2.0)), made from the same code.
- **A separate app**, *SELPHY CP1500 Print macOS 14-26*: it can stay beside the normal one, with its own settings, print
  history and server passwords. Nothing is carried over from the normal app.
- **Its own updates**: it offers only new versions made for macOS 14 to 26, and the normal app never offers this one.

### First opening
The app is not notarised by Apple. On macOS 14, right-click it and choose *Open*. On macOS 15 and 26, try to open it
once, then go to *System Settings > Privacy & Security* and choose *Open Anyway*.

## [2.2.0] - 2027-01-03

Photos per sheet chosen sheet by sheet, exact messages from the printer over Wi-Fi, how many sheets are loaded, a faster window with long lists, and many fixes.

### Highlights
Every sheet its own layout, and a printer that says what it needs.

- **Photos per sheet, sheet by sheet**: one photo on the first sheet, four on the next, all in one print. [See how](https://mik12358.github.io/selphyC1500print/#layouts)
- **Exact messages from the printer**: over Wi-Fi the SELPHY itself says what it needs, such as paper, ink or an open cover. [See how](https://mik12358.github.io/selphyC1500print/#printer)
- **How many sheets are loaded**: put the paper cassette back and the app asks, so its count of the paper left stays right. [See how](https://mik12358.github.io/selphyC1500print/#queue)

### Added
- **Photos per sheet chosen sheet by sheet**: in the *Postcard layout* view each sheet has its own number under it (1, 2 or
  4), for example one photo on the first sheet and four on the second. The number in the inspector is for all the sheets
  that have none of their own, and for new ones. When a sheet takes fewer photos, those left out move on to the next sheet; when it takes more, the
  free places stay empty until they are filled (by dragging, or with *Back to the list order*, which keeps each sheet's
  number). *Same number on every sheet* goes back to one number for all. A number stays with its sheet's photos when the
  inspector's changes, or when photos of other sheets are removed or left out. With *Repeat each photo* the number is that of the
  copies of each photo. *Repeat each photo*, the white borders and the white margin around the photo stay one choice for all the sheets of their kind.
- In the *Postcard layout* view, *This sheet* or *All the sheets*, also with one photo per sheet.
- **Exact messages from the printer** (over Wi-Fi): the SELPHY itself is asked what it needs. Before printing the app says that the
  paper or ink cassette is missing or is for another paper size (*Print anyway* is still there); while a sheet prints,
  ink used up, ink missing, paper of another size, paper badly loaded, cover open, finished prints to take out, flat battery
  and more each have their own sentence, instead of a general one. Over USB, or when the printer does not answer, the messages are those of before.
- **How many sheets are loaded**: when the paper cassette is taken out and put back, the app asks how many sheets are in it now, for
  its count in *Print Queue and History*. Over Wi-Fi, while the app is open; printing does not wait for the answer. It can be turned off
  (*Don't ask again*, or Settings > General).

### Fixed
- With a photo left out of the print, an empty place chosen for another could leave a whole empty sheet among those shown (never printed).
- **Long captions no longer run off the print**: a caption (or the place in the postmark) too long for its line is written smaller, down
  to half the size, and only beyond that cut with an ellipsis. On the stamp it no longer runs over the year. Captions that already fitted print as before.
- A photo of the last session opened again from the Finder, or shared to the app, while the app starts keeps its caption, frame,
  crop and copies (they were lost), and the arrangement of the sheets comes back also when all the photos were opened that way.
- A picture dragged from a web page that comes only as an address is no longer added as a photo that cannot be read.
- A photo of more than 100 megapixels is refused with a message that names it and says the limit.
- The chosen folder for temporary copies deleted, or its disk disconnected, while the app is open: the copies go to the system's folder, with
  the message there already was, instead of failing.
- Print queue and history: when the lists of two folders are brought together, the old file is kept aside if something in it could not
  be read, as at launch; and one unreadable sheet no longer makes one more copy of the list, and the same warning, at every launch until the list next changes.
- Print queue and history: a chosen folder that could not be remembered for the next launch no longer takes the sheets with it.
- With no printer at all on the Mac, the message says that the printer is not there, not that the print system does not answer.
- **Photos no longer stay dark in the main window** after a hue was selected in the Statistics window: the preview is dimmed only while the
  *Gamut* view of that window can be seen on the screen, and the label over the photo says why. Only the preview was dark, never copies or prints.
- Validation assistant: a new session starts with the test pictures of the app already chosen, as its text says; clicking the
  ColorChecker edition already chosen no longer deletes its measurements; a sheet printed again, or sheets made with another printer
  profile, no longer keep the scan of the earlier ones; the reports are entirely in English in every language of the app, as they
  were meant to be (the findings on the scanner and the name of the ColorChecker were not).

### Changed
- Before printing, what the Mac remembers of paper, ink and covers from the last print no longer counts when the SELPHY itself answers.
- With one photo per sheet the photos print in the order of the list, also after they were moved with 2 or 4 per sheet.
- With long lists of photos the main window answers faster: the arrangement of the sheets is worked out once each time it is drawn, not
  up to ten times. The corrected copies and the prints are the same, bit by bit.

## [2.1.2 for macOS 14-26] - 2026-12-30

SELPHY CP1500 Print for Macs with Apple silicon and macOS 14, 15 or 26. If your Mac has macOS 27, use the normal 2.1.2. The same news: fixes only, for photos left out of a print, very long file names, the validation assistant and the statistics.

### Good to know
- The sizes and borders of the prints were measured on macOS 27. On an older macOS, print one sheet first and look at
  its size and borders; if something is off, [say so](https://github.com/mik12358/selphyC1500print/issues) with your
  macOS version.

### What it is
- **The same app as 2.1.2**, with everything new in it (see [its notes](https://github.com/mik12358/selphyC1500print/releases/tag/v2.1.2)), made from the same code.
- **A separate app**, *SELPHY CP1500 Print macOS 14-26*: it can stay beside the normal one, with its own settings, print
  history and server passwords. Nothing is carried over from the normal app.
- **Its own updates**: it offers only new versions made for macOS 14 to 26, and the normal app never offers this one.

### First opening
The app is not notarised by Apple. On macOS 14, right-click it and choose *Open*. On macOS 15 and 26, try to open it
once, then go to *System Settings > Privacy & Security* and choose *Open Anyway*.

## [2.1.2] - 2026-12-30

Fixes only: photos left out of a print, very long file names, the validation assistant, the statistics, and figures and dates in the language of the app.

### Fixed
- **Photos left out of a print** (2 or 4 per sheet, after moving photos between places): removing one of them from
  the list left an empty, white place on the printed sheets. The others now stay where they are shown.
- After *Back to the list order*, removing a photo left its place empty; the sheets now follow the list again, as
  before any photo was moved.
- Removing a photo left out while the copies are generated no longer stops the conversion of the others, and
  *Cancel* no longer says that the list has changed when it has not.
- Ticking or unticking a photo while the copies are being saved no longer hides how the saving ended.
- **Very long file names**: a sheet whose photo has a name longer than 255 bytes (about 85 Chinese or Japanese
  characters) could be reported as *not confirmed* although it had printed, because the print system does not take
  such a name; and a name close to the longest a disk allows stopped the conversion. Both names are now shortened.
- **First opening**: the update window, the README, the guide and the site said to right-click the app and choose
  *Open*, which macOS 15 and later no longer offer. They now say *System Settings > Privacy & Security > Open Anyway*.
- **Validation assistant, scanner profile**: a profile chosen that could no longer be read (deleted, or on a disk not
  connected) was silently replaced by the one embedded in the scan, while the report named the chosen one. Now nothing
  is measured and the assistant says why.
- Validation assistant: the print order, the photographs and the session can no longer be changed while the sheets
  print or the files are written: a code could have ended up on another sheet than the one it stands for.
- Validation assistant: another scan, point, reference or profile chosen while a scan is measured is no longer given
  the result of the one before.
- Validation assistant: a photograph that can no longer be found is reported when the files are exported. Its sheet
  was left out without a word, and printing then stopped there, however often the files were exported.
- Validation assistant: choosing *with* or *without a scanner* after making the print order, before exporting the
  files, makes the order again; the number of sheets announced was not the number printed.
- Validation report: the five patches furthest from the intended colour are now always five (those the scanner cannot
  measure were taken away after counting); the two ColorChecker checks are no longer said to use different profiles
  after a change of language; the file for an AI gives the SHA-256 of the printer profile, which was always *unknown*.
- **Statistics**: a photo that cannot be read is said so in *Distribution*, *Gamut* and the comparison of the intents,
  which said *Computing…* for ever; the colours of the photo before no longer stay in the gamut plot meanwhile.
- **Gallery mat** frame: the year the photo was taken is printed after the caption, but the preview could leave it out.
  It now shows it, and the date appears below the caption field as for the other frames that write it.
- **Statistics**: *Export CSV…* and *Export PDF…* wait for the analysis to end. Pressed before, they saved only the
  photos analysed so far without saying so.
- Statistics, PDF: long names (Chinese and Japanese ones above all) and long error messages no longer run over the
  figures or off the page; the advice on the rendering intent goes on a second line when it needs one.
- **Figures and dates** in the interface and in the Statistics PDF follow the language of the app: *4,5* and *4.5*
  stood side by side in Italian, German, French and Spanish, and some dates were in the language of the Mac.
- Validation assistant: the sheets are found, and printed, also after the folder that holds the exported files was
  moved or renamed; it said they were not there.
- Validation assistant: with several scans of one sheet in the folder (*P05.tif* and *P05 old.tif*), the one named by
  the code alone is taken; it could be either.
- Validation report: the profile's prediction is compared only with sheets made with that same profile. After another
  one was chosen in Settings, the measurements were compared with its prediction; now the report leaves it out and
  says why.
- Validation assistant: the line with the mean, median and largest deviation of a scan is translated.

## [2.1.1 for macOS 14-26] - 2026-12-29

SELPHY CP1500 Print for Macs with Apple silicon and macOS 14, 15 or 26. If your Mac has macOS 27, use the normal 2.1.1. The same news: photos left out of a print without removing them from the list, and no more false "The printer cannot be reached".

### Good to know
- The sizes and borders of the prints were measured on macOS 27. On an older macOS, print one sheet first and look at
  its size and borders; if something is off, [say so](https://github.com/mik12358/selphyC1500print/issues) with your
  macOS version.

### What it is
- **The same app as 2.1.1**, with everything new in it (see [its notes](https://github.com/mik12358/selphyC1500print/releases/tag/v2.1.1)), made from the same code.
- **A separate app**, *SELPHY CP1500 Print macOS 14-26*: it can stay beside the normal one, with its own settings, print
  history and server passwords. Nothing is carried over from the normal app.
- **Its own updates**: it offers only new versions made for macOS 14 to 26, and the normal app never offers this one.

### First opening
The app is not notarised by Apple. On macOS 14, right-click it and choose *Open*. On macOS 15 and 26, try to open it
once, then go to *System Settings > Privacy & Security* and choose *Open Anyway*.

## [2.1.1] - 2026-12-29

Leave photos out of a print without removing them from the list, and no more false "The printer cannot be reached" before printing.

### Highlights
- **Leave photos out of a print**: untick a photo and it stays in the list, with its caption and frame, until you want it again.

### Added
- **Leave photos out of a print** without removing them from *To print*: untick a photo in the list and it stays
  there, dimmed, with its caption, frame and crop, but is not converted, saved or printed until you tick it again.
  With 2 or 4 photos per sheet the others close up, and it goes back to its place when it returns. The button at the
  foot of the list ticks all the photos or none; the list says how many are not printed, also when the app is opened
  again.

### Fixed
- Before printing, the app could say that the printer cannot be reached although it was there, and the sheet then
  printed: it trusted what the Mac remembered of an earlier job. It no longer stops a print for that. If the printer
  really does not answer, the app shows *Connecting to the printer…* and warns after half a minute; and it does not
  warn while the SELPHY itself answers. Paper, ink, covers and a paused queue are still reported before printing.

## [2.1.0] - 2026-12-29

The app talks with the printer better: it shows the SELPHY's own settings, says more exactly how each sheet ended, and can check a printed photo with your scanner. Also a white margin around the photo, and many fixes to printing.

### Highlights
The printer's own settings in the app, and prints checked with your scanner.

- **On the printer**: see over Wi-Fi whether Image Optimize is on, before it changes the colours. [See how](https://mik12358.github.io/selphyC1500print/#printer)
- **Check a print with the scanner**: the colours on the paper beside those expected. [See how](https://mik12358.github.io/selphyC1500print/#scanner)
- **White margin around the photo**: from 2 to 30 mm, for one photo per sheet.

### Added
- **On the printer**, in the inspector under *Paper on the SELPHY*: whether **Image Optimize** is on in the
  printer's own menu, with where to switch it off, and which **Print Finish** is set. Read over Wi-Fi, never
  changed by the app; "Not available" when the printer does not answer or is on USB, and printing works as
  before. macOS asks once for access to the local network. Not verified yet: whether the finish also applies to
  prints from the Mac.
- **White margin around the photo**, for one photo per sheet (*Image placement*): 2 to 30 mm from the edge of
  the paper, equal all around or taller below the photo (up to 20 mm more). The photo stays whole, with its
  proportions; the inspector says its size and the white on each side. Kept with the sheet in the history.
- **Check a Print with the Scanner** (*Advanced* menu, optional): turn on *I will check it with the scanner* before
  printing, and the app chooses even areas on the photo, with colours as different as possible; a day later it finds the sheet in your scan, compares
  the colours printed with those expected and, above all, with earlier scans of the same sheet. The app and the
  guide say that scans of dye-sublimation prints may not be exact in colour. Photos and prints are never changed.
  Tested on simulated scans, not yet on a real one.
- **Print a ColorChecker** from the same window, to check the printer by itself: Classic or SG, in the edition you
  choose. Its patches are measured and compared over time like the areas of a photo.
- **Save as PDF…** for a check: the sheet with its areas, the colours expected and printed, the differences and the
  settings of the print and of the scan.
- **Scanner settings to remember** (*Settings > Colour*): free text beside the scanner profile, shown wherever the
  app asks for a scan and written in the PDF.

### Changed
- The notice before printing speaks of *Image Optimize* only when it is on, or when it cannot be read; the prompts
  of the validation assistant say whether the printer is set as the sheet needs.
- While a sheet prints, a printer that does not answer yet is *Connecting to the printer…* instead of "The printer
  cannot be reached", in the main window, the print queue and the validation assistant. The warning comes
  only after half a minute. Paper, ink and covers are still reported at once.
- *Image placement* above the Postcard layout view is a menu, as in the inspector.
- Lighter previews: the predictions only the gamut slice of the Statistics window shows are no longer made for
  every photo, and going quickly through the list stops the previews of the photos left behind. The images
  and the numbers are the same as before.

### Fixed
- The main window closed while another one stays open can be opened again (**Window > Main Window**, ⌘0), with its list.
- Reference values for the ColorChecker: a CGATS file with a row shorter than the others made the app quit; files saved
  by a spreadsheet are read; "nan" is refused; an SG listed along the rows (A1, B1…) is put in its order.
- **AirDrop**: a photo deleted from the folder and received again joins the list again.
- A thumbnail, or a scan of the ColorChecker, that takes longer to read no longer appears in the place of the one chosen after it.
- *Check a Print with the Scanner*: a sheet printed while a scan waits for its corners no longer takes its place.
- Emptying the list also forgets the places on the sheets, so a new list starts in its own order.
- Saving many copies no longer blocks the window.
- The date on a photo taken in the hour skipped by daylight saving time is read, and the typewriter date uses the
  usual calendar and digits whatever the Mac is set to.
- A print stopped because the **paper cassette is missing** now says so.
- The scanner check of the validation assistant compared the patches of a **ColorChecker SG** with the reference
  values in the wrong order, so the result was far too bad. The Classic was not affected. A result kept in a
  session already begun is put right by itself.
- **A sheet that did not come out was called "printed"**: macOS reports as completed also a job cancelled on the
  printer, or lost when it was switched off half way. On a SELPHY reached over the network the app now asks the
  printer too. A sheet cancelled or stopped there is *Not printed*; when the printer needed something or stopped answering and does not confirm the
  sheet, the app says to check whether it came out. A printer switched off while it prints is reported.
  Tried with a simulated printer, not yet on a real one.
- **Papers of about the same size left from another printer**, such as 4 × 6 in or 10 × 15 cm, passed for a paper of the SELPHY.
  The Postcard now takes their place.
- A **Card or L paper** chosen once stayed for the next prints without a word. The app now proposes the Postcard at every print,
  and warns when a sheet goes out on another paper.
- **Copies and black and white** chosen in the print dialog came back in the next print. They now hold for one print.
- The **ink and paper count** gave back more than it had taken when sheets sent beyond what was left did not
  print, and forgot the sheets still to come out when a new cassette was loaded.
- The warning about too little ink or paper takes in the copies chosen in the print dialog.
- Sheets still printing when the app was closed stayed *Sent* for ever: they are followed again at the next launch.
- *Stop* in the validation assistant while a sheet prints: that sheet is now followed to its end, and no longer printed
  a second time.
- A problem of the printer that the app does not know is now reported ("look at its screen").
- Each sheet leaves the print queue as soon as it is sent, so an app closed half way does not print it twice.
- *Print again* no longer loses the line in the history when other prints are made while its dialog is open.
- The message about a printer without the SELPHY's papers now says to reopen the app after adding the printer again.
- A print of several sheets from the main window goes in the history **sheet by sheet**, not all at the end: an app
  closed half way knows what it has printed, and the ink and paper count stays right.
- Two sheets with the same title still printing when the app was closed no longer swap how they ended.
- A single question lost on the Wi-Fi at the end of a sheet no longer makes it *not confirmed* when the printer says it
  is printed.
- A sheet that printed well was said to be cancelled if one with the same title had been cancelled earlier and the
  printer did not list the new one, and *not confirmed* after a short loss of the network. The app now looks at when
  each job finished, asks again for a moment, and waits up to 45 seconds for a printer out of reach.
- A **page range** or **several pages per sheet**, left in the print dialog or in a preset, no longer reaches the
  sheets: a sheet is always one whole page, and the dialog no longer offers the range.
- A printer removed from System Settings while the app is open is now named in the message.

### Faster, with the same dots
- The sheets of a print are made while the windows stay responsive, and the resampling uses all the processors. The
  automatic tests compare the dots with those made as before. A long print no longer keeps every sheet in memory.

The colour correction is unchanged.

## [2.1.0 for macOS 14-26] - 2026-12-29

SELPHY CP1500 Print for Macs with Apple silicon and macOS 14, 15 or 26. If your Mac has macOS 27, use the normal 2.1.0. No longer experimental: a user reports that version 2.0.4 works correctly on macOS 14.

### Good to know
- The sizes and borders of the prints were measured on macOS 27. On an older macOS, print one sheet first and look at
  its size and borders; if something is off, [say so](https://github.com/mik12358/selphyC1500print/issues) with your
  macOS version.

### Fixed
- **On macOS 15 (Sequoia) the app quit as soon as you printed on a SELPHY.** Version 2.0.4 for macOS 14-26 has this
  problem: on macOS 15, update to this one. Found by running the tests on that macOS, with a simulated SELPHY.

### What it is
- **The same app as 2.1.0**, with everything new in it (see [its notes](https://github.com/mik12358/selphyC1500print/releases/tag/v2.1.0)), made from the same code.
- **A separate app**, *SELPHY CP1500 Print macOS 14-26*: it can stay beside the normal one, with its own settings, print
  history and server passwords. Nothing is carried over from the normal app.
- **Its own updates**: it offers only new versions made for macOS 14 to 26, and the normal app never offers this one.

### First opening
The app is not notarised by Apple. On macOS 14, right-click it and choose *Open*. On macOS 15 and 26, try to open it
once, then go to *System Settings > Privacy & Security* and choose *Open Anyway*.

## [2.0.4 for macOS 14-26] - 2026-12-28

Experimental: SELPHY CP1500 Print for Macs that do not have macOS 27. If your Mac has macOS 27, use the normal 2.0.4.

### Before you use it
- **Printing has only been checked on macOS 27.** Paper choice and borderless printing depend on macOS and may behave
  differently on an older one: print one sheet first and look at its size and borders.
- **It has never been opened on macOS 14 (Sonoma).** On macOS 15 and 26 only the opening of the app was tried, by an
  automatic check, not printing.
- It needs a Mac with **Apple silicon** and macOS 14 or later.
- Please say how it goes, also when all is well, in the
  [issues](https://github.com/mik12358/selphyC1500print/issues): your macOS version, the paper, and what came out.

### What it is
- **The same app as 2.0.4**, with the same functions, made from the same code.
- **A separate app**, *SELPHY CP1500 Print macOS 14-26*: it can stay beside the normal one, with its own settings, print
  history and server passwords. Nothing is carried over from the normal app.
- **Its own updates**: it offers only new versions made for macOS 14 to 26, and the normal app never offers this one.

### First opening
The app is not notarised by Apple. On macOS 14, right-click it and choose *Open*. On macOS 15 and 26, try to open it
once, then go to *System Settings > Privacy & Security* and choose *Open Anyway*.

## [2.0.4] - 2026-12-27

On the SELPHY, always the SELPHY's own paper: no more sheets enlarged and cut off.

### Fixed
- **Prints that show only a corner of the photo, much enlarged** (issue #3). When a large paper such as A4 was
  left from another printer, the app kept using it on the SELPHY at every print, although the preview showed a
  Postcard. The app now uses only the SELPHY's papers, forgets a larger one remembered by an earlier version, and
  checks the paper again after the print dialog.
- If the printer was added with a driver that does not have the Postcard, the app no longer prints a wrong
  sheet: it says so, and how to add the printer again with AirPrint.

## [2.0.3] - 2026-12-25

Fixes along the whole path from the photo to the print, and shorter, clearer texts in the five languages.

### Fixed
- **Printing problems stay on screen.** The message of a print that stopped half way, of a paper other than the
  one set or of a sheet not kept in the history was replaced by "1 copy printed." as soon as the sheets
  already sent came out. It now stays to the end. A sheet that can no longer be followed goes back to
  "sent" instead of "Printing…" for ever.
- A photo arriving in the list (AirDrop, another app) while the print dialog is open or sheets are
  being queued no longer takes the captions, frames, names and settings from the sheets on their way.
- The copies chosen in the print dialog are counted in the messages, and for validation sheets also in
  the ink and paper count.
- The history said "BPC no" for Perceptual and Saturation, which always apply it with the built-in profile.
- The app also warns when the Postcard with a border is set and the sheet goes out borderless.
- The print queue can no longer be started twice while it asks about the printer, and an old message
  no longer stands beside the progress of a new print.
- Removing the photo on screen shows the one next to it, not the first of the list; the message about
  copies that are gone goes too, and emptying the list while copies are generated no longer asks to
  generate them again.
- The same photo given twice at once joins the list once. When some of the files received are not photos, the
  message also says how many photos were added.
- *Image placement* in the inspector is off for a photo with a frame, which is always printed whole. *Generate*
  in the toolbar is off while sheets are being queued. The signs that the preview and the statistics are
  being computed stay until the last computation ends.
- In the validation assistant an old error no longer hides the result of the next step.

### Changed
- Texts and notices reviewed, in the five languages: shorter, and true for each option. Both papers have
  their caption in the inspector; the messages about printing speak of sheets; long lists of file names
  are cut short; the status line shows its whole text under the pointer.

## [2.0.2] - 2026-12-25
Borderless sheets leave at the exact size the printer works at: the photo is resized only once, by the app.

### Changed
- **Borderless Postcard at the printer's own size.** The SELPHY used to enlarge a borderless sheet by about 7% to its
  own raster, and so resampled it: fine detail lost contrast. The app now makes the sheet at the size
  of that raster, 1248 x 1872 dots, and sends it as a JPEG through the printer's queue, so that
  there is nothing left to enlarge. The printer reproduces a sheet of that size dot for dot: a test
  sheet sent from Terminal and scanned at 600 dpi came out at 79.9 x 120.5 mm for 80 x 120, with
  lines one dot wide even all over.
  Every borderless sheet is made this way: one, two and four photos, frames, the print queue, sheets printed
  again and the validation sheets. The Postcard with a border was dot for dot already.
- The photo is not cropped for it: the sheet is laid out on the paper as before, and the dots past
  the paper (about 3 mm at the sides, 5 mm above and below) continue its edges.
- Of what is chosen in the print dialog, a borderless sheet takes the printer, the paper, the copies and
  black and white.
- *Output file format* is only that of the copies you save: prints are always made from the lossless
  copies. With JPEG chosen, the sheets used to be made from compressed copies.
- Sheets kept in the queue and history by earlier versions, made for the printer to enlarge, are
  enlarged once by the app and come out at the same place and size.

### Fixed
- *Save as PDF* in the print dialog: the sheet no longer counts as printed (history, ink and paper, print
  queue), and with several sheets the dialog comes back for the next one, which used to overwrite the PDF.
- The Postcard with a border is always laid out upright and unscaled, whatever is left in the print dialog.
- A SELPHY given another name in System Settings is recognised by its model.

### Documentation
- README, user guide, technical documents and website: the photo is resized once, by the app,
  to the size the printer works at, with the scanned test sheets. The explanations of
  the enlargement made up for in 2.0 are gone.

## [2.0.1] - 2026-12-25
Fixes only: a photo removed while the copies are being made no longer prints, every copy counts for the ink and paper, and the print queue and history are safer.

### Fixed
- A photo removed from the list while the corrected copies were being made was still printed with
  them, and one added had no copy. A change of the list now stops the conversion, and the status
  line asks to generate the copies again.
- Ink and paper count: several copies of a sheet chosen in the print dialog counted as one.
- AirDrop: photos already in a subfolder of the watched folder were added as new when something else
  in that subfolder changed, and so was everything in a folder on a disk connected after launch.
- Share menu: the temporary copies of the photos shared were never removed; those of earlier
  shares now go at the next one.
- Print queue and history: a list that cannot be read for a moment (a disk that does not answer) is
  no longer replaced by an empty one, and choosing the folder already in use by another path no
  longer deletes the sheets.
- A printer profile or save folder that was moved is used even when the permission to find it again
  cannot be renewed at once.

## [2.0.0] - 2026-12-24
Borderless prints come out as the preview shows, the Postcard can be printed with a border too, dot for dot, and photos can come from your own Immich server (experimental).

### Highlights
Borderless as in the preview, or with a border.

- **Borderless prints as the preview shows them**: the printer's own enlargement is made up for. [See how](https://mik12358.github.io/selphyC1500print/#paper)
- **The Postcard with a border**: white all around, printed dot for dot. [See how](https://mik12358.github.io/selphyC1500print/#paper)
- **Photos from Immich** (experimental): your own server in the sidebar. [See how](https://mik12358.github.io/selphyC1500print/#library)

### Added
- **Photos from Immich (experimental)**: the app browses your own Immich server (version 3 or
  later) like PhotoPrism: albums and photos by day in the sidebar, originals downloaded for
  printing, captions, place and date filled in, the mark of the photos already printed. Photos
  edited in Immich print as edited. Off by default (Settings > Immich > *Use Immich*); local
  network only; an API key with four read permissions, kept in the Keychain; nothing on the server
  is changed. It can be on together with PhotoPrism. Tested against the official servers 3.4.3 and
  4.0.1 with a small test library, not yet with a real one.
- **The Postcard with a border** (inspector, *Printing > Paper on the SELPHY*; borderless stays the
  default). The printer then prints dot for dot (measured on a test sheet scanned at 1200 dpi), where
  it enlarges and resamples a borderless sheet: the fine lines of the test sheet come out even and
  with more contrast. The price is size: the sheet takes about 94 × 139 mm in the middle of the
  paper, with a white border of about 3 mm at the sides and 4 mm above and below. The preview, the
  resolution of the photos, the queue and the history follow the paper chosen.

### Documentation
- README, user guide, printer settings and website: the two ways of printing, borderless and with a
  border, compared, and how the app makes up for the printer's enlargement. The texts no longer say
  that nothing is rescaled on the way to the paper: the app and macOS do not, the printer does
  with a borderless sheet.
- README and website: Immich beside PhotoPrism, with its own picture; the list there again when the
  app opens; the frames' colours corrected; the five languages. Screenshots made again with today's
  windows.
- User guide: the photo servers are explained with the other ways of adding photos (section 2), no
  longer after the validation assistant; what to do when a server does not answer or refuses access;
  the Files settings listed in full.

### Fixed
- **Sheets on a paper with a border came out moved to the right and down** (2.5 and 3.7 mm on the
  Postcard with a border): the print job added the unprintable border twice, and put the sheet half
  a dot off the printer's grid. It now goes out dot for dot in its place, checked in the PDF of the
  job. Borderless papers were not affected.
- **Borderless sheets came out enlarged, without their white border at the sides** (owner's print,
  2026-12-24: 2 mm chosen at the edge, none on paper). The SELPHY enlarges a borderless Postcard past
  the paper, by about 7%, and what overflows is lost: 3 to 3.5 mm at each side, 4.5 to 5.5 mm at
  the top and at the bottom. It shows since 1.3.2, the first
  version that really selects the borderless Postcard. The app now makes the sheet for the part
  that stays on the paper, with one, two and four photos, *Fit*, *Fill the paper* and every frame:
  the borders, the crop and the size of the photos come out as the preview shows, within the shift
  of the paper from print to print (about 1 mm). Each photo is still resampled once. The preview in the macOS print
  dialog shows wider white borders than the paper will have. Sheets already in the queue or in the
  history were made before and still print enlarged: add them again. The sheets of the
  validation assistant are sent as before. The enlargement and the position are measured on a
  test sheet printed and scanned by the owner. A whole 2:3 photo (*Fit*) now leaves about 0.7 mm of
  white along its long sides, as the preview shows; *Fill the paper* leaves none.
- Print validation assistant: a session continued on the Postcard with a border proposed the
  borderless one again for every next sheet, and stopped because the papers did not match. It now
  proposes the paper of the session.
- Print queue and history: a sheet made for another paper (or for another printer) and printed on
  the borderless Postcard is fitted whole into what stays on the paper, instead of being enlarged
  and cut at the edges by the printer.
- PhotoPrism: photos added or removed on the server while a reading failed were not shown until
  something else changed; the next automatic look now tries again.
- PhotoPrism: a marked photo that was deleted on the server no longer stops *Add to print*: the
  others are added, and a message says how many are no longer on the server.

### Maintenance
- `scripts/make-geometry-chart.py` makes a sheet that measures, with a ruler or a scan, how much the printer
  enlarges, cuts off and shifts a borderless Postcard; with `--border`, a Postcard with a border.
- The code that browses a photo server is shared by PhotoPrism and Immich (`PhotoServerClient`,
  `PhotoServerLibrary`). PhotoPrism works as before; grouping the photos by day is much faster
  in large libraries.
- CI: a Linux job tests the Immich client against the official Immich at a fixed version, beside
  the macOS jobs; the weekly check (*Photo servers latest*) also tries the newest Immich and
  one of version 3.
- CI: the pictures of the README and the showcase site are rendered only when asked for
  ("readme_images" when the workflow is started by hand), not on every run: about two minutes
  less. No test and no design review snapshot was removed.

## [1.4.0] - 2026-12-22
Your list of photos is there again when the app opens, frames print in the colours you see, PhotoPrism only if you use it, and German, French and Spanish.

### Highlights
Your list is there again, in five languages.

- **Pick up where you left off**: photos, captions, frames and sheets are there when the app opens.
- **German, French and Spanish**, besides English and Italian.
- **Frames in the colours you see**: frames, captions and postmarks are corrected for the printer too. [See how](https://mik12358.github.io/selphyC1500print/#frames)

### Added
- **The photos of the last session are there again** when the app opens: the list with the photo on
  screen, captions, places for the postmark, frames of single photos, crop positions of *Fill the
  paper* and the places on the sheets. Originals are not copied: the app remembers where they are
  and follows a photo moved or renamed on the same disk. A photo not found (deleted, in the Trash, on a disk not
  connected) is left out, and the status line says so. The corrected copies are made again. To
  start with an empty list: **Clear**, or hold **Shift** while opening the app; to turn it off:
  Settings > General > *Reopen the photos of the last session* (on by default).
- **German, French and Spanish** besides English and Italian (Settings > General > Language). The
  frames follow: month and day names, Christmas greetings and the calendar's holidays (Germany:
  those of every state; France and Spain: the national ones). The translations have not been
  reviewed by native speakers; the user guide stays in English.
- **Use PhotoPrism**, a switch in Settings > PhotoPrism, **off by default**: without PhotoPrism
  the sidebar is only the list of photos to print, and the app makes no request to a server and
  never reads the Keychain. It is already on for those who had connected a server. Turning it off
  keeps the address and the app password (*Forget* removes them) and the photos already added.

### Changed
- **The colours of frames, captions and postmarks are corrected for the printer**, with the same
  profile, rendering intent and black point compensation as the photos: until now they were sent as
  plain sRGB. The photo is never touched (checked pixel by pixel for every frame with one, two and
  four photos per sheet), and white stays paper white. With one photo per sheet the preview shows
  the expected print of the frame too; the sheets of two and four photos and the frame pictures are
  drawn from the thumbnails, in the frame's own colours. Checked against the printer profile's
  model, not on prints: the average deviation of nine of the frames' colours goes from ΔE00 6.6 to 3.9
  (Perceptual) or 2.7 (Relative colorimetric); some reds change little.
- The copies the app keeps of photos received from other apps or downloaded from PhotoPrism stay
  while they are in the list; the others are removed at every launch, as before.
- Calendar: 4 October (Saint Francis) is an Italian national holiday again from 2026.

## [1.3.3] - 2026-12-22
Sturdier launch: a folder on a disk or network share that is not connected can no longer hold up the start.

### Fixed
- Launch (issue #2, "the Dock icon keeps bouncing, no window"): the folders and files remembered
  with a bookmark and read while the app starts (the print queue and history folder, the AirDrop
  folder, the files of the validation session) are now resolved without any dialog and without
  trying to mount a disconnected disk or network share, which could block the start for minutes.
  A folder on a disk or share that is not connected is treated as not reachable, as before for a
  disk not connected: the app's own folder is used and the window says so. Connect it in the
  Finder and open the app again. The report could not be reproduced (it went away by itself the
  next day); this removes one rare way it could happen.

## [1.3.2] - 2026-12-20
Sheets print centred: the borderless Postcard is really selected on the SELPHY; MIT License; showcase website.

### Added
- Website (owner request): a showcase page for GitHub Pages in `docs/`
  (https://mik12358.github.io/selphyC1500print/), with a before/after of the predicted print,
  the features, the frames and how to get started; the README links to it.
  `scripts/make-site-images.py` makes its pictures from the test photos, the printer profile and
  the window snapshots.
- Website, search engines and link previews (owner request): canonical address, Open Graph and
  X/Twitter tags with a 1200 x 630 preview picture (`scripts/make-social-card.py`), schema.org
  data describing the app, and `docs/sitemap.xml` for Google Search Console and Bing Webmaster
  Tools.

- License (owner request): the code is now open source under the MIT License (`LICENSE`).
  The Farbenwerk printer profile is excluded and stays under Farbenwerk's permission (free,
  non-commercial use in this app only); LittleCMS and the test pictures keep their own licences.
  The README has a License chapter and the website's footer links to it.

### Fixed
- Printing off-centre on the SELPHY (owner's print, 2026-12-20): the borderless Postcard was never
  actually selected. The app set the paper by the name "Postcard.Fullbleed", which macOS does not
  know (it names that paper "Postcard-fullbleed"), and macOS silently kept the Postcard *with a
  border*: every sheet since 1.2.6 went out on it (the history records paper "Postcard", area
  1121 x 1660), and the SELPHY printed it moved towards the right and the bottom. Setting the right
  name did not help either: macOS kept the Postcard it had because both have the same size. The
  paper is now selected through a page format made from the printer's own paper, checked in CI on
  a print queue made from the owner's CP1500 PPD (`Tests/Fixtures`). A sheet that still goes to a
  SELPHY on the Postcard with a border now ends with a warning.

### Changed
- CI: a push that changes only `LICENSE` also runs only the quick checks.
- CI: a push that changes only documentation or the showcase site (now including `docs/` and
  the scripts that make the site's and README's pictures) runs only the consistency and
  translation checks; before, a change to `docs/` ran every job (about 10 minutes on next).

## [1.3.1] - 2026-12-19
PhotoPrism more robust: downloads of photos with the same name, Stop, the larger view and album dates; README for 1.3.

### Changed
- README for 1.3 (owner request): PhotoPrism in the sidebar, *Repeat each photo* and the
  resolution warning, with a screenshot of PhotoPrism and a gallery of the frames. Both are made
  by the window snapshots (a stand-in PhotoPrism whose photos are parts of the test pictures, and
  every frame drawn by the app; `scripts/make-readme-frames.py` puts the gallery together).
- CI: a check started by hand on a feature branch renders the window snapshots and publishes them
  to the branch `ui-snapshots-review`.

### Fixed
- PhotoPrism: two originals with the same file name (IMG_0001.JPG from two cameras) downloaded at
  the same moment no longer stop *Add to print* with an error: each gets a name of its own.
- PhotoPrism: *Stop* stops the download also after switching the sidebar to the list and back;
  when none of the marked photos has a file the app can read, the window stays on PhotoPrism and
  says so (it said they were already in the list), and the list's status also counts the photos
  left out.
- PhotoPrism: in the larger view the arrows no longer leave the previous photo on screen while the
  next one is read.
- PhotoPrism: changing server while the album dates are read no longer overwrites the dates kept
  for the first server; an app password pasted with a space or line break around it is accepted.

### Changed
- Lighter drawing: the resolution of the photo on screen is worked out alone for the inspector,
  and the albums are searched and sorted once per drawing of the sidebar.

## [1.3.0] - 2026-12-19
Photos from your PhotoPrism on the local network (albums, marks, originals, captions and places filled in, printed mark, automatic refresh), the resolution of each photo on the sheet, and *Repeat each photo* for two or four copies per sheet.

### Highlights
Photos from your PhotoPrism, and their resolution on the paper.

- **PhotoPrism in the sidebar**: pick photos from your albums, with captions and places filled in. [See how](https://mik12358.github.io/selphyC1500print/#library)
- **Resolution on the sheet**: photos too small to print sharp are marked before you print.
- **Repeat each photo**: two or four copies of every photo, one sheet for each. [See how](https://mik12358.github.io/selphyC1500print/#layouts)

### Added
- **Resolution on the sheet**: the inspector shows the photo's pixels per inch on the place it
  prints on now (photos per sheet, white border, Fit or Fill, frame), and the list marks
  *Low resolution* the photos under 200 pixels per inch (enlarged more than 1.5 times).
- **Repeat each photo**: with two or four photos per sheet, a switch in the inspector (and in the
  Postcard layout view) fills every sheet with copies of one photo, one sheet per photo, with the
  same borders and frames. Off by default; the chosen arrangement returns when it is turned off.
- **Photos from PhotoPrism**: Settings > PhotoPrism connects to your own PhotoPrism server on the
  local network (address and an app password, kept in the Keychain). The sidebar switches between
  *To print* and *PhotoPrism*: albums with cover, date and number of photos, searched by name and
  sorted by date or name, in a sidebar that can be widened. The photos fill the window by day; a
  click marks them (a temporary tag for the session, *Only marked*, *Marked photos*), *Add to
  print* downloads the originals (PhotoPrism's JPEG for a RAW), three at a time, and adds them to
  the list. Photos newest first by default; large albums appear page by page as they are read.
  Photos and albums added or removed in PhotoPrism appear by themselves (a light check every two
  minutes and when the app comes to the front; only what changed is read again). A photo added
  from PhotoPrism brings its title or caption written by you, its town (else region or country)
  for the postmark and PhotoPrism's date, all editable; photos already sent to the printer show
  a printer mark (the print history now keeps which PhotoPrism photo each one was).
  Read only. Tested against a real PhotoPrism in a new CI job.

### Changed
- README: a *Printing* chapter with the settings for the printer and the print dialog (owner request).
- CI (2026-12-19): the PhotoPrism job counts for releases and for reusing a verified
  commit and tests against a fixed PhotoPrism version, while a weekly workflow tries the newest
  PhotoPrism and opens an issue if it breaks the client.

## [1.2.6] - 2026-12-13
Fixes: a sheet no longer comes out enlarged and off-centre after *Scale to fit paper size* in the print dialog (the borderless Postcard is always proposed on the SELPHY), and *Stamp with postmark* draws its postmark with two and four photos per sheet.

### Fixed
- **A sheet printed off-centre after choosing borderless printing in the print dialog** (owner's
  report, 2026-12-13): the app proposed the Postcard *with a border* remembered from an earlier
  print (the print dialog of macOS 27 does not show the paper), and *Scale to fit paper size* to the
  Postcard made macOS enlarge the sheet by 5% and move it towards one corner, so the white border
  vanished on two sides and grew on the others. On the SELPHY the borderless Postcard is now always
  proposed (the one with a border can still be chosen in the dialog), *Scale to fit paper size* is
  turned off before every print, and when it is turned on in the dialog the app turns it off again
  when printing begins and warns in the status line. The colour pipeline and the raster are unchanged.
- **Stamp with postmark with two or four photos per sheet** drew no postmark, so it looked like the
  plain stamp: the postmark and its cancel lines are now drawn there too, smaller (by the place's
  short side), beside the stamp or under it in a place taller than wide; the photo is made a little
  smaller to make room, whole and with its proportions. One photo per sheet is unchanged.

## [1.2.5] - 2026-12-13
1.1 and 1.2 together, as a full release after 1.0.3: photos from other apps and from the iPhone, print queue and history, ink and paper count, frames, captions and dates, a clearer Statistics window and the Correction by ΔE view. The same app as pre-release 1.2.4.

### Highlights
Frames and captions, a print queue, and photos from your iPhone.

- **Frames, captions and dates**: Polaroid, stamps, film, calendar, Christmas and more. [See how](https://mik12358.github.io/selphyC1500print/#frames)
- **Print queue and history**: print later, or print a sheet again as it was. [See how](https://mik12358.github.io/selphyC1500print/#queue)
- **From the iPhone and other apps**: AirDrop, the Share menu and Open With.

### Added (since 1.0.3)
- **Photos from other apps and from the iPhone** (1.1): *SELPHY CP1500 Print* in the Share menu
  of Photos, the Finder, Preview and Safari; Open With and the Dock icon; photos received by
  AirDrop added by themselves (*Settings > AirDrop*, off by default); with *Fill the paper*, the
  crop moved by dragging the photo in the Postcard layout view.
- **Print queue and history** (1.2): *File > Add to Print Queue* (⌥⌘P), a history of every sheet
  printed with its settings, reprints of the same sheet, and the prints left in the ink cassette
  and the paper.
- **Frames, captions and dates** (1.2): captions and dates, stamps, Christmas and other frames,
  chosen from pictures (a click for every photo, a drag onto a photo for that photo only); an
  adjustable white border for two and four photos per sheet. The photo keeps its colours, its
  whole picture and its proportions.
- **Statistics window easier to read** and the **Correction by ΔE** preview view (1.2).

### Changed
- Robustness, speed and memory reviews of 1.2 (details under 1.2.0 to 1.2.4); nothing computed
  differently, the colour pipeline unchanged.
- CI (from `next`, 2026-12-12): a newer push on a branch cancels its older run (already so since
  2026-12-06); releases and runs on `main` are now never cancelled, and a push that changes only
  documentation skips the macOS jobs only when the previous commit was verified.

## [1.2.4] - 2026-12-13
A frame chosen shows at once in the preview: the short pause stays only while a caption or place is typed. Pre-release from the 1.2 branch.

### Changed (1.2)
- The framed preview and the framed photos of the Postcard layout view waited a quarter of a
  second before every redraw; now they wait only while a caption or a place is being typed, and a
  frame chosen or dragged onto a photo is drawn at once.

## [1.2.3] - 2026-12-12
Third review of 1.2: less memory for the frame pictures, no file reading on the main thread, drawings no longer wanted are stopped, and a photo's own frame is shown with one photo per sheet. Pre-release from the 1.2 branch.

### Changed (1.2: third review, nothing computed differently)
- Frame pictures with the photo: the photo is prepared once for all frames, at most four
  pictures are drawn at a time (each holds a whole 300 dpi sheet), and a landscape sheet is turned
  back in one step instead of three; the framed one-photo preview turns it the same way. Memory
  at its peak drops from a few hundred MB to about a hundred.
- The dates the frames write are read off the main thread everywhere: in the frame pictures, the
  framed preview, the frame's date line, the Postcard layout view (also when a frame is chosen
  after the view is open) and before printing or queueing.
- A framed preview, a framed place of the Postcard layout view or a set of frame pictures that is
  no longer wanted (another photo, another caption) stops drawing instead of running to the end.

### Added (1.2: third review)
- With one photo per sheet, a photo's own frame (given on a sheet of several photos) is shown by a
  label in the preview's corner, and right-clicking the preview offers *Use the frame of all
  photos*, as on the sheets of several photos.

## [1.2.2] - 2026-12-12
Review of 1.2.1: one print fix and faster frame pictures and sheets, nothing computed differently. Pre-release from the 1.2 branch.

### Fixed (1.2: review of 1.2.1)
- With one photo per sheet, a photo given *No frame* of its own while the other photos have a
  frame printed (and queued) whole, ignoring *Fill the paper* and its crop that the preview showed;
  it now prints as the preview shows.
- The frame pictures that show the photo did not follow a caption or a place typed for it.
- On changing photo, the frame pictures no longer show half the old photo and half the new one:
  the new set appears complete.

### Changed (1.2: review of 1.2.1, faster)
- Frame pictures with the photo: drawn side by side on every core, after a short pause (browsing
  the photos starts nothing), and kept for the last six photos.
- The Postcard layout view reads the photos' dates only when a frame writes them, off the main
  thread; a caption typed with two or four photos per sheet redraws only that photo's place, after
  a pause; the pictures and the sheets share one thumbnail size; the Correction by ΔE mask and its
  share are computed in one pass.

## [1.2.1] - 2026-12-12
Clearer frame pictures: cards with the frame's name, showing either the photo on screen in each frame or simple drawings of the frames (Settings > General). Pre-release from the 1.2 branch.

### Changed (1.2: frame pictures)
- The frame strip shows larger cards with the frame's name and a clearer selection. Its pictures
  are, by choice in *Settings > General > Frame pictures*, the photo on screen in each frame as it
  prints (the default) or simple, sharp drawings of each frame's mark and colours.

## [1.2.0] - 2026-12-12
Print queue and history, ink and paper count, frames, captions and dates (chosen from pictures, one per photo if you like), a clearer Statistics window and the Correction by ΔE view. Pre-release from the 1.2 branch (includes 1.1.0 and 1.0.3), not yet on main.
- Merged 1.0.3 from `main`: the repository moved to `github.com/mik12358/selphyC1500print` (update check, Help menu links, documentation).
- CI (from `next`, 2026-12-10): a commit already verified on `next` is reused again on `main` and
  by the release; the window snapshots are rendered in the job `windows` with its build (one macOS
  runner less per run); the two tests that draw every frame are split by submenu, so that the
  parallel runner spreads them. Same checks as before.

### Added (1.2, part two: captions, dates and frames)
- **Frame** (inspector, Postcard layout): captions and dates (Polaroid, Classic, Typewriter,
  Discreet date), stamps (Classic, With value, With postmark; a portrait photo and sheets of 2 or
  4 photos become portrait stamps or sheets of stamps), classic frames (Gallery mat, 35 mm film,
  Deckle-edged print, Album corners, Washi tape), a month calendar, Christmas frames (Holly,
  Snowflakes, Candy cane, Green and gold; with two photos, holly around both) and occasions
  (Birthday, Valentine's Day). A caption and a place can be written for each photo; the date is
  the one the photo was taken (EXIF), written in the interface language.
- The frame is drawn around the photo: the photo is printed whole, made smaller, with its pixels
  exactly as without a frame (checked by tests for every frame and layout). With a frame,
  *Fill the paper* does not apply. The preview shows the sheet exactly as it prints, and the
  print queue keeps the framed sheet.
- **White border of two and four photos per sheet**: *Between photos* (0 to 10 mm) and *At the
  edge* (2 to 10 mm) in the inspector, 2 mm each by default as before; the history notes them
  and the frame used.
- Frames are listed in one catalogue (`FrameCatalogue.swift`), so that a new style is a small
  addition (see "Adding a frame" in `HOW_IT_WORKS.md`).
- Frame colours and artwork are drawn in sRGB and not corrected with the printer profile; the
  photo's colour pipeline is unchanged.

### Added (1.2: frames chosen from pictures, a frame per photo)
- The Frame menu is now a strip of small pictures of the frames, by group: a click gives the
  frame to every photo; with two or four photos per sheet a picture dragged onto one photo gives
  that photo a frame of its own (right-click the photo to give it back the frame of all). Each
  part of a sheet takes the background of its own frame; the history keeps each photo's frame.

### Fixed (1.2: frames with two or four photos per sheet)
- With a frame and two or four photos per sheet, the Postcard layout view showed only the selected
  photo, the other places empty in the frame's background (black with *35 mm film*); printing was
  right. The view now shows every sheet with each photo in its frame, and the photos can be
  rearranged between places and sheets with a frame too.

### Added (1.2: why the edge border starts at 2 mm)
- A tooltip on *At the edge* (two or four photos per sheet) explains the 2 mm minimum: the
  borderless print trims a little of each edge, and not always the same amount.

### Added (1.2: Correction by ΔE view)
- New preview view *Correction by ΔE*: the original photo with a ΔE00 slider that starts at the
  photo's largest ΔE00; lowering it shows the expected print with correction in place of the pixels
  whose ΔE00 is above the slider, worst first, with the share of pixels replaced. Display only: the
  colour pipeline and the copies are unchanged.

### Changed (1.2: Statistics window easier to read)
- The Statistics window no longer stacks everything on one long scrolling page with the table in
  a split to resize: the photos are listed on the left (median ΔE00 and a small box plot each, on a shared scale; a click selects
  the photo here and in the main window) and the views come one at a time from tabs at the top:
  *Summary* (key numbers in large tiles, histogram, lightness zones, intents compared),
  *Distribution*, *Gamut* and *All photos* (the table over the whole window). The window
  remembers the last view.
- *Distribution* and *Gamut* show a copy of the photo (under the distribution plot, as tall as the window allows; right of the two gamut plots), with the strip under
  the pointer (Distribution) or the colours selected (Gamut) marked on it, each tab only its own,
  as on the main window's preview (unchanged).
- The long explanation of the gamut plots appears when the pointer rests on *How to read these
  plots*. No figure is computed differently.

### Fixed (1.2: robustness, no new features)
- A print started while the sheets of an earlier one were still printing stopped the app from
  following them: they stayed *Sent* in the history and the ink and paper of a sheet that did not
  print were not given back. Every print is now followed to its end (the newest one speaks in the
  status line), also past a sheet that did not print.
- Two sheets with the same title (the same photo printed twice, a sheet printed again) could be
  matched to the same print job: each sheet now takes its own job (the oldest one since it was
  sent that no other sheet follows) and follows it by its id.
- Sheets queued or printed while the chosen folder of the queue and history could not be reached
  stayed in the app's own folder, out of sight, once the folder was back: they now return to it.
- Warnings about the stored queue and history (folder not reachable, list not readable) are no
  longer hidden by the next save or by the next message in the status line.
- While the queue prints, its sheets cannot be moved or removed (a sheet being printed could leave
  the history).
- One record of the stored list that cannot be read no longer empties the queue and history: only
  that record is left out, and the old file is kept aside.
- The outline of a frame's gold text no longer force-casts the font of a text run.
- The date of a photo is read from the file's primary image (some HEIC files hold other images first).

### Changed (1.2: performance and memory)
- *Add to Print Queue* makes and stores the sheets one at a time off the main thread, with progress
  in the status line: the window no longer freezes.
- Printing the queue reads each stored sheet when its turn comes instead of all of them first.
- Sheets of two or four photos make each photo into a bitmap only when its place is drawn, and the
  photos are no longer kept decoded during the print operation: one large photo at full size at a
  time instead of all of them. The sheets are the same, dot for dot (tested).
- The framed preview waits for a pause while a caption is typed instead of redrawing the whole
  sheet at every key.
- The update download goes straight to a file and its SHA-256 is computed a megabyte at a time,
  instead of reading the zip one byte at a time into memory.
- The AirDrop watch lists the watched folder once per check instead of twice.
- Generating copies writes each corrected photo (PNG or JPEG, one core) while the next one is
  converted (every core): batches take less time; the files are the same (tested).
- A photo that lies the other way is turned while it is resampled for the printer's raster,
  without a full-size turned copy first (about 96 MB less for a 24 MP photo; same dots, tested).
- The thumbnail cache is limited to about 64 MB as well as to 300 thumbnails.
- The AirDrop watch lists the folder only when macOS reports a change in it, while a file is
  arriving, or every 30 seconds, instead of every two seconds.
- Following a sheet that prints asks the print system for the unfinished jobs only; the whole job
  history is read just to find the sheet's job and once it has finished.

### Added (1.2, part one)
- **Print queue**: *File > Add to Print Queue* (⌥⌘P) keeps the sheets of the corrected copies
  as the printer's own raster, made with the current settings for the proposed printer and
  paper; they wait across launches in *Window > Print Queue and History* (⇧⌘P), can be
  reordered, removed, printed one by one or all in order.
- **History**: every sheet printed from the main window or the queue is recorded with its
  photos, settings, printer, paper and time and whether it came out; *Print again* sends the
  same raster, dot for dot (on another paper the whole sheet is fitted into it). The 15 most
  recent sheets are kept for printing again by default, 500 lines in all.
- **Settings > Files > Print queue and history**: the folder the sheets are kept in (the app's own, or
  a subfolder of a folder chosen; changing it moves the files, nothing else there is touched)
  and how many printed sheets are kept for printing again (15 by default, 1 to 200).
- **Ink and paper left**: the app counts the prints left in the ink cassette (36, 54 or 18 when
  loaded) and the sheets in the paper cassette (up to 18), gives back sheets that did not print,
  warns before printing more than is left; validation sheets count too. The window also shows
  the levels the printer reports over AirPrint (`marker-levels`), if it reports any.
- Colour pipeline unchanged: a queued or reprinted sheet is the raster the print path already
  made; nothing is converted, corrected, cropped or rescaled again.

## [1.1.1] - 2026-12-12
1.1.0 with 1.0.3 (new repository address github.com/mik12358/selphyC1500print for the update check and the links). Pre-release from the 1.1 branch, not yet on main.

### Changed
- Merged 1.0.3 from `main`: the repository moved to `github.com/mik12358/selphyC1500print` (update check, Help menu links, documentation).
- CI (from `next`, 2026-12-10): a commit already verified on `next` is reused again on `main` and
  by the release; the window snapshots are rendered in the job `windows` with its build (one macOS
  runner less per run). Same checks as before.

## [1.1.0] - 2026-12-09
Photos from other apps and from the iPhone: Share menu, Open With, AirDrop added by itself, and the crop of *Fill the paper* moved by dragging. Pre-release from the 1.1 branch (includes 1.0.2), not yet on main.

### Added
- **Share menu**: a Share extension, *SELPHY CP1500 Print* in the Share menu of Photos, the
  Finder, Preview, Safari and the other apps that share images. The shared photos, copied byte
  for byte, open in the app and join the list as if dropped on it.
- **Open With, Dock icon and AirDrop**: the app declares the photo formats it reads (as a viewer,
  rank *Alternate*: it never becomes their default app), so it is offered in the Finder's Open
  With menu and takes photos dropped on its Dock icon, also those AirDrop received from an iPhone
  (in Downloads).
- **AirDrop, automatically** (Settings > Files > AirDrop, off by default; owner's choice 2026-12-07):
  with Downloads chosen once (read-only access), the photos that arrive there with AirDrop while
  the app is open join the list by themselves. Only new photos, only those macOS marks as
  received with AirDrop (quarantine agent of the sharing service), only once each and when
  complete; nothing in the folder is moved or deleted. Settings shows the time of the last check
  and the photos added, or why the folder cannot be read; the watch logs what it sees (subsystem
  `it.spinolo.selphycp1500print`, category AirDrop). It restarts only when the folder is chosen
  or the option turned off, not when its bookmark is renewed (first test on the owner's Mac: the
  photo was not picked up). AirDrop first creates the received file empty and without its mark,
  then fills it (seen in the log on the owner's Mac): a new photo file first seen empty is taken
  as an AirDrop transfer (owner's rule) and followed for as long as the app is open, then handed
  over once complete and marked by AirDrop (the mark checked right before, as a second safety);
  a photo that appears whole needs the mark within 120 seconds (AirDrop can be slow), or it is left alone.
- **Move the crop with *Fill the paper*** (owner request, 2026-12-08): in the Postcard layout
  view, drag the photo to choose which part stays on the sheet; **Centre** puts it back. Only the
  crop moves (size and proportions unchanged, the sheet still filled); the printed raster uses the
  same position, for each photo, also when it is turned to lie like the sheet. The middle prints
  exactly as before. Tests on the raster, the preview and the drag.
- Photos that another app only lends (temporary files, other apps' containers) are copied into
  the app's own folder of received photos, emptied at every launch; the originals are only read.
  The status line says how many photos were added and how many files were left out.
- Tests: formats agreed between the app, the extension and the Info.plist; copies never
  overwrite and the same photo is not copied twice; which files are lent; the app's inbox; the
  AirDrop watch (new, complete, AirDrop-only, once; the option remembered and turned off).
  `scripts/verify-app.sh` checks the extension in the bundle (extension point, version,
  executable, entry point, principal class, signature, sandbox). The colour pipeline is not
  touched.

### Changed
- The release workflow can publish from a branch other than `main`: such a release is always a
  pre-release and never the latest, so the update check of 1.0.x (full releases only) does not
  offer it.

## [1.0.3] - 2026-12-09
The project moved to github.com/mik12358/selphyC1500print: the update check and the app's links now point there.

### Changed
- **New repository address** (owner, 2026-12-09): the owner's GitHub account was renamed from
  `mspinolo` to `mik12358`. The update check, the Help menu links, the README and the
  documentation now use `github.com/mik12358/selphyC1500print`. GitHub redirects the old address
  for now, but only until someone else takes the old name, so 1.0.2 should be updated.

## [1.0.2] - 2026-12-09
The scanner profile is in Settings > Colour, and the app tells you when a new version is out, with its release notes and a button that downloads it.

### Changed
- **Scanner profile in Settings > Colour** (owner, 2026-12-09): the scanner profile of the print
  validation moved from the Files tab to the Colour tab, next to the printer profile.

### Added
- **Check for updates** (owner, 2026-12-09): once a day at launch (Settings > General, on by
  default, can be turned off) or with *SELPHY CP1500 Print > Check for Updates…*, the app asks
  GitHub for the published releases. When there is a newer one, a window shows its version and the
  release notes of every newer release, with a button that downloads the new zip to the Downloads
  folder (checked against its published SHA-256; never over an existing file) and *Show in
  Finder*. Nothing is installed by itself: you replace the app. *Skip This Version* stops the
  automatic check from showing that release again. Only the list of releases is requested; nothing
  about the user or the photos is sent. The app gains the sandbox entitlements
  `network.client` and `files.downloads.read-write` for this.

## [1.0.1] - 2026-12-08
The Settings window fits the screen again: its settings are in three tabs (Colour, Files, General).

### Fixed
- **Settings window too tall** (owner, 2026-12-08): the one long form did not fit the screen. The
  settings are now in three tabs (Colour, Files, General), each only as tall as its own content.

## [1.0.0] - 2026-12-08
First official release: every physical check and every check on a real Mac passed; the
"experimental" label is dropped. Ad-hoc signed and not notarised, as before.

### Highlights
The first official release, checked on real prints.

- **Colours corrected for the CP1500**: each photo converted with the printer's own ICC profile. [See how](https://mik12358.github.io/selphyC1500print/#how)
- **The print before you print**: a preview of the expected print, without and with the correction. [See how](https://mik12358.github.io/selphyC1500print/#features)

### Towards 1.0: the physical checks are done (owner, 2026-12-08)
- Every physical check (track P: correction, Image Optimize, route, borderless border,
  black-and-white) and every check on a real Mac passed. The "experimental" wording is gone from
  the app (Settings, print notice, preview note, About window), the README and the guides.
- `Documentation/PRINT_SETTINGS.md`: the printer settings the app relies on (Image Optimize off,
  borderless Postcard, no scaling or colour options in the print dialog, Perceptual).
- README screenshots made by the CI in the dark theme, with the two portraits and the landscape of
  the validation assistant's test pictures; a more visible "Buy me a coffee" button.

## [0.0.23] - 2026-12-08
Twenty-third pre-release: the Farbenwerk profile is included in the app with Farbenwerk's
permission (nothing to choose in Settings); the validation report puts a summary first and writes a
self-contained file for an AI; a shorter README with screenshots and a support link. Conversions are
unchanged. Not verified on physical prints.

### README and support link (owner request, 2026-12-08)
- **A shorter README** with a new introduction, what you get, screenshots of the app (made by the
  CI with synthetic pictures), getting started in three steps and credits. The details (colour and
  scaling, features, files, tests, build) moved to `Documentation/HOW_IT_WORKS.md`; nothing was
  dropped.
- **Support link** ("Buy me a coffee", https://buymeacoffee.com/mich12358) in the README and in the
  About window.

### The Farbenwerk profile is included in the app (owner request, 2026-12-08)
- Farbenwerk gave written permission to include its SELPHY CP1500 profile, in the version
  `ICC-Profile165-CP1500c.icc` updated on 2026-12-08, as long as the app is free and not offered
  commercially. The app now ships it and uses it from the first launch: nothing to choose in
  Settings. **Choose another profile…** still accepts another `.icc` file, remembered as before;
  **Use the built-in profile** goes back to the included one.
- The new file replaces the old one at the repository root (tests and CI). Its colour data are
  byte-identical to the previous file (every A2B/B2A table, gamut, white point, measurement data):
  only the internal description, the copyright (now farbenwerk.com) and therefore the profile ID
  differ. Conversions, previews and prints are unchanged; a validation session records the new
  file's SHA-256.
- Credit "ICC profile provided by https://www.farbenwerk.com" in the README, in the About window
  and under the profile in Settings.

### Validation assistant: a clearer report, and a file for an AI (owner request, 2026-12-07)
- **Summary first** in the Report step and in `REPORT.md`: the settings for the most faithful
  prints (pre-correction, rendering intent, Image Optimize), each with its numbers, and what
  limits the measurements.
- **Paired comparisons**: sheets are compared patch by patch (the scanner's own error largely
  cancels); a verdict needs twice as many patches one way as the other and a mean change of at
  least 0.2 ΔE00. Patches below the scanner's floor (the near-blacks it reads all alike) plus 4 L*
  are left out of the comparisons.
- **In depth**: paired comparisons, measurements against the profile's own prediction (patch by
  patch), mean per patch group, sheet uniformity, worst patches per sheet.
- **File for an AI** (`SELPHY validation for AI.md`; saved, copied, or written by the export): one
  self-contained Markdown file with the instructions for the answer (summary with the settings
  for the most faithful prints first, then a detailed report), context, key of the print order,
  method, rules for reading the numbers, the app's conclusions to be checked and every
  measurement. Numbers only.

### Maintenance
- **First physical session recorded** in the roadmap (track P): the correction helps on two
  independent pairs of sheets, Perceptual stays the default, Image Optimize must stay off; open
  findings on shadows (below the scanner's floor), the warm cast of corrected greys, near-whites,
  greens and sheet uniformity.

## [0.0.22] - 2026-12-07
Twenty-second pre-release: the validation assistant fixed and made more informative after the
owner's first measuring session (no false resolution warning, sheet codes on the charts, analysis
details, photos judged on neutral grey); the colour pipeline is unchanged. Not verified on physical prints.

### Validation assistant (owner requests from the first measuring session, 2026-12-07)
- **No more false "saved differently" warning on resolution**: chart scans scanned like the
  ColorChecker at 300 dpi were flagged "141 dpi instead of 287". The check compared the
  resolution written in the file, which VueScan derives from *Output > Printed size* (a large
  ColorChecker and a small print get different values), not the scan resolution. It is no
  longer compared (bit depth and embedded profile still are); the real resolution of each chart
  scan is measured from the corner marks, shown, and flagged below 150 dpi.
- **Scan resolution in the instructions**: 300 dpi, 150 at least (scanner check, chart scans,
  user guide).
- **Sheet code on the charts**: new print sets write "P01", "P02"... small, in mid-grey, in the
  bottom margin of each chart, after the correction and outside every patch, mark and white
  sample (the pixels elsewhere are unchanged, tested on 8- and 16-bit files; the mark finder
  still finds the four marks). Photo sheets carry no text. The colour pipeline is unchanged.
- **Analyse tells more** (Chart scans, *Details*, still blind): ΔE00 mean, median, 95th
  percentile and maximum with a plain verdict, per-group means, the five worst patches with
  intended and measured colour, grey neutrality, near-black steps, uniformity, paper white, the
  measured resolution, and the scan with the marks found and the measured areas drawn on it.
- **Photographs step on neutral grey**: each photo to judge is shown on the preview's middle
  grey, with a button for the full-screen view (original, same grey).

### Maintenance
- **Roadmap tidied up**: the project's state brought up to date, a summary of the open items
  (checks on a Mac, print day, input from the owner), the milestones in order (the second
  "M3.4" is now M3.3b), the printer's native raster marked as done.
- **Dropped by the owner**: raising the minimum to macOS 27.2 (the minimum stays macOS 27.0;
  the README, the user guide and the CI notice no longer announce it) and the idea of showing
  the scanner target's patches against the printer's gamut.
- **Future releases planned** in the roadmap: 1.0 after the physical checks (README with
  screenshots), 1.1 photos from other apps and the iPhone (Share menu, AirDrop), 1.2 captions,
  dates, stamp and Christmas frames, print queue and history, paper and ink left; non-goals
  written down (no photo corrections, collages or passport format, nothing that changes colours,
  crop or proportions).

## [0.0.21] - 2026-12-06
Twenty-first pre-release: the working rules of the project written down for Claude sessions; no
change to the app. Not verified on physical prints.

### Maintenance
- **`CLAUDE.md`**: how the project is worked on — branches, local checks, CI, releases only on
  request, conventions (languages, translations, colour, scaling, documentation, tests, visual
  review) and the limits of Claude's cloud sessions — so that any Claude session that opens the
  repository, such as one in a Claude project, follows the same rules.

## [0.0.20] - 2026-12-06
Twentieth pre-release: HEIC/HEIF, AVIF and WebP photos; HDR images refused with a message. Not
verified on physical prints.

### Added
- **HEIC and HEIF photos** (as an iPhone takes them): added to the list, previewed, corrected and
  printed like the other formats, from the file's primary image (not its depth or gain maps), with
  its embedded profile (usually Display P3).
- **AVIF and WebP photos**, read like the other formats (AVIF up to 12 bits per channel, with its
  profile). An **HDR** image (PQ or HLG encoding, as an HDR AVIF can be) is refused with a message
  that says so: it cannot be printed as it is, without a tone mapping the app does not do.

## [0.0.19] - 2026-12-06
Nineteenth pre-release: every sheet of several photos in the Postcard layout view, with the photos
arranged by drag and drop. Not verified on physical prints.

### Added
- **Every sheet in the Postcard layout view** with two or four photos per sheet: all the sheets as
  they will print, each photo whole in its place (thumbnails of the originals).
- **Choose where each photo goes**: drag a photo onto another place to swap them, also between
  sheets, or onto an empty place; the sheets print as shown, in that order. **Back to the list
  order** undoes it. A click on a photo shows it in the preview.

### Changed
- **After generating the corrected copies** the preview turns to the Postcard layout view, to see
  how the copies go on the sheets before printing.

## [0.0.18] - 2026-12-06
Eighteenth pre-release: a sheet printed again matches the paper of the others. Not verified on
physical prints.

### Fixed
- **A sheet printed again matches the others**: the print dialog now proposes the paper every
  sheet printed so far is on — the Postcard with a border too, also for sheets printed with an
  earlier version — instead of always the borderless Postcard, which mixed papers and stopped the
  printing.

## [0.0.17] - 2026-12-06
Seventeenth pre-release: a clearer print validation assistant (what is printed and why, steps in
order, no checklist to tick, paper handling, sheets printed again). Not verified on physical prints.

### Changed
- **Print validation assistant, Files to print**: the step now says how many sheets you will print
  and what each one is for — a table of the test chart's sheets (V0 … V4: what is printed, the
  Image Optimize setting, what it is for) and of the photographs (one sheet each, original and
  corrected side by side, half drawn at random), with column headings for the photographs' roles
  and clearer buttons (**Replace…**, **Don't print**). Below them, what to do in three numbered
  steps (check the photographs, make the print order, export the files), each ticked when done;
  **Next** is available only once the files are exported.
- **Print session without a checklist to tick**: each instruction now comes when it is needed —
  Auto power off and the single paper and ink pack before the first sheet, the code to write on
  the back after each sheet, and the time until which the prints must rest (24 hours after the
  last sheet) in the print step and on measuring day. The step is done when every sheet is
  printed on the same paper.
- **Paper**: the assistant always proposes the borderless Postcard. A sheet that comes out on
  another paper asks whether to go on with that paper (the measurements are not affected as long
  as every sheet is on it; the report notes the paper) or to print it again on the borderless
  Postcard; sheets on different papers stop the printing and are pointed out.
- **Print sheets again**: once printed, any sheet that came out wrong can be selected and printed
  again, with the same prompts.

## [0.0.16] - 2026-12-06
Sixteenth pre-release: the gamut slice at a hue with the selection shown on the preview and the
arrows to the predicted print; a faster CI with the same checks. Not verified on physical prints.

### Added
- **Gamut slice at a hue** (Statistics window): click a hue in the a*-b* plot, or choose it with
  the slider, to see lightness against chroma at that hue, with the printer's and sRGB's
  boundaries and the photo's colours of that hue, and the share of them out of reach at their own
  lightness.
- **The selection on the preview**: the selected hue sector — and a region of lightness and
  chroma dragged over the slice — stays bright on the main window's preview while the rest of the
  photo is dimmed; a badge on the preview shows it and clears it.
- **Where the print puts each colour**: arrows from a sample of the photo's colours to the
  colours the model predicts in print, with or without the correction. The analysis now also
  predicts the print of the uncorrected sRGB numbers for every analysed pixel.

### Changed
- The a*-b* outlines come from a denser sampling (the cube's edges, where the most saturated
  colours are, at 513 points each): no more jagged sRGB outline in the cyans and blues.

### Maintenance
- **Faster CI with the same checks**: the Swift tests that compute run in parallel (those that
  open windows still one after another, in a job of their own, and every listed test must have
  run exactly once); the app and the window snapshots are built in two more macOS jobs beside them; a commit already
  green on `next` is not built again on `main`, and its release publishes the app that was built
  and verified for it; documentation-only pushes run the Linux checks only. The very large image
  tests run at 2400 × 1600 on `next` and at full camera size (24 MP) before every release. The heaviest new
  sheet test renders a quarter-size sheet (same code, same checks).

## [0.0.15] - 2026-12-05
Fifteenth pre-release: two or four photos per sheet, the neutral grey behind the preview in every
theme, the scanner profile remembered. Not verified on physical prints.

### Added
- **Two or four photos per sheet** (inspector > Printing): the photos of the list go on the sheets
  in order, each scaled whole into its part of the sheet (turned if it lies the other way), never
  cropped or stretched, with a 2 mm white border between the photos and around them. The Postcard
  layout view shows the sheet; the status line counts sheets.
- **Neutral grey behind the photo in every theme**: the preview keeps the same middle grey
  (#777777, L* 50) around the photo in the light and dark themes too; an option in the inspector and
  in Settings > General, on by default. The neutral grey theme and the full-screen view use the
  same grey.
- **Scanner profile remembered**: the profile chosen in the validation assistant is proposed in
  every new session and can be chosen or removed in **Settings > Scanner profile**; the report
  records its name and SHA-256.

### Changed
- README: the beginning now explains the whole workflow and what the app does, and what you can
  do, for the best quality in colour and in scaling.

## [0.0.14] - 2026-12-05
Fourteenth pre-release: the interface redesigned. Not verified on physical prints.

### Changed
- **Interface redesigned** around the standard Mac layout: a sidebar with the photos (each says
  whether its corrected copy is ready or must be made again after a change of settings), the
  preview in the centre and an **inspector** on the right with the conversion, print and preview
  settings and the analysis of the photo; the actions are in the **toolbar** (Add, Generate,
  Print, Save, full screen, statistics, inspector).
- A **welcome screen** with the three steps replaces the empty preview until there is a profile
  and photos.
- **Menus and shortcuts**: File > Add Photos (⌘O), Generate Corrected Copies (⌘R), Save (⌘S),
  Print (⌘P); Help with the user guide, the release notes and a link to report a problem.
- **Themes**: neutral grey is now the default; Light and Dark are the alternatives ("Follow the
  system" is retired: a stored choice of it opens in neutral grey).
- One status line with a symbol for each kind of message (progress, done, warning, error); the
  conversion progress and Cancel are there, the toolbar stays still.
- Validation assistant: before each sheet a sheet of the window shows the Image Optimize setting
  in large type (ON in orange, OFF in grey) and says when it changes; the print order shows ON/OFF
  badges; shorter session titles; the session record follows the theme.
- Statistics: the mean and 95th-percentile labels of the histogram no longer overlap; table
  columns sized to their content. Settings: the profile row no longer squeezes its buttons.

### Maintenance
- CI renders the windows in the three themes and publishes them to the `ui-snapshots` branch on
  every push of `next`, for design review; the interface tests read the whole window, toolbar
  included.

## [0.0.13] - 2026-12-05
Thirteenth pre-release. Not verified on physical prints.

### Changed
- **Printing sends the printer's own raster.** The CP1500 reports a single resolution, 300 dpi,
  and takes 8-bit sRGB raster: each copy is now made into exactly that before it reaches macOS —
  1181 × 1748 dots for the borderless Postcard, placed on whole dots from the top-left corner,
  resampled only when its size differs (once, Lanczos in linear light), turned a quarter turn
  without resampling when it lies the other way, and tagged with the sRGB profile macOS uses for
  the printer. The print system has nothing left to scale or convert; a test prints a sheet to PDF
  and renders it at 300 dpi as the printer's filter does, and every dot is the picture's own.
- **The SELPHY and its borderless Postcard are proposed** in the print dialog, and the printer and
  paper chosen there are remembered for the next time.
- **The queue is checked before printing** (paused queue, no paper, ink cassette, printer not
  reachable, not accepting jobs; you can print anyway), and **each copy is followed** in the status
  line until it has come out, or the reason it stopped is shown. If the state cannot be read, printing
  works as before.
- **The validation assistant prints the sheets itself** (Print session > Print the sheets), in code
  order and through the same path as the Print button, so what is measured is what the app prints.
  Before each sheet it says how to set Image Optimize (and when it changes); it goes on only once
  the sheet has come out; the print order shows the printed sheets and an interrupted session
  continues from the first one not printed. Sheets printed another way can be marked as printed.
- The photograph sheets are made at the Postcard's own size (1181 × 1748) with the same resampler,
  so they are printed dot for dot.

### Fixed
- The files step still described the black-and-white photograph retired in 0.0.12.

## [0.0.12] - 2026-11-29
Twelfth pre-release. Not verified on physical prints.

### Changed
- **New test pictures in the validation assistant.** The four synthetic pictures are replaced by
  real photographs, which the eye judges against what it knows, and by a pattern that shows the
  problems objectively:
  - portrait among leaves (kept): light skin and greens, Adobe RGB;
  - portrait with flowers: deep skin, saturated reds and pinks;
  - Tuscan landscape: a sky from storm grey to deep blue, cloud highlights, wheat;
  - market: reds, oranges and yellows beyond the printer's gamut;
  - pattern: hue ramps from grey to the most saturated colours, skin and sky gradients, neutral
    ramp and wedge, shadow and highlight steps, the 24 ColorChecker patches; 16-bit linear
    ProPhoto RGB, rendered by `scripts/make-pattern-chart.py`.

  Sources and licences in `Packaging/TestPhotos/CREDITS.md` (also inside the app, and in the
  About window). A saved session that used the old pictures moves to the new ones, unless its files
  were already exported: then it is finished as it was printed.
- **One sheet per photograph: 10 sheets instead of 15.** The original and the corrected copy of
  each picture are printed in two halves of the same sheet (top and bottom, or left and right for
  an upright picture), so they share ribbon, head pass and paper and are compared side by side;
  which half is which is drawn at random and kept in the key, and the visual step asks which half
  is closer to the screen. The chart sheets stay as they were. A plan not yet exported is made
  again this way.

### Maintenance
- Work is checked on a `next` branch before it reaches `main`, so `main` is always green and a
  manual release is refused on any other branch (`Documentation/RELEASE.md`).
- `scripts/check-local.sh` runs what needs no Mac before pushing: the colour core and its tests,
  the Python tools, the translation table (`scripts/check-translations.py`) and the facts kept in
  more than one place (`scripts/check-consistency.py`: photo roles, chart variants, number of
  sheets, test pictures shipped, checked and credited); the last two also run in CI.
- Tests derive sheet counts from the roles and variants, read the pattern's layout from the file
  its script writes, and say where their empirical thresholds come from.
- The two largest source files are split, with no change in behaviour: the assistant's view by
  session (scanner, printing, measuring), and the session file into data, model and print set.

## [0.0.11] - 2026-11-28
Eleventh pre-release. Not verified on physical prints.

### Changed
- **Validation assistant, the scanner first.** The steps follow three sessions, grouped in the
  sidebar: the scanner (reference chart, scanner check), on any day before printing; the printing;
  and the measuring, at least 24 hours after printing. A saved session reopens at its first open
  step.
- Scan texts corrected: a 48-bit (16 bits per channel) TIFF **or PNG**, 300 dpi is enough, the
  output colour space embedded, the scanner profile applied once; the route verified on the owner's
  scanner (VueScan with its built-in conversion and ProPhoto RGB embedded, an ArgyllCMS
  curves-and-matrix profile chosen in the app) in the assistant, the user guide and
  `PHYSICAL_VALIDATION.md`. 15 sheets.

### Added
- **PNG scans** in the scanner check and the chart scans (also picked up from a folder by code).
- **ColorChecker again** (measuring day): the chart scanned again before the prints and compared
  patch by patch with the scanner check; above 1 ΔE00, or with the file saved differently, the
  assistant says that a setting of the scanning software or the scanner has changed.
- Each chart scan is compared with the ColorChecker scan (bits per channel, embedded profile,
  resolution) and flagged when it was saved differently; also in the report.
- **Diagnosis of the scanner check**: a cast in the greys, white and black too light or too dark,
  colours too saturated or too dull, clipped channels, an 8-bit or untagged file, each with the
  setting to look at; a table of every patch (measured and reference Lab, ΔE00).
- **Scanner profile self-check**: a profile that carries the patches it was made from (ArgyllCMS
  keeps them in the profile) is applied to them; one that cannot reproduce them, such as a
  matrix-only profile made from a TIFF, is flagged before any scan is measured.
- **How to set up the scanning software**: VueScan 9.8 settings (Input, Filter, Color, Output) and
  the ArgyllCMS commands for a scanner profile, in the scanner check.

### Fixed
- Preview, **Postcard layout**: the image placement control (Fit the whole image / Fill the paper)
  was squeezed into a slot narrower than itself, so it spilled past the left edge of the row and
  over the explanation next to it. It now takes its own width and the explanation wraps beside it.

## [0.0.10] - 2026-11-28
Tenth pre-release. Not verified on physical prints.

### Added
- **Built-in test pictures** for the physical validation, four synthetic ones: skin tones (six tones from
  light to deep, softly lit), foliage and sky, a low-key still life, a neutral grey still life with
  a 21-step wedge. Synthetic (rendered by `scripts/make-test-photos.py`, deterministic): free of
  rights, every tone known. 1800 x 1200 px (6 x 4 in at 300 ppi), sRGB PNG. In the assistant:
  **Use the built-in test pictures**; your own photographs can still be chosen.
- **A fifth photograph in the validation**: a real, copyright-free portrait among leaves, for skin
  and greens together in a real photograph. It comes with the app (667 x 1000 px, Adobe RGB, so it
  also exercises a source wider than sRGB, and a portrait-oriented sheet). The validation now prints
  15 sheets; sessions saved by earlier versions keep their photographs and get the new verdict row.

### Changed
- Full screen: each full-resolution layer computes only what it needs (no statistics; the sRGB copy
  only for the view without correction). The corrected view of a 24-megapixel photo appears about a
  third sooner (CI, 3 cores: 8.2 s -> 5.4 s); switching views reuses what was computed.

## [0.0.9] - 2026-11-28
Ninth pre-release. Not verified on physical prints.

### Fixed
- **The validation session could be lost without notice**: a session file that could not be read
  (damaged, or written by a later version) was replaced by a new session at the first change, and
  failed saves were silent. Now fields missing from an older file keep their defaults, a file that
  cannot be read is kept aside under a dated name and reported, and a failed save is reported
  until saving works again.
- The validation assistant renews the references (bookmarks) of files and folders that were moved
  or renamed, so that it keeps finding them.
- VoiceOver: completed steps were announced as "Selected"; gate results, the best intent, a photo
  that cannot be read and the full-screen close button now have labels; decorative icons are hidden.

### Changed
- Faster previews of photos with their own profile: the sRGB copy (the "without correction"
  simulation) is made from the pixels already decoded, on all cores, instead of decoding the file
  a second time (1400-pixel preview: 0.47 s -> 0.12 s for this step on the CI runner; at most one
  8-bit step of difference, in the comparison layer only).
- The full-screen view no longer decodes and keeps a second full-resolution copy of the original.
- Thread-safe caches use Swift's `Mutex`: their thread safety is now checked by the compiler.
- The profile is read in one place (`AppSettings.readProfile`); sandbox access to files goes
  through one helper.

### Tests
- Session storage (unreadable, older and future files, failed saves, moved files), the in-memory
  sRGB conversion (matches decoding again; strips do not change the result), VoiceOver labels,
  timings of the full-screen path by stage. 171 tests.

## [0.0.8] - 2026-11-28
Eighth pre-release. Not verified on physical prints.

### Fixed
- **Generating the corrected copies did nothing useful in the app**: the conversion started before
  access to the bookmarked printer profile was opened, so in the sandbox it could not read the
  profile and stopped with an error shown only in the status line. Access is now opened before the
  conversion (and by the conversion itself), and a failure is shown in an alert.

### Added
- Settings > **Temporary copies**: choose the folder for the generated copies (default: the system
  temporary folder). The app writes to a subfolder "SELPHY CP1500 Print temporary" there; if the
  folder cannot be reached, the system one is used and the status line says so.

### Changed
- The 24-hour clean-up removes only the app's own session folders (UUID-named) in its subfolder,
  nothing else.
- README brought up to date (printing, files and privacy, language setting, test suites).
- **Requires macOS 27.0 or later** (was 14). Built with Xcode 27.2 and Swift 6.4 in the Swift 6
  language mode (data races checked at compile time); deprecated APIs replaced. The minimum will
  move to macOS 27.2 once the CI runner can test on it.
- App state uses Swift **Observation** (`@Observable`) instead of `ObservableObject`: each window
  redraws only for what it shows. The interface language is observable too, so every open window
  changes language at once.

### Tests
- **Interface tests**: each window is opened in a real window and used through its accessibility
  tree (buttons, switches, radio groups, menus opened and items picked), checking what it shows
  and that the settings change; drawing-based checks that windows follow changes made elsewhere;
  observation tests for every model. 163 tests in all.
- "Generate test copies" is now **Generate corrected copies**, with a tooltip saying what it does
  and how many photos it converts; when it is disabled, the reason (no profile, no photos) is shown
  next to it.

## [0.0.7] - 2026-11-27
Seventh pre-release. Not verified on physical prints.

### Added
- **Print validation assistant** (menu Advanced): the physical test of
  `Documentation/PHYSICAL_VALIDATION.md` step by step, with or without a scanner. Test chart
  generated in the app (identical to `validation/charts/selphy_chart_v1.png`), files to print
  named by blind codes in random order with a separate key, print checklist and session record,
  scanner check on a clicked ColorChecker, automatic analysis of the chart scans (corner marks
  found in any orientation), blind visual verdicts on the photographs, report with the gates
  G1-G4 and the model's prediction, export compatible with the Python tools. The session is saved
  between launches.
- ColorChecker reference editions: Classic before November 2014 (default), from November 2014,
  2005, 1976, BabelColor average; SG before / from November 2014; import of your own values
  (CSV, CGATS / IT8 with LAB or XYZ). Also used by `validation/check_scanner.py`.
- Chart-scan analysis in the portable C core (`selphy_chart.c`), cross-checked against the Python
  reference on synthetic scans in CI.
- Statistics: a*-b* plot of the printer's gamut against sRGB with the photo's colours.
- Settings: drag an `.icc` file onto the profile row.
- `Documentation/USER_GUIDE.md`; README brought up to date.

### Changed
- Full-screen view: the view on screen is computed first at full resolution, then the others; the
  Original needs no correction and comes straight from the file.
- The preview's Original view shows the photo in its own colour space (wide-gamut files are no
  longer clipped to sRGB).
- Statistics histogram rebuilt (explicit bars and axes) to avoid the two Charts log warnings.

### Tests
- Input matrix: 16-bit precision, linear 16-bit input, Display P3 sources, 24-megapixel export
  timing.

## [0.0.6] - 2026-11-25
Sixth pre-release. Not verified on physical prints.

### Added
- Statistics: "ΔE00 distribution" scope for the selected photo, like a waveform. Each vertical
  line is the distribution of the predicted ΔE00 of the pixels in one strip, brighter where
  there are more pixels (log scale), coloured by ΔE00 band, with median and 95th-percentile
  lines and guides at 1, 3 and 6. The horizontal axis can be the image width, the image height,
  the lightness L* (which tones print worst) or the hue (which colours; pixels without a
  definite hue are left out). With width or height, the strip under the pointer is marked on
  the preview in the main window.

## [0.0.5] - 2026-11-25
Fifth pre-release. Not verified on physical prints.

### Added
- Interface theme in Settings: follow the system, light, dark, or neutral grey. The neutral grey
  theme takes its values from darktable 5.6's "elegant grey" theme: panels #6A6A6A, a middle grey
  #777777 (L* 50, no chroma) behind the photo, grey controls without the accent colour; it
  applies to all windows and to the system dialogs.

- Full-screen view (toolbar button, View menu, Shift-Command-F; off until called): the photo at
  full resolution on darktable's middle grey (#777777, L* 50), with the same soft-proof as the
  preview. Keys 1-4 for Original / Without / With correction / Compare, S side by side, Z fit or
  100% (one image pixel per screen pixel), +/- and pinch to zoom, drag or scroll to move, left and
  right arrows for the previous/next photo, I to hide the indications, Esc to close. At the bottom,
  thumbnails of the loaded photos to jump to one; the indications hide themselves after 2 seconds.
  The reduced preview appears at once and is replaced by the full resolution when ready; only the
  last two photos are kept at full size, and everything is freed on closing.
- The preview options (paper white, monitor black) are remembered and shared with the full-screen
  view.

### Fixed
- The Statistics window had no background of its own: its light-mode snapshot came out dark.

## [0.0.4] - 2026-11-25
Fourth pre-release. Not verified on physical prints.

### Changed
- Statistics is now a window of its own instead of a sheet: resizable, it can stay open next to
  the preview and follows the previewed photo; a click in its table selects the photo in the
  main window. Sortable columns, histogram coloured by dE00 band with mean and 95th percentile
  marked, best rendering intent highlighted with a "Use" button, progress counter, tooltips on
  the metrics.
- Settings: the rendering intent is also shown next to black point compensation (same setting
  as the main window); "Show in Finder" for the profile.
- About window: credits and the full LittleCMS licence text (also included in the app bundle).

### Performance
- Moving the pointer over the preview redraws only the readout line (in the Dark zones and Out
  of gamut views the highlighted share was recomputed over every pixel at each move).
- The analysis computes the Lab values once (new core function `selphy_analyze_photo_lab`):
  about a third less work per photo and per intent change; results are identical.
- Statistics: each photo is decoded once for the three intents, several photos are analysed at
  the same time, and results are kept while the app is open (reopening the window is instant).
- Thumbnails are cached.

### Fixed
- Preview caches identified ICC profiles by length and first 80 bytes only: two different
  profiles with the same header could share cached results. They now use a SHA-256 digest.

## [0.0.3] - 2026-11-25
Third pre-release. Not verified on physical prints.

### Added
- Statistics window: deviation distribution of the selected photo (histogram, median and
  percentiles, shares above thresholds, split by lightness zone), table of all loaded photos,
  comparison of the three rendering intents with a suggestion, CSV and PDF export.
- Preview views: Dark zones (shadows the printer cannot reproduce, adjustable margin), Out of
  gamut (adjustable chroma loss), Postcard layout (Fit/Fill with the cut part dimmed); adjustable
  dE scale with a colour legend; zoom 100/200/400%; readout of the colour under the pointer
  (original and predicted Lab, dE00).

### Fixed
- The Settings button in the toolbar did nothing (macOS 14+).
- Thumbnails stayed on the placeholder for some photos: access to listed photos is now held,
  with fallbacks and a warning icon on failure.

### Changed
- CI: actions/checkout and actions/setup-python updated to v7 (Node 24).
- CI: actions/upload-artifact v7, actions/download-artifact v8 and softprops/action-gh-release v3 (Node 24; removes the Node 20 deprecation warning). Note: the release job with these versions is first exercised by the next release.

## [0.0.2] - 2026-11-24
Second pre-release. Not verified on physical prints.

### Added
- Print… button: sends the generated copies to the macOS print dialog (AirPrint), fit/fill
  placement, one sheet per image, notice about printer-side Image Optimize.
- New window layout: photo list with thumbnails (hideable, drag and drop) next to a large
  preview; choose which photo the preview shows; bottom bar with the main options; Settings
  window (Cmd-,). Default size 980 x 680.
- App icon.
- Dark mode: the main pane now has its own appearance-aware background (it rendered white under
  light text in the dark-mode snapshot).
- App quits when its window is closed (it no longer stays running in the background).

## [0.0.1] - 2026-11-24
First pre-release. Not verified on physical prints and not yet checked by the owner on a Mac.

### Added
- Colour pre-correction of photos for the Canon SELPHY CP1500 through the Farbenwerk ICC
  profile (vendored LittleCMS 2.20); the corrected values are tagged sRGB.
- Inputs: JPEG, JPEG XL, PNG, TIFF (embedded profiles honoured; greyscale, CMYK and Lab
  converted to sRGB first). Output: PNG (lossless, default) or JPEG.
- Print preview: original, predicted print without and with correction, split comparison,
  ΔE map, paper-white simulation, per-photo checks (not reproducible colours, shadows,
  black-and-white tint). In-memory cache for fast option changes.
- Saving corrected copies to a remembered folder (never overwrites or deletes), progress and
  cancellation, profile report restored at launch.
- Sandboxed `.app`, ad-hoc signed, not notarised.
- Interface in English (default) or Italian, selectable in the app.

### Known limitations
- Preview and corrections are model-based; no physical print has validated them yet.
- Printing from the app is not available yet; copies are saved and printed by other means.
- No app icon.
