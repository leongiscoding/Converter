/// The list of every converter, which answers "what can these files become?" and "who converts
/// this file to that format?".
public struct ConverterRegistry: Sendable {
    /// The converters, in order of preference: when two can make the same format, the first wins.
    public let converters: [any Converter]

    /// The converters that turn several files into one, in order of preference.
    public let combiners: [any CombiningConverter]

    public init(_ converters: [any Converter], combiners: [any CombiningConverter] = []) {
        self.converters = converters
        self.combiners = combiners
    }

    /// Every format `input` can become, without duplicates, in the converters' order.
    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        unique(converters.flatMap { $0.outputFormats(for: input) })
    }

    /// The formats every one of `inputs` can become, in the order of the first input's formats.
    /// This is what the app offers when several files are selected at once.
    public func commonOutputFormats(for inputs: [InputFile]) -> [OutputFormat] {
        guard let first = inputs.first else { return [] }
        var common = outputFormats(for: first)
        for input in inputs.dropFirst() {
            let available = Set(outputFormats(for: input).map(\.id))
            common.removeAll { !available.contains($0.id) }
        }
        return common
    }

    /// The converter that turns `input` into `format`, or `nil` if none can.
    public func converter(for input: InputFile, to format: OutputFormat) -> (any Converter)? {
        converters.first { $0.outputFormats(for: input).contains(format) }
    }

    /// Every format `inputs` can be combined into, such as one PDF from several images.
    public func combinedFormats(for inputs: [InputFile]) -> [OutputFormat] {
        unique(combiners.flatMap { $0.combinedFormats(for: inputs) })
    }

    /// The converter that combines `inputs` into `format`, or `nil` if none can.
    public func combiner(for inputs: [InputFile], to format: OutputFormat) -> (any CombiningConverter)? {
        combiners.first { $0.combinedFormats(for: inputs).contains(format) }
    }

    /// `formats` without repeats, keeping the first of each.
    private func unique(_ formats: [OutputFormat]) -> [OutputFormat] {
        var seen: Set<String> = []
        return formats.filter { seen.insert($0.id).inserted }
    }
}

extension ConverterRegistry {
    /// Every converter the app ships with.
    public static let standard = ConverterRegistry(
        [
            ImageConverter(), DocumentConverter(), PDFConverter(), AudioConverter(), VideoConverter(),
            SubtitleConverter(), TableConverter(),
        ],
        combiners: [ImagePDFCombiner()]
    )
}
