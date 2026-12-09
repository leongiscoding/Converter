import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Opens images and prepares their pixels for writing: upright, and on white when the target
/// can't store transparency.
enum ImageReader {
    /// The types ImageIO can read on this Mac.
    static let readableTypes: [UTType] =
        (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }

    static func canRead(_ type: UTType) -> Bool {
        readableTypes.contains { type.conforms(to: $0) }
    }

    /// Opens the image at `url`. ImageIO looks at the file's content, not its extension, so a PNG
    /// named "photo.jpg" still opens, and a damaged or fake image is refused here, as is one with
    /// more than `maximumPixels`.
    static func open(_ url: URL, maximumPixels: Int = maximumPixels) throws -> ImageFile {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
            CGImageSourceGetType(source) != nil,
            CGImageSourceGetCount(source) > 0
        else {
            throw ConversionError.unreadableFile(url, reason: "It isn't an image, or it's damaged.")
        }
        let file = ImageFile(url: url, source: source)
        // The size is in the file's header, so it's checked before anything is decoded.
        let properties = file.properties(at: file.primaryIndex)
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        if width * height > maximumPixels {
            throw ConversionError.unsupportedInput(
                url,
                reason: "It's too large to convert on this Mac: \(width) × \(height) pixels. The limit is about "
                    + "\(maximumPixels / 1_000_000) megapixels.")
        }
        guard CGImageSourceGetStatus(source) == .statusComplete else {
            throw ConversionError.unreadableFile(url, reason: "It isn't an image, or it's damaged.")
        }
        return file
    }

    /// The largest image converted, in pixels. Converting takes about 8 bytes of memory per pixel
    /// (200 megapixels use 1.5 GB), so the limit keeps a conversion within a quarter of this Mac's
    /// memory: at least 200 megapixels, at most 1,000.
    static var maximumPixels: Int {
        let affordable = Int(ProcessInfo.processInfo.physicalMemory / 4 / 8)
        return min(max(affordable, 200_000_000), 1_000_000_000)
    }
}

/// An opened image file. It can hold several images: the frames of an animation, or the pages
/// of a TIFF.
struct ImageFile {
    let url: URL
    let source: CGImageSource

    var frameCount: Int { CGImageSourceGetCount(source) }

    /// The image a viewer shows first. Usually 0, but some HEIC files store others before it.
    var primaryIndex: Int { CGImageSourceGetPrimaryImageIndex(source) }

    /// An animation has several frames and a delay between them, unlike a multi-page TIFF.
    var isAnimated: Bool { frameCount > 1 && delay(ofFrame: 0) != nil }

    /// The image's details: size, colour profile, camera settings, location and so on.
    func properties(at index: Int) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
    }

    /// The pixels of image `index`, as stored in the file.
    func image(at index: Int) throws -> CGImage {
        guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
            throw ConversionError.unreadableFile(url, reason: "Its pixels couldn't be read.")
        }
        return image
    }

    /// The EXIF orientation of image `index`, from 1 (upright) to 8.
    func orientation(at index: Int) -> Int {
        let value = properties(at: index)[kCGImagePropertyOrientation] as? Int ?? 1
        return (1...8).contains(value) ? value : 1
    }

    /// How long frame `index` of an animation stays on screen, in seconds, or `nil` if the file
    /// isn't an animation.
    func delay(ofFrame index: Int) -> Double? {
        let properties = properties(at: index)
        // Each animated format keeps its timing in its own dictionary. The "unclamped" value is
        // the one the file asked for; the other may have been raised to a minimum.
        let formats: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (
                kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime,
                kCGImagePropertyHEICSDelayTime
            ),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        ]
        for (dictionary, unclamped, clamped) in formats {
            guard let timing = properties[dictionary] as? [CFString: Any] else { continue }
            if let delay = timing[unclamped] as? Double ?? timing[clamped] as? Double, delay > 0 {
                return delay
            }
        }
        return nil
    }

    /// How many times an animation repeats; 0 means forever.
    var loopCount: Int {
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] ?? [:]
        let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        return gif?[kCGImagePropertyGIFLoopCount] as? Int ?? png?[kCGImagePropertyAPNGLoopCount] as? Int ?? 0
    }

    /// The size of image `index` as a PDF page, in points (1/72 inch), using its resolution.
    /// A 3000-pixel-wide photo at 300 dpi becomes a 10-inch-wide page.
    func pageSize(of image: CGImage, at index: Int) -> CGSize {
        let dpi = properties(at: index)[kCGImagePropertyDPIWidth] as? Double ?? 72
        let scale = dpi > 0 ? 72 / dpi : 1
        return CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
    }

    /// Image `index`, turned upright, and put on white if `opaque` is set.
    ///
    /// When nothing needs to change, the stored pixels are returned untouched, so bit depth and
    /// colour are kept exactly.
    func uprightImage(at index: Int, opaque: Bool) throws -> CGImage {
        let image = try image(at: index)
        let orientation = orientation(at: index)
        let flatten = opaque && image.hasTransparency
        if orientation == 1 && !flatten {
            return image
        }
        guard let redrawn = Self.redraw(image, orientation: orientation, opaque: flatten) else {
            throw ConversionError.encoderFailed("The image couldn't be turned upright.")
        }
        return redrawn
    }

    /// Draws `image` into a new bitmap, applying `orientation`, optionally on white.
    private static func redraw(_ image: CGImage, orientation: Int, opaque: Bool) -> CGImage? {
        let width = image.width
        let height = image.height
        // Orientations 5 to 8 turn the image a quarter turn, so width and height swap.
        let turns = orientation >= 5
        let canvasWidth = turns ? height : width
        let canvasHeight = turns ? width : height

        // Keep 16-bit images at 16 bits, and keep wide colour (such as Display P3).
        let deep = image.bitsPerComponent > 8
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        let byteOrder: CGBitmapInfo = deep ? .byteOrder16Little : []
        let colorSpace =
            image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let colorSpace,
            let context = CGContext(
                data: nil, width: canvasWidth, height: canvasHeight,
                bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0, space: colorSpace,
                bitmapInfo: alpha.rawValue | byteOrder.rawValue)
        else { return nil }

        if opaque {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
        }
        context.concatenate(transform(for: orientation, width: Double(width), height: Double(height)))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// The transform that turns stored pixels into what a viewer shows, for each EXIF
    /// orientation. Core Graphics measures y upwards from the bottom-left corner.
    ///
    /// A transform maps a stored point (x, y) to (a·x + c·y + tx, b·x + d·y + ty).
    static func transform(for orientation: Int, width w: Double, height h: Double) -> CGAffineTransform {
        switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)  // mirrored left to right
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)  // upside down
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)  // mirrored top to bottom
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)  // mirrored along the diagonal
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)  // needs a quarter turn clockwise
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)  // mirrored along the other diagonal
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)  // needs a quarter turn anticlockwise
        default: .identity
        }
    }
}

extension CGImage {
    /// Whether the image has an alpha channel, so some pixels may be see-through.
    var hasTransparency: Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo)
    }
}
