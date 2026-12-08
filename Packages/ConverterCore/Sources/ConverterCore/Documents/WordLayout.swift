import Foundation

/// What a Word (.docx) file says about its layout that Apple's text system drops when it reads
/// the file: tab stops, the lines drawn under paragraphs, list indents, fonts and links.
///
/// A .docx file is a zip of XML files. `word/document.xml` holds the paragraphs,
/// `word/styles.xml` the named styles they inherit from, `word/numbering.xml` the list settings,
/// `word/theme/theme1.xml` the theme fonts, and `word/_rels/document.xml.rels` link addresses.
struct WordLayout {
    struct Tab: Equatable {
        enum Alignment: Equatable { case left, right, center, decimal }
        let alignment: Alignment
        /// From the left margin, in points.
        let position: Double
    }

    /// A line drawn under a paragraph, such as under a section heading.
    struct Border: Equatable {
        /// Thickness in points.
        let width: Double
        /// Gap between the text and the line, in points.
        let space: Double
        /// "RRGGBB", or `nil` for automatic (black).
        let color: String?
    }

    struct Indent: Equatable {
        /// Where the paragraph's lines start, from the left margin, in points.
        var left = 0.0
        /// How much further the first line starts: negative for a hanging indent, as in lists.
        var firstLine = 0.0
    }

    /// A stretch of text and its font size. Apple's reader gives text with no size of its own
    /// 12 points, where Word gives it 10.
    struct Run: Equatable {
        let text: String
        /// In points.
        let size: Double
    }

    struct Paragraph {
        /// The paragraph's text, to check it lines up with what Apple's reader produced.
        let text: String
        let tabs: [Tab]
        let bottomBorder: Border?
        let indent: Indent?
        var runs: [Run] = []
    }

    struct Link: Equatable {
        let text: String
        let url: URL
    }

    var paragraphs: [Paragraph] = []
    var links: [Link] = []
    /// Tables, text boxes and the like. Apple's reader rearranges these, so paragraphs no longer
    /// line up one to one, and paragraph touch-ups are skipped.
    var hasComplexContent = false
    /// How many characters ask for each font.
    var fontUsage: [String: Int] = [:]

    /// The font most of the text asks for.
    var mainFont: String? {
        fontUsage.max { $0.value < $1.value }?.key
    }

    /// Reads the layout details from the bytes of a .docx file.
    static func read(docx: Data) throws -> WordLayout {
        let zip = try ZipReader(data: docx)
        guard let documentXML = try zip.contents(of: "word/document.xml") else { throw ZipError.damaged }
        let document = try XMLDocument(data: documentXML)
        let styles = try zip.contents(of: "word/styles.xml").map { try StyleSheet(XMLDocument(data: $0)) }
        let numbering = try zip.contents(of: "word/numbering.xml").map { try Numbering(XMLDocument(data: $0)) }
        let theme = try zip.contents(of: "word/theme/theme1.xml").map { try XMLDocument(data: $0) }
        let relations = try zip.contents(of: "word/_rels/document.xml.rels").map { try XMLDocument(data: $0) }

        var layout = WordLayout()
        guard let body = document.rootElement()?.child("body") else { return layout }
        layout.hasComplexContent = !body.descendants(named: ["tbl", "txbxContent"]).isEmpty

        let themeFonts = ThemeFonts(theme)
        let defaultFont = styles?.defaultFont(theme: themeFonts)
        let defaultSize = styles?.defaultSize ?? 10
        for paragraph in Self.paragraphs(in: body) {
            var read = Self.read(paragraph, styles: styles, numbering: numbering)
            let paragraphStyle = paragraph.child("pPr")?.child("pStyle")?.value("val") ?? styles?.defaultParagraphStyle
            let paragraphSize = styles?.size(ofStyle: paragraphStyle)
            read.runs = paragraph.descendants(named: ["r"]).compactMap { run in
                let text = run.descendants(named: ["t"]).compactMap(\.stringValue).joined()
                guard !text.isEmpty else { return nil }
                let properties = run.child("rPr")
                let size =
                    properties?.child("sz")?.value("val").flatMap(Double.init).map { $0 / 2 }
                    ?? styles?.size(ofStyle: properties?.child("rStyle")?.value("val"))
                    ?? paragraphSize ?? defaultSize
                return Run(text: text, size: size)
            }
            layout.paragraphs.append(read)
            for run in paragraph.descendants(named: ["r"]) {
                let characters = run.descendants(named: ["t"]).reduce(0) { $0 + ($1.stringValue?.count ?? 0) }
                guard characters > 0 else { continue }
                let font =
                    run.child("rPr")?.child("rFonts").flatMap { themeFonts.resolve($0) }
                    ?? styles?.font(
                        ofParagraphStyle: paragraph.child("pPr")?.child("pStyle")?.value("val"), theme: themeFonts)
                    ?? defaultFont
                if let font {
                    layout.fontUsage[font, default: 0] += characters
                }
            }
        }
        layout.links = Self.links(in: body, relations: relations)
        return layout
    }

    /// The body's paragraphs in reading order, looking inside content controls ("sdt").
    private static func paragraphs(in element: XMLElement) -> [XMLElement] {
        element.elementChildren.flatMap { child -> [XMLElement] in
            switch child.localName {
            case "p": [child]
            case "sdt": child.child("sdtContent").map(paragraphs(in:)) ?? []
            default: []
            }
        }
    }

    private static func read(_ paragraph: XMLElement, styles: StyleSheet?, numbering: Numbering?) -> Paragraph {
        let properties = paragraph.child("pPr")
        let styleChain = styles?.chain(of: properties?.child("pStyle")?.value("val")) ?? []

        // Tabs add up from the style chain to the paragraph; a "clear" tab removes one.
        var tabs: [Double: Tab] = [:]
        for tabList in styleChain.compactMap({ $0.child("tabs") }) + [properties?.child("tabs")].compactMap({ $0 }) {
            for tab in tabList.children(named: "tab") {
                guard let position = tab.value("pos").flatMap(Double.init).map({ $0 / 20 }) else { continue }
                switch tab.value("val") {
                case "right", "end": tabs[position] = Tab(alignment: .right, position: position)
                case "center": tabs[position] = Tab(alignment: .center, position: position)
                case "decimal": tabs[position] = Tab(alignment: .decimal, position: position)
                case "clear": tabs[position] = nil
                default: tabs[position] = Tab(alignment: .left, position: position)
                }
            }
        }

        // The last one set wins, from the style chain to the paragraph.
        var border: Border?
        for borders in styleChain.compactMap({ $0.child("pBdr") }) + [properties?.child("pBdr")].compactMap({ $0 }) {
            if let bottom = borders.child("bottom") {
                border = Self.border(bottom)
            }
        }

        // Indents: the style's, then the list level's, then the paragraph's own.
        var indent: Indent?
        let level = properties?.child("numPr").flatMap { numbering?.level(of: $0) }
        for element in styleChain.compactMap({ $0.child("ind") })
            + [level?.child("pPr")?.child("ind"), properties?.child("ind")].compactMap({ $0 })
        {
            var updated = indent ?? Indent()
            if let left = (element.value("left") ?? element.value("start")).flatMap(Double.init) {
                updated.left = left / 20
            }
            if let hanging = element.value("hanging").flatMap(Double.init) {
                updated.firstLine = -hanging / 20
            } else if let firstLine = element.value("firstLine").flatMap(Double.init) {
                updated.firstLine = firstLine / 20
            }
            indent = updated
        }

        let text = paragraph.descendants(named: ["t"]).compactMap(\.stringValue).joined()
        return Paragraph(
            text: text, tabs: tabs.values.sorted { $0.position < $1.position }, bottomBorder: border, indent: indent)
    }

    private static func border(_ element: XMLElement) -> Border? {
        guard let kind = element.value("val"), !["nil", "none"].contains(kind) else { return nil }
        let eighths = element.value("sz").flatMap(Double.init) ?? 4
        let color = element.value("color").flatMap { $0.count == 6 && $0.lowercased() != "auto" ? $0 : nil }
        return Border(
            width: max(eighths / 8, 0.25), space: element.value("space").flatMap(Double.init) ?? 1, color: color)
    }

    /// Links to web addresses: the visible text and where it goes.
    private static func links(in body: XMLElement, relations: XMLDocument?) -> [Link] {
        var targets: [String: String] = [:]
        for relation in relations?.rootElement()?.children(named: "Relationship") ?? [] {
            if let id = relation.value("Id"), let target = relation.value("Target") {
                targets[id] = target
            }
        }
        return body.descendants(named: ["hyperlink"]).compactMap { link in
            guard let id = link.value("id"), let target = targets[id], let url = URL(string: target),
                ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
            else { return nil }
            let text = link.descendants(named: ["t"]).compactMap(\.stringValue).joined()
            return text.isEmpty ? nil : Link(text: text, url: url)
        }
    }
}

/// The named styles in `styles.xml`, and the document's default font.
private struct StyleSheet {
    private var styles: [String: XMLElement] = [:]
    private let document: XMLDocument

    init(_ document: XMLDocument) {
        self.document = document
        for style in document.rootElement()?.children(named: "style") ?? [] {
            if let id = style.value("styleId") {
                styles[id] = style
            }
        }
    }

    /// The paragraph properties of style `id` and the styles it's based on, base first.
    func chain(of id: String?) -> [XMLElement] {
        var chain: [XMLElement] = []
        var next = id
        var seen: Set<String> = []
        while let current = next, !seen.contains(current), let style = styles[current] {
            seen.insert(current)
            if let properties = style.child("pPr") {
                chain.insert(properties, at: 0)
            }
            next = style.child("basedOn")?.value("val")
        }
        return chain
    }

    /// The font a paragraph style asks for, following the styles it's based on.
    func font(ofParagraphStyle id: String?, theme: ThemeFonts) -> String? {
        var next = id
        var seen: Set<String> = []
        while let current = next, !seen.contains(current), let style = styles[current] {
            seen.insert(current)
            if let fonts = style.child("rPr")?.child("rFonts"), let font = theme.resolve(fonts) {
                return font
            }
            next = style.child("basedOn")?.value("val")
        }
        return nil
    }

    /// The style a paragraph with no style of its own uses, usually "Normal".
    var defaultParagraphStyle: String? {
        document.rootElement()?.children(named: "style").first {
            $0.value("type") == "paragraph" && ["1", "true", "on"].contains($0.value("default") ?? "")
        }?.value("styleId")
    }

    /// The font size, in points, style `id` or a style it's based on sets.
    func size(ofStyle id: String?) -> Double? {
        var next = id
        var seen: Set<String> = []
        while let current = next, !seen.contains(current), let style = styles[current] {
            seen.insert(current)
            if let halfPoints = style.child("rPr")?.child("sz")?.value("val").flatMap(Double.init) {
                return halfPoints / 2
            }
            next = style.child("basedOn")?.value("val")
        }
        return nil
    }

    /// The size of text that sets none: the document default, if it has one.
    var defaultSize: Double? {
        document.rootElement()?.child("docDefaults")?.child("rPrDefault")?.child("rPr")?.child("sz")?.value("val")
            .flatMap(Double.init).map { $0 / 2 }
    }

    /// The font of text with no font of its own: the document default, or the Normal style's.
    func defaultFont(theme: ThemeFonts) -> String? {
        let defaults = document.rootElement()?.child("docDefaults")?.child("rPrDefault")?.child("rPr")?.child("rFonts")
        return defaults.flatMap { theme.resolve($0) } ?? font(ofParagraphStyle: "Normal", theme: theme)
    }
}

/// The list settings in `numbering.xml`.
private struct Numbering {
    private var abstracts: [String: XMLElement] = [:]
    private var lists: [String: String] = [:]

    init(_ document: XMLDocument) {
        let root = document.rootElement()
        for abstract in root?.children(named: "abstractNum") ?? [] {
            if let id = abstract.value("abstractNumId") {
                abstracts[id] = abstract
            }
        }
        for list in root?.children(named: "num") ?? [] {
            if let id = list.value("numId"), let abstract = list.child("abstractNumId")?.value("val") {
                lists[id] = abstract
            }
        }
    }

    /// The settings for the list level a paragraph's `numPr` points at.
    func level(of numberProperties: XMLElement) -> XMLElement? {
        guard let id = numberProperties.child("numId")?.value("val"),
            let abstract = lists[id].flatMap({ abstracts[$0] })
        else { return nil }
        let level = numberProperties.child("ilvl")?.value("val") ?? "0"
        return abstract.children(named: "lvl").first { $0.value("ilvl") == level }
    }
}

/// The theme's two fonts: "major" for headings and "minor" for body text.
private struct ThemeFonts {
    var major: String?
    var minor: String?

    init(_ theme: XMLDocument?) {
        let scheme = theme?.rootElement()?.descendants(named: ["fontScheme"]).first
        major = scheme?.child("majorFont")?.child("latin")?.value("typeface")
        minor = scheme?.child("minorFont")?.child("latin")?.value("typeface")
    }

    /// The font an `rFonts` element names, directly or through the theme.
    func resolve(_ fonts: XMLElement) -> String? {
        if let name = fonts.value("ascii") ?? fonts.value("hAnsi") {
            return name
        }
        switch fonts.value("asciiTheme") ?? fonts.value("hAnsiTheme") {
        case let theme? where theme.hasPrefix("major"): return major
        case let theme? where theme.hasPrefix("minor"): return minor
        default: return nil
        }
    }
}

extension XMLElement {
    /// Child elements, whatever their namespace prefix.
    fileprivate var elementChildren: [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }
    }

    fileprivate func children(named name: String) -> [XMLElement] {
        elementChildren.filter { $0.localName == name }
    }

    fileprivate func child(_ name: String) -> XMLElement? {
        elementChildren.first { $0.localName == name }
    }

    /// All elements inside this one with any of `names`, at any depth.
    fileprivate func descendants(named names: Set<String>) -> [XMLElement] {
        elementChildren.flatMap { child in
            (names.contains(child.localName ?? "") ? [child] : []) + child.descendants(named: names)
        }
    }

    /// An attribute's value by its name without the namespace prefix: "val" for "w:val".
    fileprivate func value(_ name: String) -> String? {
        (attributes ?? []).first { $0.localName == name }?.stringValue
    }
}
