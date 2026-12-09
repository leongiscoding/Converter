import AVFoundation

/// Writes Opus audio in an Ogg file (.opus), following RFC 7845.
///
/// macOS has an Opus encoder, but its Ogg file writer fails. So Apple's encoder makes the Opus
/// packets, and this writes the Ogg container around them itself. The container is simple:
/// a run of "pages", each starting with "OggS", a page number, a checksum and the sizes of the
/// packets in it. The first page says how the audio is set up ("OpusHead"), the second names the
/// app that wrote it ("OpusTags"), and the rest hold the sound.
///
/// Opus always runs at 48 kHz, so other sample rates are converted. Its basic channel mode holds
/// mono or stereo, so surround sound is mixed down to stereo.
enum OggOpusWriter {
    /// Frames read from the source at a time.
    private static let chunkFrames: AVAudioFrameCount = 8192

    static func convert(
        _ source: any AudioSamples, options: ConversionOptions, destination: URL, progress: ProgressHandler
    ) throws {
        let outputChannels = AVAudioChannelCount(min(source.channels, 2))
        guard let input = inputFormat(for: source),
            let output = AVAudioFormat(settings: [
                AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: outputChannels,
            ]),
            let converter = AVAudioConverter(from: input, to: output)
        else { throw ConversionError.encoderFailed("This Mac can't encode Opus audio.") }
        converter.downmix = source.channels > 2
        if let rates = converter.applicableEncodeBitRates?.map(\.intValue), !rates.isEmpty {
            converter.bitRate = rates.min { abs($0 - options.audioBitRate) < abs($1 - options.audioBitRate) } ?? 128_000
        }

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw ConversionError.encoderFailed("The Opus file couldn't be created.")
        }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        let stream = OggStream(file: file)
        let preSkip = Int(converter.primeInfo.leadingFrames)
        try stream.writePage(
            [Self.header(channels: Int(outputChannels), preSkip: preSkip, inputRate: Int(source.sampleRate))],
            granule: 0, flags: OggStream.beginning)
        try stream.writePage([Self.tags()], granule: 0)

        let reader = SourceReader(source: source, format: input)
        var samples = preSkip  // Granule positions count 48 kHz samples, including the skipped ones.
        var waiting: [Data] = []
        let total = max(Double(source.frameCount), 1)

        while true {
            try Task.checkCancellation()
            let packets = AVAudioCompressedBuffer(
                format: output, packetCapacity: 64, maximumPacketSize: max(converter.maximumOutputPacketSize, 1500))
            var failure: NSError?
            let status = converter.convert(to: packets, error: &failure) { _, inputStatus in
                reader.next(inputStatus)
            }
            if let error = reader.error { throw error }
            if status == .error {
                throw ConversionError.encoderFailed(
                    "The audio couldn't be encoded as Opus (\(failure?.localizedDescription ?? "unknown error")).")
            }
            for index in 0..<Int(packets.packetCount) {
                guard let descriptions = packets.packetDescriptions else { break }
                let description = descriptions[index]
                let packet = Data(
                    bytes: packets.data.advanced(by: Int(description.mStartOffset)),
                    count: Int(description.mDataByteSize))
                waiting.append(packet)
                samples += Self.samples(in: packet)
                // About a second of audio per page, and never more segments than a page holds.
                if waiting.count >= 50 || OggStream.segmentCount(of: waiting) > 240 {
                    try stream.writePage(waiting, granule: samples)
                    waiting = []
                }
            }
            progress(min(Double(reader.framesRead) / total, 1))
            if status == .endOfStream { break }
        }

        // The last page marks the end, and its position tells players to drop the encoder's
        // padding after the real end of the sound.
        let realEnd = preSkip + Int((Double(reader.framesRead) * 48_000 / source.sampleRate).rounded())
        try stream.writePage(waiting, granule: min(samples, realEnd), flags: OggStream.end)
    }

    /// The source's samples as interleaved 32-bit floats, with its channel layout for surround.
    private static func inputFormat(for source: any AudioSamples) -> AVAudioFormat? {
        let channels = AVAudioChannelCount(source.channels)
        if channels <= 2 {
            return AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: channels, interleaved: true)
        }
        let layout =
            source.channelLayout.flatMap { data in
                data.withUnsafeBytes { bytes in
                    bytes.baseAddress.map {
                        AVAudioChannelLayout(layout: $0.assumingMemoryBound(to: AudioChannelLayout.self))
                    }
                }
            } ?? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)
        guard let layout else { return nil }
        return AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, interleaved: true, channelLayout: layout)
    }

    /// The "OpusHead" packet: version, channels, encoder delay, the original sample rate, no
    /// volume change, and channel mode 0 (mono or stereo).
    private static func header(channels: Int, preSkip: Int, inputRate: Int) -> Data {
        var data = Data("OpusHead".utf8)
        data.append(1)
        data.append(UInt8(channels))
        data.appendLittleEndian(UInt16(clamping: preSkip))
        data.appendLittleEndian(UInt32(clamping: inputRate))
        data.appendLittleEndian(UInt16(0))
        data.append(0)
        return data
    }

    /// The "OpusTags" packet: the writing app's name, and no tags.
    private static func tags() -> Data {
        let vendor = Data("Converter".utf8)
        var data = Data("OpusTags".utf8)
        data.appendLittleEndian(UInt32(vendor.count))
        data.append(vendor)
        data.appendLittleEndian(UInt32(0))
        return data
    }

    /// How many 48 kHz samples an Opus packet decodes to, from its first byte (RFC 6716, 3.1).
    static func samples(in packet: Data) -> Int {
        guard let toc = packet.first else { return 0 }
        let config = Int(toc >> 3)
        // Frame length in 48 kHz samples: SILK, hybrid and CELT modes.
        let frame: Int =
            switch config {
            case 0..<12: [480, 960, 1920, 2880][config % 4]
            case 12..<16: [480, 960][config % 2]
            default: [120, 240, 480, 960][config % 4]
            }
        let frames: Int =
            switch toc & 0x3 {
            case 0: 1
            case 1, 2: 2
            default: packet.count > 1 ? Int(packet[packet.startIndex + 1] & 0x3F) : 0
            }
        return frame * frames
    }
}

/// Hands the source's samples to the encoder a chunk at a time.
private final class SourceReader {
    let source: any AudioSamples
    let format: AVAudioFormat
    private(set) var framesRead = 0
    private(set) var error: Error?
    private var finished = false

    init(source: any AudioSamples, format: AVAudioFormat) {
        self.source = source
        self.format = format
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard !finished, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
            let samples = buffer.floatChannelData?[0]
        else {
            status.pointee = .endOfStream
            return nil
        }
        do {
            let frames = try source.readFloats(into: samples, frames: 8192)
            guard frames > 0 else {
                finished = true
                status.pointee = .endOfStream
                return nil
            }
            buffer.frameLength = frames
            framesRead += Int(frames)
            status.pointee = .haveData
            return buffer
        } catch {
            self.error = error
            finished = true
            status.pointee = .endOfStream
            return nil
        }
    }
}

/// One Ogg stream being written to a file, page by page.
private final class OggStream {
    static let beginning: UInt8 = 0x02
    static let end: UInt8 = 0x04

    private let file: FileHandle
    private let serial = UInt32.random(in: 1...UInt32.max)
    private var sequence: UInt32 = 0

    init(file: FileHandle) {
        self.file = file
    }

    /// A packet's size is stored as 255s followed by the rest, so it takes size / 255 + 1 slots.
    static func segmentCount(of packets: [Data]) -> Int {
        packets.reduce(0) { $0 + $1.count / 255 + 1 }
    }

    func writePage(_ packets: [Data], granule: Int, flags: UInt8 = 0) throws {
        var segments: [UInt8] = []
        for packet in packets {
            segments += [UInt8](repeating: 255, count: packet.count / 255) + [UInt8(packet.count % 255)]
        }
        var page = Data("OggS".utf8)
        page.append(0)  // Version.
        page.append(flags)
        page.appendLittleEndian(UInt64(granule))
        page.appendLittleEndian(serial)
        page.appendLittleEndian(sequence)
        let checksumOffset = page.count
        page.appendLittleEndian(UInt32(0))  // The checksum, filled in below.
        page.append(UInt8(segments.count))
        page.append(contentsOf: segments)
        for packet in packets {
            page.append(packet)
        }
        let checksum = OggStream.crc(page)
        page.replaceSubrange(
            checksumOffset..<checksumOffset + 4, with: withUnsafeBytes(of: checksum.littleEndian) { Data($0) })
        try file.write(contentsOf: page)
        sequence += 1
    }

    /// Ogg's checksum: CRC-32 with polynomial 0x04C11DB7, not reflected, starting from 0.
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index) << 24
        for _ in 0..<8 {
            value = value & 0x8000_0000 != 0 ? (value << 1) ^ 0x04C1_1DB7 : value << 1
        }
        return value
    }

    private static func crc(_ data: Data) -> UInt32 {
        data.reduce(UInt32(0)) { crc, byte in
            (crc << 8) ^ table[Int(((crc >> 24) ^ UInt32(byte)) & 0xFF)]
        }
    }
}

extension Data {
    fileprivate mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
