# Converter

A convert-only file converter for macOS, written from scratch in Swift and SwiftUI.
[PLAN.md](PLAN.md) holds the scope, the format matrix, the architecture, the phases and the
agreed decisions. Read it before starting work, and keep it current when a decision changes.

## Layout

- `Packages/ConverterCore/`: the engine, a Swift package with no UI and no network code. It
  imports AppKit only for Apple's text system (documents). HTML import must run on the main
  actor, and every HTML page goes through `HTMLSanitizer` first.
- `App/`, `AppTests/`: the SwiftUI app and its tests. `App/AppIcon.icon` is the icon, in Icon
  Composer's format; open it in Icon Composer (inside Xcode) to edit it.
- `project.yml`: the source of truth for the Xcode project. `Converter.xcodeproj` is generated
  from it by XcodeGen and is not committed. Change settings here, never in Xcode's interface.

## Commands

The Makefile points `DEVELOPER_DIR` at `/Applications/Xcode.app`, because the system default
is the Command Line Tools. Always build through `make`, or set `DEVELOPER_DIR` the same way.

| Command | Purpose |
|---|---|
| `make core-test` | Build and test the engine (fast; use while working on the engine). |
| `make app-test` | Regenerate the project, build and test the app. |
| `make test` | Both test suites. Building is also the type check. |
| `make lint` | Check formatting and style against `.swift-format`. Changes nothing. |
| `make format` | Rewrite Swift files to match `.swift-format`. |
| `make check` | `lint` then `test`: everything that must pass. |
| `make reports` | Run the format matrix tests and rewrite `docs/reports/*.md`. Run it when a phase adds or changes formats, and commit the result. |
| `make run` | Build and launch the app. |
| `make install` / `make uninstall` | Put an optimised build in /Applications, or remove it with its login item and settings. |
| `make samples` | Make sample files on the Desktop for the hand checks in `docs/manual-test-checklist.md` (`SAMPLES=<folder>` to choose). |
| `make dmg` | Make `.build/dist/Converter-<version>.dmg` and its `.sha256` for sharing (`scripts/make-dmg.sh`; ad hoc unless signing variables are set). |
| `make clean` | Delete build output and the generated project. |

To look at the convert wheel without a drag: launch the built app with
`--show-wheel <file> [slice]` (for example `open -n <Converter.app> --args --show-wheel photo.heic 1`).
Window captures show its glass flat on white; judge the look on the real screen.
To try what a drop does without a drag, use `--drop-on-wheel <file> <format id>` (for example
`--drop-on-wheel clip.mov video-gif`, which opens the trim window).

Lint: `make lint`. Type check: `make test` (compiler warnings are errors in both the engine and
the app).

## Rules

### At the end of every phase

Before reporting a phase from PLAN.md as complete, always:

1. Run `make format`, then `make check`.
2. Fix every lint failure, compiler warning and test failure. Do not disable a lint rule,
   silence a warning or skip a test to get a pass; if a rule seems wrong, ask first.
3. Report the results of `make lint` and `make test` (pass or fail, and test counts) in the
   phase report.

Also run `make check` before every commit.

### Always

- The rules in PLAN.md section 1 hold everywhere: never change or overwrite the original file,
  never overwrite an existing file, no network code, no third-party libraries or bundled
  binaries, and no partial files left after a failure or cancel.
- New Swift files go under a folder already listed in `project.yml` or `Package.swift`. Run
  `make project` after adding app files so Xcode sees them.
- Every converter gets tests that use files generated in code, not committed sample files.
