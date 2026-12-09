import AVFoundation
import CoreGraphics
import Foundation
import Testing
import os

@testable import ConverterCore

/// Test videos made in code, and tools to look inside the results.
///
/// Every frame shows the four-colour test pattern from `ImageFixtures`, so a frame grabbed from
/// any result shows whether it's the right way up. The sound is the 440 Hz tone from
/// `AudioFixtures`.
enum VideoFixtures {
    /// Writes a clip to `url`, in the container its extension names.
    static func writeClip(
        to url: URL,
        codec: AVVideoCodecType = .h264,
        seconds: Double = 1,
        width: Int = 160,
        height: Int = 120,
        sound: Bool = true,
        transform: CGAffineTransform = .identity,
        location: String? = nil
    ) async throws {
        let fileType: AVFileType = ["mp4": .mp4, "m4v": .m4v][url.pathExtension] ?? .mov
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        if let location {
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataLocationISO6709
            item.value = location as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writer.metadata = [item]
        }

        let video = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height])
        video.transform = transform
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(video)

        let audioRate = 44_100.0
        var audio: AVAssetWriterInput?
        if sound {
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audioRate, AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 128_000,
                ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audio = input
        }

        try #require(writer.startWriting(), "\(writer.error?.localizedDescription ?? "")")
        writer.startSession(atSourceTime: .zero)

        // Each track asks for more data when it's ready. Feeding both in lockstep can stall,
        // because the writer may hold one track back until the other has caught up.
        let pattern = try ImageFixtures.pattern(width: width, height: height)
        let frames = Int(seconds * 30)
        var frame = 0
        let pictures = TrackFeeder(video, writer: writer) {
            guard frame < frames,
                let buffer = try? pixelBuffer(
                    showing: pattern, pool: adaptor.pixelBufferPool, width: width, height: height)
            else { return false }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
            frame += 1
            return true
        }

        let audioFrames = Int(seconds * audioRate)
        var audioDone = 0
        let tone = audio.map { input in
            TrackFeeder(input, writer: writer) {
                guard audioDone < audioFrames else { return false }
                let count = min(1024, audioFrames - audioDone)
                guard let buffer = try? toneBuffer(start: audioDone, frames: count, sampleRate: audioRate) else {
                    return false
                }
                input.append(buffer)
                audioDone += count
                return true
            }
        }

        async let picturesDone: Void = pictures.run()
        await tone?.run()
        await picturesDone
        await writer.finishWriting()
        try #require(frame == frames, "Only \(frame) of \(frames) frames were written")
        try #require(writer.status == .completed, "\(writer.error?.localizedDescription ?? "")")
    }

    private static func pixelBuffer(showing image: CGImage, pool: CVPixelBufferPool?, width: Int, height: Int) throws
        -> CVPixelBuffer
    {
        var made: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        } else {
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
        }
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    /// A piece of the 440 Hz tone, as Core Media sample data.
    private static func toneBuffer(start: Int, frames: Int, sampleRate: Double) throws -> CMSampleBuffer {
        var samples = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let value = Float(sin(2 * .pi * AudioFixtures.frequency * Double(start + frame) / sampleRate) * 0.5)
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        var format = AudioStreamBasicDescription.interleavedFloats(sampleRate: sampleRate, channels: 2)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &description)

        let length = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: length, flags: 0, blockBufferOut: &block)
        let data = try #require(block)
        let copied = samples.withUnsafeBytes { bytes -> OSStatus in
            guard let address = bytes.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: address, blockBuffer: data, offsetIntoDestination: 0, dataLength: length)
        }
        try #require(copied == noErr)

        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: data, formatDescription: try #require(description), sampleCount: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample)
        return try #require(sample)
    }

    // MARK: - Looking inside results

    struct Measurement: CustomStringConvertible {
        let seconds: Double
        /// The size as a player shows it, after rotation.
        let displaySize: CGSize
        let codec: String
        let hasSound: Bool
        let dataRate: Float

        var description: String {
            "\(codec) \(Int(displaySize.width))×\(Int(displaySize.height)) \(String(format: "%.2f", seconds)) s"
                + (hasSound ? " with sound" : " silent")
        }
    }

    static func measure(_ url: URL) async throws -> Measurement {
        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let (size, transform, descriptions, dataRate) = try await video.load(
            .naturalSize, .preferredTransform, .formatDescriptions, .estimatedDataRate)
        let shown = size.applying(transform)
        let codec = descriptions.first.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "none"
        return Measurement(
            seconds: try await asset.load(.duration).seconds,
            displaySize: CGSize(width: abs(shown.width), height: abs(shown.height)),
            codec: codec,
            hasSound: !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
            dataRate: dataRate)
    }

    /// The frame `seconds` into the video, turned the way a player shows it.
    static func frame(of url: URL, at seconds: Double = 0.5) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
    }

    /// Whether every quarter of `image` shows the test pattern's colour, by nearest colour.
    static func showsPattern(_ image: CGImage) throws -> Bool {
        try ImageFixtures.names(of: image) == ImageFixtures.expected().mapValues(ImageFixtures.nearestName)
    }
}

/// Feeds one track of an `AVAssetWriter` whenever it asks for more, until `appendNext` returns
/// `false` or the writer fails. A failed writer never asks again, so the wait also watches for that.
private final class TrackFeeder: @unchecked Sendable {
    private let input: AVAssetWriterInput
    private let writer: AVAssetWriter
    private let appendNext: () -> Bool
    private let queue = DispatchQueue(label: "VideoFixtures.TrackFeeder")
    private let finished = OSAllocatedUnfairLock(initialState: false)

    init(_ input: AVAssetWriterInput, writer: AVAssetWriter, appendNext: @escaping () -> Bool) {
        self.input = input
        self.writer = writer
        self.appendNext = appendNext
    }

    /// Feeds the track until it's done. If the writer misses telling the track it's ready, the
    /// wait nudges it; and the wait gives up after a minute, or when the test is cancelled, so a
    /// stuck writer fails the test instead of hanging the whole run.
    func run() async {
        input.requestMediaDataWhenReady(on: queue) { self.feed() }
        let deadline = ContinuousClock.now + .seconds(60)
        while !finished.withLock({ $0 }) && writer.status != .failed && !Task.isCancelled
            && ContinuousClock.now < deadline
        {
            if input.isReadyForMoreMediaData {
                queue.async { self.feed() }
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Appends while the track takes more. Runs on `queue`, so never twice at once.
    private func feed() {
        while !finished.withLock({ $0 }) && input.isReadyForMoreMediaData {
            if !appendNext() {
                input.markAsFinished()
                finished.withLock { $0 = true }
            }
        }
    }
}
