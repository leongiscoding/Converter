import AppKit
import UniformTypeIdentifiers

/// The formats documents can be converted to.
public enum DocumentFormats {
    public static let plainText = OutputFormat(
        id: "txt", displayName: "Plain Text", fileExtension: "txt", family: .document)
    public static let rtf = OutputFormat(id: "rtf", displayName: "RTF", fileExtension: "rtf", family: .document)
    public static let html = OutputFormat(id: "html", displayName: "HTML", fileExtension: "html", family: .document)
    public static let docx = OutputFormat(
        id: "docx", displayName: "Word (DOCX)", fileExtension: "docx", family: .document)
    public static let markdown = OutputFormat(
        id: "md", displayName: "Markdown", fileExtension: "md", family: .document)
    public static let odt = OutputFormat(
        id: "odt", displayName: "OpenDocument (ODT)", fileExtension: "odt", family: .document)
    /// The same PDF format images use, so a mixed selection can be turned into PDFs together.
    public static let pdf = ImageFormats.pdf
}

/// A document format Apple's text system can read, and sometimes write.
struct DocumentKind: Sendable {
    let type: UTType
    let documentType: NSAttributedString.DocumentType
    /// What it's offered as, or `nil` for a format that is only read (Word 97–2004 .doc).
    let format: OutputFormat?

    /// Every document format, checked in this order when reading. Plain text is last, because
    /// HTML and RTF also count as text to macOS.
    static let all: [DocumentKind] = {
        var kinds = [
            DocumentKind(type: .html, documentType: .html, format: DocumentFormats.html),
            DocumentKind(type: .rtf, documentType: .rtf, format: DocumentFormats.rtf),
        ]
        let word = [
            (
                "org.openxmlformats.wordprocessingml.document", NSAttributedString.DocumentType.officeOpenXML,
                DocumentFormats.docx as OutputFormat?
            ),
            ("com.microsoft.word.doc", .docFormat, nil),
            ("org.oasis-open.opendocument.text", .openDocument, DocumentFormats.odt),
        ]
        for (identifier, documentType, format) in word {
            if let type = UTType(identifier) {
                kinds.append(DocumentKind(type: type, documentType: documentType, format: format))
            }
        }
        // Markdown counts as plain text to macOS, so it comes before it.
        if let markdown = UTType("net.daringfireball.markdown") {
            kinds.append(DocumentKind(type: markdown, documentType: .markdown, format: DocumentFormats.markdown))
        }
        kinds.append(DocumentKind(type: .plainText, documentType: .plain, format: DocumentFormats.plainText))
        return kinds
    }()

    /// The formats documents can be written in, in the order the app shows them.
    static let writable: [DocumentKind] = {
        let order = [
            DocumentFormats.plainText, DocumentFormats.rtf, DocumentFormats.html, DocumentFormats.markdown,
            DocumentFormats.docx, DocumentFormats.odt,
        ]
        return order.compactMap { format in all.first { $0.format == format } }
    }()

    /// How to read a file of `type`, or `nil` if it isn't a document.
    static func reading(_ type: UTType) -> DocumentKind? {
        all.first { type.conforms(to: $0.type) }
    }

    /// How to write `format`, or `nil` if it isn't a document format.
    static func writing(_ format: OutputFormat) -> DocumentKind? {
        writable.first { $0.format == format }
    }
}
