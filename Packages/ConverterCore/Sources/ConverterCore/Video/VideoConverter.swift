import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Converts videos: to MP4, MOV and M4V, to an animated GIF, to a still frame, and to their
/// sound alone.
///
/// When only the container changes and the video's codec is allowed in the new one, the video
/// is copied as it is ("re-wrapped"): fast, with no loss of quality. Otherwise it is re-encoded at
/// the highest quality, at its own size. Rotation and the video's details come across either way.
public struct VideoConverter: Converter {
    /// The longest an animated GIF lasts, in seconds. A longer video or part keeps its first
    /// 6 seconds.
    static let maximumGIFSeconds = 6.0
    /// GIF limits: frames per second and the longest side in pixels.
    static let gifFrameRate = 15.0
    static let gifMaximumSide = 480.0

    public init() {}

    /// M4V has no named constant in `UTType`.
    static let m4vType = UTType("com.apple.m4v-video")

    /// The file types AVFoundation can open on this Mac.
    static let readableTypes: [UTType] = AVURLAsset.audiovisualTypes().compactMap { UTType($0.rawValue) }

    public func outputFormats(for input: InputFile) -> [OutputFormat] {
        guard input.family == .video, Self.readableTypes.contains(where: { input.contentType.conforms(to: $0) })
        else { return [] }
        return VideoTarget.all
            .filter { target in
                // A .mov isn't offered MOV, and a .m4v isn't offered M4V. An .mp4 is offered both
                // MP4 codecs: finding out which one it already uses means reading the file.
                switch target.format {
                case VideoFormats.mov: !input.contentType.conforms(to: .quickTimeMovie)
                case VideoFormats.m4v: !(Self.m4vType.map(input.contentType.conforms) ?? false)
                default: true
                }
            }
            .map(\.format)
    }

    public func convert(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions,
        destination: URL,
        progress: @escaping ProgressHandler
    ) async throws {
        guard let target = VideoTarget.target(for: format) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        let asset = AVURLAsset(url: input.url)
        let video = try await Self.openVideo(asset, url: input.url)

        switch target.kind {
        case .movie(let fileType, let codec):
            try await VideoExporter.export(
                asset, video: video, to: destination, fileType: fileType, codec: codec, options: options,
                progress: progress)
        case .animatedGIF:
            try await FrameWriter.writeGIF(
                of: asset, range: options.timeRange, to: destination, progress: progress)
        case .still(let imageFormat):
            try await FrameWriter.writeStill(of: asset, as: imageFormat, options: options, to: destination)
        case .audio(let audioFormat):
            guard let audioTarget = AudioTarget.target(for: audioFormat) else {
                throw ConversionError.unsupportedConversion(
                    fileName: input.url.lastPathComponent, format: format.displayName)
            }
            let sound = try await MovieAudio(asset: asset, url: input.url)
            try AudioWriter.convert(
                sound, to: audioTarget, options: options, destination: destination, progress: progress)
        }
    }

    /// The video track of `asset`, refusing files that aren't playable videos.
    static func openVideo(_ asset: AVAsset, url: URL) async throws -> AVAssetTrack {
        if (try? await asset.load(.hasProtectedContent)) == true || InputFile.isCopyProtectedType(url) {
            throw ConversionError.unsupportedInput(url, reason: InputFile.copyProtectedReason)
        }
        let readable = (try? await asset.load(.isReadable)) ?? false
        guard readable, let track = try? await asset.loadTracks(withMediaType: .video).first else {
            throw ConversionError.unreadableFile(url, reason: "It isn't a video, or it's damaged.")
        }
        return track
    }
}
