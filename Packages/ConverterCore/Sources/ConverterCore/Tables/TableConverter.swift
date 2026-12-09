import UniformTypeIdentifiers

/// The formats tables can be converted to.
public enum TableFormats {
    public static let csv = OutputFormat(id: "csv", displayName: "CSV", fileExtension: "csv", family: .table)
    public static let tsv = OutputFormat(id: "tsv", displayName: "TSV", fileExtension: "tsv", family: .table)
}

/// Converts tables between CSV and TSV, keeping every field exactly, including commas, tabs,
/// quotes and line breaks inside fields. The text encoding is worked out as for plain text, and
/// the result is UTF-8.
public struct TableConverter: Converter {
    public init() {}

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard input.family == .table, let kind = Self.kind(of: input) else { return [] }
        return kind == .csv ? [TableFormats.tsv] : [TableFormats.csv]
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard let source = Self.kind(of: input), let target = Self.kind(of: format) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        let data: Data
        do {
            data = try Data(contentsOf: input.url)
        } catch {
            throw ConversionError.unreadableFile(input.url, reason: error.localizedDescription)
        }
        let table = Table.read(TextDecoder.decode(data), as: source)
        try Task.checkCancellation()
        try Data(table.text(as: target).utf8).write(to: destination)
        progress(1)
    }

    private static func kind(of input: InputFile) -> Table.Kind? {
        if input.contentType.conforms(to: .commaSeparatedText) { return .csv }
        if input.contentType.conforms(to: .tabSeparatedText) { return .tsv }
        return nil
    }

    private static func kind(of format: OutputFormat) -> Table.Kind? {
        switch format {
        case TableFormats.csv: .csv
        case TableFormats.tsv: .tsv
        default: nil
        }
    }
}
