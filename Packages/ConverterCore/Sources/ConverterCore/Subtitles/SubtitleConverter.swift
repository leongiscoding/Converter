import UniformTypeIdentifiers

/// The formats subtitles can be converted to.
public enum SubtitleFormats {
    public static let srt = OutputFormat(id: "srt", displayName: "SRT", fileExtension: "srt", family: .subtitles)
    public static let vtt = OutputFormat(id: "vtt", displayName: "WebVTT", fileExtension: "vtt", family: .subtitles)

    /// SRT has no type of its own in macOS, so its type comes from the extension. If an app on
    /// this Mac names one, that type is used instead, and it is the same either way.
    static let srtType = UTType(filenameExtension: "srt")
    static let vttType = UTType("org.w3.webvtt")

    /// Every subtitle file type this app reads.
    static var types: [UTType] { [srtType, vttType].compactMap { $0 } }
}

/// Converts subtitles between SRT and WebVTT, and to plain text with only the words.
///
/// Times, line breaks and the italic, bold and underline tags come across. WebVTT-only details,
/// such as positions, voices and styles, are dropped going to SRT.
public struct SubtitleConverter: Converter {
    public init() {}

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard input.family == .subtitles, let kind = Self.kind(of: input) else { return [] }
        return (kind == .srt ? [SubtitleFormats.vtt] : [SubtitleFormats.srt]) + [DocumentFormats.plainText]
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard let kind = Self.kind(of: input) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        let data: Data
        do {
            data = try Data(contentsOf: input.url)
        } catch {
            throw ConversionError.unreadableFile(input.url, reason: error.localizedDescription)
        }
        let subtitles: Subtitles
        do {
            subtitles = try Subtitles.read(TextDecoder.decode(data), as: kind)
        } catch SubtitleError.notWebVTT {
            throw ConversionError.unreadableFile(
                input.url, reason: "It doesn't start with WEBVTT, as WebVTT files must.")
        } catch {
            throw ConversionError.unreadableFile(input.url, reason: "No subtitles with times were found in it.")
        }
        try Task.checkCancellation()

        let text =
            switch format {
            case SubtitleFormats.srt: subtitles.srt
            case SubtitleFormats.vtt: subtitles.vtt
            case DocumentFormats.plainText: subtitles.plainText
            default:
                throw ConversionError.unsupportedConversion(
                    fileName: input.url.lastPathComponent, format: format.displayName)
            }
        try Data(text.utf8).write(to: destination)
        progress(1)
    }

    private static func kind(of input: InputFile) -> Subtitles.Kind? {
        if let srt = SubtitleFormats.srtType, input.contentType.conforms(to: srt) { return .srt }
        if let vtt = SubtitleFormats.vttType, input.contentType.conforms(to: vtt) { return .vtt }
        return nil
    }
}
