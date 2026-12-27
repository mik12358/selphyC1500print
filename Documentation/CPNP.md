# What CPNP could give the app

**Nothing here is in the app.** SELPHY CP1500 Print talks to the printer only through AirPrint (IPP). This page
records what Canon's own network protocol could add, so that the work in the [ROADMAP](ROADMAP.md) ("Next")
can be decided on facts.

CPNP is the protocol of Canon's phone app. Canon does not document it: what is known was worked out by other
projects (see *Sources*). It works only over the network, not over USB. The tool *Stato SELPHY* in
[`development utilities/`](../development%20utilities) speaks it, for trials.

How far each point is known:
- **Measured**: seen on the owner's CP1500 (firmware 1.0.7.0) on 2026-12-26 and 27, printer idle.
- **Reported**: read in other projects, not tried here.

## Reading the printer's state, while printing stays on AirPrint

One question over UDP (port 8609), without opening a session. It prints nothing and changes nothing.

| What it tells | Evidence | What the app could do with it |
|---|---|---|
| Whether the printer answers | Measured | Tell "the printer is there, the Mac is still connecting" from "the printer cannot be reached" |
| Idle, busy or in error | Idle measured; the others reported | Say that the printer is busy with another job |
| Paper cassette: none, Card, L or Postcard | Postcard and none measured: taking the cassette out shows at once, while IPP still said Postcard for the 14 seconds recorded | Warn before printing; ask how many sheets were loaded (below) |
| Ink cassette: none, Card, L or Postcard | Postcard measured; taking it out not tried | Warn before printing; ask about a new ink cassette |
| The exact error (below) | Reported | Say what to do, instead of a general sentence |
| Mains or battery, and the battery level | Mains measured; battery reported | Warn when the battery is low |
| Settings in the printer's menu: Print Finish, Image Optimize, Filter (below) | Measured 2026-12-27 | Show them in the app, and warn before printing that *Image Optimize* is on |
| Firmware version, smallest and largest JPEG taken | Measured | Details for a problem report |

The errors, with the app's present sentence where one sentence covers several cases:

| Error reported by CPNP | Today, from IPP |
|---|---|
| Out of paper | "No paper: put paper in the cassette." |
| Paper cassette missing; paper cover open; paper put in badly | No sentence of their own |
| Paper of the wrong size; ink cassette of the wrong size or kind; paper and ink of different sizes | One sentence for all: the paper or ink cassette does not match |
| Ink used up; ink cassette missing | One sentence for both: "The ink cassette is used up or missing." |
| Unknown ink cassette | No sentence of its own |
| Paper jam | "Paper jam: follow the instructions on the printer's screen." |
| A finished print to take away; battery flat; picture that cannot be read | No sentence of their own |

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
in it now. Taking it out was seen; putting it back was not recorded. It stays a question: the printer does not say how many there are. A cassette taken out while the app
is closed is not seen.

## What only printing over CPNP would give

These need the whole job to go through CPNP instead of AirPrint. **On hold** (owner, 2026-12-27; see the ROADMAP).

- Finish chosen for each job: glossy, semi-gloss, satin. Reported.
- *Image Optimize* chosen for each job, so it could be forced off. Reported.
- Patterns in the clear coat (glossy and matte areas, one bit per dot); this pass, like that of semi-gloss and satin,
  is slower. Reported.
- Up to 20 sheets in one job; going on after an error; cancelling. Reported.
- The pass being printed (yellow, magenta, cyan, coat): it is told only to the session that prints. Reported.

A session opens and closes cleanly without a job (measured). The cost: the app would have to do what the Mac's
print queue does now (copies, waiting, cancelling, trying again), a session left open can block the printer until it is
switched off and on, and the colours would have to be checked again on a chart, for each finish.

## What it does not give

- **No level for ink or paper**: no command or status value for it is known, in CPNP or in IPP. The printer's web page
  for supplies (`/supply/ink_content.html`, port 8008; login `ADMIN` with the *WebUI Password* on the printer's screen)
  only lists the ink and paper sets Canon sells and how many prints a new one makes (seen by the owner,
  2026-12-26). The other pages of that interface hold network and security settings: nothing useful to the app.
- **Nothing about jobs sent by AirPrint** beyond the state above, as far as is known.
- Some commands have no known meaning. They must not be sent to find out: some could change the printer's settings.

## To find out before building

1. What CPNP answers **while an AirPrint job prints**, and with a job sent with the paper cassette out. Without this
   it is not known whether it helps the messages of a print at all.
2. Taking out the ink cassette, and the error values, on the real printer.
3. Why some questions get no answer (3 in about 20 seconds in one trial, none in two minutes in another). Until
   then one missed answer must never become "cannot be reached".
4. How the app finds the printer's address from the Mac's print queue, and that over USB everything works as today.
5. The local network permission: its text now speaks only of photo servers. If it is refused, the app must behave as today.

## Sources

- [SELPHY FTP Print Server](https://github.com/hgjazhgj/SELPHY_FTP_Print_Server) (only its manual is public). It sends
  1232 x 1800 dots, as Canon's app does, and measures 287 dots per inch on paper instead of 300: not a size to copy.
- [selphy-cli](https://github.com/songquanpeng/selphy-cli) and [selphy-print](https://github.com/tlambertz/selphy-print) (MIT)
- [offprint](https://github.com/tinfoil-chewer/offprint) (GPL: only its protocol notes were read; its code must not be copied here)
