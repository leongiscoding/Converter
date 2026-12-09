import AppKit
import PDFKit

/// The styled text of a PDF, in reading order, with lines joined back into paragraphs.
///
/// A PDF doesn't store paragraphs: only lines of letters at positions on the page. PDFKit gives
/// back each line with its fonts. Lines are joined into one paragraph until one of these says
/// a new one starts:
///
/// - the gap to the next line is clearly bigger than the page's usual line spacing
/// - the line stops well short of the right edge (the end of a paragraph, or a heading)
/// - the text size changes (a heading and the text under it)
/// - the next line starts with a bullet or a number, as list items do
///
/// Pictures that aren't text, such as signatures and logos, are cut out of the page
/// (`PDFPictures`) and put between the paragraphs where they were. Page layout and columns
/// aren't kept.
enum PDFText {
    static func styledText(of document: PDFDocument, progress: ProgressHandler) throws -> NSAttributedString {
        let result = NSMutableAttributedString()
        var pictureNumber = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            if let page = document.page(at: index) {
                let pageText = autoreleasepool { paragraphs(of: page, pictureNumber: &pictureNumber) }
                if pageText.length > 0 {
                    if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
                    result.append(pageText)
                }
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
        return result
    }

    private struct Line {
        let text: NSAttributedString
        let bounds: CGRect
        let size: CGFloat
    }

    private static func paragraphs(of page: PDFPage, pictureNumber: inout Int) -> NSAttributedString {
        let selections = page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? []
        let lines: [Line] = selections.compactMap {
            guard let text = $0.attributedString else { return nil }
            let trimmed = trimmed(text)
            guard trimmed.length > 0 else { return nil }
            return Line(text: trimmed, bounds: $0.bounds(for: page), size: mainSize(of: trimmed))
        }
        var pictures = PDFPictures.pictures(on: page, textRects: selections.map { $0.bounds(for: page) })
        let result = NSMutableAttributedString()

        /// Puts the pictures that were higher on the page than `y` (all of them, for `nil`) on
        /// their own lines.
        func addPictures(above y: CGFloat?) {
            while let picture = pictures.first, y.map({ picture.rect.midY > $0 }) ?? true {
                pictures.removeFirst()
                pictureNumber += 1
                guard let attachment = PDFPictures.attachment(for: picture, number: pictureNumber) else { continue }
                if result.length > 0 && !result.string.hasSuffix("\n") {
                    result.append(NSAttributedString(string: "\n"))
                }
                result.append(attachment)
                result.append(NSAttributedString(string: "\n"))
            }
        }
        defer {
            if result.string.hasSuffix("\n") {
                result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1))
            }
        }
        guard !lines.isEmpty else {
            addPictures(above: nil)
            return result
        }

        // The usual distance from one line to the next, and the right edge of the text.
        let steps = zip(lines, lines.dropFirst()).map { $0.bounds.minY - $1.bounds.minY }.filter { $0 > 0 }.sorted()
        let usualStep = steps.isEmpty ? 0 : steps[steps.count / 2]
        let left = lines.map(\.bounds.minX).min() ?? 0
        let right = lines.map(\.bounds.maxX).max() ?? 0

        for (index, line) in lines.enumerated() {
            addPictures(above: line.bounds.midY)
            var text = line.text
            guard index + 1 < lines.count else {
                result.append(text)
                addPictures(above: nil)
                break
            }
            let next = lines[index + 1]
            let step = line.bounds.minY - next.bounds.minY
            let pictureFollows = pictures.first.map { $0.rect.midY > next.bounds.midY } ?? false
            let endsParagraph =
                pictureFollows || step <= 0 || (usualStep > 0 && step > usualStep * 1.35)
                || line.bounds.maxX < right - (right - left) * 0.15
                || abs(line.size - next.size) > 0.5
                || startsListItem(next.text.string)
            if endsParagraph {
                result.append(text)
                result.append(
                    NSAttributedString(
                        string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
            } else if text.string.hasSuffix("-"), let first = next.text.string.first, first.isLowercase,
                text.length > 1
            {
                // A word split at the end of the line: join it back together.
                text = text.attributedSubstring(from: NSRange(location: 0, length: text.length - 1))
                result.append(text)
            } else {
                result.append(text)
                result.append(
                    NSAttributedString(
                        string: " ", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
            }
        }
        return result
    }

    /// The line without the line break and spaces at its ends.
    private static func trimmed(_ text: NSAttributedString) -> NSAttributedString {
        let string = text.string as NSString
        var start = 0
        var end = string.length
        let space = CharacterSet.whitespacesAndNewlines
        while start < end, let scalar = Unicode.Scalar(string.character(at: start)), space.contains(scalar) {
            start += 1
        }
        while end > start, let scalar = Unicode.Scalar(string.character(at: end - 1)), space.contains(scalar) {
            end -= 1
        }
        return text.attributedSubstring(from: NSRange(location: start, length: end - start))
    }

    /// The size most of the line's letters are set in.
    private static func mainSize(of text: NSAttributedString) -> CGFloat {
        var counts: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            counts[(value as? NSFont)?.pointSize ?? 0, default: 0] += range.length
        }
        return counts.max { $0.value < $1.value }?.key ?? 0
    }

    private static func startsListItem(_ line: String) -> Bool {
        if let first = line.first, "•◦▪●○■–-*".contains(first) {
            return true
        }
        return line.range(of: #"^(\d{1,3}|[a-zA-Z])[.)]\s"#, options: .regularExpression) != nil
    }
}
