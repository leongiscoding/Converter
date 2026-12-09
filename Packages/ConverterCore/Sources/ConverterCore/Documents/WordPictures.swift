import AppKit

/// Puts pictures into Word (.docx) files, which Apple's Word writer leaves out.
///
/// Before Apple writes the file, each picture in the text is swapped for a placeholder word.
/// Afterwards, the file is opened (it's a zip of XML files) and each placeholder is swapped for
/// a Word picture: the image goes in `word/media`, a "relationship" names it, and the text gets a
/// `<w:drawing>` that points at it, at the picture's size.
enum WordPictures {
    struct Picture {
        let png: Data
        /// In points.
        let size: CGSize
    }

    /// A word that can't occur by chance, so it marks exactly where picture `number` goes.
    static func placeholder(_ number: Int) -> String { "ConverterPicture\(number)Here" }

    /// `text` with every picture replaced by its placeholder, and the pictures in order.
    static func takeOut(of text: NSAttributedString) -> (text: NSAttributedString, pictures: [Picture]) {
        var found: [(NSRange, Picture)] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment, let picture = picture(from: attachment) else { return }
            found.append((range, picture))
        }
        guard !found.isEmpty else { return (text, []) }

        let result = NSMutableAttributedString(attributedString: text)
        for (number, (range, _)) in found.enumerated().reversed() {
            var attributes = text.attributes(at: range.location, effectiveRange: nil)
            attributes[.attachment] = nil
            result.replaceCharacters(
                in: range, with: NSAttributedString(string: placeholder(number + 1), attributes: attributes))
        }
        return (result, found.map(\.1))
    }

    /// The `docx` file with each placeholder replaced by its picture. Placeholders that can't be
    /// found are left as they are.
    static func putBack(_ pictures: [Picture], into docx: Data) throws -> Data {
        let zip = try ZipReader(data: docx)
        guard var document = try zip.contents(of: "word/document.xml").map({ String(decoding: $0, as: UTF8.self) })
        else { return docx }
        var relations =
            try zip.contents(of: "word/_rels/document.xml.rels").map { String(decoding: $0, as: UTF8.self) }
            ?? #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"></Relationships>"#
        var types = try zip.contents(of: "[Content_Types].xml").map { String(decoding: $0, as: UTF8.self) } ?? ""

        var media: [(String, Data)] = []
        for (index, picture) in pictures.enumerated() {
            let number = index + 1
            let marker = placeholder(number)
            guard document.contains(marker) else { continue }
            let id = "rIdConverterPicture\(number)"
            let file = "media/converter-picture-\(number).png"
            // Close the text the placeholder sits in, add the picture, and open the text again.
            document = document.replacingOccurrences(
                of: marker,
                with:
                    "</w:t></w:r>\(drawing(id: id, number: number, size: picture.size))<w:r><w:t xml:space=\"preserve\">"
            )
            relations = relations.replacingOccurrences(
                of: "</Relationships>",
                with:
                    #"<Relationship Id="\#(id)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="\#(file)"/></Relationships>"#
            )
            media.append(("word/" + file, picture.png))
        }
        guard !media.isEmpty else { return docx }
        if !types.contains(#"Extension="png""#), let start = types.range(of: "<Types"),
            let end = types[start.upperBound...].firstIndex(of: ">")
        {
            types.insert(
                contentsOf: #"<Default Extension="png" ContentType="image/png"/>"#, at: types.index(after: end))
        }

        var writer = ZipWriter()
        var written: Set<String> = []
        for name in zip.names {
            let contents: Data? =
                switch name {
                case "word/document.xml": Data(document.utf8)
                case "word/_rels/document.xml.rels": Data(relations.utf8)
                case "[Content_Types].xml": Data(types.utf8)
                default: try zip.contents(of: name)
                }
            if let contents {
                writer.add(name, contents)
                written.insert(name)
            }
        }
        if !written.contains("word/_rels/document.xml.rels") {
            writer.add("word/_rels/document.xml.rels", Data(relations.utf8))
        }
        for (name, contents) in media {
            writer.add(name, contents)
        }
        return writer.data
    }

    /// A Word picture of `size` points, showing the image relationship `id`.
    private static func drawing(id: String, number: Int, size: CGSize) -> String {
        // Word measures pictures in EMUs: 12,700 to a point.
        let width = Int((size.width * 12_700).rounded())
        let height = Int((size.height * 12_700).rounded())
        let drawingID = 9000 + number
        return """
            <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">\
            <wp:extent cx="\(width)" cy="\(height)"/>\
            <wp:docPr id="\(drawingID)" name="Picture \(number)"/>\
            <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
            <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
            <pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">\
            <pic:nvPicPr><pic:cNvPr id="\(drawingID)" name="picture \(number).png"/><pic:cNvPicPr/></pic:nvPicPr>\
            <pic:blipFill><a:blip r:embed="\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(width)" cy="\(height)"/></a:xfrm>\
            <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
            </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
            """
    }

    /// The picture in `attachment` as PNG, with its size on the page.
    private static func picture(from attachment: NSTextAttachment) -> Picture? {
        let data =
            attachment.fileWrapper?.regularFileContents ?? attachment.contents ?? attachment.image?.tiffRepresentation
        guard let data, let bitmap = NSBitmapImageRep(data: data),
            let png = bitmap.representation(using: .png, properties: [:])
        else { return nil }
        let size = attachment.bounds.size.width > 0 ? attachment.bounds.size : bitmap.size
        guard size.width > 0, size.height > 0 else { return nil }
        return Picture(png: png, size: size)
    }
}
