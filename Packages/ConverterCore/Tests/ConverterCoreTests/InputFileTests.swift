import Foundation
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

struct InputFileTests {
    @Test func readsTheTypeAndFamilyOfAFile() async throws {
        try await withTemporaryFolder { folder in
            let input = try InputFile(url: makeFile("IMG_2041.jpg", in: folder))
            #expect(input.contentType.conforms(to: .jpeg))
            #expect(input.family == .image)
            #expect(input.baseName == "IMG_2041")
        }
    }

    @Test func removesOnlyTheLastExtensionFromTheBaseName() {
        let input = InputFile(url: URL(filePath: "/tmp/archive.tar.gz"), contentType: .data)
        #expect(input.baseName == "archive.tar")
    }

    @Test func rejectsAMissingFile() async throws {
        try await withTemporaryFolder { folder in
            let error = #expect(throws: ConversionError.self) {
                try InputFile(url: folder.appending(path: "missing.jpg"))
            }
            guard case .fileNotFound = error else {
                Issue.record("Expected fileNotFound, got \(String(describing: error))")
                return
            }
        }
    }

    @Test func rejectsAFolder() async throws {
        try await withTemporaryFolder { folder in
            let error = #expect(throws: ConversionError.self) { try InputFile(url: folder) }
            guard case .unsupportedInput = error else {
                Issue.record("Expected unsupportedInput, got \(String(describing: error))")
                return
            }
        }
    }

    @Test func rejectsAFileThatCantBeRead() async throws {
        try await withTemporaryFolder { folder in
            let url = try makeFile("secret.txt", in: folder)
            setPermissions(0o000, of: url)
            let error = #expect(throws: ConversionError.self) { try InputFile(url: url) }
            guard case .unreadableFile = error else {
                Issue.record("Expected unreadableFile, got \(String(describing: error))")
                return
            }
        }
    }

    @Test(arguments: [
        ("jpg", FileFamily.image), ("png", .image), ("heic", .image), ("tiff", .image), ("gif", .image),
        ("pdf", .pdf),
        ("mp4", .video), ("mov", .video), ("m4v", .video),
        ("m4a", .audio), ("wav", .audio), ("aiff", .audio), ("flac", .audio), ("mp3", .audio),
        ("txt", .document), ("rtf", .document), ("html", .document), ("docx", .document),
        ("doc", .document), ("odt", .document), ("md", .document),
        ("srt", .subtitles), ("vtt", .subtitles), ("csv", .table), ("tsv", .table),
        ("jp2", .image), ("psd", .image), ("tga", .image), ("ico", .image), ("icns", .image), ("opus", .audio),
    ])
    func sortsFileTypesIntoFamilies(fileExtension: String, family: FileFamily) throws {
        let type = try #require(UTType(filenameExtension: fileExtension))
        #expect(FileFamily(contentType: type) == family)
    }

    @Test(arguments: ["zip", "json", "app"])
    func leavesOtherFileTypesOut(fileExtension: String) throws {
        let type = try #require(UTType(filenameExtension: fileExtension))
        #expect(FileFamily(contentType: type) == nil)
    }
}
