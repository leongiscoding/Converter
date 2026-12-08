import AppKit

extension NSAttributedString.Key {
    /// A line to draw under a paragraph, as a `ParagraphBorder`. Only Converter's PDF writer
    /// draws it; other formats ignore it.
    static let paragraphBottomBorder = NSAttributedString.Key("ConverterParagraphBottomBorder")
}

/// A line under a paragraph, stored on the text for the PDF writer.
final class ParagraphBorder: NSObject {
    let width: Double
    let space: Double
    let color: NSColor

    init(_ border: WordLayout.Border) {
        width = border.width
        space = border.space
        color = border.color.flatMap(NSColor.init(hex:)) ?? .black
    }
}

/// Puts back what Apple's text system dropped when reading a Word file: tab stops, the file's
/// own list indents, lines under paragraphs, links, and a closer stand-in for a missing font.
enum WordTouchUp {
    /// Word's colour for links.
    static let linkColor = NSColor(srgbRed: 0.02, green: 0.39, blue: 0.76, alpha: 1)

    static func apply(_ layout: WordLayout, to text: NSMutableAttributedString) {
        // Paragraph touch-ups only when the paragraphs line up one to one with Word's. If they
        // don't, they're left alone: a wrong guess would be worse than none.
        let paragraphs = layout.hasComplexContent ? [] : matched(layout.paragraphs, in: text)
        for (range, paragraph) in paragraphs {
            restoreSizes(paragraph.runs, in: range, of: text)
        }
        replaceMissingFont(layout, in: text)
        restoreLinks(layout.links, in: text)
        restoreParagraphs(paragraphs, in: text)
    }

    // MARK: - Paragraphs

    /// Word's paragraphs with the range of each in `text`, or none if they don't line up.
    private static func matched(
        _ paragraphs: [WordLayout.Paragraph], in text: NSAttributedString
    ) -> [(NSRange, WordLayout.Paragraph)] {
        var ranges = paragraphRanges(in: text)
        // Apple's reader sometimes leaves no empty paragraph after a final line break where Word
        // has one, or the other way round: allow for that difference only.
        if ranges.count == paragraphs.count + 1, ranges.last?.length == 0 {
            ranges.removeLast()
        } else if ranges.count + 1 == paragraphs.count, paragraphs.last?.text.isEmpty == true {
            ranges.append(NSRange(location: text.length, length: 0))
        }
        guard ranges.count == paragraphs.count, !ranges.isEmpty else { return [] }
        let string = text.string as NSString
        let matching = zip(ranges, paragraphs).filter { range, paragraph in
            letters(of: string.substring(with: range)) == letters(of: paragraph.text)
        }
        guard Double(matching.count) >= Double(ranges.count) * 0.9 else { return [] }
        return Array(zip(ranges, paragraphs))
    }

    /// Sets each paragraph's tabs, indents and bottom line.
    private static func restoreParagraphs(
        _ paragraphs: [(NSRange, WordLayout.Paragraph)], in text: NSMutableAttributedString
    ) {
        for (range, paragraph) in paragraphs where range.length > 0 {
            let existing = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            guard let style = (existing ?? .default).mutableCopy() as? NSMutableParagraphStyle else { continue }
            restoreIndentsAndTabs(paragraph, style: style, isList: !(existing?.textLists.isEmpty ?? true))
            makeRoomForRightAlignedText(in: range, of: text, style: style)
            text.addAttribute(.paragraphStyle, value: style, range: range)
            if let border = paragraph.bottomBorder {
                text.addAttribute(.paragraphBottomBorder, value: ParagraphBorder(border), range: range)
            }
        }
    }

    private static func restoreIndentsAndTabs(
        _ paragraph: WordLayout.Paragraph, style: NSMutableParagraphStyle, isList: Bool
    ) {
        var stops: [NSTextTab] = style.tabStops ?? []
        if let indent = paragraph.indent {
            if isList {
                // Apple writes a list item as "tab, bullet, tab, text": the first tab stop places the
                // bullet, the second the text. Move both to where the Word file puts them.
                let bullet = max(indent.left + indent.firstLine, 1)
                let textStart = max(indent.left, bullet + 6)
                style.firstLineHeadIndent = 0
                style.headIndent = textStart
                stops = [
                    NSTextTab(textAlignment: .left, location: bullet),
                    NSTextTab(textAlignment: .left, location: textStart),
                ]
            } else {
                style.headIndent = indent.left
                style.firstLineHeadIndent = max(indent.left + indent.firstLine, 0)
            }
        }
        let textStart = isList ? style.headIndent : style.firstLineHeadIndent
        for tab in paragraph.tabs where tab.position > textStart {
            let alignment: NSTextAlignment =
                switch tab.alignment {
                case .left, .decimal: .left
                case .right: .right
                case .center: .center
                }
            stops.append(NSTextTab(textAlignment: alignment, location: tab.position))
        }
        style.tabStops = stops.sorted { $0.location < $1.location }
        style.defaultTabInterval = 36
    }

    /// Text after the last tab, aligned to a right tab stop (such as dates at the right margin),
    /// must start after any left tab stop before it. A stand-in font can be a little wider than
    /// Word's, which would push it past that stop and onto the next line; so the left stop moves
    /// left just enough to make room, as Word's narrower font would have.
    private static func makeRoomForRightAlignedText(
        in range: NSRange, of text: NSAttributedString, style: NSMutableParagraphStyle
    ) {
        let string = text.string as NSString
        let lastTab = string.range(of: "\t", options: .backwards, range: range)
        guard lastTab.location != NSNotFound,
            let right = (style.tabStops ?? []).last(where: { $0.alignment == .right })
        else { return }
        var end = NSMaxRange(range)
        while end > NSMaxRange(lastTab), let last = Unicode.Scalar(string.character(at: end - 1)),
            CharacterSet.newlines.contains(last)
        {
            end -= 1
        }
        let trailing = NSRange(location: NSMaxRange(lastTab), length: end - NSMaxRange(lastTab))
        guard trailing.length > 0 else { return }
        let width = text.attributedSubstring(from: trailing).size().width
        let latestStart = right.location - width - 4
        // Only short text such as a date: longer text was never meant to sit at the stop.
        guard latestStart > style.headIndent else { return }
        style.tabStops = (style.tabStops ?? []).map { stop in
            guard stop.alignment == .left, stop.location < right.location, stop.location > latestStart else {
                return stop
            }
            return NSTextTab(textAlignment: .left, location: max(latestStart, 0))
        }
    }

    /// Gives the text the font sizes Word gives it. Letters and digits are matched one by one
    /// with Word's runs; anything else, such as a bullet, takes the size of the letter before it
    /// (or after it, at the start). If the letters don't match, the paragraph is left alone.
    private static func restoreSizes(_ runs: [WordLayout.Run], in range: NSRange, of text: NSMutableAttributedString) {
        let wanted = runs.flatMap { run in
            run.text.unicodeScalars.filter(CharacterSet.alphanumerics.contains).map { ($0, run.size) }
        }
        guard let first = wanted.first else { return }
        var next = 0
        var size = first.1
        var sizes: [(size: Double, length: Int)] = []
        for scalar in (text.string as NSString).substring(with: range).unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                guard next < wanted.count, wanted[next].0 == scalar else { return }
                size = wanted[next].1
                next += 1
            }
            sizes.append((size, scalar.utf16.count))
        }
        guard next == wanted.count else { return }

        var location = range.location
        for (size, length) in sizes {
            let span = NSRange(location: location, length: length)
            if let font = text.attribute(.font, at: location, effectiveRange: nil) as? NSFont, font.pointSize != size {
                text.addAttribute(.font, value: NSFontManager.shared.convert(font, toSize: size), range: span)
            }
            location += length
        }
    }

    /// The ranges of the text's paragraphs, each with its line break.
    private static func paragraphRanges(in text: NSAttributedString) -> [NSRange] {
        let string = text.string as NSString
        var ranges: [NSRange] = []
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            ranges.append(range)
            location = NSMaxRange(range)
        }
        // An empty paragraph after the final line break, as Word counts one.
        if string.length == 0 || string.hasSuffix("\n") {
            ranges.append(NSRange(location: string.length, length: 0))
        }
        return ranges
    }

    /// Only the letters and digits, to compare paragraphs whatever their spacing, tabs and bullets.
    private static func letters(of text: String) -> String {
        String(text.unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    // MARK: - Fonts

    /// When the document's main font isn't installed, Apple's reader uses Times. A font of the
    /// same kind looks much closer: a sans-serif one for sans-serif fonts such as Calibri. Lines
    /// keep the height the missing font would give them, so pages break about where Word's do.
    private static func replaceMissingFont(_ layout: WordLayout, in text: NSMutableAttributedString) {
        guard let wanted = layout.mainFont, let standIn = standIn(for: wanted) else { return }
        for range in paragraphRanges(in: text) where range.length > 0 {
            var largest = 0.0
            text.enumerateAttribute(.font, in: range) { value, run, _ in
                guard let font = value as? NSFont, font.familyName == "Times" else { return }
                let converted = NSFontManager.shared.convert(font, toFamily: standIn.family)
                let resized = NSFontManager.shared.convert(converted, toSize: font.pointSize * standIn.scale)
                text.addAttribute(.font, value: resized, range: run)
                largest = max(largest, font.pointSize)
            }
            let existing = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            guard largest > 0, let style = (existing ?? .default).mutableCopy() as? NSMutableParagraphStyle else {
                continue
            }
            style.minimumLineHeight = max(style.minimumLineHeight, largest * standIn.lineHeight)
            text.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    /// The font to use instead of `font` if it isn't installed, how much to scale it so lines
    /// come out about as long, and the missing font's line height for its size; or `nil` if it's
    /// installed.
    static func standIn(for font: String) -> (family: String, scale: Double, lineHeight: Double)? {
        let manager = NSFontManager.shared
        guard !manager.availableFontFamilies.contains(font), NSFont(name: font, size: 12) == nil else { return nil }
        let serif = ["Cambria", "Caladea", "Georgia", "Garamond", "Book Antiqua", "Palatino", "Constantia", "Bookman"]
        if serif.contains(where: { font.hasPrefix($0) }) || font.contains("Serif") && !font.contains("Sans") {
            return ("Times New Roman", 1, 1.15)
        }
        // Calibri and similar fonts are narrow, with tall lines: Helvetica Neue at 90% matches
        // their line length, and lines 1.22 times the size match their height.
        let narrow = ["Calibri", "Carlito", "Aptos", "Segoe UI", "Candara", "Corbel"]
        if narrow.contains(where: { font.hasPrefix($0) }) {
            return ("Helvetica Neue", 0.9, 1.22)
        }
        return ("Helvetica Neue", 1, 1.15)
    }

    // MARK: - Links

    /// Marks each link's text as a link again, blue and underlined, in order of appearance.
    private static func restoreLinks(_ links: [WordLayout.Link], in text: NSMutableAttributedString) {
        let string = text.string as NSString
        var searchFrom = 0
        for link in links {
            let found = string.range(
                of: link.text, range: NSRange(location: searchFrom, length: string.length - searchFrom))
            guard found.location != NSNotFound else { continue }
            text.addAttributes(
                [.link: link.url, .foregroundColor: linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue],
                range: found)
            searchFrom = NSMaxRange(found)
        }
    }
}

extension NSColor {
    /// A colour from "RRGGBB".
    fileprivate convenience init?(hex: String) {
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        self.init(
            srgbRed: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255, alpha: 1)
    }
}
