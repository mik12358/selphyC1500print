# Development utilities

Small tools used to study how the SELPHY CP1500 talks to a computer. They are **not part of
SELPHY CP1500 Print**, are not in its releases and share no code with it. Their interface is in Italian only.

| | What it does |
|---|---|
| [`StatoSELPHY/`](StatoSELPHY) | *Stato SELPHY*, a small Mac app: watches what the printer says about itself, sends it the known messages, and can print a test sheet over CPNP. It also keeps the history of the app's downloads |
| [`stato_selphy.py`](stato_selphy.py) | The first version, for the Terminal: it only watches. `python3 stato_selphy.py [printer IP]` |

CPNP is Canon's own network protocol, the one its phone app uses. It is not documented by Canon. IPP is
the standard protocol behind AirPrint, the one SELPHY CP1500 Print prints with.

## Stato SELPHY

Open `StatoSELPHY/StatoSELPHY.xcodeproj` with Xcode 26 or later and run it. An app already built is in the
artifacts of the workflow *Stato SELPHY* (ad-hoc signed, not notarised). macOS asks for access to the local
network the first time.

- **Avvia** asks three sources every second and adds a line when an answer changes: `CPNP` and `IPP` (the
  printer), `MAC` (the Mac's print queues); `byte` lists the status bytes that changed. The logs are in
  `~/Library/Logs/Stato SELPHY`.
- **Chiedi alla stampante** sends one request and shows the whole answer: identity, network data and full
  status over CPNP; attributes, finished jobs, *would you take a borderless Postcard?* and *identify
  yourself* over IPP; usage counters over HTTP. None of them prints. The answers can contain the serial number.
- **Prova una sessione** opens a CPNP session and closes it without sending a job.
- **Stampa di prova…** prints one borderless Postcard over CPNP, with the finish and *Image Optimize*
  chosen. **It uses a sheet**, and the colours are not corrected.

A session left open can block the printer until it is switched off and on again; the app closes it after an
error, an interruption or when it quits. Commands whose effect is unknown are left out on purpose.

### Download tab

GitHub gives only the current download count of each release. *Stato SELPHY* reads it when it opens, every six
hours while it stays open and with **Leggi adesso**, and keeps every reading in
`~/Library/Application Support/Stato SELPHY/download.json`. The tab compares any two days with a reading, version by
version, and lists the total of each day; **Esporta CSV…** saves all the readings. **Per versione** draws the total of each version as bars, **Nel tempo** one line for each version; the list beside them
chooses the versions, from 1.3.0 on by default, and the choice is kept. Lines start at the first reading or, for a version
that came out later, from zero at its release. Only the zips of the app count, not the
`.sha256` files. Days on which the app was never opened have no reading, and cannot be recovered later.

The history starts with three readings of 29, 30 and 31 December 2026 (`FirstReadings.json`). In the first two the seven
1.2.x versions are known only as a sum, so their rows show a dash.

`StatoSELPHY/simulated_printer.py` stands in for the printer's CPNP side on 127.0.0.1; the workflow runs the app
against it at every change here.

## What is known so far

Measured on the owner's CP1500 on 2026-12-26, printer idle:
- CPNP and IPP both answer.
- With the paper cassette taken out, CPNP says so at once; IPP still reported the Postcard loaded in the 14
  seconds recorded.
- CPNP left 3 requests without an answer in about 20 seconds in one trial, and none in two minutes in
  another; the cause is not known.
- A CPNP session opens and closes without printing: the printer is ready for a job after about 3 seconds, and
  free again about 2 seconds after the session is closed.
- Over IPP the printer offers no finish (`finishings-supported` is `none`), gives no level for ink or paper, and
  answers yes to a borderless Postcard JPEG (Validate-Job).
- The usage counters answer with an HTTP error 500: the request known from the notes is not enough.

- CPNP also answers while an AirPrint job is in the printer (2026-12-27), and its status shows some settings of the
  printer's menu: see [`Documentation/CPNP.md`](../Documentation/CPNP.md).

Not verified yet: printing over CPNP (tried only on the simulated printer), and what CPNP says while an AirPrint
sheet really prints.

## Sources

The protocol was worked out by other projects; the names of the states and errors and the order of the messages
follow their notes. The code here was written for this tool.
- [selphy-cli](https://github.com/songquanpeng/selphy-cli) (MIT)
- [selphy-print](https://github.com/tlambertz/selphy-print) (MIT)
- [offprint](https://github.com/tinfoil-chewer/offprint) (GPL: only its protocol notes were read)
