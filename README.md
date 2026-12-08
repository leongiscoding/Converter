# Converter

A small, offline file converter for macOS. Drop files in, pick a format, get a
converted copy next to the original.

- Converts images, video, audio, documents and PDFs.
- Uses only Apple's built-in frameworks. No third-party libraries.
- No network code. Files never leave the Mac.
- Never overwrites or changes the original file.

Status: in development, Phase 6 of 10 done (the app window). Drop files in, choose a format
for each kind of file, convert. The convert wheel comes next.

## Running it

```bash
make run
```

Settings are under Converter › Settings… (⌘,). See [PLAN.md](PLAN.md) for the
phase-by-phase build plan, and [docs/reports](docs/reports) for which conversions are tested.

## Requirements

- macOS 14 or later
- Xcode 16 or later (to build)
