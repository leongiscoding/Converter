import AppKit

/// Writes styled text to document files and to paged PDFs.
enum DocumentWriter {
    /// Writes `text` as `kind` at `url`. A document's own `page` settings are carried over to
    /// formats that keep them (Word and RTF).
    static func write(_ text: NSAttributedString, as kind: DocumentKind, page: PageSetup? = nil, to url: URL) throws {
        let data: Data
        if kind.documentType == .plain {
            data = Data(text.string.utf8)  // Plain text is always written as UTF-8.
        } else if kind.documentType == .markdown {
            data = Data(Markdown.write(text).utf8)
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
                if kind.documentType == .officeOpenXML {
                    // Apple's Word writer leaves pictures out, so they are put back afterwards.
                    let (text, pictures) = WordPictures.takeOut(of: text)
                    let written = try text.data(
                        from: NSRange(location: 0, length: text.length), documentAttributes: attributes)
                    data = pictures.isEmpty ? written : try WordPictures.putBack(pictures, into: written)
                } else {
                    data = try text.data(
                        from: NSRange(location: 0, length: text.length), documentAttributes: attributes)
                }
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
            drawParagraphLines(layout: layout, glyphs: glyphs, origin: origin, width: textSize.width)
            context.restoreGState()
            addLinks(layout: layout, container: container, glyphs: glyphs, page: page, context: context)
            context.endPDFPage()

            laidOut = NSMaxRange(glyphs)
            progress(Double(laidOut) / Double(totalGlyphs))
        } while laidOut < layout.numberOfGlyphs
        context.closePDF()
    }

    /// Draws the lines Word puts under some paragraphs, such as under section headings, on the
    /// page where each paragraph ends. The context is flipped, so y grows downwards.
    private static func drawParagraphLines(layout: NSLayoutManager, glyphs: NSRange, origin: CGPoint, width: Double) {
        guard let storage = layout.textStorage else { return }
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.paragraphBottomBorder, in: characters) { value, range, _ in
            guard let border = value as? ParagraphBorder, range.length > 0 else { return }
            let lastGlyph = layout.glyphIndexForCharacter(at: NSMaxRange(range) - 1)
            guard NSLocationInRange(lastGlyph, glyphs) else { return }
            let line = layout.lineFragmentUsedRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            let y = origin.y + line.maxY + border.space + border.width / 2
            let path = NSBezierPath()
            path.move(to: CGPoint(x: origin.x, y: y))
            path.line(to: CGPoint(x: origin.x + width, y: y))
            path.lineWidth = border.width
            border.color.setStroke()
            path.stroke()
        }
    }

    /// Makes link text clickable in the PDF. PDF link areas are measured from the page's
    /// bottom-left, unlike the flipped drawing above.
    private static func addLinks(
        layout: NSLayoutManager, container: NSTextContainer, glyphs: NSRange, page: PageSetup, context: CGContext
    ) {
        guard let storage = layout.textStorage else { return }
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.link, in: characters) { value, range, _ in
            let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
            guard let url else { return }
            let linkGlyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: linkGlyphs, in: container)
            let area = CGRect(
                x: page.left + box.minX, y: page.paper.height - (page.top + box.maxY), width: box.width,
                height: box.height)
            context.setURL(url as CFURL, for: area)
        }
    }
}
