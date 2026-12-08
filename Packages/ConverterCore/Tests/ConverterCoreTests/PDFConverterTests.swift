import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing

@testable import ConverterCore

/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct PDFConverterTests {
    private let runner = JobRunner(registry: .standard)

    @Test func offersTextAndPageImages() {
        let report = InputFile(url: URL(filePath: "/tmp/report.pdf"), contentType: .pdf)
        let formats = PDFConverter().outputFormats(for: report)
        #expect(formats.first == DocumentFormats.plainText)
        #expect(formats.contains(ImageFormats.png))
        #expect(formats.contains(ImageFormats.jpeg))
        #expect(!formats.contains(DocumentFormats.pdf))
    }

    // MARK: - Text

    @Test func copiesTheTextOfEveryPage() async throws {
        try await withTemporaryFolder { folder in
            let report = folder.appending(path: "report.pdf")
            try DocumentFixtures.writePDF(pages: ["Page one text", "Page two text"], to: report)

            let result = try await runner.run(InputFile(url: report), to: DocumentFormats.plainText)

            #expect(result.lastPathComponent == "report.txt")
            let text = DocumentFixtures.words(try String(contentsOf: result, encoding: .utf8))
            #expect(text == "Page one text Page two text")
        }
    }

    @Test func explainsThatAScanHasNoText() async throws {
        try await withTemporaryFolder { folder in
            let scan = folder.appending(path: "scan.pdf")
            try DocumentFixtures.writePDF(pages: [""], to: scan)

            let error = await #expect(throws: ConversionError.self) {
                try await runner.run(InputFile(url: scan), to: DocumentFormats.plainText)
            }
            #expect(error?.localizedDescription.contains("no text") == true)
            #expect(try fileNames(in: folder) == ["scan.pdf"])
        }
    }

    // MARK: - Refusals

    @Test func refusesAPasswordProtectedPDF() async throws {
        try await withTemporaryFolder { folder in
            let locked = folder.appending(path: "locked.pdf")
            try DocumentFixtures.writePDF(pages: ["Secret"], to: locked, password: "hunter2")

            await #expect(
                throws: ConversionError.unreadableFile(locked, reason: "It's protected with a password.")
            ) {
                try await runner.run(InputFile(url: locked), to: ImageFormats.png)
            }
        }
    }

    @Test func refusesAPDFWithNoPages() async throws {
        try await withTemporaryFolder { folder in
            let empty = folder.appending(path: "empty.pdf")
            try DocumentFixtures.writeEmptyPDF(to: empty)

            let error = await #expect(throws: ConversionError.self) {
                try await runner.run(InputFile(url: empty), to: DocumentFormats.plainText)
            }
            guard case .unreadableFile = error else {
                Issue.record("Expected unreadableFile, got \(String(describing: error))")
                return
            }
        }
    }

    @Test func refusesADamagedPDF() async throws {
        try await withTemporaryFolder { folder in
            let broken = try makeFile("broken.pdf", in: folder, contents: "%PDF-1.7 and then nothing useful")
            await #expect(throws: ConversionError.unreadableFile(broken, reason: "It isn't a PDF, or it's damaged.")) {
                try await runner.run(InputFile(url: broken), to: ImageFormats.png)
            }
        }
    }

    // MARK: - Page images

    @Test func turnsAOnePagePDFIntoOneImage() async throws {
        try await withTemporaryFolder { folder in
            let flyer = folder.appending(path: "flyer.pdf")
            try DocumentFixtures.writePDF(pages: ["Flyer"], to: flyer)

            let result = try await runner.run(
                InputFile(url: flyer), to: ImageFormats.png, options: ConversionOptions(pageResolution: 144))

            #expect(result.lastPathComponent == "flyer.png")
            let image = try ImageFixtures.open(result).image
            #expect(image.width == 1224 && image.height == 1584)  // 8.5 × 11 inches at 144 dpi.
        }
    }

    @Test func putsTheImagesOfALongerPDFInOneFolder() async throws {
        try await withTemporaryFolder { folder in
            let report = folder.appending(path: "report.pdf")
            try DocumentFixtures.writePDF(pages: ["One", "Two", "Three"], to: report)

            let result = try await runner.run(InputFile(url: report), to: ImageFormats.jpeg)

            #expect(result.lastPathComponent == "report (pages)")
            #expect(try fileNames(in: result) == ["page 1.jpg", "page 2.jpg", "page 3.jpg"])
            #expect(try fileNames(in: folder) == ["report (pages)", "report.pdf"])
        }
    }

    @Test func numbersTheFolderWhenTheNameIsTaken() async throws {
        try await withTemporaryFolder { folder in
            let report = folder.appending(path: "report.pdf")
            try DocumentFixtures.writePDF(pages: ["One", "Two"], to: report)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "report (pages)"), withIntermediateDirectories: false)

            let result = try await runner.run(InputFile(url: report), to: ImageFormats.png)

            #expect(result.lastPathComponent == "report (pages) 2")
            #expect(try fileNames(in: folder.appending(path: "report (pages)")).isEmpty)
        }
    }

    @Test func turnsRotatedPagesTheWayAViewerShowsThem() async throws {
        try await withTemporaryFolder { folder in
            let portrait = folder.appending(path: "portrait.pdf")
            try DocumentFixtures.writePDF(pages: ["Sideways"], to: portrait)
            let document = try #require(PDFDocument(url: portrait))
            try #require(document.page(at: 0)).rotation = 90
            let rotated = folder.appending(path: "rotated.pdf")
            try #require(document.write(to: rotated))

            let result = try await runner.run(
                InputFile(url: rotated), to: ImageFormats.png, options: ConversionOptions(pageResolution: 72))

            let image = try ImageFixtures.open(result).image
            #expect(image.width == 792 && image.height == 612)  // Landscape.
        }
    }
}
