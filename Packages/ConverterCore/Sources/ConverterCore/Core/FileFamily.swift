import UniformTypeIdentifiers

/// The broad kind of a file. It decides which converters can read the file and how the app
/// groups formats.
public enum FileFamily: String, Sendable, CaseIterable {
    case image
    case video
    case audio
    case document
    case pdf
    case subtitles
    case table

    /// The family of files of `contentType`, or `nil` for files this app doesn't convert.
    public init?(contentType: UTType) {
        // PDF is checked first: macOS treats some image types and PDF as related.
        if contentType.conforms(to: .pdf) {
            self = .pdf
        } else if contentType.conforms(to: .image) {
            self = .image
        } else if contentType.conforms(to: .movie) {
            self = .video
        } else if contentType.conforms(to: .audio) {
            self = .audio
        } else if SubtitleFormats.types.contains(where: { contentType.conforms(to: $0) }) {
            self = .subtitles
        } else if contentType.conforms(to: .commaSeparatedText) || contentType.conforms(to: .tabSeparatedText) {
            // Checked before documents: macOS counts CSV and TSV as plain text too.
            self = .table
        } else if Self.documentTypes.contains(where: { contentType.conforms(to: $0) }) {
            self = .document
        } else {
            return nil
        }
    }

    /// Text formats that Apple's text system can read. Word and OpenDocument have no named
    /// constant in `UTType`, so they are looked up by identifier.
    private static let documentTypes: [UTType] =
        [.plainText, .rtf, .html]
        + [
            "org.openxmlformats.wordprocessingml.document",  // .docx
            "com.microsoft.word.doc",  // .doc
            "org.oasis-open.opendocument.text",  // .odt
        ].compactMap { UTType($0) }
}
