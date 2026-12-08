import AVFoundation

/// Writes new video files with `AVAssetExportSession`, the same engine as the "Export" menu in
/// QuickTime Player.
enum VideoExporter {
    /// Converts `asset` to a `fileType` video at `destination`.
    ///
    /// `codec` is the codec the result must use, or `nil` to keep the video's own when the new
    /// container allows it.
    static func export(
        _ asset: AVAsset,
        video: AVAssetTrack,
        to destination: URL,
        fileType: AVFileType,
        codec: VideoCodec?,
        options: ConversionOptions,
        progress: @escaping ProgressHandler
    ) async throws {
        let preset = try await preset(for: asset, video: video, fileType: fileType, codec: codec, options: options)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConversionError.encoderFailed("This Mac can't export this video.")
        }
        session.outputURL = destination
        session.outputFileType = fileType
        // Puts the index at the start of MP4s, so they can start playing before fully downloaded.
        session.shouldOptimizeForNetworkUse = fileType != .mov
        if !options.keepMetadata {
            // Removes location and other personal details, as "share" menus do.
            session.metadataItemFilter = .forSharing()
        }
        try await run(ExportSession(session), progress: progress)
    }

    /// Re-wraps (copies the video as it is) when the codec may stay and the container accepts
    /// the tracks; otherwise re-encodes at the best quality.
    static func preset(
        for asset: AVAsset, video: AVAssetTrack, fileType: AVFileType, codec: VideoCodec?, options: ConversionOptions
    ) async throws -> String {
        let sourceCodec = try await video.load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
        let keepable = [VideoCodec.h264, .hevc].contains { $0.codecTypes.contains(sourceCodec ?? 0) }
        let mayKeep: Bool =
            if let codec {
                codec.codecTypes.contains(sourceCodec ?? 0)
            } else {
                keepable
            }
        if mayKeep,
            await AVAssetExportSession.compatibility(
                ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: fileType)
        {
            return AVAssetExportPresetPassthrough
        }
        return (codec ?? options.videoCodec).exportPreset
    }

    /// Runs the export, reporting progress, and stops it if the task is cancelled.
    private static func run(_ session: ExportSession, progress: @escaping ProgressHandler) async throws {
        try Task.checkCancellation()
        // The export session reports progress only when asked, so ask a few times a second.
        let watcher = Task {
            while !Task.isCancelled {
                progress(session.progress)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { watcher.cancel() }

        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            session.cancel()
        }
        try session.checkResult()
    }
}

/// Wraps `AVAssetExportSession` so it can be watched and cancelled from other tasks.
///
/// The session is built to be used from any thread, but it's an older Objective-C class that
/// doesn't say so in a way Swift checks, hence `@unchecked Sendable`.
final class ExportSession: @unchecked Sendable {
    private let session: AVAssetExportSession

    init(_ session: AVAssetExportSession) {
        self.session = session
    }

    var progress: Double { Double(session.progress) }

    func export() async {
        await session.export()
    }

    func cancel() {
        session.cancelExport()
    }

    func checkResult() throws {
        switch session.status {
        case .completed:
            return
        case .cancelled:
            throw CancellationError()
        default:
            throw ConversionError.encoderFailed(
                session.error?.localizedDescription ?? "The video couldn't be exported.")
        }
    }
}
