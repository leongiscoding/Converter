import AudioToolbox
import UniformTypeIdentifiers

/// The formats audio can be converted to.
public enum AudioFormats {
    /// AAC in an .m4a file: small, plays everywhere. Lossy: some detail is thrown away.
    public static let m4aAAC = OutputFormat(
        id: "m4a-aac", displayName: "M4A (AAC)", fileExtension: "m4a", family: .audio)
    /// Apple Lossless in an .m4a file: about half the size of WAV, with nothing lost.
    public static let m4aLossless = OutputFormat(
        id: "m4a-alac", displayName: "M4A (Lossless)", fileExtension: "m4a", family: .audio)
    public static let wav = OutputFormat(id: "wav", displayName: "WAV", fileExtension: "wav", family: .audio)
    public static let aiff = OutputFormat(id: "aiff", displayName: "AIFF", fileExtension: "aiff", family: .audio)
    public static let flac = OutputFormat(id: "flac", displayName: "FLAC", fileExtension: "flac", family: .audio)
    public static let caf = OutputFormat(id: "caf", displayName: "CAF", fileExtension: "caf", family: .audio)
    /// Opus in an Ogg file: small and open, played by browsers, VLC and Android. Lossy.
    public static let oggOpus = OutputFormat(
        id: "ogg-opus", displayName: "Ogg (Opus)", fileExtension: "opus", family: .audio)
}

/// An audio format together with what the writer needs to know about it.
struct AudioTarget: Sendable {
    /// How the sound itself is stored inside the file.
    enum Encoding: Sendable, Equatable {
        /// Uncompressed samples, as in WAV, AIFF and CAF.
        case pcm(bigEndian: Bool, allowsFloat: Bool)
        case flac
        case appleLossless
        case aac
        case opus
    }

    let format: OutputFormat
    let type: UTType
    let fileType: AudioFileTypeID
    let encoding: Encoding
    /// Whether Core Audio can write title, artist and album into this kind of file.
    let supportsTags: Bool

    /// The Core Audio codec for `encoding`.
    var codec: AudioFormatID {
        switch encoding {
        case .pcm: kAudioFormatLinearPCM
        case .flac: kAudioFormatFLAC
        case .appleLossless: kAudioFormatAppleLossless
        case .aac: kAudioFormatMPEG4AAC
        case .opus: kAudioFormatOpus
        }
    }

    /// Every audio format, in the order the app shows them.
    static let all: [AudioTarget] = {
        var targets = [
            AudioTarget(
                format: AudioFormats.m4aAAC, type: .mpeg4Audio, fileType: kAudioFileM4AType, encoding: .aac,
                supportsTags: true),
            AudioTarget(
                format: AudioFormats.m4aLossless, type: .mpeg4Audio, fileType: kAudioFileM4AType,
                encoding: .appleLossless, supportsTags: true),
            AudioTarget(
                format: AudioFormats.wav, type: .wav, fileType: kAudioFileWAVEType,
                encoding: .pcm(bigEndian: false, allowsFloat: true), supportsTags: false),
            AudioTarget(
                format: AudioFormats.aiff, type: .aiff, fileType: kAudioFileAIFFType,
                encoding: .pcm(bigEndian: true, allowsFloat: false), supportsTags: false),
        ]
        if let flac = UTType("org.xiph.flac") {
            targets.append(
                AudioTarget(
                    format: AudioFormats.flac, type: flac, fileType: kAudioFileFLACType, encoding: .flac,
                    supportsTags: false))
        }
        if let caf = UTType("com.apple.coreaudio-format") {
            targets.append(
                AudioTarget(
                    format: AudioFormats.caf, type: caf, fileType: kAudioFileCAFType,
                    encoding: .pcm(bigEndian: false, allowsFloat: true), supportsTags: true))
        }
        // Ogg has no named constant in Core Audio's headers; its type code is "Oggf". Converter
        // writes the Ogg file itself (`OggOpusWriter`), so only the Opus encoder is needed.
        let ogg = AudioFileTypeID(0x4F67_6766)
        if let type = UTType("org.xiph.ogg-audio"), hasEncoder(for: kAudioFormatOpus) {
            targets.append(
                AudioTarget(
                    format: AudioFormats.oggOpus, type: type, fileType: ogg, encoding: .opus, supportsTags: false))
        }
        return targets
    }()

    /// Whether this Mac has an encoder for `codec`.
    private static func hasEncoder(for codec: AudioFormatID) -> Bool {
        var size: UInt32 = 0
        guard AudioFormatGetPropertyInfo(kAudioFormatProperty_EncodeFormatIDs, 0, nil, &size) == noErr else {
            return false
        }
        var codecs = [AudioFormatID](repeating: 0, count: Int(size) / MemoryLayout<AudioFormatID>.size)
        guard AudioFormatGetProperty(kAudioFormatProperty_EncodeFormatIDs, 0, nil, &size, &codecs) == noErr else {
            return false
        }
        return codecs.contains(codec)
    }

    static func target(for format: OutputFormat) -> AudioTarget? {
        all.first { $0.format == format }
    }
}
