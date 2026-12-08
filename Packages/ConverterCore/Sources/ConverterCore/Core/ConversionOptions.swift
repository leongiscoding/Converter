/// The video codec used when writing MP4, MOV and M4V.
public enum VideoCodec: String, Sendable, CaseIterable {
    /// Plays everywhere.
    case h264
    /// About half the size at the same quality, but older devices may not play it.
    case hevc
}

/// Choices that apply to every conversion. Each converter uses the ones relevant to it.
///
/// Values outside their allowed range are pulled back into it, so a bad setting can never reach
/// an encoder.
public struct ConversionOptions: Hashable, Sendable {
    /// The allowed range for `imageQuality`.
    public static let imageQualityRange: ClosedRange<Double> = 0.1...1

    /// The allowed range for `audioBitRate`, in bits per second.
    public static let audioBitRateRange: ClosedRange<Int> = 64_000...320_000

    /// Quality for lossy image formats (JPEG, HEIC, AVIF), from 0.1 to 1.
    public var imageQuality: Double {
        didSet { imageQuality = imageQuality.clamped(to: Self.imageQualityRange) }
    }

    /// Codec for video output.
    public var videoCodec: VideoCodec

    /// Bit rate for AAC audio, in bits per second.
    public var audioBitRate: Int {
        didSet { audioBitRate = audioBitRate.clamped(to: Self.audioBitRateRange) }
    }

    /// Whether to copy metadata (camera details, location, tags) into the result.
    public var keepMetadata: Bool

    public init(
        imageQuality: Double = 0.85,
        videoCodec: VideoCodec = .h264,
        audioBitRate: Int = 256_000,
        keepMetadata: Bool = true
    ) {
        // `didSet` doesn't run inside an initializer, so the ranges are applied here too.
        self.imageQuality = imageQuality.clamped(to: Self.imageQualityRange)
        self.videoCodec = videoCodec
        self.audioBitRate = audioBitRate.clamped(to: Self.audioBitRateRange)
        self.keepMetadata = keepMetadata
    }
}

extension Comparable {
    /// This value, or the nearest end of `range` if it falls outside.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
