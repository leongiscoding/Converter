import AppKit
import ConverterCore
import Foundation
import Testing

@testable import Converter

/// The main window's behaviour, tested through its model, without clicking.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ConversionModelTests {
    private func makeModel(_ runner: JobRunner = JobRunner(registry: .standard)) -> ConversionModel {
        ConversionModel(runner: runner, options: { ConversionOptions() })
    }

    // MARK: - Adding files

    @Test func groupsFilesByKind() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([
                try makeImage("a.png", in: folder), try makeTextFile("notes.txt", in: folder),
                try makeImage("b.jpg", in: folder),
            ])

            #expect(model.groups.map(\.family) == [.image, .document])
            #expect(model.groups[0].items.map(\.name) == ["a.png", "b.jpg"])
            #expect(model.groups[1].items.map(\.name) == ["notes.txt"])
        }
    }

    @Test func listsFilesItCantConvertWithAReason() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            let archive = try makeTextFile("bundle.zip", in: folder, contents: "PK")
            model.add([archive, folder.appending(path: "missing.png"), folder])

            #expect(model.items.count == 3)
            #expect(model.items.allSatisfy { $0.problem != nil })
            #expect(model.groups.isEmpty)
            #expect(!model.canConvert)
        }
    }

    @Test func ignoresAFileAddedTwice() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            let photo = try makeImage("photo.png", in: folder)
            model.add([photo])
            model.add([photo])
            #expect(model.items.count == 1)
        }
    }

    @Test func removesOnlyTheChosenFilesFromTheList() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([try makeImage("a.png", in: folder), try makeImage("b.png", in: folder)])
            model.remove([model.items[0].id])

            #expect(model.items.map(\.name) == ["b.png"])
            #expect(try fileNames(in: folder) == ["a.png", "b.png"])  // Never removed from the disk.
        }
    }

    // MARK: - Choosing formats

    @Test func offersOnlyFormatsEveryFileInAGroupCanBecome() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([try makeImage("a.png", in: folder), try makeImage("b.jpg", in: folder)])
            let formats = try #require(model.groups.first).formats

            // A PNG can't be offered PNG, and a JPEG can't be offered JPEG.
            #expect(!formats.contains(ImageFormats.png) && !formats.contains(ImageFormats.jpeg))
            #expect(formats.contains(ImageFormats.heic))
            #expect(formats.last == ImageFormats.combinedPDF)
        }
    }

    @Test func remembersTheChoiceForEachKindOfFile() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([try makeImage("a.png", in: folder), try makeTextFile("notes.txt", in: folder)])
            let images = model.groups[0]
            let documents = model.groups[1]
            #expect(model.chosenFormat(for: images) == images.formats.first)

            model.choose(ImageFormats.tiff, for: .image)
            model.choose(DocumentFormats.pdf, for: .document)

            #expect(model.chosenFormat(for: model.groups[0]) == ImageFormats.tiff)
            #expect(model.chosenFormat(for: model.groups[1]) == DocumentFormats.pdf)
            #expect(documents.formats.contains(DocumentFormats.pdf))
        }
    }

    @Test(arguments: [("report.docx", true), ("notes.txt", false), ("page.html", false)])
    func showsTheLayoutNoticeOnlyForWordAndOpenDocument(name: String, shown: Bool) async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            let file = folder.appending(path: name)
            let sample = NSAttributedString(string: "Hello")
            let type: NSAttributedString.DocumentType = name.hasSuffix("docx") ? .officeOpenXML : .plain
            try sample.data(
                from: NSRange(location: 0, length: sample.length), documentAttributes: [.documentType: type]
            )
            .write(to: file)
            model.add([file])
            #expect(model.showsLayoutNotice == shown)
        }
    }

    // MARK: - Converting

    @Test func convertsAMixedBatchOfTwentyFiles() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            var files: [URL] = []
            for index in 1...10 {
                files.append(try makeImage("photo \(index).png", in: folder))
            }
            for index in 1...10 {
                files.append(try makeTextFile("note \(index).txt", in: folder, contents: "Note number \(index)"))
            }
            model.add(files)
            model.choose(ImageFormats.jpeg, for: .image)
            model.choose(DocumentFormats.pdf, for: .document)

            model.convert()
            #expect(model.isConverting)
            await model.waitUntilFinished()

            #expect(!model.isConverting)
            for item in model.items {
                guard case .done(let result) = item.status else {
                    Issue.record("\(item.name): \(item.status)")
                    continue
                }
                let expected = item.name.hasSuffix(".png") ? "jpg" : "pdf"
                #expect(result.pathExtension == expected, "\(item.name) → \(result.lastPathComponent)")
                #expect(FileManager.default.fileExists(atPath: result.path(percentEncoded: false)))
            }
            #expect(try fileNames(in: folder).count == 40)
        }
    }

    @Test func combinesImagesIntoOnePDF() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([try makeImage("page 1.png", in: folder), try makeImage("page 2.png", in: folder)])
            model.choose(ImageFormats.combinedPDF, for: .image)

            model.convert()
            await model.waitUntilFinished()

            let results = model.items.compactMap { item -> URL? in
                if case .done(let url) = item.status { return url }
                return nil
            }
            #expect(results.count == 2)
            #expect(Set(results).count == 1)  // Both files point at the same PDF.
            #expect(results.first?.lastPathComponent == "page 1.pdf")
        }
    }

    @Test func showsWhyAFileFailed() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            let fake = try makeTextFile("broken.png", in: folder, contents: "not a picture")
            model.add([fake])
            try #require(model.items.first?.problem == nil)  // Looks like a PNG until it's opened.

            model.convert()
            await model.waitUntilFinished()

            guard case .failed(let message) = model.items.first?.status else {
                Issue.record("Expected a failure, got \(String(describing: model.items.first?.status))")
                return
            }
            #expect(message.contains("broken.png"))
        }
    }

    @Test func cancelStopsEverythingAndLeavesNothingBehind() async throws {
        try await withTemporaryFolder { folder in
            for index in 1...4 {
                try makeTextFile("file \(index).txt", in: folder)
            }
            let model = makeModel(JobRunner(registry: ConverterRegistry([SlowConverter()])))
            model.add((1...4).map { folder.appending(path: "file \($0).txt") })

            model.convert()
            // Wait until a conversion has started.
            while !model.items.contains(where: { if case .converting = $0.status { true } else { false } }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            model.cancel()
            await model.waitUntilFinished()

            let statuses = model.items.map(\.status)
            #expect(statuses == Array(repeating: .cancelled, count: 4), "\(statuses)")
            #expect(!model.isConverting)
            #expect(try fileNames(in: folder) == ["file 1.txt", "file 2.txt", "file 3.txt", "file 4.txt"])
        }
    }

    // MARK: - Settings

    @Test func readsSavedSettings() throws {
        let defaults = try #require(UserDefaults(suiteName: "ConverterAppTests-\(UUID().uuidString)"))
        #expect(AppSettings.options(from: defaults) == ConversionOptions())

        defaults.set(0.5, forKey: SettingsKey.imageQuality)
        defaults.set(VideoCodec.hevc.rawValue, forKey: SettingsKey.videoCodec)
        defaults.set(128_000, forKey: SettingsKey.audioBitRate)
        defaults.set(false, forKey: SettingsKey.keepMetadata)
        defaults.set(PaperSize.letter.rawValue, forKey: SettingsKey.paperSize)
        defaults.set(300, forKey: SettingsKey.pageResolution)

        let options = AppSettings.options(from: defaults)
        #expect(
            options
                == ConversionOptions(
                    imageQuality: 0.5, videoCodec: .hevc, audioBitRate: 128_000, keepMetadata: false,
                    paperSize: .letter,
                    pageResolution: 300))
    }
}
