# What CPNP could give the app

**In the app so far**: *Image Optimize* and *Print Finish* read from the printer's status (built 2026-12-27:
`CPNP.swift`, `PrinterSettingsReader.swift`), whether the printer still answers while a sheet prints (`PrinterWitness.swift`) and, from 2.2, the cassettes and the exact error,
before and during a print, and the question about the sheets loaded (`PrintMonitor.swift`, `PaperReload.swift`). Everything else goes through AirPrint (IPP). This page records
what Canon's own network protocol could add, so that the work in the [ROADMAP](ROADMAP.md) ("Next") can be decided on facts.

CPNP is the protocol of Canon's phone app. Canon does not document it: what is known was worked out by other
projects (see *Sources*). It works only over the network, not over USB. The tool *Stato SELPHY* in
[`development utilities/`](../development%20utilities) speaks it, for trials.

How far each point is known:
- **Measured**: seen on the owner's CP1500 (firmware 1.0.7.0) on 2026-12-26 and 27; the printer idle, except in the AirPrint job below.
- **Reported**: read in other projects, not tried here.

## Reading the printer's state, while printing stays on AirPrint

One question over UDP (port 8609), without opening a session. It prints nothing and changes nothing.

| What it tells | Evidence | What the app could do with it |
|---|---|---|
| Whether the printer answers | Measured | Tell "the printer is there, the Mac is still connecting" from "the printer cannot be reached" |
| Idle, busy or in error | Idle and busy measured, also during an AirPrint job (below) | Say that the printer is busy with another job |
| Paper cassette: none, Card, L or Postcard | Postcard and none measured: taking the cassette out shows at once, while IPP went on saying Postcard for over two minutes, even while it reported the cassette missing | Warn before printing; ask how many sheets were loaded (below) |
| Ink cassette: none, Card, L or Postcard | Postcard measured; taking it out not tried | Warn before printing; ask about a new ink cassette |
| The exact error (below) | Paper cassette missing measured; the others reported |
| The step of the job: preparing, stopped by an error; perhaps the colour pass | The first two measured in an AirPrint job; the passes not seen yet (below) | Say how far the sheet is | Say what to do, instead of a general sentence |
| Mains or battery, and the battery level | Mains measured; battery reported | Warn when the battery is low |
| Settings in the printer's menu: Print Finish, Image Optimize, Filter (below) | Measured 2026-12-27 | Show them in the app, and warn before printing that *Image Optimize* is on |
| Firmware version, smallest and largest JPEG taken | Measured | Details for a problem report |

The errors, with the app's present sentence where one sentence covers several cases:

| Error reported by CPNP | Today, from IPP |
|---|---|
| Out of paper | "No paper: put paper in the cassette." |
| Paper cassette missing | "The paper cassette is missing: put it back." (`input-tray-missing`, reported in a job) |
| Paper cover open; paper put in badly | No sentence of their own |
| Paper of the wrong size; ink cassette of the wrong size or kind; paper and ink of different sizes | One sentence for all: the paper or ink cassette does not match |
| Ink used up; ink cassette missing | One sentence for both: "The ink cassette is used up or missing." |
| Unknown ink cassette | No sentence of its own |
| Paper jam | "Paper jam: follow the instructions on the printer's screen." |
| A finished print to take away; battery flat; picture that cannot be read | No sentence of their own |

### During an AirPrint job (measured, 2026-12-27)

One print from the app over Wi-Fi with the paper cassette taken out, cancelled before it was put back:

| Time | CPNP | IPP |
|---|---|---|
| 13:58:40 | cassette missing (state byte 2), no job yet | nothing |
| 13:59:54 | busy | processing (13:59:55) |
| 14:00:15 | error 0x10102, paper cassette missing | `input-tray-missing` (14:00:14), stopped (14:00:16) |
| 14:01:07 | error gone, idle a second later | no reason (14:01:06), idle (14:01:09) |
| 14:01:28 | cassette back | nothing |

- **CPNP answers while an AirPrint job is in the printer.**
- **Before printing only CPNP knows**: it reported the missing cassette 94 seconds before IPP did.
- **During the job the two say the same thing at the same time**, about 20 seconds after it starts. For this error the
  message can be put right with IPP alone.
- 7 questions in about 3 minutes got no answer; six were followed by an answer 1 or 2 seconds later, the seventh was the last one recorded.
- Bytes 64 and 65, read as one number, went from 0x000F (idle) to 0xFF01 and, at the error, 0xFF0C. These are the
  codes that offprint lists for a CPNP session as *preparing* and *paused on error*; the same list has the passes
  (0xFF02 to 0xFF09). So the pass may be readable during an AirPrint print too: a sheet that really prints has to show it.
- Byte 1 went from 0x01 to 0x44 for the whole job; it did not in a CPNP session without a job. Meaning not known.

### The settings chosen in the printer's menu

Found by the owner on 2026-12-27, changing one setting at a time on the printer while *Stato SELPHY* recorded; none
of the projects below lists them. Bytes of the 512-byte status, counted from 0:

| Byte | Setting | Values |
|---|---|---|
| 43 | Print Finish | 1 Glossy, 3 Semi-gloss, 4 Satin |
| 44 | Image Optimize | 1 off, 2 on |
| 46 | Filter | 1 off, 2 Vivid, 3 Neutral, 4 Positive Film, 5 Sepia, 6 B/W |

For the finish and Image Optimize each value is the one of the CPNP print command minus one. Bytes 42, 45 and 47 to 49
are not known yet; they may be other settings. The app could only read these, not change them: no command that
changes the menu is known. *Image Optimize* does act on AirPrint prints (measured on paper, 2026-12-07); the filter is
reported not to; whether the finish does is not known.

### Asking how many sheets were loaded

The app already counts the prints and sheets left (*Print Queue*), but only if the user says when paper or ink
is loaded. When CPNP reports the paper cassette taken out and put back, the app could ask how many sheets are
in it now. Both were seen, within a second or two. It stays a question: the printer does not say how many there are. A cassette taken out while the app
is closed is not seen.

## What only printing over CPNP would give

These need the whole job to go through CPNP instead of AirPrint. **On hold** (owner, 2026-12-27; see the ROADMAP).

- Finish chosen for each job: glossy, semi-gloss, satin. Reported.
- *Image Optimize* chosen for each job, so it could be forced off. Reported.
- Patterns in the clear coat (glossy and matte areas, one bit per dot); this pass, like that of semi-gloss and satin,
  is slower. Reported.
- Up to 20 sheets in one job; going on after an error; cancelling. Reported.
- The pass being printed (yellow, magenta, cyan, coat): reported for the session that prints; perhaps not only there (above).

A session opens and closes cleanly without a job (measured). The cost: the app would have to do what the Mac's
print queue does now (copies, waiting, cancelling, trying again), a session left open can block the printer until it is
switched off and on, and the colours would have to be checked again on a chart, for each finish.

## What it does not give

- **No level for ink or paper**: no command or status value for it is known, in CPNP or in IPP. The printer's web page
  for supplies (`/supply/ink_content.html`, port 8008; login `ADMIN` with the *WebUI Password* on the printer's screen)
  only lists the ink and paper sets Canon sells and how many prints a new one makes (seen by the owner,
  2026-12-26). The other pages of that interface hold network and security settings: nothing useful to the app.
- **Which AirPrint job is printing**, or how many of its sheets are done: nothing of that kind has been seen.
- Some commands have no known meaning. They must not be sent to find out: some could change the printer's settings.

## To find out before building

1. Whether bytes 64 and 65 follow the colour passes **while an AirPrint sheet really prints**.
2. Taking out the ink cassette, and the other error values, on the real printer.
3. Why some questions get no answer (3 in about 20 seconds in one trial, none in two minutes in another, 7 in three minutes in the last). Until
   then one missed answer must never become "cannot be reached".
4. On the owner's Mac: that the printer's address is found from the Mac's print queue (`device-uri`), that over USB
   the settings are "not available" and printing works as today, and the same with the local network permission refused.
   Tried so far only with a simulated printer, by its number and by its Bonjour name, inside the app's sandbox (macOS 15).
   The sandbox takes answers only from the port asked (8609): that the real printer answers from there is still to be seen.
5. Whether being asked every ten seconds keeps the printer from switching itself off (Auto power off).

## Sources

- [SELPHY FTP Print Server](https://github.com/hgjazhgj/SELPHY_FTP_Print_Server) (only its manual is public). It sends
  1232 x 1800 dots, as Canon's app does, and measures 287 dots per inch on paper instead of 300: not a size to copy.
- [selphy-cli](https://github.com/songquanpeng/selphy-cli) and [selphy-print](https://github.com/tlambertz/selphy-print) (MIT)
- [offprint](https://github.com/tinfoil-chewer/offprint) (GPL: only its protocol notes were read; its code must not be copied here)
