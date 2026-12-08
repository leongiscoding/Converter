import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Turns a video's frames into pictures: an animated GIF, or one still frame.
enum FrameWriter {
    /// Writes `asset` as an animated GIF that loops forever.
    ///
    /// The GIF has up to 15 frames a second, with its longest side at most 480 pixels. A long
    /// video gets fewer frames per second, so the GIF never has more than 600 frames.
    static func writeGIF(of asset: AVAsset, to destination: URL, progress: ProgressHandler) async throws {
        let seconds = try await asset.load(.duration).seconds
        let frameRate = min(VideoConverter.gifFrameRate, Double(VideoConverter.maximumGIFFrames) / max(seconds, 0.001))
        let frameCount = max(1, Int(seconds * frameRate))
        let generator = makeGenerator(for: asset, tolerance: 0.5 / frameRate)
        let side = VideoConverter.gifMaximumSide
        generator.maximumSize = CGSize(width: side, height: side)

        guard
            let gif = CGImageDestinationCreateWithURL(
                destination as CFURL, UTType.gif.identifier as CFString, frameCount, nil)
        else {
            throw ConversionError.encoderFailed("The GIF couldn't be created.")
        }
        let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(gif, loop as CFDictionary)
        let timing = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / frameRate]]

        for index in 0..<frameCount {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(index) / frameRate, preferredTimescale: 600)
            let frame = try await image(from: generator, at: time)
            CGImageDestinationAddImage(gif, frame, timing as CFDictionary)
            progress(Double(index + 1) / Double(frameCount))
        }
        guard CGImageDestinationFinalize(gif) else {
            throw ConversionError.encoderFailed("The GIF couldn't be saved.")
        }
    }

    /// Writes the frame from the middle of `asset` as a picture in `format`.
    static func writeStill(
        of asset: AVAsset, as format: OutputFormat, options: ConversionOptions, to destination: URL
    ) async throws {
        guard let target = ImageTarget.target(for: format) else {
            throw ConversionError.encoderFailed("This Mac can't write \(format.displayName).")
        }
        let middle = CMTimeMultiplyByRatio(try await asset.load(.duration), multiplier: 1, divisor: 2)
        let frame = try await image(from: makeGenerator(for: asset, tolerance: 0), at: middle)
        try ImageWriter.write(frame, as: target, options: options, properties: [:], to: destination)
    }

    /// A frame grabber that turns frames upright, as a player shows them.
    private static func makeGenerator(for asset: AVAsset, tolerance seconds: Double) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let tolerance = CMTime(seconds: seconds, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        return generator
    }

    private static func image(from generator: AVAssetImageGenerator, at time: CMTime) async throws -> CGImage {
        do {
            return try await generator.image(at: time).image
        } catch {
            throw ConversionError.encoderFailed("A frame couldn't be read: \(error.localizedDescription)")
        }
    }
}
