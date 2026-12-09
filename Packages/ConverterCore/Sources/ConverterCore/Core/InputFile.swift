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
        let values = try? url.resourceValues(forKeys: [
            .contentTypeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
        ])
        if let problem = Self.cloudProblem(
            inCloud: values?.isUbiquitousItem ?? false, status: values?.ubiquitousItemDownloadingStatus)
        {
            throw ConversionError.unsupportedInput(url, reason: problem)
        }
        self.init(url: url, contentType: values?.contentType ?? .data)
    }

    /// Why a file in iCloud Drive can't be converted yet, or `nil` if it can. A file that's only
    /// in iCloud has nothing on this Mac to read; reading it would wait on a download, which
    /// never finishes offline.
    static func cloudProblem(inCloud: Bool, status: URLUbiquitousItemDownloadingStatus?) -> String? {
        guard inCloud, status == .notDownloaded else { return nil }
        return "It's in iCloud Drive but not on this Mac yet. In Finder, Control-click it and choose "
            + "Download Now, then try again."
    }

    /// The message for music and films bought with copy protection (DRM).
    public static let copyProtectedReason = "It's copy-protected (DRM), so it can't be converted."

    /// Whether `url`'s extension names a copy-protected type, such as songs bought from the
    /// iTunes Store before 2009 (.m4p).
    public static func isCopyProtectedType(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return ["com.apple.protected-mpeg-4-audio", "com.apple.protected-mpeg-4-video"].contains {
            UTType($0).map(type.conforms(to:)) ?? false
        }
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
