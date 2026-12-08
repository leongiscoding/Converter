/// The list of every converter, which answers "what can these files become?" and "who converts
/// this file to that format?".
public struct ConverterRegistry: Sendable {
    /// The converters, in order of preference: when two can make the same format, the first wins.
    public let converters: [any Converter]

    public init(_ converters: [any Converter]) {
        self.converters = converters
    }

    /// Every format `input` can become, without duplicates, in the converters' order.
    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        var seen: Set<String> = []
        var formats: [OutputFormat] = []
        for converter in converters {
            for format in converter.outputFormats(for: input) where seen.insert(format.id).inserted {
                formats.append(format)
            }
        }
        return formats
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
}
