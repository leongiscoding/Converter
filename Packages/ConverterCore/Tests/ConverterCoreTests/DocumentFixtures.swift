import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

/// Test documents and PDFs made in code, and tools to look inside the results.
enum DocumentFixtures {
    /// The words every sample document holds, with whitespace squeezed to single spaces. It mixes
    /// accented Latin and Chinese characters to catch encoding mistakes.
    static let sampleWords = "Hello world Second paragraph café 写字"

    /// Two paragraphs, with "world" in bold.
    static func sample() -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: "Hello world\nSecond paragraph café 写字\n",
            attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let world = (text.string as NSString).range(of: "world")
        text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 12), range: world)
        return text
    }

    /// Writes the sample as `fileName`, in the format its extension names.
    @discardableResult
    static func writeSample(named fileName: String, in folder: URL, page: PageSetup? = nil) throws -> URL {
        let url = folder.appending(path: fileName)
        let sample = sample()
        let documentType: NSAttributedString.DocumentType
        switch url.pathExtension {
        case "txt":
            try Data(sample.string.utf8).write(to: url)
            return url
        case "md":
            try Data("Hello **world**\n\nSecond paragraph café 写字\n".utf8).write(to: url)
            return url
        case "rtf": documentType = .rtf
        case "html": documentType = .html
        case "docx": documentType = .officeOpenXML
        case "doc": documentType = .docFormat
        case "odt": documentType = .openDocument
        default: throw FixtureError("No sample for .\(url.pathExtension)")
        }
        var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: documentType]
        if let page {
            attributes[.paperSize] = NSValue(size: page.paper)
            attributes[.topMargin] = page.top
            attributes[.leftMargin] = page.left
            attributes[.bottomMargin] = page.bottom
            attributes[.rightMargin] = page.right
        }
        if documentType == .html {
            attributes[.characterEncoding] = String.Encoding.utf8.rawValue
        }
        try sample.data(from: NSRange(location: 0, length: sample.length), documentAttributes: attributes).write(
            to: url)
        return url
    }

    /// Reads a document the way the app does.
    static func read(_ url: URL) async throws -> NSAttributedString {
        let input = try InputFile(url: url)
        let kind = try #require(DocumentKind.reading(input.contentType))
        return try await DocumentReader.read(input, as: kind).text
    }

    /// `text` with every run of spaces and line breaks squeezed to one space.
    static func words(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Whether the first `word` in `text` is bold.
    static func isBold(_ word: String, in text: NSAttributedString) -> Bool {
        let range = (text.string as NSString).range(of: word)
        guard range.location != NSNotFound,
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        else { return false }
        return font.fontDescriptor.symbolicTraits.contains(.bold)
    }

    /// Writes a PDF with one page per string, each showing that string. An empty string makes a
    /// blank page.
    static func writePDF(
        pages: [String], to url: URL, password: String? = nil, size: CGSize = CGSize(width: 612, height: 792)
    ) throws {
        var box = CGRect(origin: .zero, size: size)
        var info: [CFString: Any] = [:]
        if let password {
            info[kCGPDFContextUserPassword] = password
            info[kCGPDFContextOwnerPassword] = password
        }
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, info as CFDictionary))
        for text in pages {
            context.beginPDFPage(nil)
            if !text.isEmpty {
                let line = CTLineCreateWithAttributedString(
                    NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 24)]))
                context.textPosition = CGPoint(x: 72, y: size.height - 100)
                CTLineDraw(line, context)
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    /// Writes a valid PDF with no pages at all. Core Graphics and PDFKit both add a blank page
    /// when asked for none, so the file is written by hand.
    static func writeEmptyPDF(to url: URL) throws {
        let objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [] /Count 0 >>"]
        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let crossReference = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            pdf += String(format: "%010d 00000 n \n", offset)
        }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(crossReference)\n%%EOF\n"
        try pdf.write(to: url, atomically: true, encoding: .ascii)
    }

    /// The words in the PDF at `url`.
    static func pdfWords(_ url: URL) throws -> String {
        let document = try #require(PDFDocument(url: url))
        return words(document.string ?? "")
    }
}

struct FixtureError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// A server on this computer that only counts connections, to prove nothing tries to go online.
///
/// It listens on 127.0.0.1, which never leaves the Mac. Test pages point their images and
/// stylesheets at it: any connection means the converter tried to fetch them.
final class LoopbackListener {
    let port: UInt16
    private let socket: Int32

    init() throws {
        // Set up in a local constant first: closures can't use `self` until every property is set.
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw FixtureError("Couldn't open a socket") }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0  // Any free port.
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, length) }
        }
        guard bound == 0, listen(descriptor, 16) == 0 else {
            close(descriptor)
            throw FixtureError("Couldn't listen on 127.0.0.1")
        }
        var actual = sockaddr_in()
        var actualLength = length
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &actualLength) }
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        socket = descriptor
        port = UInt16(bigEndian: actual.sin_port)
    }

    /// The base address test pages use, such as "http://127.0.0.1:52011".
    var address: String { "http://127.0.0.1:\(port)" }

    /// Counts the connections that arrive within `seconds`.
    func connections(within seconds: Double) async throws -> Int {
        var count = 0
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let client = accept(socket, nil, nil)
            if client >= 0 {
                count += 1
                close(client)
            } else {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        return count
    }

    deinit {
        close(socket)
    }
}
