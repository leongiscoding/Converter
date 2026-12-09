import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct VideoConverterTests {
    private let runner = JobRunner(registry: .standard)

    // MARK: - What's offered

    @Test func offersEveryFormatExceptAMovsOwn() throws {
        let clip = InputFile(url: URL(filePath: "/tmp/clip.mov"), contentType: .quickTimeMovie)
        let formats = VideoConverter().outputFormats(for: clip)
        #expect(!formats.contains(VideoFormats.mov))
        #expect(formats.contains(VideoFormats.mp4H264))
        #expect(formats.contains(VideoFormats.gif))
        #expect(formats.contains(AudioFormats.wav))
        #expect(formats.count == VideoTarget.all.count - 1)
    }

    @Test func offersBothMP4CodecsForAnMP4() {
        let clip = InputFile(url: URL(filePath: "/tmp/clip.mp4"), contentType: .mpeg4Movie)
        let formats = VideoConverter().outputFormats(for: clip)
        #expect(formats.contains(VideoFormats.mp4H264) && formats.contains(VideoFormats.mp4HEVC))
        #expect(formats.count == VideoTarget.all.count)
    }

    @Test(arguments: [UTType.jpeg, .mpeg4Audio, .pdf, .plainText])
    func offersNothingForFilesThatArentVideos(type: UTType) {
        #expect(
            VideoConverter().outputFormats(for: InputFile(url: URL(filePath: "/tmp/file"), contentType: type)).isEmpty)
    }

    // MARK: - Re-wrapping and re-encoding

    @Test func copiesTheVideoAsItIsWhenOnlyTheContainerChanges() async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "clip.mov")
            try await VideoFixtures.writeClip(to: clip)
            let source = try await VideoFixtures.measure(clip)

            let result = try await VideoFixtures.measure(
                try await runner.run(InputFile(url: clip), to: VideoFormats.mp4H264))

            // Re-encoding would change the amount of video data; copying keeps it exactly.
            #expect(result.codec == "avc1")
            #expect(result.dataRate == source.dataRate, "\(source.dataRate) → \(result.dataRate)")
        }
    }

    @Test(arguments: [(VideoCodec.h264, "avc1"), (.hevc, "hvc1")])
    func reencodesProResWithTheChosenCodec(codec: VideoCodec, expected: String) async throws {
        try await withTemporaryFolder { folder in
            let master = folder.appending(path: "master.mov")
            try await VideoFixtures.writeClip(to: master, codec: .proRes422)

            let result = try await runner.run(
                InputFile(url: master), to: VideoFormats.m4v, options: ConversionOptions(videoCodec: codec))

            let measured = try await VideoFixtures.measure(result)
            #expect(measured.codec == expected, "\(measured)")
            #expect(try VideoFixtures.showsPattern(try await VideoFixtures.frame(of: result)))
        }
    }

    // MARK: - Rotation

    @Test(arguments: [
        VideoFormats.mp4H264, VideoFormats.mp4HEVC, VideoFormats.m4v, VideoFormats.gif, VideoFormats.stillPNG,
    ])
    func keepsARotatedClipUpright(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            // A phone held upright records sideways and marks the video "turn a quarter".
            let clip = folder.appending(path: "portrait.mov")
            try await VideoFixtures.writeClip(to: clip, transform: CGAffineTransform(rotationAngle: .pi / 2))
            let reference = try await VideoFixtures.frame(of: clip)
            #expect(reference.width == 120 && reference.height == 160)

            let result = try await runner.run(InputFile(url: clip), to: format)

            let picture: CGImage
            if format.family == .video {
                #expect(try await VideoFixtures.measure(result).displaySize == CGSize(width: 120, height: 160))
                picture = try await VideoFixtures.frame(of: result)
            } else {
                picture = try ImageFixtures.open(result).image
            }
            #expect(picture.width == 120 && picture.height == 160)
            // Each quarter must show the same colour as in the source, as a player shows it.
            #expect(try ImageFixtures.names(of: picture) == ImageFixtures.names(of: reference))
        }
    }

    // MARK: - Sound

    @Test func convertsAClipWithoutSound() async throws {
        try await withTemporaryFolder { folder in
            let silent = folder.appending(path: "silent.mov")
            try await VideoFixtures.writeClip(to: silent, sound: false)

            let result = try await runner.run(InputFile(url: silent), to: VideoFormats.mp4H264)
            #expect(!(try await VideoFixtures.measure(result).hasSound))
        }
    }

    @Test func explainsThatASilentClipHasNoSoundToSave() async throws {
        try await withTemporaryFolder { folder in
            let silent = folder.appending(path: "silent.mov")
            try await VideoFixtures.writeClip(to: silent, sound: false)

            await #expect(throws: ConversionError.unsupportedInput(silent, reason: "It has no sound.")) {
                try await runner.run(InputFile(url: silent), to: AudioFormats.wav)
            }
            #expect(try fileNames(in: folder) == ["silent.mov"])
        }
    }

    @Test func savesTheSoundAlone() async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "clip.mp4")
            try await VideoFixtures.writeClip(to: clip, seconds: 2)

            let result = try await runner.run(InputFile(url: clip), to: AudioFormats.flac)

            let measured = try AudioFixtures.measure(result)
            #expect(measured.isTone(seconds: 2, slack: 0.1), "\(measured)")
            #expect(measured.bitDepth == 16)  // The clip's sound is AAC, which is lossy.
        }
    }

    // MARK: - Details

    private static let location = "+03.1500+101.7000/"

    /// Whether the video at `url` records where it was filmed. MOV keeps QuickTime's location
    /// item; MP4 and M4V store the same thing in the MP4 format's own location field ('loci').
    private func hasLocation(_ url: URL) async throws -> Bool {
        let items = try await AVURLAsset(url: url).load(.metadata)
        return items.contains { item in
            item.identifier == .quickTimeMetadataLocationISO6709 || item.identifier?.rawValue == "uiso/loci"
        }
    }

    @Test func keepsTheLocationByDefault() async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "holiday.mov")
            try await VideoFixtures.writeClip(to: clip, codec: .proRes422, location: Self.location)
            try #require(try await hasLocation(clip))

            let result = try await runner.run(InputFile(url: clip), to: VideoFormats.mp4H264)
            #expect(try await hasLocation(result))
        }
    }

    @Test(arguments: [VideoFormats.mov, VideoFormats.m4v])
    func dropsTheLocationWhenAsked(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "holiday.mp4")
            try await VideoFixtures.writeClip(to: clip, location: Self.location)
            try #require(try await hasLocation(clip))

            let result = try await runner.run(
                InputFile(url: clip), to: format, options: ConversionOptions(keepMetadata: false))
            #expect(!(try await hasLocation(result)))
        }
    }

    // MARK: - GIF and still frames

    @Test func makesAnAnimatedGIFAtFifteenFramesASecond() async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "clip.mov")
            try await VideoFixtures.writeClip(to: clip, seconds: 2, width: 640, height: 480)

            let result = try await runner.run(InputFile(url: clip), to: VideoFormats.gif)

            let source = try #require(CGImageSourceCreateWithURL(result as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 30)
            let first = try ImageFixtures.open(result).image
            #expect(first.width == 480 && first.height == 360)  // Longest side capped at 480.
            #expect(try ImageFixtures.names(of: first) == ImageFixtures.expected().mapValues(ImageFixtures.nearestName))
        }
    }

    /// The window lets you trim a video before it becomes a GIF: only that part is used, at the
    /// full 15 frames a second, and a part reaching past the end stops at the end.
    @Test(arguments: [(0.5...1.5, 15), (1.0...2.0, 15), (2.5...10.0, 7), (0.0...Double.infinity, 45)])
    func makesAGIFFromTheChosenPart(range: ClosedRange<Double>, frames: Int) async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "clip.mov")
            try await VideoFixtures.writeClip(to: clip, seconds: 3)
            var options = ConversionOptions()
            options.timeRange = range

            let result = try await runner.run(InputFile(url: clip), to: VideoFormats.gif, options: options)

            let source = try #require(CGImageSourceCreateWithURL(result as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == frames)
        }
    }

    /// A GIF lasts at most 6 seconds: a longer video or part keeps its first 6 seconds, at the
    /// full 15 frames a second.
    @Test(arguments: [(nil, 90), (2.0...9.0, 90), (1.0...4.0, 45)] as [(ClosedRange<Double>?, Int)])
    func keepsGIFsToSixSeconds(range: ClosedRange<Double>?, frames: Int) async throws {
        try await withTemporaryFolder { folder in
            let clip = folder.appending(path: "long.mov")
            try await VideoFixtures.writeClip(to: clip, seconds: 10, sound: false)
            var options = ConversionOptions()
            options.timeRange = range

            let result = try await runner.run(InputFile(url: clip), to: VideoFormats.gif, options: options)

            let source = try #require(CGImageSourceCreateWithURL(result as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == frames)
        }
    }

    // MARK: - Failures

    @Test func refusesADamagedVideo() async throws {
        try await withTemporaryFolder { folder in
            let broken = try makeFile("broken.mp4", in: folder, contents: "not a video at all")
            await #expect(throws: ConversionError.unreadableFile(broken, reason: "It isn't a video, or it's damaged."))
            {
                try await runner.run(InputFile(url: broken), to: VideoFormats.mov)
            }
            #expect(try fileNames(in: folder) == ["broken.mp4"])
        }
    }

    @Test func leavesNothingBehindWhenCancelledPartWay() async throws {
        try await withTemporaryFolder { folder in
            let long = folder.appending(path: "long.mov")
            try await VideoFixtures.writeClip(to: long, seconds: 20, width: 1280, height: 720, sound: false)
            let input = try InputFile(url: long)
            let (started, signalStarted) = AsyncStream<Void>.makeStream()

            let job = Task {
                defer { signalStarted.finish() }  // Ends the wait below even if the job stops early.
                try await runner.run(input, to: VideoFormats.mp4HEVC) { fraction in
                    if fraction > 0.02 { signalStarted.yield() }
                }
            }
            for await _ in started { break }
            job.cancel()

            await #expect(throws: ConversionError.cancelled) { try await job.value }
            #expect(try fileNames(in: folder) == ["long.mov"])
        }
    }
}
