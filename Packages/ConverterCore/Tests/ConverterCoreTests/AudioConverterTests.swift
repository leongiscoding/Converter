import AudioToolbox
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct AudioConverterTests {
    private let runner = JobRunner(registry: .standard)

    private static let lossless = [
        AudioFormats.m4aLossless, AudioFormats.wav, AudioFormats.aiff, AudioFormats.flac, AudioFormats.caf,
    ]
    /// Every audio format, in the order offered: Ogg (Opus) comes last.
    private static let everyFormat = AudioTarget.all.map(\.format)

    // MARK: - What's offered

    @Test func offersEveryFormatExceptTheFilesOwn() async throws {
        try await withTemporaryFolder { folder in
            let wav = folder.appending(path: "song.wav")
            try AudioFixtures.writeTone(to: wav)
            let formats = AudioConverter().outputFormats(for: try InputFile(url: wav))
            #expect(formats == Self.everyFormat.filter { $0 != AudioFormats.wav })
        }
    }

    @Test(arguments: [(false, AudioFormats.m4aLossless), (true, AudioFormats.m4aAAC)])
    func offersTheOtherKindOfM4A(lossless: Bool, other: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let m4a = folder.appending(path: "song.m4a")
            try AudioFixtures.writeTone(to: m4a, lossless: lossless)
            let formats = AudioConverter().outputFormats(for: try InputFile(url: m4a))
            #expect(formats.contains(other))
            #expect(formats.count == Self.everyFormat.count - 1)
        }
    }

    @Test(arguments: [UTType.jpeg, .plainText, .pdf, .mpeg4Movie])
    func offersNothingForFilesThatArentAudio(type: UTType) {
        #expect(
            AudioConverter().outputFormats(for: InputFile(url: URL(filePath: "/tmp/file"), contentType: type)).isEmpty)
    }

    @Test func readsMP3() throws {
        // macOS can read MP3 but can't write it, so there's no MP3 test file: check it's accepted.
        let type = try #require(UTType(filenameExtension: "mp3"))
        #expect(AudioSource.canRead(type))
    }

    // MARK: - Keeping the sound intact

    @Test(arguments: [16, 24])
    func keepsTheBitDepthOfLosslessAudio(bitDepth: Int) async throws {
        try await withTemporaryFolder { folder in
            let master = folder.appending(path: "master.wav")
            try AudioFixtures.writeTone(to: master, bitDepth: bitDepth)
            for format in Self.lossless where format != AudioFormats.wav {
                let result = try await runner.run(InputFile(url: master), to: format)
                let measured = try AudioFixtures.measure(result)
                #expect(measured.bitDepth == bitDepth, "\(format.displayName): \(measured)")
                #expect(measured.isTone(), "\(format.displayName): \(measured)")
            }
        }
    }

    @Test func makesLossyAudio16BitWhenUncompressed() async throws {
        try await withTemporaryFolder { folder in
            let song = folder.appending(path: "song.m4a")
            try AudioFixtures.writeTone(to: song)
            let measured = try AudioFixtures.measure(try await runner.run(InputFile(url: song), to: AudioFormats.wav))
            #expect(measured.bitDepth == 16)
            #expect(measured.isTone())
        }
    }

    @Test(arguments: [1, 2, 6])
    func keepsTheNumberOfChannels(channels: Int) async throws {
        try await withTemporaryFolder { folder in
            let source = folder.appending(path: "channels.wav")
            try AudioFixtures.writeTone(to: source, channels: channels)
            for format in Self.everyFormat where format != AudioFormats.wav {
                let measured = try AudioFixtures.measure(try await runner.run(InputFile(url: source), to: format))
                // Ogg (Opus) holds mono or stereo, so surround sound is mixed down to stereo.
                let expected = format == AudioFormats.oggOpus ? min(channels, 2) : channels
                #expect(measured.channels == expected, "\(format.displayName): \(measured)")
                if channels == 6 && format == AudioFormats.m4aAAC {
                    // AAC keeps the subwoofer channel (LFE) to bass only, so the 440 Hz tone is
                    // filtered out of it. The other five must still carry the tone.
                    let loud = measured.loudness.filter { $0 > 0.25 }.count
                    #expect(loud == 5, "\(format.displayName): \(measured)")
                    #expect(abs(measured.frequency - AudioFixtures.frequency) < 10)
                } else {
                    #expect(measured.isTone(), "\(format.displayName): \(measured)")
                }
            }
        }
    }

    @Test func keepsHighSampleRatesExceptForAAC() async throws {
        try await withTemporaryFolder { folder in
            let hiRes = folder.appending(path: "hi-res.wav")
            try AudioFixtures.writeTone(to: hiRes, sampleRate: 96_000)
            let input = try InputFile(url: hiRes)

            let flac = try AudioFixtures.measure(try await runner.run(input, to: AudioFormats.flac))
            #expect(flac.sampleRate == 96_000)
            #expect(flac.isTone())

            // AAC can't go above 48 kHz, so the sample rate is converted.
            let aac = try AudioFixtures.measure(try await runner.run(input, to: AudioFormats.m4aAAC))
            #expect(aac.sampleRate == 48_000)
            #expect(aac.isTone())
        }
    }

    @Test func lowerAACBitRatesMakeSmallerFiles() async throws {
        try await withTemporaryFolder { folder in
            let master = folder.appending(path: "master.wav")
            try AudioFixtures.writeTone(to: master, seconds: 5)
            let input = try InputFile(url: master)
            let small = try await runner.run(
                input, to: AudioFormats.m4aAAC, options: ConversionOptions(audioBitRate: 64_000))
            let large = try await runner.run(
                input, to: AudioFormats.m4aAAC, options: ConversionOptions(audioBitRate: 256_000))

            let size = { (url: URL) in try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
            #expect(try size(small) < size(large))
        }
    }

    // MARK: - Song details

    private static let tags = [
        kAFInfoDictionary_Title: "Test Title", kAFInfoDictionary_Artist: "Test Artist",
        kAFInfoDictionary_Album: "Test Album",
    ]

    @Test(arguments: [AudioFormats.m4aAAC, AudioFormats.m4aLossless])
    func keepsTheTitleArtistAndAlbum(format: OutputFormat) async throws {
        try await withTemporaryFolder { folder in
            let tagged = folder.appending(path: "tagged.caf")
            try AudioFixtures.writeTaggedTone(to: tagged, tags: Self.tags)
            let result = try await runner.run(InputFile(url: tagged), to: format)

            let tags = try AudioSource(url: result).tags
            for (key, value) in Self.tags {
                #expect(tags[key] as? String == value, "\(format.displayName): \(key)")
            }
        }
    }

    @Test func dropsTheSongDetailsWhenAsked() async throws {
        try await withTemporaryFolder { folder in
            let tagged = folder.appending(path: "tagged.caf")
            try AudioFixtures.writeTaggedTone(to: tagged, tags: Self.tags)
            let result = try await runner.run(
                InputFile(url: tagged), to: AudioFormats.m4aAAC, options: ConversionOptions(keepMetadata: false))
            #expect(try AudioSource(url: result).tags[kAFInfoDictionary_Title] == nil)
        }
    }

    // MARK: - Failures

    @Test func refusesADamagedFileAndWritesNothing() async throws {
        try await withTemporaryFolder { folder in
            let broken = try makeFile("broken.wav", in: folder, contents: "RIFF but not really audio")
            await #expect(throws: ConversionError.unreadableFile(broken, reason: "It isn't audio, or it's damaged.")) {
                try await runner.run(InputFile(url: broken), to: AudioFormats.flac)
            }
            #expect(try fileNames(in: folder) == ["broken.wav"])
        }
    }

    @Test func leavesNothingBehindWhenCancelledPartWay() async throws {
        try await withTemporaryFolder { folder in
            let long = folder.appending(path: "long.wav")
            try AudioFixtures.writeTone(to: long, seconds: 120, bitDepth: 16)
            let input = try InputFile(url: long)
            let (started, signalStarted) = AsyncStream<Void>.makeStream()

            let job = Task {
                defer { signalStarted.finish() }  // Ends the wait below even if the job stops early.
                try await runner.run(input, to: AudioFormats.flac) { fraction in
                    if fraction > 0.05 { signalStarted.yield() }
                }
            }
            for await _ in started { break }
            job.cancel()

            await #expect(throws: ConversionError.cancelled) { try await job.value }
            #expect(try fileNames(in: folder) == ["long.wav"])
        }
    }
}
