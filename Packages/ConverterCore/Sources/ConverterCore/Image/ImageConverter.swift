import Foundation
import UniformTypeIdentifiers

/// Converts images between formats, and turns an image into a one-page PDF.
///
/// It reads anything ImageIO can (JPEG, PNG, HEIC, AVIF, TIFF, GIF, BMP, WebP and more) and
/// writes the formats in `ImageFormats` that this Mac supports. Photos come out upright, see-through
/// areas go on white for formats without transparency, and animations stay animated when
/// converted to GIF.
public struct ImageConverter: Converter {
    public init() {}

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard Self.canRead(input) else { return [] }
        // Converting a JPEG to JPEG would only lose quality, so a file's own format isn't offered.
        return ImageTarget.available
            .filter { !input.contentType.conforms(to: $0.type) }
            .map(\.format)
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard let target = ImageTarget.target(for: format) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        if target.type == .pdf {
            try ImageWriter.writePDF(of: [input.url], to: destination, progress: progress)
            return
        }

        let file = try ImageReader.open(input.url)
        try Task.checkCancellation()
        if target.type == .gif && file.isAnimated {
            try ImageWriter.writeAnimatedGIF(file, to: destination, progress: progress)
        } else {
            try ImageWriter.writeStill(file, as: target, options: options, to: destination)
        }
    }

    /// Whether `input` is an image this Mac can read.
    static func canRead(_ input: InputFile) -> Bool {
        input.family == .image && ImageReader.canRead(input.contentType)
    }
}

/// Combines several images into one PDF, a page each, in the order given.
public struct ImagePDFCombiner: CombiningConverter {
    public init() {}

    public func combinedFormats(for inputs: [InputFile]) -> [OutputFormat] {
        guard inputs.count > 1, inputs.allSatisfy(ImageConverter.canRead) else { return [] }
        return [ImageFormats.combinedPDF]
    }

    public func combine(
        _ inputs: [InputFile],
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard format == ImageFormats.combinedPDF else {
            throw ConversionError.unsupportedConversion(
                fileName: "These \(inputs.count) files", format: format.displayName)
        }
        try ImageWriter.writePDF(of: inputs.map(\.url), to: destination, progress: progress)
    }
}
