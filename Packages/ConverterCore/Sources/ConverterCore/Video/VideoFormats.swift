import AVFoundation

/// The formats videos can be converted to.
public enum VideoFormats {
    /// MP4 with H.264 video: plays everywhere.
    public static let mp4H264 = OutputFormat(
        id: "mp4-h264", displayName: "MP4 (H.264)", fileExtension: "mp4", family: .video)
    /// MP4 with HEVC (H.265) video: about half the size at the same quality.
    public static let mp4HEVC = OutputFormat(
        id: "mp4-hevc", displayName: "MP4 (HEVC)", fileExtension: "mp4", family: .video)
    /// QuickTime movie. Keeps the video as it is when it can, otherwise uses the chosen codec.
    public static let mov = OutputFormat(id: "mov", displayName: "MOV", fileExtension: "mov", family: .video)
    /// The MP4 variant Apple's apps use. Keeps the video as it is when it can.
    public static let m4v = OutputFormat(id: "m4v", displayName: "M4V", fileExtension: "m4v", family: .video)
    /// The video as an animated GIF, at up to 15 frames a second and 480 pixels.
    public static let gif = OutputFormat(
        id: "video-gif", displayName: "GIF (animated)", fileExtension: "gif", family: .image)
    /// One picture from the middle of the video.
    public static let stillJPEG = OutputFormat(
        id: "still-jpeg", displayName: "Still Frame (JPEG)", fileExtension: "jpg", family: .image)
    public static let stillPNG = OutputFormat(
        id: "still-png", displayName: "Still Frame (PNG)", fileExtension: "png", family: .image)
}

/// A format a video can become, and how.
struct VideoTarget: Sendable {
    enum Kind: Sendable {
        /// A new video file. `codec` is the one to use, or `nil` to keep the video's own.
        case movie(AVFileType, codec: VideoCodec?)
        case animatedGIF
        /// A still picture, written in this image format.
        case still(OutputFormat)
        /// Only the sound.
        case audio(OutputFormat)
    }

    let format: OutputFormat
    let kind: Kind

    /// Every format a video can become, in the order the app shows them.
    static let all: [VideoTarget] = [
        VideoTarget(format: VideoFormats.mp4H264, kind: .movie(.mp4, codec: .h264)),
        VideoTarget(format: VideoFormats.mp4HEVC, kind: .movie(.mp4, codec: .hevc)),
        VideoTarget(format: VideoFormats.mov, kind: .movie(.mov, codec: nil)),
        VideoTarget(format: VideoFormats.m4v, kind: .movie(.m4v, codec: nil)),
        VideoTarget(format: VideoFormats.gif, kind: .animatedGIF),
        VideoTarget(format: VideoFormats.stillJPEG, kind: .still(ImageFormats.jpeg)),
        VideoTarget(format: VideoFormats.stillPNG, kind: .still(ImageFormats.png)),
        VideoTarget(format: AudioFormats.m4aAAC, kind: .audio(AudioFormats.m4aAAC)),
        VideoTarget(format: AudioFormats.wav, kind: .audio(AudioFormats.wav)),
        VideoTarget(format: AudioFormats.aiff, kind: .audio(AudioFormats.aiff)),
        VideoTarget(format: AudioFormats.flac, kind: .audio(AudioFormats.flac)),
    ]

    static func target(for format: OutputFormat) -> VideoTarget? {
        all.first { $0.format == format }
    }
}

extension VideoCodec {
    /// The Core Media name for the codec's video data.
    var codecTypes: [CMVideoCodecType] {
        switch self {
        case .h264: [kCMVideoCodecType_H264]
        case .hevc: [kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, FourCharCode(0x6865_7631)]  // + 'hev1'
        }
    }

    /// The export preset that re-encodes to this codec at the best quality, keeping the size.
    var exportPreset: String {
        switch self {
        case .h264: AVAssetExportPresetHighestQuality
        case .hevc: AVAssetExportPresetHEVCHighestQuality
        }
    }
}
