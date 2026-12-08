import Foundation
import Testing

@testable import ConverterCore

/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct JobRunnerTests {
    private func runner(_ converters: any Converter...) -> JobRunner {
        JobRunner(registry: ConverterRegistry(converters))
    }

    // MARK: - Results and names

    @Test func copiesAFileEndToEnd() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder, contents: "hello")
            let result = try await runner(TestConverter.copying()).run(InputFile(url: original), to: .testOut)

            #expect(result.lastPathComponent == "notes.out")
            #expect(try text(of: result) == "hello")
            #expect(try text(of: original) == "hello")
            #expect(try fileNames(in: folder) == ["notes.out", "notes.txt"])
        }
    }

    @Test func neverOverwritesAnExistingFile() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder, contents: "new")
            let first = try makeFile("notes.out", in: folder, contents: "keep 1")
            let second = try makeFile("notes 2.out", in: folder, contents: "keep 2")

            let result = try await runner(TestConverter.copying()).run(InputFile(url: original), to: .testOut)

            #expect(result.lastPathComponent == "notes 3.out")
            #expect(try text(of: result) == "new")
            #expect(try text(of: first) == "keep 1")
            #expect(try text(of: second) == "keep 2")
        }
    }

    @Test func keepsTheOriginalWhenTheFormatHasTheSameExtension() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let sameExtension = OutputFormat(id: "txt", displayName: "Text", fileExtension: "txt", family: .document)
            let result = try await runner(TestConverter.copying(formats: [sameExtension]))
                .run(InputFile(url: original), to: sameExtension)

            #expect(result.lastPathComponent == "notes 2.txt")
            #expect(try text(of: original) == "original")
        }
    }

    @Test func neverOverwritesAFileCreatedDuringTheConversion() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            // Another app saves "notes.out" while the conversion is still running.
            let converter = TestConverter { input, destination, _ in
                try makeFile("notes.out", in: input.folder, contents: "other app")
                try FileManager.default.copyItem(at: input.url, to: destination)
            }

            let result = try await runner(converter).run(InputFile(url: original), to: .testOut)

            #expect(result.lastPathComponent == "notes 2.out")
            #expect(try text(of: folder.appending(path: "notes.out")) == "other app")
        }
    }

    @Test func movesAFolderOfResultsIntoPlaceInOneStep() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("v1.2 notes.txt", in: folder)
            let converter = TestConverter { input, destination, _ in
                let pages = destination.deletingLastPathComponent().appending(path: "\(input.baseName) (pages)")
                try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: false)
                try makeFile("page 1.out", in: pages)
                try makeFile("page 2.out", in: pages)
            }
            try FileManager.default.createDirectory(
                at: folder.appending(path: "v1.2 notes (pages)"), withIntermediateDirectories: false)

            let result = try await runner(converter).run(InputFile(url: original), to: .testOut)

            // The folder keeps its whole name: ".2 notes (pages)" isn't an extension.
            #expect(result.lastPathComponent == "v1.2 notes (pages) 2")
            #expect(try fileNames(in: result) == ["page 1.out", "page 2.out"])
        }
    }

    @Test func failsWhenTheConverterLeavesMoreThanOneItem() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let converter = TestConverter { _, destination, _ in
                try makeFile(destination.lastPathComponent, in: destination.deletingLastPathComponent())
                try makeFile("stray.out", in: destination.deletingLastPathComponent())
            }
            await #expect(throws: ConversionError.encoderFailed("The converter produced more than one item.")) {
                try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            #expect(try fileNames(in: folder) == ["notes.txt"])
        }
    }

    // MARK: - Failures leave nothing behind

    @Test func leavesNothingBehindWhenTheConverterFails() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let staged = Recorder<URL>()
            let converter = TestConverter { _, destination, _ in
                staged.append(destination)
                try makeFile(destination.lastPathComponent, in: destination.deletingLastPathComponent())
                throw ConversionError.encoderFailed("Broken")
            }

            await #expect(throws: ConversionError.encoderFailed("Broken")) {
                try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            #expect(try fileNames(in: folder) == ["notes.txt"])
            let stagingFolder = try #require(staged.all.first).deletingLastPathComponent()
            #expect(!exists(stagingFolder))
        }
    }

    @Test func reportsOtherErrorsAsAFailedConversion() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let converter = TestConverter { _, _, _ in throw CocoaError(.fileReadCorruptFile) }

            let error = await #expect(throws: ConversionError.self) {
                try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            guard case .encoderFailed = error else {
                Issue.record("Expected encoderFailed, got \(String(describing: error))")
                return
            }
        }
    }

    @Test func failsWhenTheConverterWritesNothing() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let converter = TestConverter { _, _, _ in }

            await #expect(throws: ConversionError.encoderFailed("No file was produced.")) {
                try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            #expect(try fileNames(in: folder) == ["notes.txt"])
        }
    }

    // MARK: - Cancelling

    @Test func leavesNothingBehindWhenCancelledPartWay() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let (started, signalStarted) = AsyncStream<Void>.makeStream()
            let converter = TestConverter { _, destination, _ in
                try makeFile(destination.lastPathComponent, in: destination.deletingLastPathComponent())
                signalStarted.yield()
                try await Task.sleep(for: .seconds(30))  // Ends early with an error when cancelled.
            }

            let job = Task {
                defer { signalStarted.finish() }  // Ends the wait below even if the job stops early.
                return try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            for await _ in started { break }  // Wait until the converter is half-way.
            job.cancel()

            await #expect(throws: ConversionError.cancelled) { try await job.value }
            #expect(try fileNames(in: folder) == ["notes.txt"])
        }
    }

    @Test func discardsTheResultOfAConverterThatIgnoredCancelling() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let converter = TestConverter { input, destination, _ in
                withUnsafeCurrentTask { $0?.cancel() }  // The person cancels...
                try FileManager.default.copyItem(at: input.url, to: destination)  // ...but it carries on.
            }

            await #expect(throws: ConversionError.cancelled) {
                try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            #expect(try fileNames(in: folder) == ["notes.txt"])
        }
    }

    // MARK: - Refusing up front

    @Test func refusesAReadOnlyFolderWithoutConverting() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let calls = Recorder<Bool>()
            let converter = TestConverter { _, _, _ in calls.append(true) }
            setPermissions(0o555, of: folder)

            await #expect(throws: ConversionError.destinationNotWritable(folder, reason: "The folder is read-only.")) {
                try await runner(converter).run(InputFile(url: original), to: .testOut)
            }
            #expect(calls.all.isEmpty)
        }
    }

    @Test func refusesAFormatNoConverterMakes() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            await #expect(throws: ConversionError.unsupportedConversion(fileName: "notes.txt", format: "Alt")) {
                try await runner(TestConverter.copying()).run(InputFile(url: original), to: .testAlt)
            }
        }
    }

    @Test func refusesToCombineFilesNoCombinerTakes() async throws {
        try await withTemporaryFolder { folder in
            let inputs = try ["a.txt", "b.txt"].map { try InputFile(url: makeFile($0, in: folder)) }
            await #expect(throws: ConversionError.unsupportedConversion(fileName: "These 2 files", format: "Test")) {
                try await runner(TestConverter.copying()).combine(inputs, to: .testOut)
            }
            await #expect(throws: ConversionError.unsupportedConversion(fileName: "These 0 files", format: "Test")) {
                try await runner(TestConverter.copying()).combine([], to: .testOut)
            }
        }
    }

    // MARK: - Progress

    @Test func reportsProgressFromZeroToOneWithoutGoingBackwards() async throws {
        try await withTemporaryFolder { folder in
            let original = try makeFile("notes.txt", in: folder)
            let converter = TestConverter { input, destination, progress in
                for value in [0.4, 0.2, 1.5, -1] {  // Out of order and out of range on purpose.
                    progress(value)
                }
                try FileManager.default.copyItem(at: input.url, to: destination)
            }
            let reported = Recorder<Double>()

            try await runner(converter).run(InputFile(url: original), to: .testOut) { reported.append($0) }

            #expect(reported.all == [0, 0.4, 1])
        }
    }
}
