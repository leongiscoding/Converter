import AppKit
import ConverterCore
import Foundation
import PDFKit
import Testing

/// Inside an app, Apple's text system reads list items without their bullets, keeping them only
/// as list settings. The PDF writer draws only the text, so the reader must ask for the bullets
/// to be kept in the text. Only a test inside the app shows this: other processes, such as the
/// engine's tests, get the bullets anyway.
@Suite(.timeLimit(.minutes(1)))
struct DocumentListTests {
    /// Writes an RTF file with two bullet points, the way TextEdit writes them.
    private func writeList(in folder: URL) throws -> URL {
        let style = NSMutableParagraphStyle()
        style.textLists = [NSTextList(markerFormat: .disc, options: 0)]
        let text = NSAttributedString(
            string: "\t•\tFirst item\n\t•\tSecond item\n",
            attributes: [.paragraphStyle: style, .font: NSFont.systemFont(ofSize: 12)])
        let url = folder.appending(path: "list.rtf")
        try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        .write(to: url)
        return url
    }

    @Test func keepsBulletsInPDFs() async throws {
        try await withTemporaryFolder { folder in
            let file = try writeList(in: folder)
            let result = try await JobRunner(registry: .standard).run(InputFile(url: file), to: DocumentFormats.pdf)

            let text = try #require(PDFDocument(url: result)?.page(at: 0)?.string)
            #expect(text.contains("First item") && text.contains("Second item"))
            #expect(text.components(separatedBy: "•").count - 1 == 2)
        }
    }
}
