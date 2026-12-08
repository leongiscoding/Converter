import AudioToolbox
import Foundation

/// Decodes an `AudioSource` and encodes it into a new file.
///
/// Both sides talk to the program in the same plain form, 32-bit floating-point samples at the
/// source's sample rate. Core Audio handles the rest: decoding the source, converting the sample
/// rate when the target needs another, and encoding. 32-bit floats hold 24-bit audio exactly, so
/// lossless conversions stay lossless.
enum AudioWriter {
    /// Frames converted per step: about a fifth of a second of CD-quality audio.
    static let chunkFrames: UInt32 = 8192

    /// The sample rates Apple's AAC encoder accepts.
    static let aacSampleRates: [Double] = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]

    static func convert(
        _ source: AudioSource, to target: AudioTarget, options: ConversionOptions, destination: URL,
        progress: ProgressHandler
    ) throws {
        var fileFormat = try outputFormat(for: source, target: target)
        let layouts = channelLayouts(for: source, format: fileFormat)

        var created: ExtAudioFileRef?
        let status = layouts.file.withUnsafeBytesOrNil { layoutPointer in
            ExtAudioFileCreateWithURL(
                destination as CFURL, target.fileType, &fileFormat,
                layoutPointer?.assumingMemoryBound(to: AudioChannelLayout.self), AudioFileFlags.eraseFile.rawValue,
                &created)
        }
        guard status == noErr, let output = created else {
            throw ConversionError.encoderFailed(
                "This Mac can't write \(target.format.displayName) audio like this (\(describe(status))).")
        }
        var outputOpen = true
        defer {
            if outputOpen { ExtAudioFileDispose(output) }
        }

        // Both files exchange 32-bit float samples, interleaved (left, right, left, right…).
        let channels = source.channels
        var client = AudioStreamBasicDescription(
            mSampleRate: source.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4 * channels, mFramesPerPacket: 1, mBytesPerFrame: 4 * channels,
            mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
        let clientSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(
            ExtAudioFileSetProperty(source.file, kExtAudioFileProperty_ClientDataFormat, clientSize, &client),
            "The audio couldn't be decoded.")
        try check(
            ExtAudioFileSetProperty(output, kExtAudioFileProperty_ClientDataFormat, clientSize, &client),
            "The audio couldn't be encoded.")
        if let sourceLayout = layouts.client {
            // The samples arrive in the source's channel order; Core Audio reorders them for the file.
            let status = sourceLayout.withUnsafeBytes { bytes -> OSStatus in
                guard let address = bytes.baseAddress else { return kAudioFileUnspecifiedError }
                return ExtAudioFileSetProperty(
                    output, kExtAudioFileProperty_ClientChannelLayout, UInt32(bytes.count), address)
            }
            try check(status, "The surround channels couldn't be arranged for \(target.format.displayName).")
        }
        if target.encoding == .aac {
            setBitRate(options.audioBitRate, on: output)
        }

        try copySamples(from: source, to: output, channels: channels, progress: progress)

        if target.supportsTags && options.keepMetadata {
            copyTags(source.tags, to: output)
        }
        outputOpen = false
        // Closing the file is what finishes it, so its result matters.
        try check(ExtAudioFileDispose(output), "The audio file couldn't be finished.")
    }

    /// Reads and writes the audio a chunk at a time, so a long recording never fills memory.
    private static func copySamples(
        from source: AudioSource, to output: ExtAudioFileRef, channels: UInt32, progress: ProgressHandler
    ) throws {
        let samples = UnsafeMutableBufferPointer<Float>.allocate(capacity: Int(chunkFrames * channels))
        defer { samples.deallocate() }
        let total = max(Double(source.frameCount), 1)
        var done = 0.0

        while true {
            try Task.checkCancellation()
            var frames = chunkFrames
            var buffers = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: channels, mDataByteSize: chunkFrames * channels * 4,
                    mData: UnsafeMutableRawPointer(samples.baseAddress)))
            try check(
                ExtAudioFileRead(source.file, &frames, &buffers), "The audio couldn't be read. It may be damaged.")
            if frames == 0 { break }
            try check(ExtAudioFileWrite(output, frames, &buffers), "The audio couldn't be written.")
            done += Double(frames)
            progress(done / total)
        }
    }

    /// The format of the new file: the target's codec, keeping the source's sample rate,
    /// channels and bit depth wherever the target allows.
    static func outputFormat(for source: AudioSource, target: AudioTarget) throws -> AudioStreamBasicDescription {
        let channels = source.channels
        var format = AudioStreamBasicDescription()
        format.mSampleRate = source.sampleRate
        format.mChannelsPerFrame = channels
        format.mFormatID = target.codec

        switch target.encoding {
        case .pcm(let bigEndian, let allowsFloat):
            let float = source.isFloat && allowsFloat && source.bitDepth == 32
            let bits = UInt32(float ? 32 : pcmDepth(for: source))
            format.mFormatFlags =
                (float ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) | kAudioFormatFlagIsPacked
                | (bigEndian ? kAudioFormatFlagIsBigEndian : 0)
            format.mBitsPerChannel = bits
            format.mBytesPerFrame = bits / 8 * channels
            format.mBytesPerPacket = format.mBytesPerFrame
            format.mFramesPerPacket = 1
            return format
        case .flac:
            format.mFormatFlags = depthFlag(for: min(losslessDepth(for: source), 24))
        case .appleLossless:
            format.mFormatFlags = depthFlag(for: losslessDepth(for: source))
        case .aac:
            // AAC tops out at 48 kHz: higher rates are converted down to the nearest it accepts.
            format.mSampleRate = aacSampleRates.last { $0 <= source.sampleRate } ?? aacSampleRates[0]
        }
        // Let Core Audio fill in the codec's other details, such as frames per packet.
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(
            AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &format),
            "This Mac can't write \(target.format.displayName) audio.")
        return format
    }

    /// The channel layouts for surround sound (more than two channels): the one to store in the
    /// file, and, when that differs, the source's, so Core Audio can reorder the channels.
    ///
    /// Encoders such as AAC accept only their own channel orders: AAC 5.1 starts with the centre
    /// speaker, while most files start with front left. Core Audio is asked which orders the
    /// encoder accepts.
    static func channelLayouts(
        for source: AudioSource, format: AudioStreamBasicDescription
    ) -> (file: Data?, client: Data?) {
        guard source.channels > 2, let sourceLayout = source.channelLayout else { return (nil, nil) }
        let accepted = encodableLayoutTags(for: format)
        guard !accepted.isEmpty else { return (sourceLayout, nil) }  // Uncompressed: any order.

        let sourceTag = sourceLayout.withUnsafeBytes { $0.loadUnaligned(as: AudioChannelLayoutTag.self) }
        if accepted.contains(sourceTag) {
            return (sourceLayout, nil)
        }
        // A layout tag's low 16 bits are its channel count.
        guard let tag = accepted.first(where: { $0 & 0xFFFF == source.channels }) else {
            return (sourceLayout, nil)
        }
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = tag
        return (Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size), sourceLayout)
    }

    /// The channel layouts the encoder for `format` accepts, or none for uncompressed audio.
    private static func encodableLayoutTags(for format: AudioStreamBasicDescription) -> [AudioChannelLayoutTag] {
        guard format.mFormatID != kAudioFormatLinearPCM else { return [] }
        var format = format
        let formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var size: UInt32 = 0
        guard
            AudioFormatGetPropertyInfo(
                kAudioFormatProperty_AvailableEncodeChannelLayoutTags, formatSize, &format, &size) == noErr
        else { return [] }
        var tags = [AudioChannelLayoutTag](repeating: 0, count: Int(size) / MemoryLayout<AudioChannelLayoutTag>.size)
        guard
            AudioFormatGetProperty(
                kAudioFormatProperty_AvailableEncodeChannelLayoutTags, formatSize, &format, &size, &tags) == noErr
        else { return [] }
        return tags
    }

    /// Bit depth for uncompressed output: the source's, rounded up to 16, 24 or 32. Lossy
    /// sources become 16-bit, the CD standard.
    static func pcmDepth(for source: AudioSource) -> Int {
        guard let depth = source.bitDepth, !source.isFloat else { return source.isFloat ? 24 : 16 }
        if depth <= 16 { return 16 }
        return depth <= 24 ? 24 : 32
    }

    /// Bit depth for lossless codecs: 16, 20, 24 or 32, matching the source.
    static func losslessDepth(for source: AudioSource) -> Int {
        if source.isFloat { return 24 }
        guard let depth = source.bitDepth else { return 16 }
        return [16, 20, 24, 32].first { $0 >= depth } ?? 32
    }

    /// Apple Lossless and FLAC record the original bit depth as a flag.
    static func depthFlag(for depth: Int) -> AudioFormatFlags {
        switch depth {
        case 20: kAppleLosslessFormatFlag_20BitSourceData
        case 24: kAppleLosslessFormatFlag_24BitSourceData
        case 32: kAppleLosslessFormatFlag_32BitSourceData
        default: kAppleLosslessFormatFlag_16BitSourceData
        }
    }

    /// Sets the AAC bit rate to the one the encoder allows that's closest to `bitRate`. The
    /// allowed rates depend on the sample rate and channel count.
    private static func setBitRate(_ bitRate: Int, on output: ExtAudioFileRef) {
        var converter: AudioConverterRef?
        var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
        guard ExtAudioFileGetProperty(output, kExtAudioFileProperty_AudioConverter, &size, &converter) == noErr,
            let converter
        else { return }

        var rangesSize: UInt32 = 0
        AudioConverterGetPropertyInfo(converter, kAudioConverterApplicableEncodeBitRates, &rangesSize, nil)
        var ranges = [AudioValueRange](
            repeating: AudioValueRange(), count: Int(rangesSize) / MemoryLayout<AudioValueRange>.size)
        AudioConverterGetProperty(converter, kAudioConverterApplicableEncodeBitRates, &rangesSize, &ranges)
        let allowed = ranges.flatMap { [$0.mMinimum, $0.mMaximum] }
        var chosen = UInt32(allowed.min { abs($0 - Double(bitRate)) < abs($1 - Double(bitRate)) } ?? Double(bitRate))

        AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &chosen)
        // Setting the configuration to nothing tells the file to pick up the changed encoder.
        var noConfig: UnsafeRawPointer?
        ExtAudioFileSetProperty(
            output, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<UnsafeRawPointer?>.size), &noConfig)
    }

    /// The song details copied across: the common ones every tagging app shows.
    static let copiedTags = [
        kAFInfoDictionary_Title, kAFInfoDictionary_Artist, kAFInfoDictionary_Album, kAFInfoDictionary_Genre,
        kAFInfoDictionary_Year, kAFInfoDictionary_TrackNumber, kAFInfoDictionary_Composer,
        kAFInfoDictionary_Comments,
    ]

    private static func copyTags(_ tags: [String: Any], to output: ExtAudioFileRef) {
        let kept = tags.filter { copiedTags.contains($0.key) }
        guard !kept.isEmpty, let audioFile = underlyingFile(of: output) else { return }
        let dictionary = kept as CFDictionary
        // Core Audio wants the address of a dictionary reference, as C would pass it.
        var reference: UnsafeRawPointer? = UnsafeRawPointer(Unmanaged.passUnretained(dictionary).toOpaque())
        withExtendedLifetime(dictionary) {
            // Best effort: a file without its tags is still a correct conversion.
            _ = AudioFileSetProperty(
                audioFile, kAudioFilePropertyInfoDictionary, UInt32(MemoryLayout<UnsafeRawPointer?>.size), &reference)
        }
    }

    /// Throws `message` if a Core Audio call failed.
    static func check(_ status: OSStatus, _ message: String) throws {
        guard status == noErr else {
            throw ConversionError.encoderFailed("\(message) (\(describe(status)))")
        }
    }

    /// Core Audio errors are often four letters packed into a number, such as 'fmt?'.
    static func describe(_ status: OSStatus) -> String {
        let value = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
        if bytes.allSatisfy({ (32..<127).contains($0) }), let text = String(bytes: bytes, encoding: .ascii) {
            return "error '\(text)'"
        }
        return "error \(status)"
    }
}

extension Optional where Wrapped == Data {
    /// Runs `body` with a pointer to the data's bytes, or with `nil` when there is no data.
    func withUnsafeBytesOrNil<Result>(_ body: (UnsafeRawPointer?) -> Result) -> Result {
        guard let data = self else { return body(nil) }
        return data.withUnsafeBytes { body($0.baseAddress) }
    }
}
