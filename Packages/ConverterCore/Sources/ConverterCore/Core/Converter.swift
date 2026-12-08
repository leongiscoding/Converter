import Foundation

/// Receives progress from 0 (just started) to 1 (finished).
public typealias ProgressHandler = @Sendable (Double) -> Void

/// Something that turns one kind of file into other formats, such as images into JPEG or PNG.
///
/// Converters only write the result. Choosing the final name, keeping the original safe and
/// cleaning up after a failure is the job of `JobRunner`.
public protocol Converter: Sendable {
    /// The formats this converter can make from `input`. Empty if it can't read `input`.
    func outputFormats(for input: InputFile) -> [OutputFormat]

    /// Converts `input` to `format` and writes the result at `destination`.
    ///
    /// `destination` is inside a private staging folder and doesn't exist yet. Write exactly one
    /// item into that folder: normally the file at `destination`. A conversion that makes several
    /// files writes one folder next to `destination` holding them all.
    ///
    /// Report progress through `progress` when it's known, and stop with `CancellationError`
    /// when the task is cancelled.
    func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws
}

/// Something that turns several files into one, such as images into a single PDF.
///
/// The same rules apply as for `Converter`: write only at `destination` and let `JobRunner` do
/// the rest.
public protocol CombiningConverter: Sendable {
    /// The formats this converter can make from all of `inputs` together. Empty if it can't.
    func combinedFormats(for inputs: [InputFile]) -> [OutputFormat]

    /// Combines `inputs`, in order, into one file of `format` at `destination`.
    func combine(
        _ inputs: [InputFile],
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws
}
