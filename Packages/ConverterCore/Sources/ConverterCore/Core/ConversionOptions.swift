import Foundation

/// The video codec used when writing MP4, MOV and M4V.
public enum VideoCodec: String, Sendable, CaseIterable {
    /// Plays everywhere.
    case h264
    /// About half the size at the same quality, but older devices may not play it.
    case hevc
}

/// The page size for documents turned into PDF.
public enum PaperSize: String, Sendable, CaseIterable {
    /// Letter in the United States and other places that use it, A4 everywhere else.
    case automatic
    /// 210 × 297 mm.
    case a4
    /// 8.5 × 11 inches.
    case letter

    /// The page size in points (1/72 inch).
    public var size: CGSize {
        switch self {
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .letter: CGSize(width: 612, height: 792)
        case .automatic: Locale.current.measurementSystem == .us ? Self.letter.size : Self.a4.size
        }
    }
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

    /// The allowed range for `pageResolution`, in dots per inch.
    public static let pageResolutionRange: ClosedRange<Int> = 72...600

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

    /// The page size when a document becomes a PDF.
    public var paperSize: PaperSize

    /// The resolution of images made from PDF pages, in dots per inch. 150 is sharp on screen;
    /// 300 is print quality.
    public var pageResolution: Int {
        didSet { pageResolution = pageResolution.clamped(to: Self.pageResolutionRange) }
    }

    /// The part of a video to use, in seconds from its start, or `nil` for all of it. Used for
    /// animated GIFs, where the window lets you trim the video first.
    public var timeRange: ClosedRange<Double>?

    public init(
        imageQuality: Double = 0.85,
        videoCodec: VideoCodec = .h264,
        audioBitRate: Int = 256_000,
        keepMetadata: Bool = true,
        paperSize: PaperSize = .automatic,
        pageResolution: Int = 150,
        timeRange: ClosedRange<Double>? = nil
    ) {
        // `didSet` doesn't run inside an initializer, so the ranges are applied here too.
        self.imageQuality = imageQuality.clamped(to: Self.imageQualityRange)
        self.videoCodec = videoCodec
        self.audioBitRate = audioBitRate.clamped(to: Self.audioBitRateRange)
        self.keepMetadata = keepMetadata
        self.paperSize = paperSize
        self.pageResolution = pageResolution.clamped(to: Self.pageResolutionRange)
        self.timeRange = timeRange
    }
}

extension Comparable {
    /// This value, or the nearest end of `range` if it falls outside.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
