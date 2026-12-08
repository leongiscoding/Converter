# Xcode's own toolchain is used even when the command line tools are the
# system default, so no `sudo xcode-select` is needed.
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

BUILD_ROOT := $(CURDIR)/.build
CORE       := Packages/ConverterCore
CORE_BUILD := $(BUILD_ROOT)/ConverterCore
APP_BUILD  := $(BUILD_ROOT)/DerivedData
APP        := $(APP_BUILD)/Build/Products/Debug/Converter.app
XCODEBUILD := xcodebuild -project Converter.xcodeproj -scheme Converter \
              -configuration Debug -derivedDataPath $(APP_BUILD)
# Drops Xcode log noise unrelated to this project, then keeps the result lines.
NOISE      := com\.apple\.linkd|appintentsmetadataprocessor
SUMMARY    := grep -vE "$(NOISE)" | grep -E "error:|warning:|Test .*(passed|failed)|\*\* (BUILD|TEST) (SUCCEEDED|FAILED)"

# Every Swift file the linter and formatter look at.
SWIFT_FILES := App AppTests $(CORE)/Package.swift $(CORE)/Sources $(CORE)/Tests
# Compiler warnings fail the engine build, as they do the app's (project.yml).
STRICT      := -Xswiftc -warnings-as-errors

.PHONY: core core-test reports project app app-test run test lint format check clean

# Builds the engine.
core:
	swift build --package-path $(CORE) --scratch-path $(CORE_BUILD) $(STRICT)

# Runs the engine's tests.
core-test:
	swift test --package-path $(CORE) --scratch-path $(CORE_BUILD) $(STRICT)

# Writes the format support reports into docs/reports, from the matrix tests.
reports:
	CONVERTER_REPORT_DIR=$(CURDIR)/docs/reports swift test --package-path $(CORE) \
		--scratch-path $(CORE_BUILD) $(STRICT) --filter MatrixTests

# Generates Converter.xcodeproj from project.yml.
project:
	xcodegen generate --quiet

# Builds the app.
app: project
	@set -o pipefail; $(XCODEBUILD) build 2>&1 | $(SUMMARY)

# Runs the app's tests.
app-test: project
	@set -o pipefail; $(XCODEBUILD) test 2>&1 | $(SUMMARY)

# Quits a running copy, then launches the fresh build.
run: app
	-@pkill -x Converter; sleep 0.5
	open "$(APP)"

test: core-test app-test

# Reports formatting and style problems against .swift-format. Changes nothing.
lint:
	swift format lint --strict --recursive --parallel $(SWIFT_FILES)

# Rewrites the Swift files to match .swift-format.
format:
	swift format --in-place --recursive --parallel $(SWIFT_FILES)

# Everything that must pass before a commit or the end of a phase.
check: lint test

clean:
	rm -rf "$(BUILD_ROOT)" Converter.xcodeproj
