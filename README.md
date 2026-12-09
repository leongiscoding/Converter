<img src="docs/images/icon.png" width="128" alt="Converter's icon: a glass ring of coloured slices around two arrows circling a document">

# Converter

A small, offline file converter for the Mac. Drop files in, or tap Shift while dragging them,
pick a format, and get a converted copy next to the original.

- **Images, documents, PDFs, audio and video**, between the formats macOS supports.
- **The convert wheel:** start dragging files in Finder, tap Shift, and drop them on a format.
- **Private:** no network code at all. Files never leave your Mac.
- **Safe:** the original is never changed, and nothing is ever overwritten.
- **Native and small:** Swift and Apple's own frameworks, no third-party code, about 2.5 MB.

## Install

1. Download **Converter-<version>.dmg** from the
   [latest release](https://github.com/leongiscoding/Converter/releases/latest).
2. Open it and drag **Converter** onto the **Applications** shortcut. (Don't run it straight
   from the DMG.)
3. Open Converter from Applications.

**The first time, macOS will block it.** Converter isn't signed with a paid Apple Developer ID,
so macOS says it can't verify it. To open it anyway:

1. Click **Done** on the warning.
2. Open **System Settings › Privacy & Security** and scroll to the message about Converter.
3. Click **Open Anyway**, and confirm with your password.

You only need to do this once. To check your download first, compare its SHA-256 with the one on
the release page: `shasum -a 256 ~/Downloads/Converter-<version>.dmg`.

Requires **macOS 14 or later on Apple silicon** (M1 or newer).

## Use

- **Window:** drop files in (or click +), choose a format for each kind of file, and click
  **Convert**. Each finished file says where its copy was saved.
- **Convert wheel:** start dragging files in Finder, keep the mouse button held, and tap
  **Shift**. A wheel of the formats those files can become opens under the pointer; drop on
  one to convert. Drop in the middle, or move off the wheel, to cancel. A Shift you were already
  holding when the drag started doesn't count, so ordinary Shift-drags work as before.
- **In the background:** closing the window, or pressing ⌘Q, keeps Converter running in the menu
  bar so the wheel stays ready. To stop it completely, choose **Quit Converter** from its menu bar
  icon, or press ⌥⌘Q.
- **Settings** (⌘,): turn on **Launch Converter at login**, change the wheel's key, and set
  image quality, video codec, audio bit rate, paper size, PDF page resolution, and whether to
  keep details such as the date and location.

## What it converts

| From | To |
|---|---|
| Images: JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, WebP, JPEG 2000, PSD, TGA, ICO, ICNS | JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, PDF, or one PDF from several images; JPEG 2000, PSD, TGA, and ICO or ICNS icons |
| Documents: TXT, Markdown, RTF, HTML, Word (DOCX, DOC), OpenDocument (ODT) | TXT, Markdown, RTF, HTML, DOCX, ODT, PDF |
| PDF | Text, Word (DOCX), RTF or Markdown, or PNG, JPEG, HEIC or TIFF images of its pages |
| Audio: M4A, AAC, WAV, AIFF, FLAC, CAF, Ogg (Opus), MP3 | M4A (AAC or Lossless), WAV, AIFF, FLAC, CAF, Ogg (Opus) |
| Video: MP4, MOV, M4V | MP4 (H.264 or HEVC), MOV, M4V, animated GIF of up to 6 seconds (from the start, or a part you trim), a still frame, or the sound alone |
| Subtitles: SRT, WebVTT | SRT, WebVTT, or plain text with only the words |
| Tables: CSV, TSV | CSV, TSV |

Each conversion is tested with files made by the tests; see [docs/reports](docs/reports). Before a
release, the app is also checked by hand with
[docs/manual-test-checklist.md](docs/manual-test-checklist.md). MP3 and
WebP input are the exception: macOS can read them but not write them, so there are no test files.

Limits worth knowing: MP3, WebP, WebM and MKV can't be written, because macOS has no encoders for
them. Word files keep their page size, margins, tab stops, list indents, heading lines and links in
PDF, but complex layouts (columns, headers, footnotes, text boxes) may be simplified, and the app
says so. If a Word file's font isn't installed (such as Calibri without Microsoft Office), a
similar font sized to match is used instead. Converting to Word loses links, because Apple's Word
writer doesn't save them. A PDF turned into Word, RTF or Markdown keeps its words, fonts and
paragraphs, but not its page layout; in Word, its pictures and signatures come along too. Icons are square, so other shapes get see-through edges, and
Ogg (Opus) mixes surround sound down to stereo. Scanned PDFs have no text to copy. Copy-protected
(DRM) music and films can't be converted, very large images (200 to 1,000 megapixels, depending on
the Mac's memory) are refused, and files in iCloud Drive need downloading first.

## Uninstall

1. Choose **Quit Converter** from its menu bar icon.
2. Drag **Converter** from Applications to the Trash.
3. If you turned on launch at login, also remove it in **System Settings › General › Login
   Items**.

## Build from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`).

```bash
make run        # build and open a development version
make check      # lint and run all tests
make install    # put an optimised build in /Applications
make uninstall  # remove it, with its login item and settings
make dmg        # make the DMG for a release, in .build/dist
```

[PLAN.md](PLAN.md) explains how it's built, phase by phase, and [CLAUDE.md](CLAUDE.md) lists the
project's rules. The DMG script can also sign and notarize with a Developer ID; see the notes at
the top of [scripts/make-dmg.sh](scripts/make-dmg.sh).

## Licence

[MIT](LICENSE).
