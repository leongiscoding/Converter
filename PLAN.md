# Converter: build plan

A convert-only file converter for macOS, written from scratch in Swift.

## 1. Scope

### In scope

- Convert images, video, audio, documents and PDFs between formats.
- One window: drop files, pick a target format, press Convert.
- **The convert wheel:** while dragging files anywhere (Finder, the desktop), tap a key and a
  ring of target formats opens at the pointer; dropping on a slice converts. Convert only, with
  one ring (see Phase 7).
- A menu bar item, so the app can run in the background for the wheel.
- Batch conversion with per-file progress, cancel and error messages.
- A few quality settings (image quality, video codec, audio bit rate).

### Out of scope

- Editing tools: crop, resize, rotate, compress, remove background, remove metadata, OCR.
- File actions: share, move, shelf, copy path.
- Extra wheel rings for tools and actions (Swivel's Tools and Actions rings).
- Finder Quick Action, Services, Shortcuts, command line.
- Archives (ZIP, TAR, 7Z). They are packing, not converting, and carry the most security risk.
- Formats Apple's frameworks can't handle, which would need third-party code (decision 7):
  writing WebP, JPEG XL, MP3 and WMA; reading or writing MKV, WebM and WMV; Pages; PowerPoint
  slides.
- Not planned for now, though possible without third-party code: XLSX and ODS spreadsheets,
  EPUB, SVG input. Each would mean writing a large file-format reader or writer ourselves.

### Rules the app must always follow

1. The original file is never changed, moved or deleted.
2. An existing file is never overwritten. A taken name gets ` 2`, ` 3`, and so on.
3. No network code. Nothing is uploaded or downloaded.
4. No third-party libraries and no bundled binaries.
5. A failed or cancelled conversion leaves no partial file behind.

## 2. Format matrix

| Family | Reads | Writes |
|---|---|---|
| Images | JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, WebP, JPEG 2000, PSD, TGA, ICO, ICNS | JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, PDF, one PDF from several images, JPEG 2000, PSD, TGA, ICO, ICNS |
| Video | MP4, MOV, M4V | MP4 (H.264), MP4 (HEVC), MOV, M4V, GIF, still frame (JPEG or PNG) |
| Audio from video | MP4, MOV, M4V | M4A, WAV, AIFF, FLAC |
| Audio | M4A, AAC, WAV, AIFF, FLAC, CAF, Ogg (Opus), MP3 (read only) | M4A (AAC), M4A (lossless), WAV, AIFF, FLAC, CAF, Ogg (Opus); tags kept in M4A and CAF |
| Documents | TXT, Markdown, RTF, HTML, DOCX, DOC, ODT | TXT, Markdown, RTF, HTML, DOCX, ODT, PDF |
| PDFs | PDF | TXT, Word (DOCX), RTF, Markdown, and PNG, JPEG, HEIC or TIFF per page (a folder of pages for PDFs over one page) |
| Subtitles | SRT, WebVTT | SRT, WebVTT, plain text (the words only) |
| Tables | CSV, TSV | CSV, TSV |

The exact list is confirmed at run time: the app asks macOS which formats it can
write and only offers those.

Phase 8 (done on 2026-12-09) added subtitles, tables, Markdown, the five image outputs, Ogg
(Opus) and PDF to Word, RTF or Markdown.

## 3. Architecture

```
Converter/
├── Packages/ConverterCore/        Swift package: the engine, no UI
│   ├── Sources/ConverterCore/
│   │   ├── Core/                  shared types, registry, job runner, output naming
│   │   ├── Image/                 ImageIO, CoreGraphics
│   │   ├── Media/                 AVFoundation
│   │   └── Documents/             NSAttributedString, PDFKit
│   └── Tests/ConverterCoreTests/
├── App/                           SwiftUI app: window, drop zone, job list, settings
├── AppTests/
├── project.yml                    XcodeGen definition of the app project
└── Makefile                       build, test, run
```

- **Engine and UI are separate.** The engine is a Swift package that can be built and tested
  with `swift test`, without opening the app.
- **One protocol for all converters.** Each converter says which inputs it accepts, which
  outputs it offers, and converts one file to a staged output.
- **A registry** answers "what can these files become?" so the UI only shows valid targets.
- **A job runner** stages each result in a temporary folder, then moves it into place with an
  exclusive rename. This is what guarantees rules 2 and 5.

| Framework | Used for |
|---|---|
| ImageIO, CoreGraphics | Reading and writing images, image to PDF |
| AVFoundation | Video and audio transcoding, frame extraction |
| AudioToolbox | WAV, AIFF, FLAC and CAF writing at the source bit depth |
| AppKit (`NSAttributedString`) | Text, RTF, HTML, Word and OpenDocument |
| PDFKit | PDF text extraction and page rendering |
| SwiftUI | The app window |

## 4. Phases

Each phase ends with passing tests and something that can be run.

### Phase 0: Setup

**Goal:** an empty project that builds and runs tests.

- Install Xcode and accept its licence.
- Create the `ConverterCore` Swift package with an empty library and test target.
- Create the app target with a blank SwiftUI window, generated from `project.yml`.
- Add a `Makefile` with `core-test`, `app`, `app-test` and `run`.

**Done when:** `make core-test` passes and `make run` opens an empty window.

### Phase 1: Engine foundations

**Goal:** the skeleton every converter plugs into, proven with a trivial converter.

- `InputFile`: a URL plus its detected type (by content type, not only the extension).
- `OutputFormat`: identifier, display name, file extension, family.
- `ConversionOptions`: image quality, video codec, audio bit rate, keep metadata.
- `ConversionError`: unsupported input, unreadable file, encoder failure, destination not
  writable, cancelled. Every case has a plain-language message.
- `Converter` protocol and `ConverterRegistry`.
- `OutputNamer`: Finder-style names (`photo.jpg`, `photo 2.jpg`).
- `JobRunner`: staging folder, exclusive rename, cleanup, progress, cancellation.

**Tests:** naming collisions, never overwriting, cleanup after failure and after cancel,
read-only destination, registry lookups.

**Done when:** a pass-through "copy" converter runs end to end through the job runner.

### Phase 2: Images

**Goal:** every image pair in the matrix converts correctly.

- Read with `CGImageSource`, write with `CGImageDestination`.
- Ask ImageIO which types it can write, and hide the rest.
- Keep photos upright (apply or carry the orientation tag).
- Keep metadata (EXIF, GPS, colour profile) unless the option is off.
- Keep transparency where the target supports it, and flatten onto white where it does not.
- Animated GIF: keep all frames and timing when writing GIF. Use the first frame otherwise.
- Image to PDF, and several images to one multi-page PDF ("Combined PDF", through a
  `CombiningConverter` and `JobRunner.combine`).
- PDF to image is left to Phase 3, which turns every page into an image; a one-page PDF gives
  one image.

**Tests:** a matrix test over every in/out pair with images generated in code; orientation;
transparency; metadata kept and dropped; 16-bit and wide-colour sources; corrupt input.

**Done when:** the matrix passes and a report of supported pairs is written.

**Status:** done on 2026-12-08. All 56 image pairs pass; see
[docs/reports/image-matrix.md](docs/reports/image-matrix.md), regenerated by `make reports`.

### Phase 3: Documents and PDFs

**Goal:** text documents convert between each other and to PDF; PDFs convert to text and images.

- Read and write TXT, RTF, HTML, DOCX and ODT through `NSAttributedString`. Read DOC.
- Document to PDF by laying the text out onto paged PDF contexts (A4 or Letter by locale).
- PDF to text with PDFKit.
- PDF to images at a chosen resolution (150 dpi by default). A one-page PDF gives one image
  next to it. A longer one gives one folder, `report (pages)`, holding `page 1.png`,
  `page 2.png` and so on. This replaced "one file per page next to the original": a folder
  moves into place in one step, so pages can't be left half-copied, and a 300-page PDF doesn't
  flood the folder.
- Text encodings: detect UTF-8, UTF-16 and common legacy encodings.

**Risk to handle here:** importing HTML through `NSAttributedString` uses WebKit, must run on
the main thread, and can try to load remote images. The importer must block remote loads to
keep rule 3.

How it was handled: `HTMLSanitizer` parses each page and removes scripts, frames, remote
images, stylesheets, fonts and CSS `url(…)` before import. On macOS 26 the importer turned out
not to fetch remote images even without cleaning, so the cleaning is a safeguard for other
versions, tested on its own output. The importer also ignores pictures next to the page, so the
sanitizer embeds them as `data:` images (real image files up to 25 MB only).

**Tests:** round trips keep text and basic styling; multi-page PDF output; password-protected
and empty PDFs fail with a clear message; an HTML file with a remote image makes no request.

**Later fix (2026-12-08):** Word and RTF files keep their own paper size and margins, and PDFs
made from them now follow them, instead of the app's paper with fixed 1-inch margins. With the
paper size setting on Automatic the document's page wins; choosing A4 or Letter forces that paper
but keeps the document's margins. The settings also carry over to Word and RTF output. ODT and
DOC report no page settings through Apple's text system, so they still use the setting.

**Later fix (2026-12-08), Word details:** Apple's reader drops several things a Word file asks
for. The engine now reads the .docx file's own XML (with a small zip reader of its own, using
Apple's Compression framework) and puts them back:

- right and centre tab stops, such as dates at the right margin
- lines under paragraphs, such as under section headings (drawn in PDFs only)
- the file's own list indents
- font sizes: Word gives text with no size of its own 10 points, Apple's reader 12
- links, blue, underlined and clickable in PDFs
- a closer stand-in when the file's font isn't installed: Helvetica Neue at 90% of the size,
  with Calibri's line height, for narrow sans-serif fonts such as Calibri; Times New Roman for
  serif fonts

Inside an app (but not in command-line tools or the engine's tests), Apple's reader leaves list
bullets out of the text since macOS 15, so PDFs lost them. The reader now asks for them to be kept
(`textKit1ListMarkerFormatDocumentOption`); an app test covers it.

Paragraph details are only put back when Word's paragraphs line up one to one with what Apple's
reader made; files with tables or text boxes keep Apple's layout. No font is bundled (rule 4),
so text set in a missing font is close to the original but not identical.

**Status:** done on 2026-12-08. All 35 document pairs and all 5 PDF outputs pass; see
[docs/reports/document-matrix.md](docs/reports/document-matrix.md).

### Phase 4: Audio

**Goal:** every audio pair in the matrix converts correctly.

- M4A (AAC) with a bit-rate option, and M4A (Apple Lossless).
- WAV, AIFF, FLAC and CAF, keeping the source sample rate, channel count and bit depth.
- Copy title, artist and album tags where the target supports them.
- Progress reporting and cancellation.

**Tests:** matrix over every pair with tones generated in code; duration within tolerance;
24-bit stays 24-bit; mono and stereo; cancel mid-way leaves nothing behind.

**Status:** done on 2026-12-08. All 40 audio pairs pass; see
[docs/reports/audio-matrix.md](docs/reports/audio-matrix.md). Findings:

- Built on Core Audio's `ExtAudioFile`, which decodes, converts the sample rate and encodes in
  one place.
- Tags: Core Audio can write title, artist and album only into M4A and CAF. WAV, AIFF and FLAC
  results have none.
- AAC tops out at 48 kHz, so higher sample rates are converted down for AAC only.
- Lossy sources (AAC, MP3) become 16-bit when written uncompressed or lossless.
- 5.1 surround (and other layouts over two channels) is supported. AAC needs its own channel
  order, so Core Audio reorders the channels; that the result plays in the right speakers is
  not checked by the tests, which put the same tone in every channel. AAC also keeps the
  subwoofer channel to bass only, as the format requires.
- ADTS `.aac` files don't record the encoder's start delay, so they convert with about 0.07 s of
  extra silence.

### Phase 5: Video

**Goal:** every video pair in the matrix converts correctly.

- MP4 (H.264), MP4 (HEVC), MOV and M4V through `AVAssetExportSession`.
- Re-wrap without re-encoding when only the container changes (fast and lossless).
- Video to GIF: sampled frames, capped width and frame rate, sensible palette.
- Video to still frame.
- Extract audio to M4A, WAV, AIFF or FLAC by reusing the Phase 4 converters.
- Keep rotation, and keep HDR where the target codec supports it.
- Progress reporting and cancellation.

**Tests:** matrix over every pair with short clips generated in code; duration and dimensions;
rotated clip stays upright; clip without audio; cancel mid-way leaves nothing behind.

**Status:** done on 2026-12-08. All 41 video pairs pass; see
[docs/reports/video-matrix.md](docs/reports/video-matrix.md). How it turned out:

- MP4 (H.264) and MP4 (HEVC) always end in that codec. MOV and M4V keep H.264 or HEVC video as
  it is and re-encode anything else (such as ProRes) with the chosen codec, H.264 by default.
  Re-wrapping is used only when `AVAssetExportSession` confirms the container accepts every
  track; otherwise the video is re-encoded at the highest quality, at its own size.
- An `.mp4` is offered both MP4 codecs, because finding out which it already uses means
  reading the file; picking the one it has just copies the video.
- GIF: up to 15 frames a second and 480 pixels on the longest side, and at most 600 frames, so
  long videos get fewer frames per second. (Changed on 2026-12-09, at the user's request: a GIF
  now lasts at most 6 seconds, keeping the first 6 of a longer video or part, always at 15
  frames a second, so 90 frames at most.) The still frame comes from the middle of the video.
- Sound is extracted with `AVAssetReader` and written by the Phase 4 audio writer, which now
  accepts samples from any source (`AudioSamples`). Extracting to M4A re-encodes the AAC.
- Location and other details are kept by default and removed with "keep metadata" off. MP4 and
  M4V store the location in the MP4 format's own field rather than QuickTime's.
- HDR: re-wrapping keeps it, and HEVC re-encoding uses Apple's HEVC preset, which is meant to
  keep it; H.264 can't hold HDR. Not tested, because there is no HDR test clip yet.
- Surround channel order from video sound is handled as in Phase 4, and not separately tested.

### Phase 6: The app

**Goal:** a usable window on top of the engine.

- Drop zone and an "Add Files…" button. Also accept files dropped on the Dock icon and
  through "Open With".
- File list showing name, type and size.
- Target format menu showing only formats valid for all selected files, grouped by family.
- Convert button, with per-file progress, cancel, and a success or error state per row.
- "Show in Finder" for finished files.
- Settings window: image quality, video codec, audio bit rate, keep metadata, paper size, page
  image resolution.
- Mixed selections (for example a photo and a video) are handled per family, or the user is
  told why no common format exists.
- Layout notice: when a Word (DOCX, DOC) or OpenDocument file is selected, show a short note
  such as "Complex layouts like columns, headers and footnotes may be simplified." The loss is
  silent otherwise, because the conversion itself succeeds (decision 6).
- Light and dark mode, keyboard navigation, VoiceOver labels.

**Tests:** view-model tests for format choice, queue state and error display.

**Done when:** a mixed batch of twenty files converts with correct progress and results.

**Status:** done on 2026-12-08. 12 app tests pass, including a batch of 20 (10 images to JPEG,
10 text files to PDF). Checked by hand in the running app: Open With, the per-kind menus, the
layout notice, conversion with progress and Show in Finder, and the Settings window. How it
turned out:

- One `Window` scene, so every file goes into the same list, and a `Settings` scene (⌘,).
- `ConversionModel` holds everything the window shows and does, so tests drive it directly.
  Files are grouped by kind, each kind has its own "Convert to" menu, and one Convert runs all
  of them, two conversions at a time.
- Files the app can't convert stay in the list with the reason. Delete or Backspace removes
  selected files from the list, never from the disk.

**Later addition (2026-12-09), at the user's request:** choosing **GIF (animated)** for videos
in the window and clicking Convert first asks which part of each video to use, one video at a
time, in a sheet with macOS's own trim controls (`AVPlayerView`, as in QuickTime Player): drag
the yellow handles, play to check, then **Trim**. **Use Whole Video** skips trimming (macOS keeps
Trim off until a handle has moved), and **Cancel** skips that video. Other files in the batch
start converting straight away. The part travels to the engine as `ConversionOptions.timeRange`,
and the GIF's limits apply to the part: 15 frames a second and at most 6 seconds, so a part
longer than 6 seconds keeps its first 6. The convert wheel still makes a GIF of the whole video, so it stays a
single gesture. (Changed the same day, at the user's request: a video dropped on GIF on the
wheel asks too. Converter opens its window, reopening it if it was closed, and puts it on
top; videos dropped while it's asking join the line. `--drop-on-wheel <file> <format id>` does
what a drop does, for trying it without a drag.)
- Dock drops and Open With arrive through `AppDelegate.application(_:open:)`. The app is
  registered for images, video, audio, text, PDF and Word files as an "Alternate" handler, so
  it is offered but never becomes the default app.
- Settings are saved with `@AppStorage` and turned into `ConversionOptions` by `AppSettings`.

Not checked yet: dragging from Finder onto the window and onto the Dock icon (the Dock goes
through the same code as Open With, which was checked), light mode, and VoiceOver. These fit
the Phase 9 hardening pass.

### Phase 7: The convert wheel

**Goal:** drag files anywhere, tap a key, drop on a format.

Swivel is the reference for how this should feel. It is written from scratch here; no Swivel
code is copied.

- **Background app:** a menu bar item (Open Window, Settings, Quit) and an option to launch at
  login, because the wheel only works while the app is running.
- **Drag detection without special permissions:** notice a file drag by watching the system drag
  pasteboard change, and read the modifier keys with `NSEvent.modifierFlags`. This needs no
  Accessibility or Input Monitoring permission. A global mouse-down monitor (which also needs no
  permission) marks the start of each drag.
- **Trigger:** tapping the chosen key (Shift by default, changeable in Settings) during a file
  drag opens the wheel. A key already held when the drag started does not count, so ordinary
  Shift-drags behave as before.
- **The wheel:** a borderless floating panel centred on the pointer that accepts drops, showing
  the target formats valid for the dragged files as slices. Favourite formats go on the main
  ring; the rest sit under a **More ›** slice that opens a second ring after a short rest.
- **Drop behaviour:** dropping on a slice converts through the same job runner as the window;
  dropping in the centre, pressing Escape or moving far away cancels. The centre shows the
  output name for the slice under the pointer.
- **Progress:** conversions started from the wheel show in the menu bar item and the window's job
  list, with a notification on failure.
- **Mixed drags:** only formats valid for every dragged file are shown; if there are none, the
  centre says why.
- **Look:** system material background, works in light and dark mode, slices large enough to hit
  reliably, VoiceOver labels.

**Tests:** slice geometry and hit-testing, the key-tap rules (held vs tapped), format
selection for mixed drags, the More ring, cancel paths. Snapshot tests of the wheel in light
and dark mode.

**Risks:** detecting drags from the outside relies on system behaviour that is not a documented
contract and may change between macOS versions. The menu bar drop target and the window remain
as fallbacks if it breaks.

**Done when:** dragging a HEIC photo from Finder, tapping Shift and dropping on JPEG saves the
JPEG next to the original, and a plain Shift-drag in Finder is unaffected.

**Status:** done on 2026-12-08. Tried for real: a file dragged in Finder, Shift tapped, dropped
on JPEG, converted (confirmed by the user and in the app's list). 20 new app tests cover the
tap rules, slice hit-testing on every ring size, the More ring, the centre text, mixed drags,
wheel drops while other conversions run, and drawing in light and dark mode. How it turned out:

- `DragTrigger` holds the rules and nothing else, so they're tested with made-up snapshots.
  `DragWatcher` feeds it: a global mouse-down monitor starts a 60-a-second check that runs only
  while the button is held, reading the drag clipboard's change count, the mouse button and the
  key. No permission is asked for.
- Only modifier keys can trigger the wheel (Shift, Control, Option, Command), because reading
  other keys needs Input Monitoring. The key and an on/off switch are in Settings.
- The first ring holds the first seven formats in the engine's order; with nine or more, the
  rest go under More ›, which opens after resting on it for about half a second. "Favourite
  formats" chosen by the user are not built; the engine's order puts the common ones first.
- The wheel is drawn in Liquid Glass on macOS 26 and later (`glassEffect` in a
  `GlassEffectContainer`), with the regular frosted material on macOS 14 and 15. The slice under
  the pointer slides out and takes the accent colour; Force Touch trackpads give a light tap
  between slices. The centre shows the dragged file's icon and the result's name.
- Escape ends the drag in macOS itself, which closes the wheel. Moving off the wheel closes it.
- Found in use, after the Liquid Glass redesign: macOS passes the pointer and drags through
  see-through parts of a window, and glass is mostly see-through. Drags slipped off the wheel
  onto the window behind: the cursor flickered between "+" and "not allowed", the wheel heard
  "drag left" several times a second and closed, and drops went astray. Fixed by setting
  `ignoresMouseEvents = false` on the panel and drawing a 1% disc over the wheel; the log then
  showed no false "left" reports. Two safeguards stay: the wheel checks where the pointer
  really is before closing, and it waits 0.4 s after the button comes up so the drop always
  arrives before it hides (otherwise a drop could fall through to Finder behind it).
- Opens, drops, closes and ignored reports go to the system log (subsystem
  `io.github.leongiscoding.converter`; read it with `/usr/bin/log`, since zsh has its own `log`).
- Finished rows in the window say "Saved as <name>", so results are easy to find.
- Quitting, as asked for on 2026-12-08: ⌘Q (shown as "Close and Keep Running") and Quit in the
  Dock close the windows and keep Converter running, so the wheel stays ready. It stops fully
  from "Quit Converter" in the menu bar menu or ⌥⌘Q, and whenever macOS logs out, restarts or
  shuts down (those quits carry a reason, 'why?', which ⌘Q's doesn't).
- Background: closing the window switches Converter to a menu-bar-only app (no Dock icon,
  `NSApp.setActivationPolicy(.accessory)`); opening it switches back. Automatic termination is
  turned off, because macOS may otherwise quietly quit a windowless app and stop the wheel.
- The app keeps running in the menu bar after the window closes, shows how many files are
  converting, and can start at login (`SMAppService`). Its menu bar icon is a one-colour
  version of the app icon (ring of six slices around a document), drawn as a template image so
  macOS colours it for light and dark menu bars; while converting, the slices light up one by
  one with overall progress. Failed wheel conversions post a
  notification.
- `make install` and `make uninstall` put an optimised build in /Applications and take it out
  again (app, login item and settings).
- `Converter --show-wheel <file> [slice]` shows the wheel without a drag, for checking its look.

Not checked by hand yet: that a plain Shift-drag in Finder is unaffected (covered by the rule
tests), Escape, the More ring with a real video file, light mode, notifications, launch at login
and `make install`.

### Phase 8: More formats

**Goal:** close most of the gap with converters such as Tangerine, using only Apple's
frameworks (decision 7). Each item is a new converter in the registry, so earlier phases don't
change.

1. **Subtitles:** SRT ↔ VTT, and either to plain text (the dialogue only, without timings). A
   new `subtitles` file family. Timings, line breaks and basic tags (`<i>`, `<b>`) come across;
   VTT-only features such as positioning are dropped going to SRT.
2. **Tables:** CSV ↔ TSV, following the CSV standard's quoting rules (fields with commas,
   quotes or line breaks), with the text-encoding detection from Phase 3. A new `table` file
   family.
3. **Markdown:** read through Foundation's Markdown support into every document output, and
   written from styled text: headings, bold, italic, lists, links and code. Anything Markdown
   can't express, such as colours and fonts, is dropped.
4. **More image outputs:** JPEG 2000, ICO, ICNS, PSD and TGA, which ImageIO already writes. ICO
   and ICNS only allow certain sizes (ICO up to 256 pixels; ICNS 16 to 1024 in fixed steps), so
   images are scaled to fit, the one exception to "no resizing" because the formats require it.
5. **Ogg Opus audio:** macOS has an Opus encoder and can write Ogg files, but this is untested.
   Start with a probe; if it works, add "Ogg (Opus)" with the AAC bit-rate setting. Opus only
   runs at 48 kHz and below, so higher sample rates are converted, as for AAC.
6. **PDF to Word, RTF or Markdown:** the text and basic styling of each page through PDFKit,
   then the Phase 3 writers. Page layout, columns and positioned pictures aren't kept; the
   result is the PDF's words in reading order.

**Tests:** each item gets round-trip and matrix tests with files generated in code, added to
`make reports` (`subtitle-matrix.md`, `table-matrix.md`, and new rows in the existing reports).

**Done when:** every new pair passes in the reports, `make check` passes, and the app has no new
dependencies.

**Status:** done on 2026-12-09. Every new pair passes; see `subtitle-matrix.md`,
`table-matrix.md` and the new rows and columns in the other reports. What happened on the way:

- **Subtitles:** SRT has no type of its own in macOS, so it's recognised by its extension (and
  registered with the app by extension). WebVTT voices, classes, positions, notes and styles keep
  their words but lose the tags going to SRT.
- **Tables:** CSV files that use semicolons, as Excel does where the comma is the decimal mark,
  are recognised by their first line. Results end rows with CR LF, as RFC 4180 asks.
- **Markdown:** read with Foundation's parser, then given a look (headings, emphasis, lists,
  code, links, quotes). Written by reading the look back: bigger text becomes a heading, a
  fixed-width paragraph a code block, and so on.
- **Images:** ImageIO only writes icons in set square sizes, so ICO and ICNS results hold every
  standard size up to the image's own, with the picture centred on a see-through square. The new
  formats come after PDF in the list, so the wheel's first ring keeps the everyday ones and the
  new ones sit under More.
- **Ogg (Opus):** the probe found that Core Audio has an Opus encoder but its Ogg file writer
  fails (error 'pck?'), through every API. So Converter writes the Ogg container itself, around
  Apple's encoder (decision 9). macOS reads the result back. Surround sound is mixed down to
  stereo, the only layout Opus's basic channel mode holds.
- **PDF to Word, RTF or Markdown:** PDFKit gives each line with its fonts; lines are joined back
  into paragraphs using the gaps between lines, the line lengths, text-size changes and list
  markers, and hyphenated words are rejoined.
- **Signatures and pictures in PDFs (after the user's test):** a signature that Preview has
  flattened into the page is drawn with curves, not stored as text or as an image, so PDF to Word
  left it out. Each page is now drawn, its text painted over, and the ink left (signatures,
  logos, photos, drawings) is cut out and put between the paragraphs where it was. Long straight
  lines (table borders, lines under headings) are left out. Markdown can't hold pictures, so it
  leaves them out.
- **Pictures in Word files:** Apple's Word writer leaves every picture out, so until now any
  conversion to Word lost its pictures. Converter now puts them back itself: each picture is
  swapped for a placeholder word before Apple writes the file, then the file is opened (with
  the zip reader and a new zip writer) and each placeholder becomes a Word picture. Checked in
  Microsoft Word. Apple's own reader ignores pictures in Word files, so reading a Word file still
  drops them.
- **Found on the way:** Apple's Word writer doesn't save links at all, so any conversion to Word
  loses them (known limit). A video test helper could hang the whole test run when AVFoundation
  missed telling a track it was ready; it now nudges the track, and gives up after a minute.

### Phase 9: Hardening

**Goal:** it behaves well on bad input and large files.

- Large files: memory stays flat for a 4 GB video and a 200-megapixel image.
- Bad input: wrong extension, zero-byte file, truncated file, unreadable file, DRM-protected media.
- Destinations: read-only folder, full disk, external and network volumes, iCloud Drive.
- Concurrency limit so a large batch does not exhaust memory or CPU.
- Offline check: a test that fails if networking symbols are linked into the app.
- Hardened runtime on. No entitlements beyond what the output location needs.

**Done when:** every case above produces a correct result or a clear error, and never a crash
or a partial file.

**Status:** done on 2026-12-09. What was found and done, item by item:

- **Large files, measured** (peak memory of the whole conversion):
  - Video to video: about 8 MB, the same for a 10-second and a 3-minute 720p clip, so length
    doesn't matter and a 4 GB video is fine. AVFoundation streams the frames.
  - Video to animated GIF: grows with length up to the 600-frame cap, then stops: about 0.5 GB
    at most. (Since the 6-second limit, a GIF has at most 90 frames, so far less.)
  - Images: about 7.5 bytes a pixel, so a 200-megapixel photo takes 1.5 GB. ImageIO needs the
    whole picture in memory, even when copying straight from the file, so image memory can't be
    flat. Instead, images over a limit are refused with a clear message before anything is
    decoded: a quarter of this Mac's memory at 8 bytes a pixel, at least 200 and at most 1,000
    megapixels (805 on a 24 GB Mac). ImageIO itself refuses impossible sizes in a file's header.
  - Audio and PDFs were already read a chunk or a page at a time.
- **Bad input:** a new test sends every kind of file Converter reads (21 kinds) through its
  conversions empty, cut in half, as random bytes, and as another kind of file with this kind's
  extension: 84 cases. Each ends in a result or a clear error, never leaves a file behind, and
  never changes the original. Text formats turn anything into text, an image with the wrong
  extension still opens, and cut-off audio and subtitles keep the part that's there.
- **Copy-protected media (DRM):** protected videos and .m4p songs get "It's copy-protected
  (DRM), so it can't be converted." instead of "damaged".
- **Destinations:** tested on real FAT and exFAT disks (small disk images mounted for the
  test), with single results and folders of results. A full disk gives "The disk is full. Make
  some space and try again." and leaves nothing behind. Disks that can't hold Converter's
  private working folder (some network shares and USB drives) now fall back to the Mac's own
  temporary folder, and the result is copied across. A file in iCloud Drive that isn't on this
  Mac yet is explained ("choose Download Now") instead of waiting on a download that never
  finishes offline. Read-only folders were already refused.
- **Concurrency:** the app runs at most two conversions at once (since Phase 6); a test now
  checks it with eight files.
- **Offline check:** an app test lists everything the app's program files ask the system for
  and fails on any networking function or class, or on linking Network, WebKit or CFNetwork. It
  was checked against a small program that does use `URLSession`, which it catches.
- **Signing:** found that Xcode gave every build, Release included, the debugging entitlement
  (`get-task-allow`), which lets other programs attach to the app; the v0.1.0 and v0.1.1 DMGs
  have it. Release builds no longer get it, and `make dmg` now refuses an app with any
  entitlement or without the hardened runtime. (Fixed while preparing v0.1.2: the check piped
  `codesign` into `grep -q`, which can fail under `pipefail`; it now saves the output first,
  and was checked against the Debug build, which it rejects.)
- **Not tested here:** real network shares (the fallback covers them) and real copy-protected
  files (none can be made).

### Phase 10: Packaging

**Partly done early, on 2026-12-08:** the app icon and the DMG, at the user's request.

- Icon: `App/AppIcon.icon`, in Icon Composer's format, drawn from scratch. A Liquid Glass ring of
  six coloured slices (the convert wheel) around white arrows circling a document, on indigo.
  Xcode builds it into `Assets.car` (Liquid Glass, macOS 26+) and `AppIcon.icns` (older macOS).
  XcodeGen mislabels `.icon` folders, so `project.yml` corrects the label after each generate.
- DMG: `make dmg` runs `scripts/make-dmg.sh`, which builds Release, packs the app with an
  Applications shortcut using `hdiutil`, verifies it and writes a SHA-256 file. Signed ad hoc
  for now (decision 8). Setting `CONVERTER_SIGNING_IDENTITY` and `CONVERTER_NOTARY_PROFILE`
  switches it to Developer ID signing and notarization; that path is written but untested.
- The build is Apple silicon only (arm64).
- Still to do in this phase: the README's full format list and known limits.

The original plan for this phase:

**Goal:** an app you can keep in `/Applications`.

- App icon and name.
- Release build, signed for local use.
- README with usage, the supported format list and known limits.
- Optional, only for sharing with other people: Developer ID signing, notarization and a DMG.
  This needs a paid Apple Developer account.

## 5. Order and dependencies

```
Phase 0 → Phase 1 → Phase 2 ─┐
                    Phase 3 ─┼→ Phase 6 → Phase 7 → Phase 8 → Phase 9 → Phase 10
                    Phase 4 → Phase 5 ─┘
```

- Phases 2, 3 and 4 are independent once Phase 1 is done.
- Phase 5 reuses Phase 4 for audio extraction.
- Phase 6 can begin after Phase 2, with more formats appearing as later phases land.
- Phase 7 (the wheel) needs Phase 6's job runner wiring and settings, and can begin as soon as
  images work.
- Phase 8 (more formats) only adds converters, so it could run any time after Phase 5. It comes
  after the app so the app is usable first; new formats then appear in the window and the wheel
  without changes there.

## 6. Decisions

Agreed on 2026-12-08.

| # | Decision | Choice |
|---|---|---|
| 1 | **Where results are saved.** | Next to the original. The app is unsandboxed with hardened runtime, because a sandboxed app can only save to a folder the user picks. |
| 2 | **How the Xcode project is created.** | XcodeGen, a build-time tool installed with Homebrew and not shipped in the app, so the project is a small readable text file. |
| 3 | **Minimum macOS version.** | macOS 14, which keeps the SwiftUI code simpler. |
| 4 | **App name.** | "Converter", confirmed on 2026-12-08 as the final name. |
| 5 | **Convert wheel.** | Added on 2026-12-08: a single Convert ring opened by tapping a key during a file drag, like Swivel's. The app therefore also runs in the menu bar. |
| 6 | **Complex Word layouts.** | Agreed on 2026-12-08: accept the text system's limits rather than bundle an office suite, and show a layout notice for Word and OpenDocument files (Phase 6). |
| 7 | **More formats, still no third-party code.** | Agreed on 2026-12-08 after comparing with Tangerine: keep rule 4, and add the formats Apple's frameworks can handle as Phase 8, after the app. MP3 and WebP output, MKV, WebM, WMV, WMA, Pages and PowerPoint stay out, because they would need third-party code. |
| 8 | **Signing.** | Agreed on 2026-12-08: an ad-hoc signed DMG for now, since there's no Apple Developer Program membership. Other Macs need Open Anyway on first launch. The DMG script already supports Developer ID signing and notarization for later. |
| 9 | **Ogg (Opus) without Apple's Ogg writer.** | Made on 2026-12-09 during Phase 8: Core Audio's Ogg writer fails, so Converter writes the Ogg container itself (`OggOpusWriter`, following RFC 7845) around Apple's Opus encoder. It's Converter's own code, so rule 4 holds. |

## 7. Known limits

- No MP3, WebP, WebM or MKV output without adding a third-party encoder.
- Complex Word and OpenDocument layouts lose fidelity; this is a limit of Apple's text system.
  The words, fonts, styles, lists, simple tables and inline pictures usually survive. Headers
  and footers, page numbers, footnotes, columns, text boxes, floating pictures, complex tables,
  charts, equations, comments and tracked changes are often lost or simplified (general
  behaviour of the text system, not yet tested feature by feature here). Avoiding it would need
  an office suite's layout engine, which breaks rule 4. The app shows a notice instead (Phase 6).
- A Word file whose font isn't installed (such as Calibri on a Mac without Microsoft Office) uses
  a stand-in sized to match line lengths, so a line can still break one word earlier or later.
- Plain RTF can't hold pictures, so they are dropped when converting to RTF.
- Converting to Word (DOCX) loses links: Apple's Word writer doesn't save them. RTF, HTML,
  Markdown and PDF keep them.
- PDF to Word, RTF or Markdown keeps the words, fonts and paragraphs, not the page layout:
  columns and tables become plain paragraphs in reading order. Pictures, signatures included,
  come across in Word between the paragraphs where they were; RTF and Markdown can't hold them.
- Reading a Word file drops its pictures: Apple's Word reader ignores them. (Writing Word files
  keeps pictures, which Converter adds itself.)
- Markdown can't hold colours, fonts or exact sizes, so they are dropped when converting to it.
- Ogg (Opus) results are mono or stereo; surround sound is mixed down.
- ICO and ICNS results are square: other shapes are centred with see-through edges.
- Scanned PDFs have no text to copy; reading text from images is out of scope.
- SVG input is not planned. macOS has no public API for rendering it reliably.
- DRM-protected media cannot be converted.
- Images larger than about a quarter of the Mac's memory allows (200 to 1,000 megapixels,
  depending on the Mac) are refused, because ImageIO needs the whole picture in memory.
- Files in iCloud Drive must be downloaded to the Mac before converting.
