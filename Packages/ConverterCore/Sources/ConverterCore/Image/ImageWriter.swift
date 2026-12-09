import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes images to files: still images, animated GIFs and PDFs.
enum ImageWriter {
    /// Writes the main image of `file` to `destination` in the format of `target`.
    static func writeStill(
        _ file: ImageFile, as target: ImageTarget, options: ConversionOptions, to destination: URL
    ) throws {
        let index = file.primaryIndex
        let image = try file.uprightImage(at: index, opaque: !target.supportsTransparency)
        if !target.iconSizes.isEmpty {
            try writeIcon(image, as: target, to: destination)
            return
        }
        let properties = metadata(from: file.properties(at: index), keep: options.keepMetadata)
        try write(image, as: target, options: options, properties: properties, to: destination)
    }

    /// Writes `image` as an icon holding each of the target's sizes up to the image's own size
    /// (at least the smallest). The image is centred on a see-through square first, so it isn't
    /// stretched.
    static func writeIcon(_ image: CGImage, as target: ImageTarget, to destination: URL) throws {
        let side = max(image.width, image.height)
        var sizes = target.iconSizes.filter { $0.pixels <= side }
        if sizes.isEmpty, let smallest = target.iconSizes.first {
            sizes = [smallest]
        }
        let file = try create(destination, type: target.type, frames: sizes.count)
        for size in sizes {
            let square = try squared(image, to: size.pixels)
            let resolution = [kCGImagePropertyDPIWidth: size.dpi, kCGImagePropertyDPIHeight: size.dpi]
            CGImageDestinationAddImage(file, square, resolution as CFDictionary)
        }
        try finish(file, as: target.format)
    }

    /// `image` scaled to fit a `pixels` × `pixels` square, centred, with see-through edges.
    private static func squared(_ image: CGImage, to pixels: Int) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ConversionError.encoderFailed("The icon couldn't be drawn.") }
        let scale = Double(pixels) / Double(max(image.width, image.height))
        let width = Double(image.width) * scale
        let height = Double(image.height) * scale
        context.interpolationQuality = .high
        context.draw(
            image,
            in: CGRect(x: (Double(pixels) - width) / 2, y: (Double(pixels) - height) / 2, width: width, height: height))
        guard let square = context.makeImage() else {
            throw ConversionError.encoderFailed("The icon couldn't be drawn.")
        }
        return square
    }

    /// Writes `image` to `destination` in the format of `target`, with `properties` as its details.
    static func write(
        _ image: CGImage, as target: ImageTarget, options: ConversionOptions, properties: [CFString: Any],
        to destination: URL
    ) throws {
        let destinationFile = try create(destination, type: target.type, frames: 1)
        var properties = properties
        if target.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = options.imageQuality
        }
        if target.type == .tiff {
            // LZW compression: lossless, and much smaller than ImageIO's uncompressed default.
            var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = 5
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        CGImageDestinationAddImage(destinationFile, image, properties as CFDictionary)
        try finish(destinationFile, as: target.format)
    }

    /// Writes every frame of the animation in `file` to an animated GIF, keeping each frame's
    /// timing and the number of repeats.
    static func writeAnimatedGIF(_ file: ImageFile, to destination: URL, progress: ProgressHandler) throws {
        let destinationFile = try create(destination, type: .gif, frames: file.frameCount)
        let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: file.loopCount]]
        CGImageDestinationSetProperties(destinationFile, loop as CFDictionary)

        for index in 0..<file.frameCount {
            try Task.checkCancellation()
            let frame = try file.image(at: index)
            let delay = file.delay(ofFrame: index) ?? 0.1
            let timing = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
            CGImageDestinationAddImage(destinationFile, frame, timing as CFDictionary)
            progress(Double(index + 1) / Double(file.frameCount))
        }
        try finish(destinationFile, as: ImageFormats.gif)
    }

    /// Writes the image files at `urls` into one PDF at `destination`, one page each, in order.
    ///
    /// Each page is the size of its image at the image's resolution. Images are read one at a
    /// time, so a long list doesn't fill up memory.
    static func writePDF(of urls: [URL], to destination: URL, progress: ProgressHandler) throws {
        var noDefaultPage = CGRect.zero
        guard let context = CGContext(destination as CFURL, mediaBox: &noDefaultPage, nil) else {
            throw ConversionError.encoderFailed("The PDF couldn't be created.")
        }
        for (position, url) in urls.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let file = try ImageReader.open(url)
                let image = try file.uprightImage(at: file.primaryIndex, opaque: false)
                var page = CGRect(origin: .zero, size: file.pageSize(of: image, at: file.primaryIndex))
                context.beginPage(mediaBox: &page)
                context.draw(image, in: page)
                context.endPage()
            }
            progress(Double(position + 1) / Double(urls.count))
        }
        context.closePDF()
    }

    /// The details to copy into the new file.
    ///
    /// The orientation is always set to upright, because the pixels have already been turned.
    /// The resolution is always kept. Camera details, dates and location are kept only if `keep`
    /// is set.
    static func metadata(from source: [CFString: Any], keep: Bool) -> [CFString: Any] {
        var result: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            result[key] = source[key]
        }
        guard keep else { return result }

        for key in [
            kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary,
            kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary,
        ] {
            result[key] = source[key]
        }
        if var exif = result[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            // The stored size is out of date once a turned image swaps width and height.
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            result[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = source[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            result[kCGImagePropertyTIFFDictionary] = tiff
        }
        return result
    }

    private static func create(_ url: URL, type: UTType, frames: Int) throws -> CGImageDestination {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil)
        else {
            throw ConversionError.encoderFailed(
                "This Mac can't write \(type.preferredFilenameExtension ?? "this format").")
        }
        return destination
    }

    private static func finish(_ destination: CGImageDestination, as format: OutputFormat) throws {
        guard CGImageDestinationFinalize(destination) else {
            throw ConversionError.encoderFailed("The image couldn't be saved as \(format.displayName).")
        }
    }
}
