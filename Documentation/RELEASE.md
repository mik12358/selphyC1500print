# Release process

`scripts/make-app.sh` builds `SELPHY CP1500 Print.app` from the SwiftPM executable
(Info.plist and entitlements are in `Packaging/`); `scripts/verify-app.sh` checks it.

## Sandbox and permissions
The app is sandboxed (`com.apple.security.app-sandbox`) and only reaches files the user
picks (`files.user-selected.read-write`). The ICC profile and the save folder are remembered
with security-scoped bookmarks, hence `files.bookmarks.app-scope`. The update check asks
GitHub's API for the releases and downloads the new zip on request (`network.client`) into the
Downloads folder (`files.downloads.read-write`). The only other network access is to the user's
own PhotoPrism or Immich, on the local network, once turned on in Settings.

## Signing: ad-hoc only, no notarisation (owner decision)
There is no Developer ID and the app is not notarised. The CI signs ad-hoc
(`codesign --sign -`). Users must try to open it once, then choose Open Anyway in System Settings > Privacy & Security
(macOS 15 and later no longer offer right-click → Open), or run
`xattr -dr com.apple.quarantine "SELPHY CP1500 Print.app"` after unzipping. This is stated in
every release's notes.

## Versioning
- `0.0.x`: pre-releases (marked as such on GitHub) while verification is incomplete.
- `1.0.0`: only when every item below is ticked.
- The version lives in `Packaging/Info.plist` (`CFBundleShortVersionString`); the release tag
  must be `v<version>` or the CI fails.

## Where work happens
- Changes go to the `next` branch first; the CI builds and tests every push there. Run
  `scripts/check-local.sh` before pushing: it runs what can run without a Mac (Python tools,
  translation table, sheet counts).
- `main` only moves forward to a `next` commit whose CI passed (`git push origin next:main`, a
  fast-forward), so `main` is always green and every release comes from a tested commit.

## How to release
1. Update `CHANGELOG.md` (a `## [x.y.z]` section is required: it becomes the release notes). A version with something new
   starts with `### Highlights`: a headline and two to four one-line items, required for every `x.y.0`. Then run
   `scripts/make-whats-new.py`: it writes the site's *What's new* from them (the checks fail if it was not run). Versions
   still in development never go on the site: only sections with a number and a date are read. Set
   the version in `Packaging/Info.plist`; on `next`, wait for green CI, then move `main` to it.
2. Either push the tag (`git tag vX.Y.Z && git push origin vX.Y.Z`) or run the workflow manually on `main` (Actions → macOS build → Run workflow, "release" ticked; on another branch it publishes a pre-release): the CI then creates the tag.
3. The workflow publishes the zip and its SHA-256 as a GitHub release (a pre-release for `0.x` and for a release started from any branch other than `main`, such as a
   feature line published before it reaches `main`; the app's update check offers only full releases).
   If the same commit already passed every job on `next` or `main` (Linux checks, Swift tests,
   app build and verification), the release takes the app that run built and verified, after
   checking its version and checksum, instead of building and testing it again; otherwise the
   release run builds and tests it first.

## The separate app for macOS 14 to 26
The same code makes a second app, *SELPHY CP1500 Print macOS 14-26* (`EDITION=macos14-26 scripts/make-app.sh`), with a
name, an identifier (`it.spinolo.selphycp1500print-macos14-26`), settings and updates of its own (`AppEdition.swift`).
- Every run builds and verifies both apps. A run started by hand also opens this one on macOS 15 and 26 (job
  `older-macos`), and it is published only if that works; when GitHub has no such Mac free, run the failed jobs again.
- To publish it: write a `## [x.y.z for macOS 14-26]` section in `CHANGELOG.md` (its release notes), then run the workflow
  with "release_macos14_26" ticked, on any branch. "release" publishes the normal app only: a version of both takes both.
- From `main` it is a full release, from any other branch a pre-release; never the latest release. The tag is `vx.y.z_macos14-26` and the zip ends in `-macos14-26.zip`:
  the normal app does not read such a tag as a version, so it never offers this file, not even as a full release.
- This app offers only the releases with its own tag, pre-releases included.

## How the CI saves time without checking less
- A `plan` job decides what each run does. A push of `main` to a commit already green on `next`
  checks nothing twice; a push that changes only documentation or the showcase site (the
  Markdown files at the top such as `README.md`, `CHANGELOG.md` and `CLAUDE.md`, `Documentation/`,
  `docs/`, and `scripts/make-site-images.py`, `make-social-card.py`, `make-readme-frames.py`, `make-whats-new.py`)
  runs only the quick consistency and translation checks (seconds, on Linux): no colour core
  build, no PhotoPrism job, no macOS jobs. That holds only when the previous commit of that
  branch was verified by a green run.
- A newer push on a branch (or a newer check started by hand on it) cancels the older run that
  is still waiting or running, so outdated commits do not keep the macOS runners busy. Releases
  and runs on `main` are never cancelled: a run on `main` waits for the one before it.
- The macOS jobs run side by side: `test` (the Swift tests that compute, in parallel, one
  process per test), `windows` (the tests that open windows, one after another as before),
  then, on `next` and pull requests, the window snapshots (the windows rendered for design review,
  published to the `ui-snapshots` branch) with the build it has already made) and `package` (the
  .app). The classes that open windows are named once, in the
  workflow's `WINDOW_TESTS`; each job checks that every test it owns ran exactly once, so no test
  can be lost between the two. Timings and model checks printed by the tests are collected through
  `SELPHY_TEST_DIAGNOSTICS` into the summary annotation.
- The pictures of the README and the showcase site (the `readme-*` screenshots and one sheet of
  every frame) are not rendered on every run: they take about two minutes and change rarely. To
  make them, run the workflow by hand with "readme_images" ticked; they go, with the other
  snapshots, to the branch `ui-snapshots-review`, where `scripts/make-readme-frames.py` and
  `scripts/make-site-images.py` take them from.
- The very large image tests (preview, full-screen layers and export of a camera-size photo) run
  at 2400 × 1600 in `test`: the same full-resolution path for a sixth of the work. At full size,
  6000 × 4000 (24 MP), they run in `large-images` before every release, even when the release
  reuses the app verified on `next`, and on `main` when it is built; their timings are in its
  annotation. Without `SELPHY_LARGE_IMAGES` (on your Mac) they run at full size.
- Tests that run in parallel must not share state: each uses its own temporary folders and
  settings suite.
- The job `photoprism` (Linux, beside the macOS jobs) tests the PhotoPrism client against a fixed
  PhotoPrism version (`PHOTOPRISM_IMAGE` in the workflow), so a red run always means a change of
  ours; the job `immich` does the same for the Immich client (`IMMICH_IMAGE`). They count like the
  other jobs for releases and for reusing a verified commit. The workflow *Photo servers latest*
  (`photo-servers-latest.yml`, Mondays, or by hand) tries the newest PhotoPrism, the newest Immich
  and an Immich of version 3 (the oldest supported) without stopping builds or releases: if one
  breaks its client it opens an issue (or comments on the open one); if a newer version passes, a
  notice suggests moving the fixed version forward.

## Checklist for 1.0.0 (owner plan, 2026-12-06: 1.0 follows the physical checks)
- [x] The owner has run the app on a real Mac: file pickers and bookmarks in the sandbox,
      remembered save folder after a restart, preview on the real display, performance.
- [x] Remaining M2 validation-matrix gaps closed (16-bit/linear inputs, very large image
      timing, Display P3 source) with synthetic fixtures, 0.0.7.
- [x] M4: a print route works on a real CP1500 with the settings in
      `Documentation/PRINT_SETTINGS.md` (owner, 2026-12-08).
- [x] ColorChecker version known (Classic, before November 2014) and its reference values used in the scanner check.
- [x] Printer-side "Image Optimize" confirmed off for the print route used by the app (it is a printer-menu setting that resets at power-off) and checked on a physical print.
- [x] Track P completed: every physical check on test prints done and its results written in
      `Documentation/ROADMAP.md`; the "experimental" wording dropped (owner, 2026-12-08).
- [x] README/user documentation with limitations (`Documentation/USER_GUIDE.md`); app icon.
- [x] README reviewed with screenshots of the main steps (made by the CI in the dark theme with
      the test pictures, owner request, 2026-12-08); no screen recordings.

## Not present
- Notarisation and Developer ID signing.
