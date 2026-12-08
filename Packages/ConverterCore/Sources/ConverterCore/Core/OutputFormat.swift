/// A format a file can be converted to.
public struct OutputFormat: Hashable, Sendable, Identifiable {
    /// A stable name used in settings and tests, such as "jpeg" or "mp4-hevc".
    public let id: String

    /// The name shown to people, such as "JPEG" or "MP4 (HEVC)".
    public let displayName: String

    /// The extension of the file written, without the dot, such as "jpg". Empty for none.
    public let fileExtension: String

    /// The family of the file written.
    public let family: FileFamily

    public init(id: String, displayName: String, fileExtension: String, family: FileFamily) {
        self.id = id
        self.displayName = displayName
        self.fileExtension = fileExtension
        self.family = family
    }
}
