import AppKit
import Foundation
import PDFKit
import Testing

@testable import ConverterCore

/// Converts the sample document from every document format to every other, and PDFs to every
/// format they offer, and checks each result.
///
/// Run `make reports` to also write the results to docs/reports/document-matrix.md.
/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct DocumentMatrixTests {
    /// Input formats, by file extension. Plain text has no styling, so bold isn't checked for it.
    private static let inputs = ["txt", "md", "rtf", "html", "docx", "doc", "odt"]
    private static let styled: Set<String> = ["md", "rtf", "html", "docx", "odt"]

    @Test func convertsEveryDocumentFormatToEveryOther() async throws {
        let runner = JobRunner(registry: .standard)
        let outputs = DocumentKind.writable.compactMap(\.format) + [DocumentFormats.pdf]
        var rows: [(String, [String])] = []

        for input in Self.inputs {
            let marks = try await withTemporaryFolder { folder in
                let file = try DocumentFixtures.writeSample(named: "sample.\(input)", in: folder)
                let inputFile = try InputFile(url: file)
                let offered = runner.registry.outputFormats(for: inputFile)

                var marks: [String] = []
                for output in outputs {
                    if output.fileExtension == input {
                        marks.append("–")
                    } else if !offered.contains(output) {
                        Issue.record("\(input) → \(output.displayName) isn't offered")
                        marks.append("not offered")
                    } else {
                        let passed = await check(inputFile, to: output, keepsBold: Self.styled.contains(input), runner)
                        marks.append(passed ? "✓" : "✗")
                    }
                }
                return marks
            }
            rows.append((input.uppercased(), marks))
        }

        let pdfRow = try await convertPDF(with: runner)
        try writeReport(documentRows: rows, outputs: outputs.map(\.displayName), pdfRow: pdfRow)
    }

    /// Converts `input` to `output` and checks the words, and bold where both formats have styling.
    private func check(_ input: InputFile, to output: OutputFormat, keepsBold: Bool, _ runner: JobRunner) async -> Bool
    {
        let pair = "\(input.url.pathExtension.uppercased()) → \(output.displayName)"
        do {
            let result = try await runner.run(input, to: output)
            if output == DocumentFormats.pdf {
                let words = try DocumentFixtures.pdfWords(result)
                #expect(words == DocumentFixtures.sampleWords, "\(pair): \(words)")
                return words == DocumentFixtures.sampleWords
            }
            let text = try await DocumentFixtures.read(result)
            let words = DocumentFixtures.words(text.string)
            let checkBold = keepsBold && output != DocumentFormats.plainText
            let bold = !checkBold || DocumentFixtures.isBold("world", in: text)
            #expect(words == DocumentFixtures.sampleWords, "\(pair): \(words)")
            #expect(bold, "\(pair): lost bold")
            return words == DocumentFixtures.sampleWords && bold
        } catch {
            Issue.record("\(pair) failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Converts a two-page PDF to each format PDFs offer.
    private func convertPDF(with runner: JobRunner) async throws -> [(String, String)] {
        try await withTemporaryFolder { folder in
            let report = folder.appending(path: "report.pdf")
            try DocumentFixtures.writePDF(pages: ["First page", "Second page"], to: report)
            let input = try InputFile(url: report)

            var marks: [(String, String)] = []
            for output in runner.registry.outputFormats(for: input) {
                var passed = false
                do {
                    let result = try await runner.run(input, to: output)
                    if output == DocumentFormats.plainText {
                        let words = DocumentFixtures.words(try String(contentsOf: result, encoding: .utf8))
                        passed = words == "First page Second page"
                    } else if output.family == .document {
                        let words = DocumentFixtures.words(try await DocumentFixtures.read(result).string)
                        passed = words == "First page Second page"
                    } else {
                        let pages = try fileNames(in: result)
                        let ext = output.fileExtension
                        passed = pages == ["page 1.\(ext)", "page 2.\(ext)"]
                    }
                } catch {
                    Issue.record("PDF → \(output.displayName) failed: \(error.localizedDescription)")
                }
                #expect(passed, "PDF → \(output.displayName)")
                marks.append((output.displayName, passed ? "✓" : "✗"))
            }
            return marks
        }
    }

    /// Writes the results as Markdown tables, when `CONVERTER_REPORT_DIR` is set.
    private func writeReport(documentRows: [(String, [String])], outputs: [String], pdfRow: [(String, String)]) throws {
        guard let folder = ProcessInfo.processInfo.environment["CONVERTER_REPORT_DIR"] else { return }
        var lines = [
            "# Document and PDF conversion matrix",
            "",
            "Generated by `make reports` from `DocumentMatrixTests`. Each conversion turns a sample",
            "with two paragraphs, a bold word, accented letters and Chinese characters into the",
            "target format, then checks that every word arrives, and that the bold word is still bold",
            "where both formats can store bold.",
            "",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "",
            "✓ converts correctly · ✗ fails · – same format, not offered",
            "",
            "## Documents",
            "",
            "| From \\ To | " + outputs.joined(separator: " | ") + " |",
            "|---|" + String(repeating: "---|", count: outputs.count),
        ]
        for (input, marks) in documentRows {
            lines.append("| \(input) | " + marks.joined(separator: " | ") + " |")
        }
        lines += [
            "",
            "DOC (Word 97–2004) is read but not written.",
            "",
            "## PDF",
            "",
            "A two-page PDF. Text, Word, RTF and Markdown must hold both pages' words; images must",
            "be one file per page, in a folder.",
            "",
            "| From \\ To | " + pdfRow.map(\.0).joined(separator: " | ") + " |",
            "|---|" + String(repeating: "---|", count: pdfRow.count),
            "| PDF | " + pdfRow.map(\.1).joined(separator: " | ") + " |",
        ]
        let directory = URL(filePath: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(
            to: directory.appending(path: "document-matrix.md"), atomically: true, encoding: .utf8)
    }
}
