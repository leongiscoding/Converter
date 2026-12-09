import Foundation
import Testing

@testable import ConverterCore

/// Subtitles (SRT, WebVTT) and tables (CSV, TSV), written in code as text.
@Suite(.timeLimit(.minutes(1)))
struct SubtitleTableTests {
    private let runner = JobRunner(registry: .standard)

    /// Two cues: one over two lines with italics and an ampersand, one past the first hour.
    static let srt = """
        1\r
        00:00:01,000 --> 00:00:03,500\r
        <i>Hello</i> & welcome\r
        to the show\r
        \r
        2\r
        01:02:03,040 --> 01:02:05,000\r
        Goodbye\r

        """

    /// The same cues in WebVTT, with what SRT can't hold: a note, a style block, cue names,
    /// positions, a voice, a class, and times without hours.
    static let vtt = """
        WEBVTT - made by hand

        NOTE This is a comment.

        STYLE
        ::cue { color: yellow }

        intro
        00:01.000 --> 00:03.500 align:start position:10%
        <v Host><i>Hello</i> &amp; <c.loud>welcome</c>
        to the show

        01:02:03.040 --> 01:02:05.000
        Goodbye

        """

    static let cues = [
        Subtitles.Cue(start: 1000, end: 3500, text: "<i>Hello</i> & welcome\nto the show"),
        Subtitles.Cue(start: 3_723_040, end: 3_725_000, text: "Goodbye"),
    ]

    // MARK: - Subtitles

    @Test func readsSRTAndWebVTTTheSameWay() throws {
        #expect(try Subtitles.read(Self.srt, as: .srt).cues == Self.cues)
        #expect(try Subtitles.read(Self.vtt, as: .vtt).cues == Self.cues)
    }

    @Test func writesSRT() async throws {
        let text = try await convert(Self.vtt, named: "show.vtt", to: SubtitleFormats.srt)
        #expect(
            text == """
                1
                00:00:01,000 --> 00:00:03,500
                <i>Hello</i> & welcome
                to the show

                2
                01:02:03,040 --> 01:02:05,000
                Goodbye

                """)
    }

    @Test func writesWebVTTWithEscapes() async throws {
        let text = try await convert(Self.srt, named: "show.srt", to: SubtitleFormats.vtt)
        #expect(
            text == """
                WEBVTT

                00:00:01.000 --> 00:00:03.500
                <i>Hello</i> &amp; welcome
                to the show

                01:02:03.040 --> 01:02:05.000
                Goodbye

                """)
    }

    @Test func plainTextHasOnlyTheWords() async throws {
        let text = try await convert(Self.srt, named: "show.srt", to: DocumentFormats.plainText)
        #expect(text == "Hello & welcome to the show\nGoodbye\n")
    }

    @Test func offersTheOtherFormatAndText() throws {
        try withTemporaryFolderSync { folder in
            let srt = try makeFile("a.srt", in: folder, contents: Self.srt)
            #expect(
                runner.registry.outputFormats(for: try InputFile(url: srt)) == [
                    SubtitleFormats.vtt, DocumentFormats.plainText,
                ])
            let vtt = try makeFile("a.vtt", in: folder, contents: Self.vtt)
            #expect(
                runner.registry.outputFormats(for: try InputFile(url: vtt)) == [
                    SubtitleFormats.srt, DocumentFormats.plainText,
                ])
        }
    }

    @Test(arguments: [("broken.vtt", "00:01.000 --> 00:02.000\nNo header\n"), ("empty.srt", "Just words, no times\n")])
    func refusesFilesWithoutSubtitlesAndWritesNothing(name: String, contents: String) async throws {
        try await withTemporaryFolder { folder in
            let file = try makeFile(name, in: folder, contents: contents)
            let target = name.hasSuffix("vtt") ? SubtitleFormats.srt : SubtitleFormats.vtt
            await #expect(throws: ConversionError.self) { try await runner.run(InputFile(url: file), to: target) }
            #expect(try fileNames(in: folder) == [name])
        }
    }

    // MARK: - Tables

    /// Fields with a comma, quotes, a line break, a tab, accents, and empty ones.
    static let rows = [
        ["Name", "Note", "Price"],
        ["Café, Paris", "Said \"hi\"", "3.50"],
        ["Two\nlines", "Tab\there", ""],
        ["", "写字", "-"],
    ]

    @Test func convertsCSVToTSVAndBackExactly() async throws {
        let csv = Table(rows: Self.rows).text(as: .csv)
        #expect(csv.hasPrefix("Name,Note,Price\r\n\"Café, Paris\",\"Said \"\"hi\"\"\",3.50\r\n"))
        let tsv = try await convert(csv, named: "prices.csv", to: TableFormats.tsv)
        #expect(Table.read(tsv, as: .tsv).rows == Self.rows)
        let back = try await convert(tsv, named: "prices.tsv", to: TableFormats.csv)
        #expect(back == csv)
    }

    @Test func readsSemicolonCSVAndOlderEncodings() async throws {
        try await withTemporaryFolder { folder in
            let file = folder.appending(path: "excel.csv")
            // Windows Latin 1, with semicolons, as Excel saves in much of Europe.
            try #require("Name;Price\r\nCafé;3,50\r\n".data(using: .windowsCP1252)).write(to: file)
            let result = try await runner.run(InputFile(url: file), to: TableFormats.tsv)
            let data = try Data(contentsOf: result)
            #expect(String(decoding: data, as: UTF8.self) == "Name\tPrice\r\nCafé\t3,50\r\n", "\(Array(data))")
        }
    }

    @Test func tablesAreNotDocuments() throws {
        let csv = InputFile(url: URL(filePath: "/tmp/a.csv"), contentType: .commaSeparatedText)
        #expect(csv.family == .table)
        #expect(DocumentConverter().outputFormats(for: csv).isEmpty)
        #expect(JobRunner(registry: .standard).registry.outputFormats(for: csv) == [TableFormats.tsv])
    }

    // MARK: - Helpers

    private func convert(_ contents: String, named name: String, to format: OutputFormat) async throws -> String {
        try await withTemporaryFolder { folder in
            let file = try makeFile(name, in: folder, contents: contents)
            let result = try await runner.run(InputFile(url: file), to: format)
            return try String(contentsOf: result, encoding: .utf8)
        }
    }

    private func withTemporaryFolderSync(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SubtitleTableTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }
}

/// Converts every subtitle and table format to every other, and checks each result.
///
/// Run `make reports` to also write docs/reports/subtitle-matrix.md and table-matrix.md.
@Suite(.timeLimit(.minutes(1)))
struct SubtitleTableMatrixTests {
    private let runner = JobRunner(registry: .standard)

    @Test func convertsEverySubtitleFormat() async throws {
        let outputs = [SubtitleFormats.srt, SubtitleFormats.vtt, DocumentFormats.plainText]
        var rows: [(String, [String])] = []
        for (name, contents) in [("SRT", SubtitleTableTests.srt), ("WebVTT", SubtitleTableTests.vtt)] {
            let marks = try await withTemporaryFolder { folder in
                let file = try makeFile("show.\(name == "SRT" ? "srt" : "vtt")", in: folder, contents: contents)
                let input = try InputFile(url: file)
                var marks: [String] = []
                for output in outputs {
                    guard output.fileExtension != input.url.pathExtension else {
                        marks.append("–")
                        continue
                    }
                    let text = try String(contentsOf: try await runner.run(input, to: output), encoding: .utf8)
                    let passed =
                        switch output {
                        case SubtitleFormats.srt: (try? Subtitles.read(text, as: .srt).cues) == SubtitleTableTests.cues
                        case SubtitleFormats.vtt: (try? Subtitles.read(text, as: .vtt).cues) == SubtitleTableTests.cues
                        default: text == "Hello & welcome to the show\nGoodbye\n"
                        }
                    #expect(passed, "\(name) → \(output.displayName): \(text)")
                    marks.append(passed ? "✓" : "✗")
                }
                return marks
            }
            rows.append((name, marks))
        }
        try writeReport(
            "subtitle-matrix.md", title: "Subtitle conversion matrix",
            about: [
                "Each conversion turns two cues (one over two lines, with italics and an ampersand, one",
                "past the first hour) into the target format, reads the result back, and checks every",
                "time and every word. The WebVTT input also has a note, a style block, cue names,",
                "positions, a voice and a class, which SRT can't hold and are dropped. Plain text must",
                "hold only the words.",
            ], outputs: outputs.map(\.displayName), rows: rows)
    }

    @Test func convertsEveryTableFormat() async throws {
        let outputs = [TableFormats.csv, TableFormats.tsv]
        var rows: [(String, [String])] = []
        for kind in [Table.Kind.csv, .tsv] {
            let name = kind == .csv ? "CSV" : "TSV"
            let marks = try await withTemporaryFolder { folder in
                let file = try makeFile(
                    "prices.\(name.lowercased())", in: folder,
                    contents: Table(rows: SubtitleTableTests.rows).text(as: kind))
                let input = try InputFile(url: file)
                var marks: [String] = []
                for output in outputs {
                    guard output.fileExtension != input.url.pathExtension else {
                        marks.append("–")
                        continue
                    }
                    let text = try String(contentsOf: try await runner.run(input, to: output), encoding: .utf8)
                    let passed =
                        Table.read(text, as: output == TableFormats.csv ? .csv : .tsv).rows == SubtitleTableTests.rows
                    #expect(passed, "\(name) → \(output.displayName): \(text)")
                    marks.append(passed ? "✓" : "✗")
                }
                return marks
            }
            rows.append((name, marks))
        }
        try writeReport(
            "table-matrix.md", title: "Table conversion matrix",
            about: [
                "Each conversion turns a table with a comma, quotes, a line break and a tab inside",
                "fields, accented and Chinese letters, and empty fields into the target format, reads it",
                "back and checks every field.",
            ], outputs: outputs.map(\.displayName), rows: rows)
    }

    /// Writes the results as a Markdown table, when `CONVERTER_REPORT_DIR` is set.
    private func writeReport(
        _ fileName: String, title: String, about: [String], outputs: [String], rows: [(String, [String])]
    ) throws {
        guard let folder = ProcessInfo.processInfo.environment["CONVERTER_REPORT_DIR"] else { return }
        var lines =
            ["# \(title)", "", "Generated by `make reports` from `SubtitleTableMatrixTests`."] + about + [
                "",
                "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                "",
                "✓ converts correctly · ✗ fails · – same format, not offered",
                "",
                "| From \\ To | " + outputs.joined(separator: " | ") + " |",
                "|---|" + String(repeating: "---|", count: outputs.count),
            ]
        for (input, marks) in rows {
            lines.append("| \(input) | " + marks.joined(separator: " | ") + " |")
        }
        let directory = URL(filePath: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(
            to: directory.appending(path: fileName), atomically: true, encoding: .utf8)
    }
}
