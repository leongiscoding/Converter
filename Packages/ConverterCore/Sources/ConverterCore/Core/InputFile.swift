import Foundation
import UniformTypeIdentifiers

/// A file the user asked to convert.
public struct InputFile: Hashable, Sendable {
    /// Where the file is.
    public let url: URL

    /// What kind of file macOS says this is. macOS works this out mostly from the extension, so
    /// each converter still checks the real content when it reads the file: a file with the wrong
    /// extension fails with a clear error instead of producing a broken result.
    public let contentType: UTType

    /// Checks that `url` is a readable file and finds out its type.
    ///
    /// - Throws: `ConversionError` if the file is missing, is a folder, or can't be read.
    public init(url: URL) throws {
        let url = url.standardizedFileURL
        let path = url.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw ConversionError.fileNotFound(url)
        }
        guard !isDirectory.boolValue else {
            throw ConversionError.unsupportedInput(url, reason: "Folders can't be converted.")
        }
        guard FileManager.default.isReadableFile(atPath: path) else {
            throw ConversionError.unreadableFile(url, reason: "You don't have permission to read it.")
        }
        let values = try? url.resourceValues(forKeys: [.contentTypeKey])
        self.init(url: url, contentType: values?.contentType ?? .data)
    }

    /// Creates an input without touching the disk. Used by tests and by callers that already
    /// know the type.
    public init(url: URL, contentType: UTType) {
        self.url = url
        self.contentType = contentType
    }

    /// The family this file belongs to, or `nil` if the app doesn't convert this kind of file.
    public var family: FileFamily? { FileFamily(contentType: contentType) }

    /// The name without its last extension: "IMG_2041" for "IMG_2041.HEIC".
    public var baseName: String { url.deletingPathExtension().lastPathComponent }

    /// The folder that holds the file. Results are saved here.
    public var folder: URL { url.deletingLastPathComponent() }
}
