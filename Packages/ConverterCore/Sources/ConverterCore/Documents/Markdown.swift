import AppKit

extension NSAttributedString.DocumentType {
    /// Markdown. Apple's text system can't read or write it, so Converter does that itself.
    static let markdown = NSAttributedString.DocumentType(rawValue: "net.daringfireball.markdown")
}

/// Turns Markdown into styled text and back.
///
/// Reading uses Foundation's Markdown parser, which says what each piece of text is (a heading,
/// a list item, emphasis, a link) but not how it looks; this gives each piece a look, as a
/// Markdown preview would. Writing goes the other way: big text becomes a heading, bold and
/// italic become `**` and `*`, and so on. What Markdown can't express, such as colours and
/// fonts, is left out.
enum Markdown {
    static var bodyFont: NSFont { NSFont(name: "Helvetica Neue", size: 12) ?? NSFont.systemFont(ofSize: 12) }
    static var codeFont: NSFont { NSFont.monospacedSystemFont(ofSize: 11, weight: .regular) }
    private static let headingSizes: [CGFloat] = [24, 20, 16, 14, 13, 12]

    // MARK: - Reading

    static func read(_ source: String) throws -> NSAttributedString {
        let parsed = try AttributedString(
            markdown: source,
            options: .init(
                allowsExtendedAttributes: false, interpretedSyntax: .full,
                failurePolicy: .returnPartiallyParsedIfPossible))

        let result = NSMutableAttributedString()
        var previousBlock: PresentationIntent?
        var previousItem: Int?
        var lists: [Int: NSTextList] = [:]

        for run in parsed.runs {
            var text = String(parsed[run.range].characters)
            let block = run.presentationIntent
            let components = block?.components ?? []
            let isCode = components.contains { if case .codeBlock = $0.kind { true } else { false } }

            if let previousBlock, block != previousBlock {
                result.append(NSAttributedString(string: "\n"))
            }

            // Each list item starts with its bullet or number, the way the text system writes
            // lists: "tab, marker, tab".
            let item = components.first { if case .listItem = $0.kind { true } else { false } }
            let listsAround = components.filter {
                switch $0.kind {
                case .orderedList, .unorderedList: true
                default: false
                }
            }
            let paragraph = paragraphStyle(for: components, lists: listsAround, cache: &lists)
            if let item, item.identity != previousItem, block != previousBlock {
                var marker = "•"
                if case .listItem(let ordinal) = item.kind, case .orderedList = listsAround.first?.kind {
                    marker = "\(ordinal)."
                }
                result.append(
                    NSAttributedString(
                        string: "\t\(marker)\t", attributes: [.font: bodyFont, .paragraphStyle: paragraph]))
            }
            previousItem = item?.identity ?? previousItem
            previousBlock = block

            if isCode, text.hasSuffix("\n") {
                text.removeLast()
            }
            var attributes = inlineAttributes(run, blockComponents: components)
            attributes[.paragraphStyle] = paragraph
            result.append(NSAttributedString(string: text, attributes: attributes))
        }
        return result
    }

    private static func inlineAttributes(
        _ run: AttributedString.Runs.Run, blockComponents: [PresentationIntent.IntentType]
    ) -> [NSAttributedString.Key: Any] {
        var font = bodyFont
        var attributes: [NSAttributedString.Key: Any] = [:]
        for component in blockComponents {
            switch component.kind {
            case .header(let level):
                let size = headingSizes[min(max(level, 1), headingSizes.count) - 1]
                font = NSFontManager.shared.convert(
                    NSFontManager.shared.convert(font, toSize: size), toHaveTrait: .boldFontMask)
            case .codeBlock:
                font = codeFont
            case .blockQuote:
                attributes[.foregroundColor] = NSColor(white: 0.35, alpha: 1)
            default:
                break
            }
        }
        let inline = run.inlinePresentationIntent ?? []
        if inline.contains(.stronglyEmphasized) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        }
        if inline.contains(.emphasized) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        if inline.contains(.code) {
            font = codeFont
        }
        if inline.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if let link = run.link {
            attributes[.link] = link
            attributes[.foregroundColor] = WordTouchUp.linkColor
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        attributes[.font] = font
        return attributes
    }

    private static func paragraphStyle(
        for components: [PresentationIntent.IntentType], lists: [PresentationIntent.IntentType],
        cache: inout [Int: NSTextList]
    ) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        let quotes = components.filter { if case .blockQuote = $0.kind { true } else { false } }.count
        let indent = CGFloat(quotes) * 24
        style.firstLineHeadIndent = indent
        style.headIndent = indent
        if components.contains(where: { if case .header = $0.kind { true } else { false } }) {
            style.paragraphSpacingBefore = 6
        }
        if !lists.isEmpty {
            // Outermost list first, as the text system expects.
            style.textLists = lists.reversed().map { list in
                if let known = cache[list.identity] { return known }
                let ordered = if case .orderedList = list.kind { true } else { false }
                let made = NSTextList(markerFormat: ordered ? .decimal : .disc, options: 0)
                cache[list.identity] = made
                return made
            }
            let textStart = indent + CGFloat(lists.count) * 24
            style.tabStops = [
                NSTextTab(textAlignment: .left, location: textStart - 16),
                NSTextTab(textAlignment: .left, location: textStart),
            ]
            style.firstLineHeadIndent = indent
            style.headIndent = textStart
            style.paragraphSpacing = 2
        }
        return style
    }

    // MARK: - Writing

    static func write(_ text: NSAttributedString) -> String {
        let string = text.string as NSString
        let bodySize = mostCommonFontSize(in: text)
        var blocks: [String] = []
        var codeLines: [String] = []
        var listLines: [String] = []

        func flush() {
            if !codeLines.isEmpty {
                blocks.append("```\n" + codeLines.joined(separator: "\n") + "\n```")
                codeLines = []
            }
            if !listLines.isEmpty {
                blocks.append(listLines.joined(separator: "\n"))
                listLines = []
            }
        }

        var location = 0
        while location < string.length {
            let paragraphRange = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(paragraphRange)
            var range = paragraphRange
            while range.length > 0,
                let last = Unicode.Scalar(string.character(at: NSMaxRange(range) - 1)),
                CharacterSet.newlines.contains(last)
            {
                range.length -= 1
            }
            // Pictures can't be put in a Markdown file on their own, so they are left out.
            let line = string.substring(with: range).replacingOccurrences(of: "\u{FFFC}", with: "")
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else {
                flush()
                continue
            }
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle

            if isCode(range, in: text) {
                if !listLines.isEmpty { flush() }
                codeLines.append(line)
                continue
            }
            if let lists = style?.textLists, !lists.isEmpty {
                if !codeLines.isEmpty { flush() }
                listLines.append(listItem(range, in: text, depth: lists.count, ordered: lists.last?.isOrdered ?? false))
                continue
            }
            flush()
            let size = largestFontSize(in: range, of: text)
            if size >= bodySize * 1.15 {
                let level = size >= bodySize * 1.6 ? 1 : size >= bodySize * 1.3 ? 2 : 3
                let heading = inline(range, in: text, skipBold: true).trimmingCharacters(in: .whitespaces)
                blocks.append(String(repeating: "#", count: level) + " " + heading)
            } else {
                blocks.append(escapedLineStart(inline(range, in: text, skipBold: false)))
            }
        }
        flush()
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// "- item" or "1. item", indented two spaces per level, without the text system's own
    /// "tab, marker, tab".
    private static func listItem(_ range: NSRange, in text: NSAttributedString, depth: Int, ordered: Bool) -> String {
        let string = text.string as NSString
        var content = range
        var marker = ordered ? "1." : "-"
        let line = string.substring(with: range)
        if let match = line.range(of: #"^\t?([^\t]{1,8})\t"#, options: .regularExpression) {
            let found = line[match].trimmingCharacters(in: CharacterSet(charactersIn: "\t"))
            if ordered, let number = Int(found.trimmingCharacters(in: CharacterSet(charactersIn: ".)"))) {
                marker = "\(number)."
            }
            let skip = (String(line[match]) as NSString).length
            content = NSRange(location: range.location + skip, length: range.length - skip)
        }
        let indent = String(repeating: "  ", count: max(depth - 1, 0))
        return indent + marker + " " + escapedLineStart(inline(content, in: text, skipBold: false))
    }

    /// The text of `range` with `**`, `*`, backticks and links. Runs that look the same are
    /// joined first, so "**one** **two**" doesn't become "**one****two**".
    private static func inline(_ range: NSRange, in text: NSAttributedString, skipBold: Bool) -> String {
        struct Look: Equatable {
            var bold = false
            var italic = false
            var code = false
            var link: URL?
        }
        var pieces: [(String, Look)] = []
        text.enumerateAttributes(in: range) { attributes, run, _ in
            var look = Look()
            if let font = attributes[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                look.bold = traits.contains(.bold) && !skipBold
                look.italic = traits.contains(.italic)
                look.code = traits.contains(.monoSpace)
            }
            look.link = attributes[.link] as? URL ?? (attributes[.link] as? String).flatMap(URL.init(string:))
            let piece = (text.string as NSString).substring(with: run)
                .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: "")
            if let last = pieces.last, last.1 == look {
                pieces[pieces.count - 1].0 += piece
            } else {
                pieces.append((piece, look))
            }
        }
        return pieces.map { piece, look in
            if look.code {
                return "`" + piece.replacingOccurrences(of: "`", with: "'") + "`"
            }
            // Spaces at the edges stay outside the markers: "** bold**" isn't bold in Markdown.
            let core = piece.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty else { return piece }
            let leading = String(piece.prefix { $0 == " " })
            let trailing = String(piece.reversed().prefix { $0 == " " })
            var marked = escaped(core)
            if look.italic { marked = "*\(marked)*" }
            if look.bold { marked = "**\(marked)**" }
            if let link = look.link { marked = "[\(marked)](\(link.absoluteString))" }
            return leading + marked + trailing
        }.joined().replacingOccurrences(of: "\n", with: "  \n")
    }

    /// Backslashes in front of characters Markdown would read as formatting.
    private static func escaped(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\`*_[]<>".contains(character) {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }

    /// A backslash in front of "#", "-", "+", ">" or "1." at the start of a line, which would
    /// otherwise start a heading, list or quote.
    private static func escapedLineStart(_ line: String) -> String {
        if let first = line.first, "#-+>".contains(first) {
            return "\\" + line
        }
        if line.range(of: #"^\d+[.)] "#, options: .regularExpression) != nil,
            let mark = line.firstIndex(where: { !$0.isNumber })
        {
            return line[..<mark] + "\\" + line[mark...]
        }
        return line
    }

    private static func isCode(_ range: NSRange, in text: NSAttributedString) -> Bool {
        var allMonospaced = true
        text.enumerateAttribute(.font, in: range) { value, _, stop in
            if !((value as? NSFont)?.fontDescriptor.symbolicTraits.contains(.monoSpace) ?? false) {
                allMonospaced = false
                stop.pointee = true
            }
        }
        return allMonospaced
    }

    private static func largestFontSize(in range: NSRange, of text: NSAttributedString) -> CGFloat {
        var largest: CGFloat = 0
        text.enumerateAttribute(.font, in: range) { value, run, _ in
            let visible = (text.string as NSString).substring(with: run).trimmingCharacters(in: .whitespaces)
            if let font = value as? NSFont, !visible.isEmpty {
                largest = max(largest, font.pointSize)
            }
        }
        return largest
    }

    /// The size most of the text is set in: the body text.
    private static func mostCommonFontSize(in text: NSAttributedString) -> CGFloat {
        var counts: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, run, _ in
            counts[(value as? NSFont)?.pointSize ?? 12, default: 0] += run.length
        }
        return counts.max { $0.value < $1.value }?.key ?? 12
    }
}
