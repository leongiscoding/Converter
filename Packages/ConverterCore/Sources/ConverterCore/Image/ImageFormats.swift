import ImageIO
import UniformTypeIdentifiers

/// The formats images can be converted to.
public enum ImageFormats {
    public static let jpeg = OutputFormat(id: "jpeg", displayName: "JPEG", fileExtension: "jpg", family: .image)
    public static let png = OutputFormat(id: "png", displayName: "PNG", fileExtension: "png", family: .image)
    public static let heic = OutputFormat(id: "heic", displayName: "HEIC", fileExtension: "heic", family: .image)
    public static let avif = OutputFormat(id: "avif", displayName: "AVIF", fileExtension: "avif", family: .image)
    public static let tiff = OutputFormat(id: "tiff", displayName: "TIFF", fileExtension: "tiff", family: .image)
    public static let gif = OutputFormat(id: "gif", displayName: "GIF", fileExtension: "gif", family: .image)
    public static let bmp = OutputFormat(id: "bmp", displayName: "BMP", fileExtension: "bmp", family: .image)
    public static let jpeg2000 = OutputFormat(
        id: "jpeg2000", displayName: "JPEG 2000", fileExtension: "jp2", family: .image)
    public static let psd = OutputFormat(id: "psd", displayName: "PSD", fileExtension: "psd", family: .image)
    public static let tga = OutputFormat(id: "tga", displayName: "TGA", fileExtension: "tga", family: .image)
    /// A Windows icon. Icons only come in set sizes, so the image is made square and scaled.
    public static let ico = OutputFormat(id: "ico", displayName: "ICO (icon)", fileExtension: "ico", family: .image)
    /// A Mac icon. Icons only come in set sizes, so the image is made square and scaled.
    public static let icns = OutputFormat(
        id: "icns", displayName: "ICNS (Mac icon)", fileExtension: "icns", family: .image)
    /// One image as a one-page PDF.
    public static let pdf = OutputFormat(id: "pdf", displayName: "PDF", fileExtension: "pdf", family: .pdf)
    /// Several images as one PDF, a page each.
    public static let combinedPDF = OutputFormat(
        id: "combined-pdf", displayName: "Combined PDF", fileExtension: "pdf", family: .pdf)
}

/// An image format together with what the writer needs to know about it.
struct ImageTarget: Sendable {
    let format: OutputFormat
    let type: UTType
    /// Whether the format can store see-through pixels. If not, they are put on white.
    let supportsTransparency: Bool
    /// Whether the format throws detail away to save space, so the quality setting applies.
    let isLossy: Bool
    /// For icons: the sizes an icon file holds. Empty for every other format, which keeps the
    /// image's own size.
    var iconSizes: [IconSize] = []

    /// One picture in an icon file: its width and height in pixels, and its resolution. A Mac
    /// icon marks its double-resolution ("@2x") pictures with 144 dots per inch.
    struct IconSize: Sendable, Equatable {
        let pixels: Int
        var dpi = 72
    }

    /// Every image format the app knows how to write, in the order the app shows them.
    static let all: [ImageTarget] = {
        var targets = [
            ImageTarget(format: ImageFormats.jpeg, type: .jpeg, supportsTransparency: false, isLossy: true),
            ImageTarget(format: ImageFormats.png, type: .png, supportsTransparency: true, isLossy: false),
            ImageTarget(format: ImageFormats.heic, type: .heic, supportsTransparency: true, isLossy: true),
            ImageTarget(format: ImageFormats.tiff, type: .tiff, supportsTransparency: true, isLossy: false),
            ImageTarget(format: ImageFormats.gif, type: .gif, supportsTransparency: true, isLossy: false),
            ImageTarget(format: ImageFormats.bmp, type: .bmp, supportsTransparency: false, isLossy: false),
            ImageTarget(format: ImageFormats.pdf, type: .pdf, supportsTransparency: true, isLossy: false),
        ]
        // Less common formats come after PDF, so the wheel's first ring keeps the everyday ones.
        let more: [(OutputFormat, String, Bool, Bool, [IconSize])] = [
            (ImageFormats.jpeg2000, "public.jpeg-2000", true, true, []),
            (ImageFormats.psd, "com.adobe.photoshop-image", true, false, []),
            (ImageFormats.tga, "com.truevision.tga-image", true, false, []),
            (ImageFormats.ico, "com.microsoft.ico", true, false, [16, 32, 48, 256].map { IconSize(pixels: $0) }),
            (
                ImageFormats.icns, "com.apple.icns", true, false,
                [
                    IconSize(pixels: 16), IconSize(pixels: 32), IconSize(pixels: 32, dpi: 144),
                    IconSize(pixels: 64, dpi: 144), IconSize(pixels: 128), IconSize(pixels: 256),
                    IconSize(pixels: 256, dpi: 144), IconSize(pixels: 512), IconSize(pixels: 512, dpi: 144),
                    IconSize(pixels: 1024, dpi: 144),
                ]
            ),
        ]
        for (format, identifier, transparency, lossy, sizes) in more {
            if let type = UTType(identifier) {
                targets.append(
                    ImageTarget(
                        format: format, type: type, supportsTransparency: transparency, isLossy: lossy,
                        iconSizes: sizes))
            }
        }
        // AVIF has no named constant in `UTType`.
        if let avif = UTType("public.avif") {
            targets.insert(
                ImageTarget(format: ImageFormats.avif, type: avif, supportsTransparency: true, isLossy: true), at: 3)
        }
        return targets
    }()

    /// The formats this Mac can actually write. ImageIO is asked, rather than assumed, because
    /// support varies between macOS versions. PDF is written separately and always works.
    static let available: [ImageTarget] = {
        let writable = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        return all.filter { $0.type == .pdf || writable.contains($0.type.identifier) }
    }()

    /// The target for `format`, if this Mac can write it.
    static func target(for format: OutputFormat) -> ImageTarget? {
        available.first { $0.format == format }
    }
}
