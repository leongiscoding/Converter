import AudioToolbox
import Foundation
import UniformTypeIdentifiers

/// Audio to be encoded: the samples, and what the writer needs to know about them.
///
/// Audio files (`AudioSource`) and the sound in videos (`MovieAudio`) both provide it, so one
/// writer serves both.
protocol AudioSamples: AnyObject {
    var sampleRate: Double { get }
    var channels: UInt32 { get }
    /// About how many frames there are, for progress.
    var frameCount: Int64 { get }
    /// The bit depth of lossless audio, or `nil` for lossy audio.
    var bitDepth: Int? { get }
    var isFloat: Bool { get }
    /// The channel layout, for surround sound.
    var channelLayout: Data? { get }
    /// Song details such as title and artist.
    var tags: [String: Any] { get }

    /// Reads up to `frames` frames into `buffer` as interleaved 32-bit floats. Returns how many
    /// were read: 0 means the end.
    func readFloats(into buffer: UnsafeMutablePointer<Float>, frames: UInt32) throws -> UInt32
}

/// An audio file opened for reading through Core Audio's `ExtAudioFile`, which decodes any
/// format macOS supports (MP3, AAC, Apple Lossless, FLAC, WAV, AIFF, CAF) into plain samples.
final class AudioSource: AudioSamples {
    let url: URL
    let file: ExtAudioFileRef
    /// How the sound is stored in the file: codec, sample rate, channels, bit depth.
    let format: AudioStreamBasicDescription
    /// The number of sample frames (one sample per channel) in the file.
    let frameCount: Int64

    /// The file types Core Audio can read on this Mac.
    static let readableTypes: [UTType] = {
        var size: UInt32 = 0
        guard AudioFileGetGlobalInfoSize(kAudioFileGlobalInfo_ReadableTypes, 0, nil, &size) == noErr else { return [] }
        var fileTypes = [AudioFileTypeID](repeating: 0, count: Int(size) / MemoryLayout<AudioFileTypeID>.size)
        guard AudioFileGetGlobalInfo(kAudioFileGlobalInfo_ReadableTypes, 0, nil, &size, &fileTypes) == noErr else {
            return []
        }
        return fileTypes.flatMap { fileType -> [UTType] in
            var fileType = fileType
            var identifiers: Unmanaged<CFArray>?
            var size = UInt32(MemoryLayout<Unmanaged<CFArray>?>.size)
            let status = AudioFileGetGlobalInfo(
                kAudioFileGlobalInfo_UTIsForType, UInt32(MemoryLayout<AudioFileTypeID>.size), &fileType, &size,
                &identifiers)
            guard status == noErr, let list = identifiers?.takeRetainedValue() as? [String] else { return [] }
            return list.compactMap { UTType($0) }
        }
    }()

    static func canRead(_ type: UTType) -> Bool {
        readableTypes.contains { type.conforms(to: $0) }
    }

    /// Opens the audio at `url`, refusing files that aren't audio or are damaged.
    init(url: URL) throws {
        var opened: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &opened) == noErr, let opened else {
            if InputFile.isCopyProtectedType(url) {
                throw ConversionError.unsupportedInput(url, reason: InputFile.copyProtectedReason)
            }
            throw ConversionError.unreadableFile(url, reason: "It isn't audio, or it's damaged.")
        }
        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var frames: Int64 = 0
        var framesSize = UInt32(MemoryLayout<Int64>.size)
        guard ExtAudioFileGetProperty(opened, kExtAudioFileProperty_FileDataFormat, &formatSize, &format) == noErr,
            ExtAudioFileGetProperty(opened, kExtAudioFileProperty_FileLengthFrames, &framesSize, &frames) == noErr,
            format.mChannelsPerFrame > 0, format.mSampleRate > 0
        else {
            ExtAudioFileDispose(opened)
            throw ConversionError.unreadableFile(url, reason: "It isn't audio, or it's damaged.")
        }
        self.url = url
        self.file = opened
        self.format = format
        self.frameCount = frames
    }

    deinit {
        ExtAudioFileDispose(file)
    }

    var channels: UInt32 { format.mChannelsPerFrame }
    var sampleRate: Double { format.mSampleRate }
    var bitDepth: Int? { format.bitDepth }
    var isFloat: Bool { format.isFloat }

    /// Whether Core Audio has been told to hand over 32-bit floats yet.
    private var decodingToFloats = false

    func readFloats(into buffer: UnsafeMutablePointer<Float>, frames: UInt32) throws -> UInt32 {
        if !decodingToFloats {
            var client = AudioStreamBasicDescription.interleavedFloats(sampleRate: sampleRate, channels: channels)
            try AudioWriter.check(
                ExtAudioFileSetProperty(
                    file, kExtAudioFileProperty_ClientDataFormat,
                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client),
                "The audio couldn't be decoded.")
            decodingToFloats = true
        }
        var frames = frames
        var buffers = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: channels, mDataByteSize: frames * channels * 4, mData: UnsafeMutableRawPointer(buffer))
        )
        try AudioWriter.check(
            ExtAudioFileRead(file, &frames, &buffers), "The audio couldn't be read. It may be damaged.")
        return frames
    }

    /// The channel layout (which channel is left, right, centre and so on), when the file has one.
    var channelLayout: Data? {
        var size: UInt32 = 0
        guard ExtAudioFileGetPropertyInfo(file, kExtAudioFileProperty_FileChannelLayout, &size, nil) == noErr,
            size > 0
        else { return nil }
        var layout = Data(count: Int(size))
        let status = layout.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let address = bytes.baseAddress else { return kAudioFileUnspecifiedError }
            return ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileChannelLayout, &size, address)
        }
        return status == noErr ? layout : nil
    }

    /// The song details stored in the file: title, artist, album and so on.
    var tags: [String: Any] {
        guard let audioFile = underlyingFile(of: file) else { return [:] }
        var dictionary: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        guard AudioFileGetProperty(audioFile, kAudioFilePropertyInfoDictionary, &size, &dictionary) == noErr else {
            return [:]
        }
        return dictionary?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    /// The codec of the audio in the file at `url`, without decoding it, or `nil` if it can't
    /// be opened.
    static func codec(of url: URL) -> AudioFormatID? {
        (try? AudioSource(url: url))?.format.mFormatID
    }
}

/// The plain `AudioFile` behind an `ExtAudioFile`, which is where song details live.
func underlyingFile(of file: ExtAudioFileRef) -> AudioFileID? {
    var audioFile: AudioFileID?
    var size = UInt32(MemoryLayout<AudioFileID?>.size)
    guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioFile, &size, &audioFile) == noErr else {
        return nil
    }
    return audioFile
}

extension AudioStreamBasicDescription {
    /// The bit depth of lossless audio (16, 20, 24 or 32), or `nil` for lossy audio such as
    /// AAC and MP3, which has no fixed bit depth.
    var bitDepth: Int? {
        switch mFormatID {
        case kAudioFormatLinearPCM:
            return Int(mBitsPerChannel)
        case kAudioFormatAppleLossless, kAudioFormatFLAC:
            // Both store the original depth as a flag; FLAC uses Apple Lossless's values.
            return [1: 16, 2: 20, 3: 24, 4: 32][mFormatFlags]
        default:
            return nil
        }
    }

    /// Whether the samples are stored as floating-point numbers rather than whole numbers.
    var isFloat: Bool {
        mFormatID == kAudioFormatLinearPCM && mFormatFlags & kAudioFormatFlagIsFloat != 0
    }

    /// The plain form samples are exchanged in: 32-bit floats, channels interleaved.
    static func interleavedFloats(sampleRate: Double, channels: UInt32) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4 * channels, mFramesPerPacket: 1, mBytesPerFrame: 4 * channels,
            mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
    }
}
