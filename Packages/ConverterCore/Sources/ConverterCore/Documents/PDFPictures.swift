import AppKit
import PDFKit

/// The pictures on a PDF page that aren't text: signatures, logos, photos and drawings.
///
/// A PDF can hold a picture as an image, or draw it with lines and curves, as Preview does with
/// a signature. Either way it isn't text, so it's found by looking: the page is drawn, its text
/// is painted over in white, and whatever ink is left is cut out in bands from top to bottom.
/// Long straight lines, such as table borders and lines under headings, are left out, so they
/// don't come across as pictures.
enum PDFPictures {
    /// A picture cut from the page, and where it was, in page coordinates.
    struct Picture {
        let image: CGImage
        let rect: CGRect
    }

    /// Pixels per point: pictures are cut at twice the page's size, so they stay sharp.
    static let scale = 2.0

    /// The pictures on `page`, from top to bottom, leaving out the text in `textRects`.
    static func pictures(on page: PDFPage, textRects: [CGRect]) -> [Picture] {
        // Turned pages would need their pictures turned too; they keep only their text.
        guard page.rotation % 360 == 0 else { return [] }
        let box = page.bounds(for: .cropBox)
        let width = Int((box.width * scale).rounded())
        let height = Int((box.height * scale).rounded())
        guard width > 0, height > 0, width * height <= PDFConverter.maximumPixels,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return [] }

        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        page.draw(with: .cropBox, to: context)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        for rect in textRects {
            context.fill(rect.insetBy(dx: -1, dy: -1))
        }
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self), let page = context.makeImage() else {
            return []
        }

        var ink = InkMap(pixels: pixels, width: width, height: height)
        ink.removeStraightLines(longerThan: (horizontal: width * 2 / 5, vertical: Int(60 * scale)))
        return ink.bands(joiningGapsUpTo: Int(8 * scale)).compactMap { band in
            guard let columns = ink.columns(inRows: band),
                Double(band.count) >= 8 * scale, Double(columns.count) >= 16 * scale,
                ink.count(inRows: band) >= 40
            else { return nil }
            let padding = Int(2 * scale)
            let crop = CGRect(
                x: max(columns.lowerBound - padding, 0), y: max(band.lowerBound - padding, 0),
                width: min(columns.count + padding * 2, width), height: min(band.count + padding * 2, height))
            guard let image = page.cropping(to: crop) else { return nil }
            // Image rows count down from the top; page coordinates count up from the bottom.
            let rect = CGRect(
                x: box.minX + crop.minX / scale, y: box.maxY - crop.maxY / scale, width: crop.width / scale,
                height: crop.height / scale)
            return Picture(image: image, rect: rect)
        }
    }

    /// `picture` as an attachment that Word, RTFD and HTML writers can save: a PNG at the
    /// resolution it was cut at, so it shows at its size on the page.
    static func attachment(for picture: Picture, number: Int) -> NSAttributedString? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        let dpi = 72 * scale
        CGImageDestinationAddImage(
            destination, picture.image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        let file = FileWrapper(regularFileWithContents: data as Data)
        file.preferredFilename = "picture \(number).png"
        let attachment = NSTextAttachment(fileWrapper: file)
        attachment.bounds = CGRect(origin: .zero, size: picture.rect.size)
        return NSAttributedString(attachment: attachment)
    }
}

/// Which pixels of a drawn page hold ink: anything clearly darker than white.
private struct InkMap {
    private var ink: [Bool]
    let width: Int
    let height: Int

    init(pixels: UnsafePointer<UInt8>, width: Int, height: Int) {
        self.width = width
        self.height = height
        ink = (0..<width * height).map { index in
            let pixel = pixels + index * 4
            return min(pixel[0], pixel[1], pixel[2]) < 200
        }
    }

    private func has(_ row: Int, _ column: Int) -> Bool { ink[row * width + column] }

    /// Clears straight runs of ink longer than the limits: rules and borders, not pictures.
    mutating func removeStraightLines(longerThan limits: (horizontal: Int, vertical: Int)) {
        var cleared: [Int] = []
        for row in 0..<height {
            var start = 0
            while start < width {
                guard has(row, start) else {
                    start += 1
                    continue
                }
                var end = start
                while end < width && has(row, end) { end += 1 }
                if end - start > limits.horizontal {
                    cleared += (start..<end).map { row * width + $0 }
                }
                start = end
            }
        }
        for column in 0..<width {
            var start = 0
            while start < height {
                guard has(start, column) else {
                    start += 1
                    continue
                }
                var end = start
                while end < height && has(end, column) { end += 1 }
                if end - start > limits.vertical {
                    cleared += (start..<end).map { $0 * width + column }
                }
                start = end
            }
        }
        for index in cleared {
            ink[index] = false
        }
    }

    /// Runs of rows with ink, top to bottom, joining runs separated by small gaps.
    func bands(joiningGapsUpTo gap: Int) -> [Range<Int>] {
        var bands: [Range<Int>] = []
        var current: Range<Int>?
        for row in 0..<height where (0..<width).contains(where: { has(row, $0) }) {
            if let open = current, row - open.upperBound <= gap {
                current = open.lowerBound..<(row + 1)
            } else {
                if let open = current { bands.append(open) }
                current = row..<(row + 1)
            }
        }
        if let open = current { bands.append(open) }
        return bands
    }

    /// The columns between the first and last with ink in `rows`.
    func columns(inRows rows: Range<Int>) -> Range<Int>? {
        let used = (0..<width).filter { column in rows.contains { has($0, column) } }
        guard let first = used.first, let last = used.last else { return nil }
        return first..<(last + 1)
    }

    func count(inRows rows: Range<Int>) -> Int {
        rows.reduce(0) { total, row in total + (0..<width).filter { has(row, $0) }.count }
    }
}
