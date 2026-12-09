import AVFoundation
import ConverterCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// Runs `body` with a new empty folder, and deletes the folder afterwards.
///
/// `isolation: #isolation` makes the helper run on whatever actor called it. The app's tests run
/// on the main actor, like the window, so `body` stays there and can use the model directly.
func withTemporaryFolder<T>(
    isolation: isolated (any Actor)? = #isolation,
    _ body: (URL) async throws -> T
) async throws -> T {
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "ConverterAppTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try await body(folder)
}

/// Writes a small text file.
@discardableResult
func makeTextFile(_ name: String, in folder: URL, contents: String = "Hello") throws -> URL {
    let url = folder.appending(path: name)
    try Data(contents.utf8).write(to: url)
    return url
}

/// Writes a small solid-colour picture in the format its extension names.
@discardableResult
func makeImage(_ name: String, in folder: URL, width: Int = 64, height: Int = 48) throws -> URL {
    let url = folder.appending(path: name)
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(colorSpace: space, components: [0.2, 0.5, 0.9, 1]) ?? CGColor(gray: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let type = try #require(UTType(filenameExtension: url.pathExtension))
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return url
}

/// A made-up format for tests.
let slowFormat = OutputFormat(id: "slow", displayName: "Slow", fileExtension: "slow", family: .document)

/// A converter that takes as long as it's allowed to, for testing Cancel. It accepts text files.
struct SlowConverter: Converter {
    func outputFormats(for input: InputFile) -> [OutputFormat] {
        input.contentType.conforms(to: .plainText) ? [slowFormat] : []
    }

    func convert(
        _ input: InputFile, to format: OutputFormat, options: ConversionOptions, destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        try Data("partial".utf8).write(to: destination)
        progress(0.1)
        try await Task.sleep(for: .seconds(60))  // Ends early, with an error, when cancelled.
    }
}

/// The names of the files in `folder`, sorted.
func fileNames(in folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

/// A converter that offers twelve made-up formats for text files, to fill more than one ring.
struct ManyFormatsConverter: Converter {
    static let formats = (1...12).map {
        OutputFormat(id: "many-\($0)", displayName: "Format \($0)", fileExtension: "f\($0)", family: .document)
    }

    func outputFormats(for input: InputFile) -> [OutputFormat] {
        input.contentType.conforms(to: .plainText) ? Self.formats : []
    }

    func convert(
        _ input: InputFile, to format: OutputFormat, options: ConversionOptions, destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        try FileManager.default.copyItem(at: input.url, to: destination)
    }
}

/// Writes a small silent H.264 clip, `seconds` long at 30 frames a second, in one colour.
@discardableResult
func makeVideo(_ name: String, in folder: URL, seconds: Int = 2) async throws -> URL {
    let url = folder.appending(path: name)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90,
        ])
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<(seconds * 30) {
        while !input.isReadyForMoreMediaData {
            try #require(writer.status == .writing, "the clip couldn't be written")
            try await Task.sleep(for: .milliseconds(2))
        }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &buffer)
        let pixels = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), 0x80, CVPixelBufferGetDataSize(pixels))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed, "\(writer.error?.localizedDescription ?? "")")
    return url
}
