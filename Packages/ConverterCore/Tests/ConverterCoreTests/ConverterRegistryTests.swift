import Foundation
import Testing

@testable import ConverterCore

struct ConverterRegistryTests {
    private let photo = InputFile(url: URL(filePath: "/tmp/photo.jpg"), contentType: .jpeg)
    private let song = InputFile(url: URL(filePath: "/tmp/song.m4a"), contentType: .mpeg4Audio)

    /// Accepts only images, and makes `formats`.
    private func imageConverter(_ formats: [OutputFormat]) -> TestConverter {
        TestConverter(formats: formats, accepts: { $0.family == .image }, body: { _, _, _ in })
    }

    @Test func listsEveryFormatOnceInConverterOrder() {
        let registry = ConverterRegistry([
            imageConverter([.testOut]),
            imageConverter([.testAlt, .testOut]),
        ])
        #expect(registry.outputFormats(for: photo) == [.testOut, .testAlt])
    }

    @Test func offersNothingForFilesNoConverterReads() {
        let registry = ConverterRegistry([imageConverter([.testOut])])
        #expect(registry.outputFormats(for: song).isEmpty)
        #expect(registry.converter(for: song, to: .testOut) == nil)
    }

    @Test func offersOnlyFormatsEveryFileCanBecome() {
        let registry = ConverterRegistry([
            imageConverter([.testOut, .testAlt]),
            TestConverter(formats: [.testAlt], accepts: { $0.family == .audio }, body: { _, _, _ in }),
        ])
        #expect(registry.commonOutputFormats(for: [photo, song]) == [.testAlt])
        #expect(registry.commonOutputFormats(for: [photo]) == [.testOut, .testAlt])
        #expect(registry.commonOutputFormats(for: []).isEmpty)
    }

    @Test func picksTheFirstConverterThatMakesTheFormat() async throws {
        let used = Recorder<String>()
        let registry = ConverterRegistry([
            TestConverter { _, _, _ in used.append("first") },
            TestConverter { _, _, _ in used.append("second") },
        ])
        let converter = try #require(registry.converter(for: photo, to: .testOut))
        try await converter.convert(
            photo, to: .testOut, options: ConversionOptions(), destination: URL(filePath: "/tmp/unused"),
            progress: { _ in })
        #expect(used.all == ["first"])
    }
}
