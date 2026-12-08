import AVFoundation
import AudioToolbox
import Foundation
import Testing

@testable import ConverterCore

/// Test sounds made in code, and tools to measure the results.
///
/// Every test sound is a pure 440 Hz tone (the note A), so a result can be checked by counting
/// how often the wave crosses zero: about 880 times a second.
enum AudioFixtures {
    static let frequency = 440.0

    /// Writes a tone to `url`, in the format its extension names. ".m4a" is AAC unless
    /// `lossless` is set.
    static func writeTone(
        to url: URL,
        seconds: Double = 1,
        sampleRate: Double = 44_100,
        channels: Int = 2,
        bitDepth: Int = 24,
        lossless: Bool = false
    ) throws {
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        switch url.pathExtension {
        case "wav", "caf", "aiff":
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = bitDepth
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = url.pathExtension == "aiff"
        case "flac":
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = bitDepth
        case "m4a" where lossless:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = bitDepth
        case "m4a", "aac":
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 128_000
        default:
            throw FixtureError("No tone for .\(url.pathExtension)")
        }
        if channels > 2 {
            let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A))
            settings[AVChannelLayoutKey] = Data(bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size)
        }

        // The file is closed when `file` goes away at the end of this function.
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try #require(buffer.floatChannelData)
        for frame in 0..<Int(frames) {
            let sample = Float(sin(2 * .pi * frequency * Double(frame) / sampleRate) * 0.5)
            for channel in 0..<channels {
                data[channel][frame] = sample
            }
        }
        try file.write(from: buffer)
    }

    /// Writes a one-second tone as CAF with a title, artist and album.
    static func writeTaggedTone(to url: URL, tags: [String: String]) throws {
        try writeTone(to: url)
        var file: AudioFileID?
        try #require(AudioFileOpenURL(url as CFURL, .readWritePermission, kAudioFileCAFType, &file) == noErr)
        let audioFile = try #require(file)
        defer { AudioFileClose(audioFile) }
        let dictionary = tags as CFDictionary
        var reference: UnsafeRawPointer? = UnsafeRawPointer(Unmanaged.passUnretained(dictionary).toOpaque())
        let status = withExtendedLifetime(dictionary) {
            AudioFileSetProperty(
                audioFile, kAudioFilePropertyInfoDictionary, UInt32(MemoryLayout<UnsafeRawPointer?>.size), &reference)
        }
        try #require(status == noErr, "Couldn't tag the fixture")
    }

    /// What a finished audio file contains.
    struct Measurement: CustomStringConvertible {
        let codec: AudioFormatID
        let sampleRate: Double
        let channels: Int
        let bitDepth: Int?
        let seconds: Double
        /// The pitch of the first channel, from how often it crosses zero.
        let frequency: Double
        /// How loud every channel is, from 0 (silent) upwards. The test tone measures about 0.35.
        let loudness: [Double]

        var description: String {
            let depth = bitDepth.map { "\($0)-bit" } ?? "lossy"
            return "\(AudioWriter.describe(OSStatus(bitPattern: codec))) \(sampleRate) Hz \(channels) ch \(depth) "
                + "\(String(format: "%.3f", seconds)) s \(Int(frequency)) Hz loudness \(loudness.map { String(format: "%.2f", $0) })"
        }

        /// Whether this sounds like the test tone: the right length and pitch, on every channel.
        /// `slack` is how much longer than `expected` the file may be: lossy formats that don't
        /// record their encoder delay, such as ADTS AAC, decode with extra silence.
        func isTone(seconds expected: Double = 1, slack: Double = 0.03) -> Bool {
            seconds > expected - 0.03 && seconds < expected + slack && abs(frequency - AudioFixtures.frequency) < 10
                && loudness.allSatisfy { $0 > 0.25 && $0 < 0.45 }
        }
    }

    static func measure(_ url: URL) throws -> Measurement {
        let source = try AudioSource(url: url)
        let file = try AVAudioFile(forReading: url)
        let frames = AVAudioFrameCount(file.length)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(frames, 1)))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData)
        let count = Int(buffer.frameLength)
        let seconds = Double(count) / file.processingFormat.sampleRate

        // Lossy codecs can add a few hundredths of a second of silence at either end, so pitch
        // and loudness are measured over the part that sounds.
        let sounding = (0..<count).filter { abs(data[0][$0]) > 0.01 }
        let start = sounding.first ?? 0
        let end = (sounding.last ?? 0) + 1
        var crossings = 0
        for frame in (start + 1)..<max(end, start + 1) where (data[0][frame - 1] < 0) != (data[0][frame] < 0) {
            crossings += 1
        }
        let soundingSeconds = Double(end - start) / file.processingFormat.sampleRate
        let loudness = (0..<Int(file.processingFormat.channelCount)).map { channel in
            let sum = (start..<end).reduce(0.0) { $0 + Double(data[channel][$1] * data[channel][$1]) }
            return (sum / Double(max(end - start, 1))).squareRoot()
        }
        return Measurement(
            codec: source.format.mFormatID, sampleRate: source.sampleRate, channels: Int(source.channels),
            bitDepth: source.bitDepth, seconds: seconds, frequency: Double(crossings) / 2 / max(soundingSeconds, 0.001),
            loudness: loudness)
    }
}
