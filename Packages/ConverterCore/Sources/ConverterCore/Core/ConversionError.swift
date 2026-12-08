import Foundation

/// Everything that can go wrong in a conversion. Each case has a message written for the person
/// using the app, not for a developer.
public enum ConversionError: Error, Equatable, Sendable {
    /// The input file doesn't exist.
    case fileNotFound(URL)
    /// The input exists but can't be read.
    case unreadableFile(URL, reason: String)
    /// The input is something the app can't convert at all, such as a folder.
    case unsupportedInput(URL, reason: String)
    /// No converter can turn this file into the chosen format.
    case unsupportedConversion(fileName: String, format: String)
    /// The converter failed while reading or writing.
    case encoderFailed(String)
    /// The result can't be saved in the folder.
    case destinationNotWritable(URL, reason: String)
    /// The person cancelled the conversion.
    case cancelled
}

extension ConversionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            "“\(url.lastPathComponent)” couldn't be found. It may have been moved or deleted."
        case .unreadableFile(let url, let reason):
            "“\(url.lastPathComponent)” couldn't be read. \(reason)"
        case .unsupportedInput(let url, let reason):
            "“\(url.lastPathComponent)” can't be converted. \(reason)"
        case .unsupportedConversion(let fileName, let format):
            "“\(fileName)” can't be converted to \(format)."
        case .encoderFailed(let reason):
            "The conversion failed. \(reason)"
        case .destinationNotWritable(let folder, let reason):
            "The result couldn't be saved in “\(folder.lastPathComponent)”. \(reason)"
        case .cancelled:
            "The conversion was cancelled."
        }
    }
}
