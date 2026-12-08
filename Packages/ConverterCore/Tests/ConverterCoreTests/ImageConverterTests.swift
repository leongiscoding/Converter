import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

struct ImageConverterTests {
    private let runner = JobRunner(registry: .standard)

    // MARK: - What's offered

    @Test func offersEveryWritableFormatExceptTheFilesOwn() throws {
        let photo = InputFile(url: URL(filePath: "/tmp/photo.jpg"), contentType: .jpeg)
        let formats = ImageConverter().outputFormats(for: photo)

        #expect(!formats.contains(ImageFormats.jpeg))
        #expect(formats.contains(ImageFormats.png))
        #expect(formats.contains(ImageFormats.pdf))
        #expect(formats.count == ImageTarget.available.count - 1)
    }

    @Test(arguments: [UTType.mpeg4Audio, .plainText, .pdf, .zip])
    func offersNothingForFilesThatArentImages(type: UTType) {
        let file = InputFile(url: URL(filePath: "/tmp/file"), contentType: type)
        #expect(ImageConverter().outputFormats(for: file).isEmpty)
    }

    @Test func canWriteTheCommonFormatsOnThisMac() {
        let available = Set(ImageTarget.available.map(\.format))
        let common = [
            ImageFormats.jpeg, ImageFormats.png, ImageFormats.heic, ImageFormats.tiff, ImageFormats.gif,
            ImageFormats.bmp, ImageFormats.pdf,
        ]
        for format in common {
            #expect(available.contains(format), "\(format.displayName) can't be written")
        }
    }

    // MARK: - Reading

    @Test func readsTheContentEvenWhenTheExtensionIsWrong() async throws {
        try await withTemporaryFolder { folder in
            // PNG data in a file named ".jpg".
            let png = try ImageFixtures.writePattern(named: "real.png", in: folder)
            let mislabelled = folder.appending(path: "photo.jpg")
            try FileManager.default.moveItem(at: png, to: mislabelled)

            let result = try await runner.run(InputFile(url: mislabelled), to: ImageFormats.tiff)
            #expect(
                ImageFixtures.matches(
                    try ImageFixtures.colors(of: ImageFixtures.open(result).image), ImageFixtures.expected()))
        }
    }

    @Test func refusesADamagedImageAndWritesNothing() async throws {
        try await withTemporaryFolder { folder in
            let broken = try makeFile("broken.png", in: folder, contents: "this is not a picture")

            let error = await #expect(throws: ConversionError.self) {
                try await runner.run(InputFile(url: broken), to: ImageFormats.jpeg)
            }
            guard case .unreadableFile = error else {
                Issue.record("Expected unreadableFile, got \(String(describing: error))")
                return
            }
            #expect(try fileNames(in: folder) == ["broken.png"])
        }
    }

    // MARK: - Orientation

    /// Apple's own thumbnail maker applies the orientation tag, so it's an independent reference
    /// for what each orientation should look like.
    @Test(arguments: 1...8)
    func turnsPhotosUpright(orientation: Int) async throws {
        try await withTemporaryFolder { folder in
            let tagged = try ImageFixtures.writePattern(
                named: "tagged.tiff", in: folder, properties: [kCGImagePropertyOrientation: orientation])
            let source = try #require(CGImageSourceCreateWithURL(tagged as CFURL, nil))
            let reference = try #require(
                CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 64,
                    ] as CFDictionary))

            let result = try ImageFixtures.open(try await runner.run(InputFile(url: tagged), to: ImageFormats.png))

            #expect(result.image.width == reference.width)
            #expect(result.image.height == reference.height)
            #expect(try ImageFixtures.colors(of: result.image) == ImageFixtures.colors(of: reference))
            #expect(result.properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        }
    }

    // MARK: - Metadata

    /// A date taken and a location, as a camera would store them. A computed property rather than
    /// a stored one, because a dictionary of `Any` can't be shared safely between threads.
    private static var taggedProperties: [CFString: Any] {
        [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:05:01 10:00:00"],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 3.15, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 101.7, kCGImagePropertyGPSLongitudeRef: "E",
            ],
        ]
    }

    @Test func keepsTheDateAndLocationByDefault() async throws {
        try await withTemporaryFolder { folder in
            let photo = try ImageFixtures.writePattern(
                named: "photo.jpg", in: folder, properties: Self.taggedProperties)
            let result = try ImageFixtures.open(try await runner.run(InputFile(url: photo), to: ImageFormats.tiff))

            let exif = try #require(result.properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
            #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2024:05:01 10:00:00")
            let gps = try #require(result.properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
            #expect(abs((gps[kCGImagePropertyGPSLatitude] as? Double ?? 0) - 3.15) < 0.001)
        }
    }

    @Test func dropsTheDateAndLocationWhenAsked() async throws {
        try await withTemporaryFolder { folder in
            let photo = try ImageFixtures.writePattern(
                named: "photo.jpg", in: folder, properties: Self.taggedProperties)
            let options = ConversionOptions(keepMetadata: false)
            let result = try ImageFixtures.open(
                try await runner.run(InputFile(url: photo), to: ImageFormats.tiff, options: options))

            #expect(result.properties[kCGImagePropertyGPSDictionary] == nil)
            let exif = result.properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        }
    }

    // MARK: - Transparency, depth and colour

    @Test(arguments: [ImageFormats.jpeg, ImageFormats.bmp])
    func putsSeeThroughAreasOnWhiteForFormatsWithoutTransparency(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let logo = try ImageFixtures.writePattern(named: "logo.png", in: folder, transparent: true)
            let result = try ImageFixtures.open(try await runner.run(InputFile(url: logo), to: format))
            #expect(ImageFixtures.matches(try ImageFixtures.colors(of: result.image), ImageFixtures.expected()))
        }
    }

    @Test(arguments: [ImageFormats.tiff, ImageFormats.heic])
    func keepsTransparencyWhenTheFormatHasIt(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let logo = try ImageFixtures.writePattern(named: "logo.png", in: folder, transparent: true)
            let result = try ImageFixtures.open(try await runner.run(InputFile(url: logo), to: format))
            let colors = try ImageFixtures.colors(of: result.image)
            #expect(ImageFixtures.matches(colors, ImageFixtures.expected(transparent: true)))
        }
    }

    @Test(arguments: [1, 6])
    func keeps16BitImagesAt16Bits(orientation: Int) async throws {
        try await withTemporaryFolder { folder in
            let deep = folder.appending(path: "deep.tiff")
            try ImageFixtures.write(
                [ImageFixtures.pattern(bitsPerComponent: 16)], as: .tiff, to: deep,
                properties: [kCGImagePropertyOrientation: orientation])
            try #require(ImageFixtures.open(deep).image.bitsPerComponent == 16)

            let result = try ImageFixtures.open(try await runner.run(InputFile(url: deep), to: ImageFormats.png))
            #expect(result.image.bitsPerComponent == 16)
        }
    }

    @Test func keepsWideColour() async throws {
        try await withTemporaryFolder { folder in
            let vivid = folder.appending(path: "vivid.tiff")
            try ImageFixtures.write([ImageFixtures.pattern(colorSpace: CGColorSpace.displayP3)], as: .tiff, to: vivid)

            let result = try ImageFixtures.open(try await runner.run(InputFile(url: vivid), to: ImageFormats.png))
            #expect(result.properties[kCGImagePropertyProfileName] as? String == "Display P3")
        }
    }

    // MARK: - Animation

    @Test func keepsAnAnimationAnimatedAsAGIF() async throws {
        try await withTemporaryFolder { folder in
            let animated = folder.appending(path: "spinner.png")
            let frames = try [false, true, false].map { try ImageFixtures.pattern(transparent: $0) }
            try ImageFixtures.write(
                frames, as: .png, to: animated,
                properties: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.25]],
                fileProperties: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]])

            let result = try await runner.run(InputFile(url: animated), to: ImageFormats.gif)

            let source = try #require(CGImageSourceCreateWithURL(result as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 3)
            let file = ImageFile(url: result, source: source)
            for index in 0..<3 {
                #expect(abs((file.delay(ofFrame: index) ?? 0) - 0.25) < 0.01)
            }
            #expect(file.loopCount == 0)
        }
    }

    @Test func usesTheFirstFrameForOtherFormats() async throws {
        try await withTemporaryFolder { folder in
            let animated = folder.appending(path: "spinner.gif")
            let frames = try [false, true].map { try ImageFixtures.pattern(transparent: $0) }
            try ImageFixtures.write(
                frames, as: .gif, to: animated,
                properties: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]])

            let result = try await runner.run(InputFile(url: animated), to: ImageFormats.png)

            let source = try #require(CGImageSourceCreateWithURL(result as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 1)
        }
    }

    // MARK: - PDF

    @Test(arguments: [(72.0, 64.0, 32.0), (144, 32, 16)])
    func makesAPageTheSizeOfTheImage(dpi: Double, pageWidth: Double, pageHeight: Double) async throws {
        try await withTemporaryFolder { folder in
            let scan = try ImageFixtures.writePattern(
                named: "scan.tiff", in: folder,
                properties: [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi])

            let result = try await runner.run(InputFile(url: scan), to: ImageFormats.pdf)

            let pdf = try #require(CGPDFDocument(result as CFURL))
            #expect(pdf.numberOfPages == 1)
            let page = try #require(pdf.page(at: 1)).getBoxRect(.mediaBox)
            #expect(abs(page.width - pageWidth) < 0.5)
            #expect(abs(page.height - pageHeight) < 0.5)
        }
    }

    @Test func combinesSeveralImagesIntoOnePDFInOrder() async throws {
        try await withTemporaryFolder { folder in
            let first = try ImageFixtures.writePattern(named: "page 1.png", in: folder)
            let tall = folder.appending(path: "page 2.jpg")
            try ImageFixtures.write([ImageFixtures.pattern(width: 20, height: 40)], as: .jpeg, to: tall)
            let third = try ImageFixtures.writePattern(named: "page 3.heic", in: folder)
            let inputs = try [first, tall, third].map { try InputFile(url: $0) }

            #expect(runner.registry.combinedFormats(for: inputs) == [ImageFormats.combinedPDF])
            let result = try await runner.combine(inputs, to: ImageFormats.combinedPDF)

            #expect(result.lastPathComponent == "page 1.pdf")
            let pdf = try #require(CGPDFDocument(result as CFURL))
            #expect(pdf.numberOfPages == 3)
            let sizes = (1...3).compactMap { pdf.page(at: $0)?.getBoxRect(.mediaBox).size }
            #expect(
                sizes == [CGSize(width: 64, height: 32), CGSize(width: 20, height: 40), CGSize(width: 64, height: 32)])
        }
    }

    @Test func offersToCombineOnlyWhenEveryFileIsAnImage() {
        let photo = InputFile(url: URL(filePath: "/tmp/photo.jpg"), contentType: .jpeg)
        let song = InputFile(url: URL(filePath: "/tmp/song.m4a"), contentType: .mpeg4Audio)
        let registry = ConverterRegistry.standard

        #expect(registry.combinedFormats(for: [photo, photo]) == [ImageFormats.combinedPDF])
        #expect(registry.combinedFormats(for: [photo]).isEmpty)
        #expect(registry.combinedFormats(for: [photo, song]).isEmpty)
    }

    // MARK: - Quality

    @Test func lowerQualityMakesSmallerFiles() async throws {
        try await withTemporaryFolder { folder in
            let photo = folder.appending(path: "photo.png")
            try ImageFixtures.write([ImageFixtures.pattern(width: 400, height: 300)], as: .png, to: photo)
            let input = try InputFile(url: photo)

            let small = try await runner.run(
                input, to: ImageFormats.jpeg, options: ConversionOptions(imageQuality: 0.2))
            let large = try await runner.run(input, to: ImageFormats.jpeg, options: ConversionOptions(imageQuality: 1))

            let size = { (url: URL) in try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
            #expect(try size(small) < size(large))
        }
    }
}
