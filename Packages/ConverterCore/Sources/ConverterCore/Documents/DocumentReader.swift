import AppKit

/// Reads documents into styled text (`NSAttributedString`): words plus their fonts, colours,
/// paragraphs and images.
enum DocumentReader {
    static func read(_ input: InputFile, as kind: DocumentKind) async throws -> NSAttributedString {
        let data: Data
        do {
            data = try Data(contentsOf: input.url)
        } catch {
            throw ConversionError.unreadableFile(input.url, reason: error.localizedDescription)
        }

        switch kind.documentType {
        case .plain:
            return NSAttributedString(string: TextDecoder.decode(data), attributes: plainTextAttributes)
        case .html:
            let clean = try HTMLSanitizer.sanitize(data, url: input.url)
            // Apple's HTML reader uses WebKit, which only works on the main thread.
            let text = try await MainActor.run {
                try SendableText(
                    NSAttributedString(
                        data: clean,
                        options: [
                            .documentType: NSAttributedString.DocumentType.html,
                            .characterEncoding: String.Encoding.utf8.rawValue,
                            .timeout: 10,
                        ],
                        documentAttributes: nil))
            }
            return text.value
        default:
            do {
                return try NSAttributedString(
                    data: data, options: [.documentType: kind.documentType], documentAttributes: nil)
            } catch {
                throw ConversionError.unreadableFile(
                    input.url, reason: "It isn't a valid \(input.url.pathExtension.uppercased()) file, or it's damaged."
                )
            }
        }
    }

    /// How plain text looks once it has to have a font, such as in a PDF or Word file.
    static var plainTextAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 12)]
    }
}

/// Carries styled text across threads.
///
/// `NSAttributedString` is never changed once made, so sharing it is safe, but Swift can't prove
/// that by itself. `@unchecked Sendable` is the promise that it's safe.
struct SendableText: @unchecked Sendable {
    let value: NSAttributedString

    init(_ value: NSAttributedString) {
        self.value = value
    }
}
