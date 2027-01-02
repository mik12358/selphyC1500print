# Working on SELPHY CP1500 Print

A native macOS app (Swift 6, SwiftUI, macOS 27) that pre-corrects photos for the Canon SELPHY
CP1500 with the printer's Farbenwerk ICC profile and prints them as the printer's own 300 dpi
raster. The colour conversion is a portable C core on LittleCMS (`Sources/SELPHYColorCore`,
vendored LittleCMS in `Sources/CLittleCMS`). What the app does: `README.md`; how: `Documentation/HOW_IT_WORKS.md`; for users:
`Documentation/USER_GUIDE.md`; plan, open items and evidence levels: `Documentation/ROADMAP.md`;
history: `CHANGELOG.md`; versions and releases: `Documentation/RELEASE.md`.

## The owner
- The owner is Michele (GitHub `mik12358`). Talk to him in **Italian**; code, comments, commit
  messages and documentation are in **English**.
- He decides what is built. For a large or ambiguous change, propose first and wait; for a clear
  request, do it.
- **Never release unless he asks for a release.** Finishing a change means: CI green on `next`,
  `main` fast-forwarded, no release.

## Branches and checks
1. Work on `next` (CI runs on every push there).
2. Before pushing: `scripts/check-local.sh` (colour core and its tests, translations, facts kept
   in more than one place, Python validation tools). It needs CMake, a C compiler and Python 3
   with numpy, pillow, scipy and tifffile; choose the interpreter with `PYTHON=/path/to/python`.
3. Push `next`, wait for the run "macOS build" to be green, then fast-forward `main`:
   `git push origin next:main`. `main` only ever receives commits that passed on `next`.
4. The Swift app cannot be built on Linux: the CI on macOS is the compiler and the test runner.
   Read failures with `gh run view <id> --log-failed`; the summary annotations (test counts,
   timings, model checks) are readable through the REST API.

## Releases (only when asked)
1. Bump `CFBundleShortVersionString` in `Packaging/Info.plist` and turn `## [Unreleased]` in
   `CHANGELOG.md` into `## [x.y.z] - date` with a one-line summary (it becomes the release notes).
   Something new: start the section with `### Highlights` and run `scripts/make-whats-new.py` (the site's *What's new*, see `Documentation/RELEASE.md`).
2. Commit on `next`, CI green, `git push origin next:main`.
3. `gh workflow run "macOS build" --repo mik12358/selphyC1500print --ref main -f release=true`.
   The workflow reuses the app built and verified on `next` for the same commit, runs the 24 MP
   image tests, creates the tag and publishes the zip and its SHA-256.
4. Since 1.0.0 (2026-12-08) releases are full releases; still ad-hoc signed and not notarised,
   until the owner decides otherwise.

5. The separate app for macOS 14 to 26 (same code, `EDITION=macos14-26`): a
   `## [x.y.z for macOS 14-26]` section in the CHANGELOG, then the same command with
   `-f release_macos14_26=true` in place of `release=true`. A full release, tag
   `vx.y.z_macos14-26`, never the latest: see `Documentation/RELEASE.md`.

## Conventions
- **Interface in English; Italian, German, French and Spanish selectable.** Every user-facing string
  goes through `tr(...)` / `trf(...)` / `trn(...)` and needs its entry in every table
  (`Italian`-, `German`-, `French`- and `SpanishStrings.swift` in `Sources/SELPHYCP1500Print`);
  `scripts/check-translations.py` must report 0 problems (it also flags unused entries).
- **Colour first.** The neutral grey theme is the default (for judging colours); the preview keeps
  a middle grey (#777777) behind the photo. Never change the colour pipeline without tests and an
  entry in the CHANGELOG.
- **Scaling never changes a photo's proportions** (no stretching; whole photos with white margins
  unless the owner chose *Fill* for one photo per sheet).
- Keep `README.md`, `Documentation/HOW_IT_WORKS.md`, `Documentation/USER_GUIDE.md`, `CHANGELOG.md` and `Documentation/ROADMAP.md`
  in step with every user-visible change. Describe only what the app really does.
- Tests: XCTest in `Tests/SELPHYCP1500PrintTests`. In CI the tests that compute run in parallel
  (one process per test), so they must not share state (own temporary folders, own settings
  suites); the classes that open windows are listed once in the workflow's `WINDOW_TESTS`.
- Visual review: on every push of `next` the CI publishes the window snapshots (`WindowTests`)
  to the branch `ui-snapshots`. Look at them after UI changes:
  `git fetch origin +ui-snapshots:refs/remotes/origin/ui-snapshots && git archive origin/ui-snapshots | tar -x -C /tmp/snap`.
  The README's and the site's pictures (`readme-*`) are rendered only by a run started by hand with
  `-f readme_images=true`, which publishes to `ui-snapshots-review`.
- Commit messages end with the attribution lines the session asks for (Co-Authored-By and the
  session link).

## Limits of Claude's cloud sessions (do not work around them)
- Pushing tags and deleting branches are refused: releases create their tag in the workflow.
- The GitHub GraphQL API may be blocked: use the REST API (`gh api repos/...`).
- Installing Python packages system-wide is refused: use a virtual environment.
- A refused network, permission or folder access is an answer, not an obstacle to get around.

## Open items (see the ROADMAP)
- 1.0.0 released (2026-12-08) after the physical checks; 1.3.0 and 1.3.1 released (2026-12-19), 1.3.2 (2026-12-20, borderless Postcard really selected), 1.3.3 (2026-12-22, sturdier launch), 1.4.0 (2026-12-22, list reopened, frame colours, *Use PhotoPrism*, three languages), 2.0.0 (2026-12-24, borderless enlargement made up for, Postcard with a border, Immich experimental), 2.0.1 (2026-12-25, fixes only), 2.0.2 (2026-12-25, borderless sheets at the printer's own 1248 x 1872 dots), 2.0.3 (2026-12-25, workflow fixes, texts revised), 2.0.4 (2026-12-27, only the SELPHY's own papers, issue #3). 2.0.4 for macOS 14-26 (2026-12-28, separate experimental app), 2.1.0 (2026-12-29, printer settings shown, how each sheet ended, white margin, scanner check; also for macOS 14-26, no longer experimental), 2.1.1 (2026-12-29, photos left out of a print, false "cannot be reached" fixed; also for macOS 14-26), 2.1.2 (2026-12-30, fixes only, 25 of them; also for macOS 14-26), 2.2.0 (2027-01-03, photos per sheet sheet by sheet, exact printer messages, sheets loaded; also for macOS 14-26). Both papers verified on real prints (2026-12-27). Next: the items under *Next* in the ROADMAP, an Immich user's confirmation, Card and L papers (see the ROADMAP). AI enlargement is dropped for good (2026-12-23).
