import CoreGraphics
import Foundation
import ImageIO
import PDFKit

/// Converts PDFs to plain text; to Word, RTF or Markdown (the words and their styling, in
/// paragraphs, without the page layout); and to images: one per page.
///
/// A one-page PDF becomes one image next to the original. A longer one becomes a folder named
/// after it, such as "report (pages)", holding "page 1.png", "page 2.png" and so on, so the pages
/// arrive together in one step and don't spill across the folder.
public struct PDFConverter: Converter {
    /// The largest page image made, in pixels, so a giant poster page can't use up all memory.
    static let maximumPixels = 200_000_000

    /// The editable formats a PDF's words can be put into.
    static let documentFormats = [DocumentFormats.docx, DocumentFormats.rtf, DocumentFormats.markdown]

    public init() {}

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard input.family == .pdf else { return [] }
        let pageFormats = [ImageFormats.png, ImageFormats.jpeg, ImageFormats.heic, ImageFormats.tiff]
            .filter { ImageTarget.target(for: $0) != nil }
        return [DocumentFormats.plainText] + Self.documentFormats + pageFormats
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        let document = try Self.open(input.url)
        if format == DocumentFormats.plainText {
            try Self.writeText(of: document, from: input.url, to: destination)
        } else if Self.documentFormats.contains(format), let kind = DocumentKind.writing(format) {
            try Self.writeDocument(of: document, as: kind, from: input.url, to: destination, progress: progress)
        } else if let target = ImageTarget.target(for: format) {
            try Self.writePages(
                of: document, as: target, options: options, input: input, destination: destination, progress: progress)
        } else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
    }

    /// Opens the PDF at `url`, refusing damaged, locked and empty files.
    static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw ConversionError.unreadableFile(url, reason: "It isn't a PDF, or it's damaged.")
        }
        guard !document.isLocked else {
            throw ConversionError.unreadableFile(url, reason: "It's protected with a password.")
        }
        guard document.pageCount > 0 else {
            throw ConversionError.unreadableFile(url, reason: "It has no pages.")
        }
        return document
    }

    private static func writeText(of document: PDFDocument, from url: URL, to destination: URL) throws {
        let text = document.string ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversionError.unsupportedInput(
                url, reason: "It has no text to copy. It may be a scan, which is a picture of text.")
        }
        try Data(text.utf8).write(to: destination)
    }

    /// Writes the PDF's words, with their fonts and in paragraphs, as an editable document on
    /// the PDF's paper size.
    private static func writeDocument(
        of document: PDFDocument, as kind: DocumentKind, from url: URL, to destination: URL,
        progress: @escaping ProgressHandler
    ) throws {
        let text = try PDFText.styledText(of: document, progress: { progress($0 * 0.9) })
        // Pictures alone (a scan) don't count: there must be words to edit.
        let words = text.string.replacingOccurrences(of: "\u{FFFC}", with: "")
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversionError.unsupportedInput(
                url, reason: "It has no text to copy. It may be a scan, which is a picture of text.")
        }
        let paper = document.page(at: 0)?.bounds(for: .mediaBox).size
        let page = paper.map { PageSetup(paper: $0, margin: PageSetup.defaultMargin) }.flatMap {
            $0.isUsable ? $0 : nil
        }
        try DocumentWriter.write(text, as: kind, page: page, to: destination)
        progress(1)
    }

    private static func writePages(
        of document: PDFDocument,
        as target: ImageTarget,
        options: ConversionOptions,
        input: InputFile,
        destination: URL,
        progress: ProgressHandler
    ) throws {
        let dpi = Double(options.pageResolution)
        let properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]

        if document.pageCount == 1, let page = document.page(at: 0) {
            let image = try render(page, dpi: dpi, opaque: !target.supportsTransparency)
            try ImageWriter.write(image, as: target, options: options, properties: properties, to: destination)
            return
        }

        let folderName = OutputNamer.name(base: "\(input.baseName) (pages)", fileExtension: "", attempt: 1)
        let folder = destination.deletingLastPathComponent().appending(path: folderName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            try autoreleasepool {
                let image = try render(page, dpi: dpi, opaque: !target.supportsTransparency)
                let file = folder.appending(path: "page \(index + 1).\(target.format.fileExtension)")
                try ImageWriter.write(image, as: target, options: options, properties: properties, to: file)
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
    }

    /// Draws `page` as an image at `dpi`, turned the way the PDF says to show it, on white.
    static func render(_ page: PDFPage, dpi: Double, opaque: Bool) throws -> CGImage {
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let pageSize = turned ? CGSize(width: box.height, height: box.width) : box.size
        let scale = dpi / 72
        let width = Int((pageSize.width * scale).rounded())
        let height = Int((pageSize.height * scale).rounded())
        guard width > 0, height > 0, width * height <= maximumPixels else {
            throw ConversionError.encoderFailed("A page is too large to turn into an image at \(Int(dpi)) dpi.")
        }

        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: alpha.rawValue)
        else {
            throw ConversionError.encoderFailed("There isn't enough memory to draw the page.")
        }
        // Pages are drawn on white, as a PDF viewer shows them, even for formats with transparency.
        context.setFillColor(CGColor(colorSpace: space, components: [1, 1, 1, 1]) ?? CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.transform(context, for: .cropBox)  // Applies the page's rotation and position.
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else {
            throw ConversionError.encoderFailed("The page couldn't be drawn.")
        }
        return image
    }
}
