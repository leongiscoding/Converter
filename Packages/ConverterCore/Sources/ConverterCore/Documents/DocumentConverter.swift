import AppKit

/// Converts text documents: plain text, RTF, HTML, Word (DOCX, and DOC for reading) and
/// OpenDocument, to each other and to PDF.
///
/// It uses Apple's text system, the same one TextEdit uses. Words, fonts, bold and italic,
/// colours, paragraphs and lists come across. Complex Word layouts such as columns, text boxes
/// and some tables may not.
public struct DocumentConverter: Converter {
    public init() {}

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard input.family == .document, let source = DocumentKind.reading(input.contentType) else { return [] }
        let formats = DocumentKind.writable
            .filter { $0.type != source.type }
            .compactMap(\.format)
        return formats + [DocumentFormats.pdf]
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard let source = DocumentKind.reading(input.contentType) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        let text = try await DocumentReader.read(input, as: source)
        try Task.checkCancellation()
        progress(0.3)

        if format == DocumentFormats.pdf {
            try DocumentWriter.writePDF(
                text, pageSize: options.paperSize.size, to: destination,
                progress: { progress(0.3 + 0.7 * $0) })
        } else if let target = DocumentKind.writing(format) {
            try DocumentWriter.write(text, as: target, to: destination)
        } else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
    }
}
