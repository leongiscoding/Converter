import Foundation
import Testing

@testable import ConverterCore

struct ConversionOptionsTests {
    @Test func hasSensibleDefaults() {
        let options = ConversionOptions()
        #expect(options.imageQuality == 0.85)
        #expect(options.videoCodec == .h264)
        #expect(options.audioBitRate == 256_000)
        #expect(options.keepMetadata)
        #expect(options.paperSize == .automatic)
        #expect(options.pageResolution == 150)
    }

    @Test func choosesAPaperSizeForAutomatic() {
        let size = PaperSize.automatic.size
        #expect(size == PaperSize.a4.size || size == PaperSize.letter.size)
    }

    @Test func keepsValuesInsideTheirRangesWhenCreated() {
        let options = ConversionOptions(imageQuality: 5, audioBitRate: 1, pageResolution: 10_000)
        #expect(options.imageQuality == 1)
        #expect(options.audioBitRate == 64_000)
        #expect(options.pageResolution == 600)
    }

    @Test func keepsValuesInsideTheirRangesWhenChanged() {
        var options = ConversionOptions()
        options.imageQuality = -1
        options.audioBitRate = 1_000_000
        options.pageResolution = 1
        #expect(options.imageQuality == 0.1)
        #expect(options.audioBitRate == 320_000)
        #expect(options.pageResolution == 72)
    }
}

struct ConversionErrorTests {
    private static let file = URL(filePath: "/Users/someone/Pictures/photo.heic")

    @Test(arguments: [
        ConversionError.fileNotFound(file),
        .unreadableFile(file, reason: "Damaged."),
        .unsupportedInput(file, reason: "Folders can't be converted."),
        .unsupportedConversion(fileName: "photo.heic", format: "MP3"),
        .destinationNotWritable(file.deletingLastPathComponent(), reason: "The folder is read-only."),
    ])
    func namesTheFileOrFolderInItsMessage(error: ConversionError) throws {
        let message = try #require(error.errorDescription)
        #expect(message.contains("photo.heic") || message.contains("Pictures"))
        #expect(!message.contains("/Users"))  // Shows names, not full paths.
    }

    @Test func explainsAnUnsupportedConversionPlainly() {
        let error = ConversionError.unsupportedConversion(fileName: "photo.heic", format: "MP3")
        #expect(error.localizedDescription == "“photo.heic” can't be converted to MP3.")
    }
}
