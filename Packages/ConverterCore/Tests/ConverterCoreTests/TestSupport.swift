import Foundation
import UniformTypeIdentifiers
import os

@testable import ConverterCore

// MARK: - Folders and files

/// Runs `body` with a new empty folder, and deletes the folder afterwards.
func withTemporaryFolder<T>(_ body: (URL) async throws -> T) async throws -> T {
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "ConverterCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
        // A test may have made the folder read-only; make it writable again so it can be deleted.
        setPermissions(0o755, of: folder)
        try? FileManager.default.removeItem(at: folder)
    }
    return try await body(folder)
}

/// Writes a small text file named `name` into `folder`.
@discardableResult
func makeFile(_ name: String, in folder: URL, contents: String = "original") throws -> URL {
    let url = folder.appending(path: name)
    try Data(contents.utf8).write(to: url)
    return url
}

/// The text inside the file at `url`.
func text(of url: URL) throws -> String {
    try String(contentsOf: url, encoding: .utf8)
}

/// The names of the files in `folder`, sorted.
func fileNames(in folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

/// Sets POSIX permissions such as 0o555 (read-only) on a file or folder.
func setPermissions(_ permissions: Int, of url: URL) {
    try? FileManager.default.setAttributes(
        [.posixPermissions: permissions], ofItemAtPath: url.path(percentEncoded: false))
}

func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
}

// MARK: - Formats and converters

extension OutputFormat {
    /// A made-up format for tests, written with the extension "out".
    static let testOut = OutputFormat(id: "test-out", displayName: "Test", fileExtension: "out", family: .document)
    /// A second made-up format.
    static let testAlt = OutputFormat(id: "test-alt", displayName: "Alt", fileExtension: "alt", family: .document)
}

/// A converter whose work each test supplies as a closure.
struct TestConverter: Converter {
    typealias Body =
        @Sendable (_ input: InputFile, _ destination: URL, _ progress: @escaping ProgressHandler)
        async throws -> Void

    var formats: [OutputFormat] = [.testOut]
    var accepts: @Sendable (InputFile) -> Bool = { _ in true }
    let body: Body

    func outputFormats(for input: InputFile) -> [OutputFormat] {
        accepts(input) ? formats : []
    }

    func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        try await body(input, destination, progress)
    }

    /// Copies the input unchanged: the simplest possible converter.
    static func copying(formats: [OutputFormat] = [.testOut]) -> TestConverter {
        TestConverter(formats: formats) { input, destination, progress in
            progress(0.5)
            try FileManager.default.copyItem(at: input.url, to: destination)
        }
    }
}

/// Collects values from code that may run on any thread.
final class Recorder<Value: Sendable>: Sendable {
    private let values = OSAllocatedUnfairLock<[Value]>(initialState: [])

    func append(_ value: Value) {
        values.withLock { $0.append(value) }
    }

    var all: [Value] {
        values.withLock { $0 }
    }
}
