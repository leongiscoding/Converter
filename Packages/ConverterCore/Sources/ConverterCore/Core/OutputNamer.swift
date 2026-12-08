/// Chooses names for results the way Finder does when a name is taken: "photo.jpg", then
/// "photo 2.jpg", "photo 3.jpg" and so on.
public enum OutputNamer {
    /// The longest file name macOS allows, in bytes of UTF-8.
    static let maximumNameLength = 255

    /// The name to try on attempt number `attempt`, starting at 1.
    ///
    /// A base name too long to fit is shortened, keeping the number and extension, so the result
    /// is always a valid file name.
    public static func name(base: String, fileExtension: String, attempt: Int) -> String {
        let suffix = attempt > 1 ? " \(attempt)" : ""
        let dottedExtension = fileExtension.isEmpty ? "" : ".\(fileExtension)"
        var base = base.isEmpty ? "Untitled" : base

        let room = maximumNameLength - suffix.utf8.count - dottedExtension.utf8.count
        // Remove whole characters, so a multi-byte character such as "写" or an emoji is never
        // cut in half.
        while base.utf8.count > room, !base.isEmpty {
            base.removeLast()
        }
        return base + suffix + dottedExtension
    }
}
