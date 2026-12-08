# Converter: build plan

A convert-only file converter for macOS, written from scratch in Swift.

## 1. Scope

### In scope

- Convert images, video, audio, documents and PDFs between formats.
- One window: drop files, pick a target format, press Convert.
- Batch conversion with per-file progress, cancel and error messages.
- A few quality settings (image quality, video codec, audio bit rate).

### Out of scope

- Editing tools: crop, resize, rotate, compress, remove background, remove metadata, OCR.
- File actions: share, move, shelf, copy path.
- Radial menu, menu bar item, Finder Quick Action, Services, Shortcuts, command line.
- Archives (ZIP, TAR, 7Z). They are packing, not converting, and carry the most security risk.
- Formats Apple does not encode: writing WebP, JPEG XL, MP3, Ogg, WebM, MKV.

### Rules the app must always follow

1. The original file is never changed, moved or deleted.
2. An existing file is never overwritten. A taken name gets ` 2`, ` 3`, and so on.
3. No network code. Nothing is uploaded or downloaded.
4. No third-party libraries and no bundled binaries.
5. A failed or cancelled conversion leaves no partial file behind.

## 2. Format matrix

| Family | Reads | Writes |
|---|---|---|
| Images | JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, WebP, PDF (first page) | JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, PDF |
| Video | MP4, MOV, M4V | MP4 (H.264), MP4 (HEVC), MOV, M4V, GIF, still frame (JPEG or PNG) |
| Audio from video | MP4, MOV, M4V | M4A, WAV, AIFF, FLAC |
| Audio | M4A, AAC, WAV, AIFF, FLAC, CAF, MP3 (read only) | M4A (AAC), M4A (lossless), WAV, AIFF, FLAC, CAF |
| Documents | TXT, RTF, HTML, DOCX, DOC, ODT | TXT, RTF, HTML, DOCX, ODT, PDF |
| PDFs | PDF | TXT, and PNG, JPEG, HEIC or TIFF per page |

The exact list is confirmed at run time: the app asks macOS which formats it can
write and only offers those.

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
- Image to PDF, and several images to one multi-page PDF.
- PDF first page to image.

**Tests:** a matrix test over every in/out pair with images generated in code; orientation;
transparency; metadata kept and dropped; 16-bit and wide-colour sources; corrupt input.

**Done when:** the matrix passes and a report of supported pairs is written.

### Phase 3: Documents and PDFs

**Goal:** text documents convert between each other and to PDF; PDFs convert to text and images.

- Read and write TXT, RTF, HTML, DOCX and ODT through `NSAttributedString`. Read DOC.
- Document to PDF by laying the text out onto paged PDF contexts (A4 or Letter by locale).
- PDF to text with PDFKit.
- PDF to images: one file per page, named `report (page 1).png`, at a chosen resolution.
- Text encodings: detect UTF-8, UTF-16 and common legacy encodings.

**Risk to handle here:** importing HTML through `NSAttributedString` uses WebKit, must run on
the main thread, and can try to load remote images. The importer must block remote loads to
keep rule 3.

**Tests:** round trips keep text and basic styling; multi-page PDF output; password-protected
and empty PDFs fail with a clear message; an HTML file with a remote image makes no request.

### Phase 4: Audio

**Goal:** every audio pair in the matrix converts correctly.

- M4A (AAC) with a bit-rate option, and M4A (Apple Lossless).
- WAV, AIFF, FLAC and CAF, keeping the source sample rate, channel count and bit depth.
- Copy title, artist and album tags where the target supports them.
- Progress reporting and cancellation.

**Tests:** matrix over every pair with tones generated in code; duration within tolerance;
24-bit stays 24-bit; mono and stereo; cancel mid-way leaves nothing behind.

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

### Phase 6: The app

**Goal:** a usable window on top of the engine.

- Drop zone and an "Add Files…" button. Also accept files dropped on the Dock icon and
  through "Open With".
- File list showing name, type and size.
- Target format menu showing only formats valid for all selected files, grouped by family.
- Convert button, with per-file progress, cancel, and a success or error state per row.
- "Show in Finder" for finished files.
- Settings window: image quality, video codec, audio bit rate, keep metadata.
- Mixed selections (for example a photo and a video) are handled per family, or the user is
  told why no common format exists.
- Light and dark mode, keyboard navigation, VoiceOver labels.

**Tests:** view-model tests for format choice, queue state and error display.

**Done when:** a mixed batch of twenty files converts with correct progress and results.

### Phase 7: Hardening

**Goal:** it behaves well on bad input and large files.

- Large files: memory stays flat for a 4 GB video and a 200-megapixel image.
- Bad input: wrong extension, zero-byte file, truncated file, unreadable file, DRM-protected media.
- Destinations: read-only folder, full disk, external and network volumes, iCloud Drive.
- Concurrency limit so a large batch does not exhaust memory or CPU.
- Offline check: a test that fails if networking symbols are linked into the app.
- Hardened runtime on. No entitlements beyond what the output location needs.

**Done when:** every case above produces a correct result or a clear error, and never a crash
or a partial file.

### Phase 8: Packaging

**Goal:** an app you can keep in `/Applications`.

- App icon and name.
- Release build, signed for local use.
- README with usage, the supported format list and known limits.
- Optional, only for sharing with other people: Developer ID signing, notarization and a DMG.
  This needs a paid Apple Developer account.

## 5. Order and dependencies

```
Phase 0 → Phase 1 → Phase 2 ─┐
                    Phase 3 ─┼→ Phase 6 → Phase 7 → Phase 8
                    Phase 4 → Phase 5 ─┘
```

- Phases 2, 3 and 4 are independent once Phase 1 is done.
- Phase 5 reuses Phase 4 for audio extraction.
- Phase 6 can begin after Phase 2, with more formats appearing as later phases land.

## 6. Decisions

Agreed on 2026-12-08.

| # | Decision | Choice |
|---|---|---|
| 1 | **Where results are saved.** | Next to the original. The app is unsandboxed with hardened runtime, because a sandboxed app can only save to a folder the user picks. |
| 2 | **How the Xcode project is created.** | XcodeGen, a build-time tool installed with Homebrew and not shipped in the app, so the project is a small readable text file. |
| 3 | **Minimum macOS version.** | macOS 14, which keeps the SwiftUI code simpler. |
| 4 | **App name.** | "Converter" as the working name. The final name is chosen in Phase 8. |

## 7. Known limits

- No MP3, WebP, WebM or MKV output without adding a third-party encoder.
- Complex Word layouts (tables, columns, embedded objects) lose fidelity; this is a limit of
  Apple's text system.
- SVG input is not planned. macOS has no public API for rendering it reliably.
- DRM-protected media cannot be converted.
