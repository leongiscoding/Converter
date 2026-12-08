import AppKit

/// A document's page: the paper size and the margins around the text, in points (1/72 inch).
struct PageSetup: Equatable, Sendable {
    var paper: CGSize
    var top: Double
    var left: Double
    var bottom: Double
    var right: Double

    /// `paper` with the same margin on every side.
    init(paper: CGSize, margin: Double) {
        self.init(paper: paper, top: margin, left: margin, bottom: margin, right: margin)
    }

    init(paper: CGSize, top: Double, left: Double, bottom: Double, right: Double) {
        self.paper = paper
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    /// The margin used when a document doesn't set its own: one inch.
    static let defaultMargin = 72.0

    /// What Apple's text system reports for a document with no page settings of its own: US
    /// Letter with 1.25-inch side margins and 1-inch top and bottom. A document reporting exactly
    /// this is treated as having none, so the app's paper size setting applies. (Word's own
    /// default margins are 1 inch on every side, so a real Word page rarely matches it.)
    static let textSystemDefault = PageSetup(
        paper: CGSize(width: 612, height: 792), top: 72, left: 90, bottom: 72, right: 90)

    /// The page settings a document reader reported, or `nil` if there are none worth using.
    init?(documentAttributes attributes: [NSAttributedString.DocumentAttributeKey: Any]) {
        guard let paper = (attributes[.paperSize] as? NSValue)?.sizeValue else { return nil }
        let margin = { (key: NSAttributedString.DocumentAttributeKey) in
            (attributes[key] as? NSNumber)?.doubleValue ?? Self.defaultMargin
        }
        self.init(
            paper: paper, top: margin(.topMargin), left: margin(.leftMargin), bottom: margin(.bottomMargin),
            right: margin(.rightMargin))
        guard self != Self.textSystemDefault, isUsable else { return nil }
    }

    /// The width and height left for text.
    var textSize: CGSize {
        CGSize(width: paper.width - left - right, height: paper.height - top - bottom)
    }

    /// Whether this is a sensible page: real paper, no negative margins, and at least a third of
    /// the page left for text each way. Damaged or odd files can report anything.
    var isUsable: Bool {
        paper.width >= 72 && paper.height >= 72 && paper.width <= 14_400 && paper.height <= 14_400
            && [top, left, bottom, right].allSatisfy { $0 >= 0 }
            && textSize.width >= paper.width / 3 && textSize.height >= paper.height / 3
    }

    /// The page to lay a document out on.
    ///
    /// With the paper size setting on Automatic, a document's own page wins, and one without
    /// page settings gets the paper usual where the Mac is set up (Letter or A4). Choosing A4 or
    /// Letter forces that paper but keeps the document's margins.
    static func layout(document: PageSetup?, setting: PaperSize) -> PageSetup {
        let paper = setting == .automatic ? document?.paper ?? setting.size : setting.size
        var page = document ?? PageSetup(paper: paper, margin: defaultMargin)
        page.paper = paper
        return page.isUsable ? page : PageSetup(paper: paper, margin: defaultMargin)
    }
}
