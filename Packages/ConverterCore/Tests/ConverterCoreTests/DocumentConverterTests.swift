import AppKit
import Foundation
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct DocumentConverterTests {
    private let runner = JobRunner(registry: .standard)

    // MARK: - What's offered

    @Test func offersEveryWritableFormatExceptTheFilesOwnPlusPDF() {
        let notes = InputFile(url: URL(filePath: "/tmp/notes.rtf"), contentType: .rtf)
        let formats = DocumentConverter().outputFormats(for: notes)
        #expect(
            formats == [
                DocumentFormats.plainText, DocumentFormats.html, DocumentFormats.markdown, DocumentFormats.docx,
                DocumentFormats.odt, DocumentFormats.pdf,
            ])
    }

    @Test func offersEverythingForAnOldWordFileItCanOnlyRead() throws {
        let type = try #require(UTType(filenameExtension: "doc"))
        let formats = DocumentConverter().outputFormats(
            for: InputFile(url: URL(filePath: "/tmp/old.doc"), contentType: type))
        #expect(formats.count == DocumentKind.writable.count + 1)
    }

    @Test(arguments: [UTType.jpeg, .mpeg4Audio, .pdf, .zip])
    func offersNothingForFilesThatArentDocuments(type: UTType) {
        #expect(
            DocumentConverter().outputFormats(for: InputFile(url: URL(filePath: "/tmp/file"), contentType: type))
                .isEmpty)
    }

    // MARK: - Converting

    @Test func keepsBoldWhenConvertingRTFToWord() async throws {
        try await withTemporaryFolder { folder in
            let rtf = try DocumentFixtures.writeSample(named: "notes.rtf", in: folder)
            let result = try await runner.run(InputFile(url: rtf), to: DocumentFormats.docx)

            #expect(result.lastPathComponent == "notes.docx")
            let text = try await DocumentFixtures.read(result)
            #expect(DocumentFixtures.words(text.string) == DocumentFixtures.sampleWords)
            #expect(DocumentFixtures.isBold("world", in: text))
            #expect(!DocumentFixtures.isBold("Hello", in: text))
        }
    }

    @Test func writesPlainTextAsUTF8() async throws {
        try await withTemporaryFolder { folder in
            let docx = try DocumentFixtures.writeSample(named: "notes.docx", in: folder)
            let result = try await runner.run(InputFile(url: docx), to: DocumentFormats.plainText)
            let text = try #require(String(data: try Data(contentsOf: result), encoding: .utf8))
            #expect(DocumentFixtures.words(text) == DocumentFixtures.sampleWords)
        }
    }

    @Test func refusesADamagedWordFile() async throws {
        try await withTemporaryFolder { folder in
            let broken = try makeFile("broken.docx", in: folder, contents: "not really a Word file")
            let error = await #expect(throws: ConversionError.self) {
                try await runner.run(InputFile(url: broken), to: DocumentFormats.rtf)
            }
            guard case .unreadableFile = error else {
                Issue.record("Expected unreadableFile, got \(String(describing: error))")
                return
            }
            #expect(try fileNames(in: folder) == ["broken.docx"])
        }
    }

    // MARK: - PDF

    @Test(arguments: [(PaperSize.a4, 595.28, 841.89), (.letter, 612, 792)])
    func makesPDFPagesOfTheChosenPaperSize(paper: PaperSize, width: Double, height: Double) async throws {
        try await withTemporaryFolder { folder in
            let notes = try DocumentFixtures.writeSample(named: "notes.rtf", in: folder)
            let result = try await runner.run(
                InputFile(url: notes), to: DocumentFormats.pdf, options: ConversionOptions(paperSize: paper))

            let pdf = try #require(PDFDocument(url: result))
            #expect(pdf.pageCount == 1)
            let page = try #require(pdf.page(at: 0)).bounds(for: .mediaBox)
            #expect(abs(page.width - width) < 0.5 && abs(page.height - height) < 0.5)
            #expect(DocumentFixtures.words(pdf.string ?? "") == DocumentFixtures.sampleWords)
        }
    }

    @Test func spreadsLongDocumentsOverSeveralPagesInOrder() async throws {
        try await withTemporaryFolder { folder in
            let lines = (1...300).map { "Line number \($0) of a long document." }
            let long = try makeFile("long.txt", in: folder, contents: lines.joined(separator: "\n"))

            let result = try await runner.run(
                InputFile(url: long), to: DocumentFormats.pdf, options: ConversionOptions(paperSize: .a4))

            let pdf = try #require(PDFDocument(url: result))
            #expect(pdf.pageCount > 1)
            #expect(DocumentFixtures.words(pdf.string ?? "") == DocumentFixtures.words(lines.joined(separator: " ")))
        }
    }

    @Test func makesOneBlankPageForAnEmptyDocument() async throws {
        try await withTemporaryFolder { folder in
            let empty = try makeFile("empty.txt", in: folder, contents: "")
            let result = try await runner.run(InputFile(url: empty), to: DocumentFormats.pdf)
            #expect(PDFDocument(url: result)?.pageCount == 1)
        }
    }

    // MARK: - Text encodings

    @Test(arguments: [
        ("UTF-8", String.Encoding.utf8, false),
        ("UTF-8 with a mark", .utf8, true),
        ("UTF-16 little-endian", .utf16LittleEndian, true),
        ("UTF-16 big-endian", .utf16BigEndian, true),
    ])
    func readsUnicodeTextFiles(name: String, encoding: String.Encoding, withMark: Bool) throws {
        let text = "café 写字 ✓"
        var data = try #require(text.data(using: encoding))
        if withMark {
            let marks: [String.Encoding: [UInt8]] = [
                .utf8: [0xEF, 0xBB, 0xBF], .utf16LittleEndian: [0xFF, 0xFE], .utf16BigEndian: [0xFE, 0xFF],
            ]
            data = Data(try #require(marks[encoding])) + data
        }
        #expect(TextDecoder.decode(data) == text, "\(name)")
    }

    @Test(arguments: [
        ("Windows Latin 1", "Café crème brûlée", String.Encoding.windowsCP1252),
        ("Shift JIS", "日本語のテキストです", .shiftJIS),
    ])
    func readsOlderEncodings(name: String, text: String, encoding: String.Encoding) throws {
        let data = try #require(text.data(using: encoding))
        #expect(String(data: data, encoding: .utf8) == nil, "\(name) sample must not also be valid UTF-8")
        #expect(TextDecoder.decode(data) == text, "\(name)")
    }
}
