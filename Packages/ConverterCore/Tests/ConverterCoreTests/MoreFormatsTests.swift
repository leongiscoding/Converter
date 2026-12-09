import AppKit
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing

@testable import ConverterCore

/// Markdown, icons, Ogg (Opus) and PDF to Word: the Phase 8 additions to existing families.
@Suite(.timeLimit(.minutes(2)))
struct MoreFormatsTests {
    private let runner = JobRunner(registry: .standard)

    // MARK: - Markdown

    static let markdown = """
        # Trip notes

        Some **bold**, some *italic*, some `code` and a [link](https://example.com/trip).

        - First stop
        - Second stop
          - A detour

        1. Pack
        2. Go

        ```
        let answer = 42
        ```

        """

    @Test func readsMarkdownIntoStyledText() async throws {
        try await withTemporaryFolder { folder in
            let file = try makeFile("notes.md", in: folder, contents: Self.markdown)
            // RTF, because Apple's Word writer doesn't save links.
            let rtf = try await runner.run(InputFile(url: file), to: DocumentFormats.rtf)
            let text = try await DocumentFixtures.read(rtf)
            let string = text.string as NSString

            func font(at word: String) -> NSFont? {
                text.attribute(.font, at: string.range(of: word).location, effectiveRange: nil) as? NSFont
            }
            #expect(try #require(font(at: "Trip")).pointSize > 20)
            #expect(DocumentFixtures.isBold("bold", in: text))
            #expect(font(at: "italic")?.fontDescriptor.symbolicTraits.contains(.italic) == true)
            #expect(font(at: "answer")?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true)
            let link = text.attribute(.link, at: string.range(of: "link").location, effectiveRange: nil)
            // Apple's readers may give links back as text rather than as addresses.
            let address = (link as? URL)?.absoluteString ?? (link as? String)
            #expect(address == "https://example.com/trip")
            #expect(text.string.contains("•\tFirst stop"))
            #expect(text.string.contains("2.\tGo"))
            // Every block on its own line, in order.
            let lines = text.string.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            #expect(lines.first == "Trip notes")
            #expect(lines.last == "let answer = 42")
        }
    }

    @Test func writesMarkdownFromStyledText() {
        let body = NSFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
        let text = NSMutableAttributedString()
        func add(_ string: String, _ attributes: [NSAttributedString.Key: Any] = [:]) {
            text.append(NSAttributedString(string: string, attributes: [.font: body].merging(attributes) { $1 }))
        }
        add("Trip notes\n", [.font: NSFont.boldSystemFont(ofSize: 24)])
        add("Some ")
        add("bold", [.font: NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)])
        add(" and ")
        add("italic", [.font: NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)])
        add(" words, a ")
        add("link", [.link: URL(string: "https://example.com") as Any])
        add(", and a 2*3 star.\n")
        let list = NSMutableParagraphStyle()
        list.textLists = [NSTextList(markerFormat: .disc, options: 0)]
        add("\t•\tFirst stop\n", [.paragraphStyle: list])
        add("\t•\tSecond stop\n", [.paragraphStyle: list])
        add("let answer = 42\n", [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)])

        #expect(
            Markdown.write(text) == """
                # Trip notes

                Some **bold** and *italic* words, a [link](https://example.com), and a 2\\*3 star.

                - First stop
                - Second stop

                ```
                let answer = 42
                ```

                """)
    }

    @Test func markdownSurvivesARoundTrip() async throws {
        try await withTemporaryFolder { folder in
            let file = try makeFile("notes.md", in: folder, contents: Self.markdown)
            let rtf = try await runner.run(InputFile(url: file), to: DocumentFormats.rtf)
            let back = try await runner.run(InputFile(url: rtf), to: DocumentFormats.markdown)
            let markdown = try String(contentsOf: back, encoding: .utf8)
            for expected in [
                "# Trip notes", "**bold**", "*italic*", "`code`", "[link](https://example.com/trip)", "- First stop",
                "  - A detour", "2. Go", "```\nlet answer = 42\n```",
            ] {
                #expect(markdown.contains(expected), "missing \(expected) in:\n\(markdown)")
            }
        }
    }

    // MARK: - Icons

    @Test func makesAWindowsIconOfEverySizeUpToTheImages() async throws {
        try await withTemporaryFolder { folder in
            let png = folder.appending(path: "logo.png")
            try ImageFixtures.write(
                [try ImageFixtures.pattern(width: 400, height: 200)], as: .png, to: png)
            let icon = try await runner.run(InputFile(url: png), to: ImageFormats.ico)
            let source = try #require(CGImageSourceCreateWithURL(icon as CFURL, nil))
            let sizes = (0..<CGImageSourceGetCount(source)).compactMap {
                CGImageSourceCreateImageAtIndex(source, $0, nil).map { [$0.width, $0.height] }
            }
            #expect(Set(sizes) == [[16, 16], [32, 32], [48, 48], [256, 256]])
            // The 2:1 picture sits in the middle, with see-through bands above and below.
            let largest = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let above = try #require(largest.cropping(to: CGRect(x: 0, y: 0, width: 256, height: 64)))
            #expect(try ImageFixtures.colors(of: above).values.allSatisfy { $0.alpha == 0 })
            let band = try #require(largest.cropping(to: CGRect(x: 0, y: 64, width: 256, height: 128)))
            #expect(ImageFixtures.matches(try ImageFixtures.colors(of: band), ImageFixtures.expected()))
        }
    }

    @Test func aSmallImageMakesOnlyTheSmallestMacIcon() async throws {
        try await withTemporaryFolder { folder in
            let png = folder.appending(path: "tiny.png")
            try ImageFixtures.write([try ImageFixtures.pattern(width: 20, height: 20)], as: .png, to: png)
            let icon = try await runner.run(InputFile(url: png), to: ImageFormats.icns)
            let source = try #require(CGImageSourceCreateWithURL(icon as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 1)
            #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 16)

            // And an icon converts back to an ordinary image.
            let back = try await runner.run(InputFile(url: icon), to: ImageFormats.png)
            #expect(try ImageFixtures.open(back).image.width == 16)
        }
    }

    // MARK: - Ogg (Opus)

    @Test func writesAStandardOggOpusFile() async throws {
        try await withTemporaryFolder { folder in
            let wav = folder.appending(path: "tone.wav")
            try AudioFixtures.writeTone(to: wav)
            let opus = try await runner.run(InputFile(url: wav), to: AudioFormats.oggOpus)
            #expect(opus.pathExtension == "opus")
            let data = try Data(contentsOf: opus)
            #expect(data.prefix(4) == Data("OggS".utf8))
            #expect(data.range(of: Data("OpusHead".utf8)) != nil)
            #expect(data.range(of: Data("OpusTags".utf8)) != nil)
            let measured = try AudioFixtures.measure(opus)
            #expect(measured.isTone() && measured.sampleRate == 48_000 && measured.channels == 2, "\(measured)")
        }
    }

    @Test func lowerOpusBitRatesMakeSmallerFiles() async throws {
        try await withTemporaryFolder { folder in
            let wav = folder.appending(path: "tone.wav")
            try AudioFixtures.writeTone(to: wav, seconds: 3)
            var sizes: [Int] = []
            for bitRate in [64_000, 256_000] {
                var options = ConversionOptions()
                options.audioBitRate = bitRate
                let result = try await runner.run(InputFile(url: wav), to: AudioFormats.oggOpus, options: options)
                sizes.append(try Data(contentsOf: result).count)
            }
            #expect(sizes[0] < sizes[1], "\(sizes)")
        }
    }

    @Test(arguments: [
        ([UInt8(0xFC)], 960),  // CELT, 20 ms, one frame.
        ([0xF0], 480),  // CELT, 10 ms.
        ([0x18], 2880),  // SILK, 60 ms.
        ([0xFD], 1920),  // Two 20 ms frames.
        ([0xFF, 0x03], 2880),  // Three 20 ms frames, counted in the second byte.
    ])
    func countsTheSamplesInAnOpusPacket(bytes: [UInt8], samples: Int) {
        #expect(OggOpusWriter.samples(in: Data(bytes)) == samples)
    }

    // MARK: - PDF to Word, RTF and Markdown

    @Test func joinsAPDFsLinesBackIntoParagraphs() async throws {
        try await withTemporaryFolder { folder in
            let pdf = folder.appending(path: "letter.pdf")
            try writeParagraphPDF(to: pdf)
            let docx = try await runner.run(InputFile(url: pdf), to: DocumentFormats.docx)
            let text = try await DocumentFixtures.read(docx)
            let paragraphs = text.string.split(separator: "\n").map(String.init)
            #expect(paragraphs.count == 3, "\(paragraphs)")
            #expect(paragraphs.first == "A Heading")
            #expect(paragraphs.dropFirst().first?.hasPrefix("This is a long paragraph") == true)
            #expect(paragraphs.dropFirst().first?.hasSuffix("until it is done.") == true)
            #expect(paragraphs.last == "Second paragraph, short.")
            #expect(DocumentFixtures.isBold("bold", in: text))
        }
    }

    @Test(arguments: [DocumentFormats.docx, DocumentFormats.rtf, DocumentFormats.markdown])
    func explainsThatAScanHasNoWords(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let pdf = folder.appending(path: "scan.pdf")
            try DocumentFixtures.writePDF(pages: [""], to: pdf)
            await #expect(throws: ConversionError.self) { try await runner.run(InputFile(url: pdf), to: format) }
            #expect(try fileNames(in: folder) == ["scan.pdf"])
        }
    }

    // MARK: - Pictures in PDFs, such as signatures

    @Test func keepsASignatureDrawnInThePDFAsAPictureInWord() async throws {
        try await withTemporaryFolder { folder in
            let pdf = folder.appending(path: "letter.pdf")
            try writeSignedLetter(to: pdf)
            let docx = try await runner.run(InputFile(url: pdf), to: DocumentFormats.docx)

            let zip = try ZipReader(data: Data(contentsOf: docx))
            let media = zip.names.filter { $0.hasPrefix("word/media/") }
            #expect(media.count == 1, "\(zip.names)")
            let xml = String(decoding: try #require(try zip.contents(of: "word/document.xml")), as: UTF8.self)
            #expect(!xml.contains(WordPictures.placeholder(1)))
            #expect(try XMLDocument(xmlString: xml).rootElement() != nil)
            // Between the closing and the name, where it was on the page.
            let closing = try #require(xml.range(of: "Yours sincerely"))
            let drawing = try #require(xml.range(of: "<w:drawing>"))
            let name = try #require(xml.range(of: "Alex Example"))
            #expect(closing.upperBound < drawing.lowerBound && drawing.upperBound < name.lowerBound)
            // About the size of the drawing on the page, in Word's units (12,700 to a point).
            let extent = try #require(xml.range(of: #"cx="(\d+)" cy="(\d+)""#, options: .regularExpression))
            let numbers = xml[extent].split(separator: "\"").compactMap { Int($0) }
            #expect(numbers.count == 2)
            let size = numbers.map { Double($0) / 12_700 }
            #expect((110...150).contains(size[0]) && (45...90).contains(size[1]), "\(size)")
        }
    }

    @Test func leavesStraightLinesAndTextOutOfThePictures() throws {
        try withTemporaryFolderSync { folder in
            let pdf = folder.appending(path: "letter.pdf")
            try writeSignedLetter(to: pdf, withRules: true)
            let page = try #require(PDFDocument(url: pdf)?.page(at: 0))
            let lines = page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? []
            let pictures = PDFPictures.pictures(on: page, textRects: lines.map { $0.bounds(for: page) })
            #expect(pictures.count == 1)
            let rect = try #require(pictures.first?.rect)
            #expect(rect.minX > 70 && rect.maxX < 220 && rect.minY > 530 && rect.maxY < 660, "\(rect)")
        }
    }

    @Test func aPDFWithOnlyADrawingStillHasNoWordsToEdit() async throws {
        try await withTemporaryFolder { folder in
            let pdf = folder.appending(path: "drawing.pdf")
            try writeSignedLetter(to: pdf, withText: false)
            await #expect(throws: ConversionError.self) {
                try await runner.run(InputFile(url: pdf), to: DocumentFormats.docx)
            }
        }
    }

    @Test func markdownLeavesPicturesOut() async throws {
        try await withTemporaryFolder { folder in
            let pdf = folder.appending(path: "letter.pdf")
            try writeSignedLetter(to: pdf)
            let markdown = try String(
                contentsOf: try await runner.run(InputFile(url: pdf), to: DocumentFormats.markdown), encoding: .utf8)
            #expect(!markdown.contains("\u{FFFC}"))
            #expect(markdown.contains("Yours sincerely") && markdown.contains("Alex Example"))
        }
    }

    @Test func wordFilesKeepPicturesFromAnyDocument() throws {
        try withTemporaryFolderSync { folder in
            let image = try ImageFixtures.pattern(width: 80, height: 40)
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            let file = FileWrapper(regularFileWithContents: png)
            file.preferredFilename = "pattern.png"
            let attachment = NSTextAttachment(fileWrapper: file)
            attachment.bounds = CGRect(x: 0, y: 0, width: 40, height: 20)
            let text = NSMutableAttributedString(string: "Before ")
            text.append(NSAttributedString(attachment: attachment))
            text.append(NSAttributedString(string: " after\n"))

            let url = folder.appending(path: "picture.docx")
            let kind = try #require(DocumentKind.writing(DocumentFormats.docx))
            try DocumentWriter.write(text, as: kind, to: url)
            let zip = try ZipReader(data: Data(contentsOf: url))
            // The picture is saved again as PNG, so compare what it shows, not its bytes.
            let media = try #require(try zip.contents(of: "word/media/converter-picture-1.png"))
            let saved = try #require(NSBitmapImageRep(data: media))
            #expect(saved.pixelsWide == 80 && saved.pixelsHigh == 40)
            let types = String(decoding: try #require(try zip.contents(of: "[Content_Types].xml")), as: UTF8.self)
            #expect(types.contains(#"Extension="png""#))
            let relations = String(
                decoding: try #require(try zip.contents(of: "word/_rels/document.xml.rels")), as: UTF8.self)
            #expect(relations.contains("media/converter-picture-1.png"))
            let xml = String(decoding: try #require(try zip.contents(of: "word/document.xml")), as: UTF8.self)
            #expect(xml.contains(#"<wp:extent cx="508000" cy="254000"/>"#))
            // The words around the picture stay where they were.
            let words = try NSAttributedString(
                data: Data(contentsOf: url), options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                documentAttributes: nil)
            #expect(DocumentFixtures.words(words.string) == "Before after")
        }
    }

    @Test func zipWriterMakesArchivesTheReaderOpens() throws {
        var writer = ZipWriter()
        writer.add("[Content_Types].xml", Data("<Types/>".utf8))
        writer.add("word/media/a.png", Data([0, 1, 2, 255]))
        let zip = try ZipReader(data: writer.data)
        #expect(zip.names == ["[Content_Types].xml", "word/media/a.png"])
        #expect(try zip.contents(of: "word/media/a.png") == Data([0, 1, 2, 255]))
        // The standard check value for CRC-32.
        #expect(ZipWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    /// A short letter on a Letter-size page: three lines, a signature drawn with curves (as
    /// Preview flattens one) about 125 × 60 points, and a name under it. With `withRules`, also
    /// a line under the first line and a table border, which aren't pictures.
    private func writeSignedLetter(to url: URL, withText: Bool = true, withRules: Bool = false) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let font = try #require(NSFont(name: "Helvetica", size: 12))
        if withText {
            for (index, line) in ["Dear Sam,", "Thank you for everything.", "Yours sincerely,"].enumerated() {
                NSAttributedString(string: line, attributes: [.font: font])
                    .draw(at: CGPoint(x: 72, y: 700 - CGFloat(index) * 40))
            }
            NSAttributedString(string: "Alex Example", attributes: [.font: font]).draw(at: CGPoint(x: 72, y: 520))
        }
        context.setStrokeColor(red: 0.05, green: 0.1, blue: 0.5, alpha: 1)
        context.setLineWidth(1.6)
        context.move(to: CGPoint(x: 80, y: 560))
        context.addCurve(
            to: CGPoint(x: 140, y: 600), control1: CGPoint(x: 90, y: 640), control2: CGPoint(x: 120, y: 520))
        context.addCurve(
            to: CGPoint(x: 200, y: 575), control1: CGPoint(x: 160, y: 650), control2: CGPoint(x: 180, y: 540))
        context.strokePath()
        if withRules {
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setLineWidth(1)
            context.strokeLineSegments(between: [CGPoint(x: 72, y: 694), CGPoint(x: 540, y: 694)])
            context.stroke(CGRect(x: 300, y: 200, width: 240, height: 200))
        }
        NSGraphicsContext.current = nil
        context.endPDFPage()
        context.closePDF()
    }

    private func withTemporaryFolderSync(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "MoreFormatsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    /// A heading, a paragraph long enough to wrap over several lines with one bold word, and a
    /// short paragraph, set in a narrow column.
    private func writeParagraphPDF(to url: URL) throws {
        let body = try #require(NSFont(name: "Helvetica", size: 12))
        let text = NSMutableAttributedString(
            string: "A Heading\n", attributes: [.font: try #require(NSFont(name: "Helvetica-Bold", size: 20))])
        text.append(
            NSAttributedString(
                string: "This is a long paragraph that should wrap across several lines on the page, with a bold "
                    + "word here and some more words to make it wrap again and again until it is done.\n"
                    + "Second paragraph, short.",
                attributes: [.font: body]))
        let bold = (text.string as NSString).range(of: "bold")
        text.addAttribute(.font, value: try #require(NSFont(name: "Helvetica-Bold", size: 12)), range: bold)
        let spaced = NSMutableParagraphStyle()
        spaced.paragraphSpacing = 10
        text.addAttribute(.paragraphStyle, value: spaced, range: NSRange(location: 0, length: text.length))

        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(
            setter, CFRange(location: 0, length: 0),
            CGPath(rect: CGRect(x: 20, y: 20, width: 260, height: 360), transform: nil),
            nil)
        CTFrameDraw(frame, context)
        context.endPDFPage()
        context.closePDF()
    }
}
