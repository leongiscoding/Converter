import AppKit
import Foundation
import PDFKit
import Testing

@testable import ConverterCore

/// Word and RTF files carry their own paper size and margins; PDFs made from them follow them.
@Suite(.timeLimit(.minutes(2)))
struct PageSetupTests {
    private let runner = JobRunner(registry: .standard)

    /// A small page, as someone might set up in Word: 420 × 595 points (A5), uneven margins.
    private static let a5 = PageSetup(
        paper: CGSize(width: 420, height: 595), top: 50, left: 30, bottom: 60, right: 40)

    /// Where the first letter of the PDF's text sits, measured from the page's top-left corner.
    private func firstLetterPosition(in url: URL) throws -> CGPoint {
        let pdf = try #require(PDFDocument(url: url))
        let page = try #require(pdf.page(at: 0))
        let letter = try #require(page.selection(for: NSRange(location: 0, length: 1))).bounds(for: page)
        let height = page.bounds(for: .mediaBox).height
        return CGPoint(x: letter.minX, y: height - letter.maxY)
    }

    @Test(arguments: ["docx", "rtf"])
    func followsTheDocumentsOwnPageAndMargins(fileExtension: String) async throws {
        try await withTemporaryFolder { folder in
            let file = try DocumentFixtures.writeSample(named: "report.\(fileExtension)", in: folder, page: Self.a5)
            let result = try await runner.run(
                InputFile(url: file), to: DocumentFormats.pdf, options: ConversionOptions(paperSize: .automatic))

            let pdf = try #require(PDFDocument(url: result))
            #expect(try #require(pdf.page(at: 0)).bounds(for: .mediaBox).size == CGSize(width: 420, height: 595))
            let letter = try firstLetterPosition(in: result)
            #expect(abs(letter.x - 30) < 2, "left margin: \(letter.x)")
            #expect(letter.y > 48 && letter.y < 60, "top margin: \(letter.y)")
        }
    }

    @Test func aChosenPaperSizeWinsButKeepsTheMargins() async throws {
        try await withTemporaryFolder { folder in
            let file = try DocumentFixtures.writeSample(named: "report.docx", in: folder, page: Self.a5)
            let result = try await runner.run(
                InputFile(url: file), to: DocumentFormats.pdf, options: ConversionOptions(paperSize: .a4))

            let page = try #require(PDFDocument(url: result)?.page(at: 0)).bounds(for: .mediaBox)
            #expect(abs(page.width - 595.28) < 0.5 && abs(page.height - 841.89) < 0.5)
            #expect(abs(try firstLetterPosition(in: result).x - 30) < 2)
        }
    }

    @Test func usesTheSettingForADocumentWithoutPageSettings() async throws {
        try await withTemporaryFolder { folder in
            let file = try DocumentFixtures.writeSample(named: "plain.docx", in: folder)
            let result = try await runner.run(
                InputFile(url: file), to: DocumentFormats.pdf, options: ConversionOptions(paperSize: .a4))

            let page = try #require(PDFDocument(url: result)?.page(at: 0)).bounds(for: .mediaBox)
            #expect(abs(page.width - 595.28) < 0.5)
            #expect(abs(try firstLetterPosition(in: result).x - PageSetup.defaultMargin) < 2)
        }
    }

    @Test func carriesThePageOverToWordAndRTF() async throws {
        try await withTemporaryFolder { folder in
            let file = try DocumentFixtures.writeSample(named: "report.docx", in: folder, page: Self.a5)
            let rtf = try await runner.run(InputFile(url: file), to: DocumentFormats.rtf)

            var attributes: NSDictionary?
            _ = try NSAttributedString(url: rtf, options: [:], documentAttributes: &attributes)
            let page = PageSetup(
                documentAttributes: attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:])
            #expect(page == Self.a5)
        }
    }

    // MARK: - The rules

    @Test func treatsTheTextSystemsDefaultAsNoSettings() {
        let attributes: [NSAttributedString.DocumentAttributeKey: Any] = [
            .paperSize: NSValue(size: CGSize(width: 612, height: 792)),
            .topMargin: 72, .leftMargin: 90, .bottomMargin: 72, .rightMargin: 90,
        ]
        #expect(PageSetup(documentAttributes: attributes) == nil)
    }

    @Test func ignoresPagesThatMakeNoSense() {
        let tooWide: [NSAttributedString.DocumentAttributeKey: Any] = [
            .paperSize: NSValue(size: CGSize(width: 400, height: 600)),
            .leftMargin: 190, .rightMargin: 190, .topMargin: 50, .bottomMargin: 50,
        ]
        #expect(PageSetup(documentAttributes: tooWide) == nil)
        #expect(PageSetup(documentAttributes: [:]) == nil)
    }

    @Test func automaticFollowsTheDocumentAndAChoiceForcesThePaper() {
        #expect(PageSetup.layout(document: Self.a5, setting: .automatic) == Self.a5)
        let forced = PageSetup.layout(document: Self.a5, setting: .letter)
        #expect(forced.paper == CGSize(width: 612, height: 792))
        #expect(forced.left == 30 && forced.top == 50)
        #expect(PageSetup.layout(document: nil, setting: .a4) == PageSetup(paper: PaperSize.a4.size, margin: 72))
    }
}
