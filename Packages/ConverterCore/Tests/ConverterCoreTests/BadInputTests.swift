import Foundation
import Testing

@testable import ConverterCore

/// Every kind of file Converter reads, broken in every common way, sent through the conversions
/// it would be offered. Each must end in a correct result or a clear `ConversionError`: never a
/// crash, a hang, or a half-made file left behind.
@Suite(.timeLimit(.minutes(3)))
struct BadInputTests {
    enum Damage: String, CaseIterable, CustomTestStringConvertible {
        /// No bytes at all.
        case empty
        /// The first half: a download that stopped part-way.
        case truncated
        /// Random bytes with the right extension.
        case garbage
        /// A real file of another kind, with this kind's extension.
        case wrongKind

        var testDescription: String { rawValue }
    }

    /// One file of every kind Converter reads, by extension.
    static let kinds = [
        "png", "jpg", "heic", "tiff", "gif", "pdf", "txt", "md", "rtf", "html", "docx", "odt", "srt", "vtt", "csv",
        "tsv", "wav", "m4a", "flac", "mov", "mp4",
    ]

    @Test(arguments: kinds, Damage.allCases)
    func endsInAResultOrAClearError(kind: String, damage: Damage) async throws {
        try await withTemporaryFolder { folder in
            let file = folder.appending(path: "broken.\(kind)")
            try await write(damage, kind: kind, to: file)
            let runner = JobRunner(registry: .standard)
            let input = try InputFile(url: file)
            let original = try Data(contentsOf: file)

            // What a file of this kind is offered, as the app would show it. A few of each, to
            // keep the run short; every converter is still reached.
            let offered = runner.registry.outputFormats(for: InputFile(url: file, contentType: input.contentType))
            for format in offered.prefix(3) {
                do {
                    let result = try await runner.run(input, to: format)
                    // A result is fine (plain text, for one, can be empty), but it must exist.
                    #expect(exists(result), "\(kind) \(damage) → \(format.displayName)")
                    try FileManager.default.removeItem(at: result)
                } catch let error as ConversionError {
                    #expect(!error.localizedDescription.isEmpty)
                }
                #expect(try fileNames(in: folder) == ["broken.\(kind)"], "\(kind) \(damage) → \(format.displayName)")
            }
            #expect(try Data(contentsOf: file) == original, "the original changed")
        }
    }

    /// The broken file. Each starts from a real one, made in code.
    private func write(_ damage: Damage, kind: String, to url: URL) async throws {
        switch damage {
        case .empty:
            try Data().write(to: url)
        case .garbage:
            var generator = SystemRandomNumberGenerator()
            try Data((0..<4096).map { _ in UInt8.random(in: 0...255, using: &generator) }).write(to: url)
        case .wrongKind:
            // A real PNG, or for images a real WAV, wearing this extension.
            let other = url.deletingLastPathComponent().appending(path: "other.\(kind == "png" ? "wav" : "png")")
            try await writeValid(kind == "png" ? "wav" : "png", to: other)
            try FileManager.default.moveItem(at: other, to: url)
        case .truncated:
            try await writeValid(kind, to: url)
            let data = try Data(contentsOf: url)
            try data.prefix(max(data.count / 2, 1)).write(to: url)
        }
    }

    private func writeValid(_ kind: String, to url: URL) async throws {
        let folder = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        switch kind {
        case "png", "jpg", "heic", "tiff", "gif":
            try ImageFixtures.writePattern(named: name, in: folder)
        case "pdf":
            try DocumentFixtures.writePDF(pages: ["First page", "Second page"], to: url)
        case "txt", "md", "rtf", "html", "docx", "odt":
            try DocumentFixtures.writeSample(named: name, in: folder)
        case "srt":
            try Data(SubtitleTableTests.srt.utf8).write(to: url)
        case "vtt":
            try Data(SubtitleTableTests.vtt.utf8).write(to: url)
        case "csv":
            try Data(Table(rows: SubtitleTableTests.rows).text(as: .csv).utf8).write(to: url)
        case "tsv":
            try Data(Table(rows: SubtitleTableTests.rows).text(as: .tsv).utf8).write(to: url)
        case "wav", "m4a", "flac":
            try AudioFixtures.writeTone(to: url)
        case "mov", "mp4":
            try await VideoFixtures.writeClip(to: url)
        default:
            throw FixtureError("No sample for .\(kind)")
        }
    }
}
