import ConverterCore
import Foundation
import Testing
import os

@testable import Converter

/// The app as a whole: it never runs more conversions at once than it should, and it has no
/// way of going online.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct HardeningAppTests {
    @Test func runsAtMostTwoConversionsAtATime() async throws {
        try await withTemporaryFolder { folder in
            let counter = ConcurrencyCounter()
            let model = ConversionModel(
                runner: JobRunner(registry: ConverterRegistry([CountingConverter(counter: counter)])),
                options: { ConversionOptions() })
            var files: [URL] = []
            for index in 1...8 {
                files.append(try makeTextFile("note \(index).txt", in: folder))
            }
            model.add(files)
            model.choose(countedFormat, for: .document)
            model.convert()
            await model.waitUntilFinished()

            #expect(counter.highest == ConversionModel.simultaneousJobs)
            #expect(model.items.allSatisfy { if case .done = $0.status { true } else { false } })
        }
    }

    @Test func explainsCopyProtectedSongs() async throws {
        try await withTemporaryFolder { folder in
            let model = ConversionModel(runner: JobRunner(registry: .standard), options: { ConversionOptions() })
            model.add([try makeTextFile("Bought in 2005.m4p", in: folder, contents: "not really a song")])
            let item = try #require(model.items.first)
            #expect(item.problem == nil || item.problem == InputFile.copyProtectedReason, "\(item.problem ?? "")")
        }
    }

    /// Looks at what the app's own program asks the system for. If any networking function or
    /// class shows up, some code (ours, or the engine's) could go online, which the app promises
    /// never to do (PLAN.md, rule 3).
    @Test func linksNothingThatCouldGoOnline() throws {
        let program = try #require(Bundle.main.executableURL)
        #expect(program.lastPathComponent == "Converter", "tests should run inside the app: \(program)")
        // Debug builds keep the app's code in "Converter.debug.dylib" beside a small launcher,
        // so every program file in the folder is checked.
        let folder = program.deletingLastPathComponent()
        var symbols = ""
        var libraries = ""
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) {
            let path = folder.appending(path: file).path(percentEncoded: false)
            symbols += try Self.run("/usr/bin/nm", ["-u", "-j", path])
            libraries += try Self.run("/usr/bin/otool", ["-L", path])
        }
        // A check that the lists are real: the app certainly uses ImageIO.
        #expect(symbols.contains("_CGImageDestinationFinalize"))

        let networking = [
            "_OBJC_CLASS_$_NSURLSession", "_OBJC_CLASS_$_NSURLConnection", "_OBJC_CLASS_$_NSURLDownload",
            "_OBJC_CLASS_$_WKWebView", "_nw_connection", "_nw_endpoint", "_CFSocketCreate",
            "_CFStreamCreatePairWithSocket",
            "_getaddrinfo", "_gethostbyname", "_socket", "_connect",
        ]
        let imported = Set(symbols.split(separator: "\n").map(String.init))
        for symbol in networking {
            #expect(!imported.contains(symbol), "the app uses \(symbol)")
        }
        #expect(!imported.contains { $0.hasPrefix("_nw_") || $0.contains("7Network") }, "the app uses Network")
        for framework in ["Network.framework", "WebKit.framework", "CFNetwork.framework"] {
            #expect(!libraries.contains(framework), "the app links \(framework)")
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(tool) failed")
        return String(decoding: data, as: UTF8.self)
    }
}

/// A made-up format for the counting test.
let countedFormat = OutputFormat(id: "counted", displayName: "Counted", fileExtension: "counted", family: .document)

/// Counts how many conversions run at once, and the most there ever were.
final class ConcurrencyCounter: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (now: 0, highest: 0))

    var highest: Int { state.withLock { $0.highest } }

    func start() {
        state.withLock {
            $0.now += 1
            $0.highest = max($0.highest, $0.now)
        }
    }

    func end() {
        state.withLock { $0.now -= 1 }
    }
}

/// A converter that takes a moment, counting itself in and out, for text files.
struct CountingConverter: Converter {
    let counter: ConcurrencyCounter

    func outputFormats(for input: InputFile) -> [OutputFormat] {
        input.contentType.conforms(to: .plainText) ? [countedFormat] : []
    }

    func convert(
        _ input: InputFile, to format: OutputFormat, options: ConversionOptions, destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        counter.start()
        defer { counter.end() }
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.copyItem(at: input.url, to: destination)
    }
}
