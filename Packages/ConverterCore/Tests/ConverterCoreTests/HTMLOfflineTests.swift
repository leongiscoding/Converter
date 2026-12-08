import AppKit
import Foundation
import ImageIO
import Testing

@testable import ConverterCore

/// The app promises never to go online. HTML is the one input that asks to: pages can point at
/// images, stylesheets, fonts and frames on the internet.
/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct HTMLOfflineTests {
    private let runner = JobRunner(registry: .standard)

    /// A page that asks for something from `server` in every way the cleaner knows about.
    private func pageReaching(_ server: String) -> String {
        """
        <html><head>
        <base href="\(server)/">
        <link rel="stylesheet" href="\(server)/style.css">
        <link rel="dns-prefetch" href="\(server)">
        <meta http-equiv="refresh" content="0; url=\(server)/elsewhere">
        <style>
          @import url("\(server)/more.css");
          body { background: url(\(server)/background.png); }
          @font-face { font-family: Remote; src: url(\(server)/font.woff); }
        </style>
        <script src="\(server)/script.js"></script>
        </head>
        <body background="\(server)/old-background.png">
        <p>Offline <b>page</b> with a <a href="\(server)/link">link</a>.</p>
        <img src="\(server)/pixel.png">
        <img srcset="\(server)/small.png 1x, \(server)/large.png 2x">
        <img src="//\(server.replacingOccurrences(of: "http://", with: ""))/relative.png">
        <div style="background-image: url('\(server)/div.png')">Styled</div>
        <iframe src="\(server)/frame.html"></iframe>
        <object data="\(server)/movie.swf"></object>
        <video poster="\(server)/poster.png"></video>
        <svg><image href="\(server)/vector.png" width="1" height="1"/></svg>
        </body></html>
        """
    }

    @Test func theListenerNoticesAConnection() async throws {
        // Proves the check below can fail: a real connection is counted.
        let listener = try LoopbackListener()
        let client = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(client) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = listener.port.bigEndian
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(try await listener.connections(within: 0.5) == 1)
    }

    @Test(arguments: [DocumentFormats.rtf, DocumentFormats.pdf, DocumentFormats.docx])
    func convertingHTMLMakesNoNetworkRequest(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let listener = try LoopbackListener()
            let page = try makeFile("page.html", in: folder, contents: pageReaching(listener.address))

            let result = try await runner.run(InputFile(url: page), to: format)

            #expect(try await listener.connections(within: 1) == 0)
            #expect(exists(result))
        }
    }

    @Test func keepsTheTextAndStyleOfACleanedPage() async throws {
        try await withTemporaryFolder { folder in
            let page = try makeFile("page.html", in: folder, contents: pageReaching("http://127.0.0.1:9"))
            let text = try await DocumentFixtures.read(page)
            let words = DocumentFixtures.words(text.string)
            #expect(words.contains("Offline page with a link."))
            #expect(words.contains("Styled"))
            #expect(DocumentFixtures.isBold("page", in: text))
        }
    }

    @Test func showsPicturesStoredNextToThePageOrInsideIt() async throws {
        try await withTemporaryFolder { folder in
            try ImageFixtures.writePattern(named: "local.png", in: folder)
            let inline = try Data(contentsOf: folder.appending(path: "local.png")).base64EncodedString()
            try makeFile("not-a-picture.png", in: folder, contents: "secret text")
            let page = try makeFile(
                "page.html", in: folder,
                contents: """
                    <p>Pictures</p>
                    <img src="local.png">
                    <img src="data:image/png;base64,\(inline)">
                    <img src="not-a-picture.png">
                    """)

            let text = try await DocumentFixtures.read(page)

            // A picture that couldn't load still becomes a 48×48 placeholder, so check the size:
            // the real test pattern is 64×32.
            var sizes: [String] = []
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                guard let attachment = value as? NSTextAttachment else { return }
                let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents
                let image = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                    .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                sizes.append(image.map { "\($0.width)×\($0.height)" } ?? "none")
            }
            #expect(sizes == ["64×32", "64×32", "48×48"])
        }
    }

    @Test func embedsOnlyRealPicturesOfASensibleSize() async throws {
        try await withTemporaryFolder { folder in
            try ImageFixtures.writePattern(named: "local.png", in: folder)
            try makeFile("notes.txt", in: folder, contents: "private")
            #expect(
                HTMLSanitizer.embeddedImage(at: "local.png", in: folder)?.hasPrefix("data:image/png;base64,") == true)
            #expect(HTMLSanitizer.embeddedImage(at: "notes.txt", in: folder) == nil)
            #expect(HTMLSanitizer.embeddedImage(at: "missing.png", in: folder) == nil)
            #expect(HTMLSanitizer.embeddedImage(at: "data:image/png;base64,AAAA", in: folder) == nil)
        }
    }

    /// On macOS 26 Apple's reader doesn't fetch remote images even from uncleaned pages, so the
    /// test above can't fail there. This checks the cleaner's own output instead: the only place
    /// the server may still appear is the plain link, which is never followed.
    @Test func cleanedPagesMentionTheServerOnlyInLinks() throws {
        let server = "http://127.0.0.1:9"
        let page = Data(pageReaching(server).utf8)
        let cleaned = try HTMLSanitizer.sanitize(page, url: URL(filePath: "/tmp/page.html"))
        let html = try #require(String(data: cleaned, encoding: .utf8))

        let mentions = html.components(separatedBy: "127.0.0.1:9").count - 1
        #expect(mentions == 1, "\(html)")
        #expect(html.contains("href=\"\(server)/link\""))
        for gone in ["<script", "<iframe", "<object", "<base", "http-equiv", "@import", "url("] {
            #expect(!html.contains(gone), "\(gone) is still there")
        }
    }

    // MARK: - The cleaner's rules

    @Test(arguments: [
        "http://example.com/a.png", "HTTPS://example.com", "//example.com/a.png", "  ftp://example.com/x",
        "\\\\example.com\\share", "a.png 1x, https://example.com/b.png 2x",
    ])
    func treatsTheseAsOnline(value: String) {
        #expect(HTMLSanitizer.pointsOnline(value))
    }

    @Test(arguments: [
        "picture.png", "images/picture.png", "../picture.png", "data:image/png;base64,AAAA", "file:///tmp/a.png",
        "#top",
    ])
    func treatsTheseAsLocal(value: String) {
        #expect(!HTMLSanitizer.pointsOnline(value))
    }

    @Test func removesEverythingThatLoadsFromCSS() {
        let css =
            #"@import "x.css"; p { background: url(http://e.com/a.png); color: red } h1 { b: image-set("a.png" 1x) }"#
        let cleaned = HTMLSanitizer.cleanCSS(css)
        #expect(!cleaned.contains("@import"))
        #expect(!cleaned.contains("url("))
        #expect(!cleaned.contains("image-set("))
        #expect(cleaned.contains("color: red"))
    }
}
