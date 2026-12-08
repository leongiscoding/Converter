import AppKit
import Foundation
import PDFKit
import Testing

@testable import ConverterCore

/// Word files carry layout details that Apple's reader drops: right tab stops, lines under
/// headings, list indents, font sizes, links and fonts that may not be installed. The reader puts
/// them back from the file's own XML.
@Suite(.timeLimit(.minutes(2)))
struct WordTouchUpTests {
    private let runner = JobRunner(registry: .standard)

    // MARK: - Zip

    @Test func readsTheCompressedZipThatAppKitWrites() async throws {
        try await withTemporaryFolder { folder in
            let file = try DocumentFixtures.writeSample(named: "sample.docx", in: folder)
            let zip = try ZipReader(data: Data(contentsOf: file))
            let xml = try #require(try zip.contents(of: "word/document.xml"))
            let document = try XMLDocument(data: xml)
            #expect(document.rootElement()?.stringValue?.contains("Hello") == true)
        }
    }

    @Test func readsStoredEntriesAndAnswersNilForMissingOnes() throws {
        let zip = try ZipReader(data: WordFixtures.zip(["a.txt": Data("first".utf8), "b/c.txt": Data("second".utf8)]))
        #expect(try zip.contents(of: "b/c.txt") == Data("second".utf8))
        #expect(try zip.contents(of: "a.txt") == Data("first".utf8))
        #expect(try zip.contents(of: "missing.txt") == nil)
    }

    @Test func refusesDataThatIsNotAZip() {
        #expect(throws: ZipError.self) { try ZipReader(data: Data("just some text, not a zip".utf8)) }
        #expect(throws: ZipError.self) { try ZipReader(data: Data()) }
    }

    // MARK: - Reading Word's layout

    @Test func readsTabsLinesIndentsSizesAndLinks() throws {
        let layout = try WordLayout.read(docx: WordFixtures.resume())
        #expect(!layout.hasComplexContent)
        #expect(layout.mainFont == WordFixtures.missingFont)

        let heading = layout.paragraphs[0]
        #expect(heading.bottomBorder == WordLayout.Border(width: 0.75, space: 1, color: "000000"))

        let role = layout.paragraphs[1]
        #expect(role.tabs.contains(WordLayout.Tab(alignment: .right, position: 495.3)))
        #expect(role.tabs.contains(WordLayout.Tab(alignment: .left, position: 100)))
        // No size of its own and none in the styles: Word's default, 10 points.
        #expect(role.runs.allSatisfy { $0.size == 10 })

        // The list level's indent: text at 36 points, the bullet 18 points before it.
        #expect(layout.paragraphs[2].indent == WordLayout.Indent(left: 36, firstLine: -18))
        #expect(layout.paragraphs[4].runs.map(\.size) == [10, 14])

        #expect(layout.links == [WordLayout.Link(text: "example.com/page", url: WordFixtures.linkURL)])
    }

    @Test func notesTablesAsComplexContent() throws {
        #expect(try WordLayout.read(docx: WordFixtures.resume(withTable: true)).hasComplexContent)
    }

    // MARK: - Putting it back

    @Test func putsTheLayoutBackOnTheText() async throws {
        try await withTemporaryFolder { folder in
            let file = folder.appending(path: "resume.docx")
            try WordFixtures.resume().write(to: file)
            let text = try await DocumentFixtures.read(file)
            let string = text.string as NSString

            func attribute<T>(_ key: NSAttributedString.Key, at word: String, as type: T.Type) -> T? {
                let range = string.range(of: word)
                guard range.location != NSNotFound else { return nil }
                return text.attribute(key, at: range.location, effectiveRange: nil) as? T
            }

            #expect(attribute(.paragraphBottomBorder, at: "Experience", as: ParagraphBorder.self)?.width == 0.75)
            #expect(attribute(.paragraphBottomBorder, at: "Engineer", as: ParagraphBorder.self) == nil)

            let role = try #require(attribute(.paragraphStyle, at: "Engineer", as: NSParagraphStyle.self))
            #expect(role.tabStops.contains { $0.alignment == .right && abs($0.location - 495.3) < 0.1 })

            let item = try #require(attribute(.paragraphStyle, at: "Shipped", as: NSParagraphStyle.self))
            #expect(item.headIndent == 36)

            #expect(attribute(.link, at: "example.com/page", as: URL.self) == WordFixtures.linkURL)

            // The missing narrow font becomes Helvetica Neue at 90% of Word's size, with lines as
            // tall as the missing font's would be.
            let body = try #require(attribute(.font, at: "Engineer", as: NSFont.self))
            #expect(body.familyName == "Helvetica Neue")
            #expect(abs(body.pointSize - 9) < 0.01)
            #expect(abs(try #require(attribute(.font, at: "Big", as: NSFont.self)).pointSize - 12.6) < 0.01)
            #expect(role.minimumLineHeight >= 12.2 - 0.01)
        }
    }

    @Test func rightAlignedTextEndsAtItsTabStopInThePDF() async throws {
        try await withTemporaryFolder { folder in
            let file = folder.appending(path: "resume.docx")
            try WordFixtures.resume().write(to: file)
            let result = try await runner.run(
                InputFile(url: file), to: DocumentFormats.pdf, options: ConversionOptions(paperSize: .automatic))

            let page = try #require(PDFDocument(url: result)?.page(at: 0))
            let pageText = try #require(page.string) as NSString
            let present = pageText.range(of: "Present")
            #expect(present.location != NSNotFound)
            let bounds = try #require(page.selection(for: present)).bounds(for: page)
            // Left margin 50 points, tab stop 495.3 points in: the date ends at 545.3.
            #expect(abs(bounds.maxX - 545.3) < 3, "date ends at \(bounds.maxX)")
            // On the same line as the role, not wrapped below it.
            let role = try #require(page.selection(for: pageText.range(of: "Engineer"))).bounds(for: page)
            #expect(abs(role.midY - bounds.midY) < 2)

            #expect(page.annotations.contains { $0.url == WordFixtures.linkURL })
        }
    }

    @Test func leavesParagraphsAloneWhenTheyDoNotLineUp() async throws {
        try await withTemporaryFolder { folder in
            let file = folder.appending(path: "table.docx")
            try WordFixtures.resume(withTable: true).write(to: file)
            let text = try await DocumentFixtures.read(file)
            let heading = (text.string as NSString).range(of: "Experience")
            #expect(text.attribute(.paragraphBottomBorder, at: heading.location, effectiveRange: nil) == nil)
            // Links don't depend on paragraphs lining up.
            let link = (text.string as NSString).range(of: "example.com/page")
            #expect(text.attribute(.link, at: link.location, effectiveRange: nil) as? URL == WordFixtures.linkURL)
        }
    }

    // MARK: - Stand-in fonts

    @Test func picksAStandInOnlyForMissingFonts() throws {
        #expect(WordTouchUp.standIn(for: "Helvetica") == nil)
        let narrow = try #require(WordTouchUp.standIn(for: WordFixtures.missingFont))
        #expect(narrow.family == "Helvetica Neue" && narrow.scale == 0.9 && narrow.lineHeight == 1.22)
        #expect(try #require(WordTouchUp.standIn(for: "Cambria Converter Test")).family == "Times New Roman")
        #expect(try #require(WordTouchUp.standIn(for: "Unknown Converter Sans")).family == "Helvetica Neue")
    }
}

/// Word files made in code: the XML parts zipped up, as Word would.
enum WordFixtures {
    /// A narrow sans-serif font no Mac has, so it is always missing.
    static let missingFont = "Calibri Converter Test"
    static let linkURL = URL(string: "https://example.com/page") ?? URL(filePath: "/")

    /// A small résumé-like document on A4 with 50-point side margins:
    /// a heading with a line under it, a role with its dates at a right tab stop (its first tab
    /// goes to a left stop, the second to the right one), a list item,
    /// a link and a larger word.
    static func resume(withTable: Bool = false) throws -> Data {
        let table =
            withTable
            ? "<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl>" : ""
        let body = """
            <w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" w:color="000000"/></w:pBdr></w:pPr>\
            <w:r><w:t>Experience</w:t></w:r></w:p>\
            <w:p><w:pPr><w:tabs><w:tab w:val="left" w:pos="2000"/>\
            <w:tab w:val="right" w:pos="9906"/></w:tabs></w:pPr>\
            <w:r><w:t>Engineer</w:t></w:r><w:r><w:tab/><w:tab/><w:t xml:space="preserve">Jan 2024 – Present</w:t></w:r></w:p>\
            <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>\
            <w:r><w:t>Shipped the first release</w:t></w:r></w:p>\
            \(table)\
            <w:p><w:hyperlink r:id="rId9"><w:r><w:t>example.com/page</w:t></w:r></w:hyperlink></w:p>\
            <w:p><w:r><w:t xml:space="preserve">Small </w:t></w:r><w:r><w:rPr><w:sz w:val="28"/></w:rPr><w:t>Big</w:t></w:r></w:p>\
            <w:sectPr><w:pgSz w:w="11906" w:h="16838"/>\
            <w:pgMar w:top="720" w:right="1000" w:bottom="720" w:left="1000" w:header="0" w:footer="0" w:gutter="0"/>\
            </w:sectPr>
            """
        let namespaces = """
            xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
            """
        let parts: [String: String] = [
            "[Content_Types].xml": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
            <Default Extension="xml" ContentType="application/xml"/>\
            <Override PartName="/word/document.xml" \
            ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
            <Override PartName="/word/styles.xml" \
            ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
            <Override PartName="/word/numbering.xml" \
            ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>\
            </Types>
            """,
            "_rels/.rels": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" \
            Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
            Target="word/document.xml"/></Relationships>
            """,
            "word/_rels/document.xml.rels": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" \
            Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
            <Relationship Id="rId2" \
            Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>\
            <Relationship Id="rId9" \
            Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" \
            Target="\(linkURL.absoluteString)" TargetMode="External"/></Relationships>
            """,
            "word/styles.xml": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:styles \(namespaces)><w:docDefaults><w:rPrDefault><w:rPr>\
            <w:rFonts w:ascii="\(missingFont)" w:hAnsi="\(missingFont)"/></w:rPr></w:rPrDefault></w:docDefaults>\
            <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style></w:styles>
            """,
            "word/numbering.xml": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:numbering \(namespaces)><w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0">\
            <w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/>\
            <w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>\
            <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
            """,
            "word/document.xml": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document \(namespaces)><w:body>\(body)</w:body></w:document>
            """,
        ]
        return zip(parts.mapValues { Data($0.utf8) })
    }

    /// A zip archive of `files`, stored without compression.
    static func zip(_ files: [String: Data]) -> Data {
        var archive = Data()
        var directory = Data()
        for (name, contents) in files.sorted(by: { $0.key < $1.key }) {
            let offset = UInt32(archive.count)
            let nameBytes = Data(name.utf8)
            let crc = crc32(contents)
            // Local file header.
            archive.append(le32(0x0403_4b50))
            archive.append(le16(20) + le16(0) + le16(0) + le16(0) + le16(0))
            archive.append(le32(crc) + le32(UInt32(contents.count)) + le32(UInt32(contents.count)))
            archive.append(le16(UInt16(nameBytes.count)) + le16(0))
            archive.append(nameBytes)
            archive.append(contents)
            // Its central directory entry.
            directory.append(le32(0x0201_4b50))
            directory.append(le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0))
            directory.append(le32(crc) + le32(UInt32(contents.count)) + le32(UInt32(contents.count)))
            directory.append(le16(UInt16(nameBytes.count)) + le16(0) + le16(0) + le16(0) + le16(0))
            directory.append(le32(0) + le32(offset))
            directory.append(nameBytes)
        }
        let directoryOffset = UInt32(archive.count)
        archive.append(directory)
        // End of central directory.
        archive.append(le32(0x0605_4b50) + le16(0) + le16(0))
        archive.append(le16(UInt16(files.count)) + le16(UInt16(files.count)))
        archive.append(le32(UInt32(directory.count)) + le32(directoryOffset) + le16(0))
        return archive
    }

    private static func le16(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func le32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xEDB8_8320 : 0)
            }
        }
        return ~crc
    }
}
