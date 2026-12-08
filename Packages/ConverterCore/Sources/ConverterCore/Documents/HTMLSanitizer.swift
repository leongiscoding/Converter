import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares an HTML file for Apple's HTML reader: removes everything that could make the
/// computer go online, and embeds local pictures so they appear.
///
/// The reader is built on WebKit, the engine inside Safari. Whether it fetches a page's remote
/// images and stylesheets depends on the macOS version (macOS 26 doesn't), and the app promises
/// never to touch the network on any version, so remote references are removed first: images,
/// stylesheets, fonts, frames and scripts.
///
/// The reader also doesn't load pictures stored next to the page, only ones written into the
/// page itself as `data:` addresses. So local pictures are read here and written into the page.
enum HTMLSanitizer {
    /// Elements removed with everything inside them.
    private static let removedElements: Set<String> = [
        "script", "noscript", "iframe", "frame", "frameset", "object", "embed", "applet", "base", "portal",
    ]

    /// The largest local picture embedded into a page, in bytes.
    static let maximumEmbeddedImageSize = 25_000_000

    /// Returns `html`, read from the file at `url`, cleaned, as UTF-8.
    static func sanitize(_ html: Data, url: URL) throws -> Data {
        let document: XMLDocument
        do {
            // `documentTidyHTML` parses real-world HTML, including broken markup, into a tree.
            document = try XMLDocument(data: html, options: [.documentTidyHTML])
        } catch {
            throw ConversionError.unreadableFile(url, reason: "Its HTML couldn't be read.")
        }
        guard let root = document.rootElement() else {
            throw ConversionError.unreadableFile(url, reason: "It has no HTML content.")
        }
        clean(root, folder: url.deletingLastPathComponent())
        // Processing instructions such as <?xml-stylesheet href="…"?> sit outside the root.
        for node in document.children ?? [] where node.kind == .processingInstruction {
            node.detach()
        }
        document.documentContentKind = .html
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.documentTidyHTML])
    }

    /// Cleans `element` and everything inside it. `folder` holds the page, for local pictures.
    private static func clean(_ element: XMLElement, folder: URL) {
        for child in element.children ?? [] {
            guard let child = child as? XMLElement else { continue }
            let name = child.localName?.lowercased() ?? ""
            if removedElements.contains(name) || isRefresh(child) {
                child.detach()
            } else {
                clean(child, folder: folder)
            }
        }

        let name = element.localName?.lowercased() ?? ""
        for attribute in element.attributes ?? [] {
            let attributeName = attribute.localName?.lowercased() ?? ""
            let value = attribute.stringValue ?? ""
            if attributeName.hasPrefix("on") {
                attribute.detach()  // Event handlers such as onload are scripts.
            } else if attributeName == "style" {
                attribute.stringValue = cleanCSS(value)
            } else if attributeName == "href" && name == "a" {
                continue  // A link is only followed when clicked, and nothing is clicked here.
            } else if pointsOnline(value) {
                attribute.detach()
            } else if name == "img" && attributeName == "src" {
                if let embedded = embeddedImage(at: value, in: folder) {
                    attribute.stringValue = embedded
                }
            }
        }

        if name == "style", let css = element.stringValue {
            element.stringValue = cleanCSS(css)
        }
    }

    /// Whether `value` refers to something on another computer.
    static func pointsOnline(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // "//example.com/x" means "same scheme as the page", and backslashes count as slashes
        // in browsers, so all of these reach a server.
        if ["//", "\\\\", "/\\", "\\/"].contains(where: value.hasPrefix) {
            return true
        }
        // Any "scheme://" except a local file. A srcset lists several, so look anywhere.
        return value.contains("://") && !value.hasPrefix("file://")
    }

    /// The local picture `source` points at, as a `data:` address, or `nil` if it isn't a
    /// readable picture file of a sensible size. `data:` sources are already embedded.
    static func embeddedImage(at source: String, in folder: URL) -> String? {
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.lowercased().hasPrefix("data:"),
            let file = URL(string: source, relativeTo: folder)?.standardizedFileURL,
            file.isFileURL,
            let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size <= maximumEmbeddedImageSize,
            let data = try? Data(contentsOf: file),
            // Only real pictures: the page can't pull any other file into the result.
            let picture = CGImageSourceCreateWithData(data as CFData, nil),
            let typeIdentifier = CGImageSourceGetType(picture) as String?,
            let mimeType = UTType(typeIdentifier)?.preferredMIMEType
        else { return nil }
        return "data:\(mimeType);base64,\(data.base64EncodedString())"
    }

    /// `css` without anything that loads: `url(…)`, `image-set(…)` and `@import`.
    static func cleanCSS(_ css: String) -> String {
        css.replacingOccurrences(of: #"@import[^;]*;?"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(
                of: #"(url|image-set|image)\s*\([^)]*\)"#, with: "none",
                options: [.regularExpression, .caseInsensitive])
    }

    /// A `<meta http-equiv="refresh">` can send the page somewhere else.
    private static func isRefresh(_ element: XMLElement) -> Bool {
        element.localName?.lowercased() == "meta"
            && element.attribute(forName: "http-equiv")?.stringValue?.lowercased() == "refresh"
    }
}
