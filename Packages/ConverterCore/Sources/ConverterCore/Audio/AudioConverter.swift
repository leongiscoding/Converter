import AudioToolbox
import Foundation

/// Converts audio files between formats.
///
/// It reads anything Core Audio can (MP3, AAC, Apple Lossless, FLAC, WAV, AIFF, CAF) and writes
/// M4A (AAC or Apple Lossless), WAV, AIFF, FLAC and CAF. The sample rate, channels and bit depth
/// are kept wherever the target allows, so a 24-bit recording stays 24-bit. Title, artist and
/// album are kept in M4A and CAF, the formats Core Audio can tag.
public struct AudioConverter: Converter {
    public init() {}

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard input.family == .audio, AudioSource.canRead(input.contentType) else { return [] }
        var sourceCodec: AudioFormatID??  // Looked up only if needed: it means opening the file.
        return AudioTarget.all.filter { target in
            guard input.contentType.conforms(to: target.type) else { return true }
            // Same kind of file. M4A holds either AAC or Apple Lossless, so offer the other one.
            guard target.type == .mpeg4Audio else { return false }
            if sourceCodec == nil {
                sourceCodec = AudioSource.codec(of: input.url)
            }
            guard let codec = sourceCodec ?? nil else { return true }
            return codec != target.codec
        }
        .map(\.format)
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard let target = AudioTarget.target(for: format) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        let source = try AudioSource(url: input.url)
        if target.encoding == .opus {
            try OggOpusWriter.convert(source, options: options, destination: destination, progress: progress)
        } else {
            try AudioWriter.convert(source, to: target, options: options, destination: destination, progress: progress)
        }
    }
}
