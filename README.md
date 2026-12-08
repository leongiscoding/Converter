<img src="docs/images/icon.png" width="128" alt="Converter's icon: a glass ring of coloured slices around two arrows circling a document">

# Converter

A small, offline file converter for macOS. Drop files in, pick a format, get a
converted copy next to the original.

- Converts images, video, audio, documents and PDFs.
- Uses only Apple's built-in frameworks. No third-party libraries.
- No network code. Files never leave the Mac.
- Never overwrites or changes the original file.

Status: in development, Phase 7 of 10 done (the convert wheel). See [PLAN.md](PLAN.md) for the
phase-by-phase build plan, and [docs/reports](docs/reports) for which conversions are tested.

## Using it

- **Window:** drop files in, choose a format for each kind of file, click Convert.
- **Convert wheel:** start dragging files in Finder, then tap Shift (keep the mouse button
  held). A wheel of formats opens under the pointer; drop on one to convert. Drop in the middle,
  or move off the wheel, to cancel. A Shift held before the drag starts doesn't count, so
  ordinary Shift-drags work as before.
- **Running in the background:** closing the window (red button, ⌘W) or pressing ⌘Q leaves
  Converter running in the menu bar, without a Dock icon, so the wheel keeps working. Open the
  window again from the menu bar icon. To stop it completely, choose **Quit Converter** in the
  menu bar icon's menu, or press ⌥⌘Q. Turn on "Launch Converter at login" in Settings (⌘,) to
  have it running after a restart.

Results are saved next to the original. Nothing is overwritten and nothing leaves the Mac.

## Installing and uninstalling

**On this Mac, from the source:**

```bash
make install
```

Builds an optimised copy, puts it in /Applications (replacing an older one) and opens it. Turn
on "Launch Converter at login" in Settings to have the wheel ready after a restart.

```bash
make uninstall
```

Quits Converter, removes its login item, and deletes the app and its settings.

To try a development build without installing, run `make run`.

**To share it, as a DMG:**

```bash
make dmg
```

Makes `.build/dist/Converter-<version>.dmg` and a `.sha256` checksum file to publish with it.
Whoever opens the DMG drags Converter onto the Applications shortcut.

The DMG is signed "ad hoc", not with an Apple Developer ID, so on another Mac the first launch is
blocked. To open it there: try to open Converter once, then go to System Settings › Privacy &
Security and click **Open Anyway**. With a paid Apple Developer Program membership the script
signs and notarizes instead, so it opens anywhere without that step; see the notes at the top of
[scripts/make-dmg.sh](scripts/make-dmg.sh).

## Requirements

- macOS 14 or later, on Apple silicon
- Xcode 16 or later (to build)
