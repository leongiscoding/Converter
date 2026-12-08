import AppKit

/// A document once read: its styled text, and its page settings if it has any.
struct DocumentContent {
    let text: NSAttributedString
    /// The paper size and margins the document asks for, such as those set in Word, or `nil`.
    let page: PageSetup?
}

/// Reads documents into styled text (`NSAttributedString`): words plus their fonts, colours,
/// paragraphs and images.
enum DocumentReader {
    static func read(_ input: InputFile, as kind: DocumentKind) async throws -> DocumentContent {
        let data: Data
        do {
            data = try Data(contentsOf: input.url)
        } catch {
            throw ConversionError.unreadableFile(input.url, reason: error.localizedDescription)
        }

        switch kind.documentType {
        case .plain:
            let text = NSAttributedString(string: TextDecoder.decode(data), attributes: plainTextAttributes)
            return DocumentContent(text: text, page: nil)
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
            return DocumentContent(text: text.value, page: nil)
        default:
            do {
                // The reader also reports the document's page settings: Word and RTF files keep
                // their paper size and margins.
                var attributes: NSDictionary?
                let text = try NSAttributedString(
                    data: data, options: [.documentType: kind.documentType], documentAttributes: &attributes)
                let page = (attributes as? [NSAttributedString.DocumentAttributeKey: Any])
                    .flatMap(PageSetup.init(documentAttributes:))
                return DocumentContent(text: text, page: page)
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
