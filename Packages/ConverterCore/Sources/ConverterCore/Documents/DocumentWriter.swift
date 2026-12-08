import AppKit

/// Writes styled text to document files and to paged PDFs.
enum DocumentWriter {
    /// Writes `text` as `kind` at `url`. A document's own `page` settings are carried over to
    /// formats that keep them (Word and RTF).
    static func write(_ text: NSAttributedString, as kind: DocumentKind, page: PageSetup? = nil, to url: URL) throws {
        let data: Data
        if kind.documentType == .plain {
            data = Data(text.string.utf8)  // Plain text is always written as UTF-8.
        } else {
            var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: kind.documentType]
            if kind.documentType == .html {
                attributes[.characterEncoding] = String.Encoding.utf8.rawValue
            }
            if let page {
                attributes[.paperSize] = NSValue(size: page.paper)
                attributes[.topMargin] = page.top
                attributes[.leftMargin] = page.left
                attributes[.bottomMargin] = page.bottom
                attributes[.rightMargin] = page.right
            }
            do {
                data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: attributes)
            } catch {
                throw ConversionError.encoderFailed(error.localizedDescription)
            }
        }
        try data.write(to: url)
    }

    /// Lays `text` out on pages of `page`'s size, inside its margins, and writes them as a PDF at
    /// `url`.
    ///
    /// The text system fills one page-sized box after another until all the text has a place,
    /// and each box is drawn onto its own PDF page.
    static func writePDF(
        _ text: NSAttributedString, page: PageSetup, to url: URL, progress: ProgressHandler
    ) throws {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let pageSize = page.paper
        let textSize = page.textSize

        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw ConversionError.encoderFailed("The PDF couldn't be created.")
        }
        let previous = NSGraphicsContext.current
        defer { NSGraphicsContext.current = previous }

        let totalGlyphs = max(layout.numberOfGlyphs, 1)
        var laidOut = 0
        repeat {
            try Task.checkCancellation()
            let container = NSTextContainer(size: textSize)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let glyphs = layout.glyphRange(for: container)
            if glyphs.length == 0 && layout.numberOfGlyphs > 0 {
                // Something, such as a huge picture, is bigger than a whole page and would never fit.
                throw ConversionError.encoderFailed("Part of the document is too large to fit on a page.")
            }

            context.beginPDFPage(nil)
            context.saveGState()
            // The text system draws top-down, PDF pages measure bottom-up: flip the page.
            context.translateBy(x: 0, y: pageSize.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            // Measured from the top-left, because the page is drawn top-down.
            let origin = CGPoint(x: page.left, y: page.top)
            layout.drawBackground(forGlyphRange: glyphs, at: origin)
            layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
            context.restoreGState()
            context.endPDFPage()

            laidOut = NSMaxRange(glyphs)
            progress(Double(laidOut) / Double(totalGlyphs))
        } while laidOut < layout.numberOfGlyphs
        context.closePDF()
    }
}
