import AVFoundation
import AudioToolbox

/// The sound track of a video, decoded to plain samples with `AVAssetReader`, so the Phase 4
/// audio writer can save it as M4A, WAV, AIFF or FLAC.
final class MovieAudio: AudioSamples {
    let sampleRate: Double
    let channels: UInt32
    let frameCount: Int64
    let bitDepth: Int?
    let isFloat = false
    let channelLayout: Data?
    let tags: [String: Any] = [:]

    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    /// Samples decoded but not yet handed over.
    private var pending: [Float] = []
    private var pendingStart = 0

    /// Prepares to read the first sound track of `asset`.
    ///
    /// - Throws: `ConversionError.unsupportedInput` if the video has no sound.
    init(asset: AVAsset, url: URL) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw ConversionError.unsupportedInput(url, reason: "It has no sound.")
        }
        let descriptions = try await track.load(.formatDescriptions)
        guard let description = descriptions.first,
            let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else {
            throw ConversionError.unreadableFile(url, reason: "Its sound couldn't be read.")
        }
        sampleRate = format.mSampleRate
        channels = format.mChannelsPerFrame
        bitDepth = format.bitDepth
        frameCount = Int64(try await asset.load(.duration).seconds * format.mSampleRate)

        var layoutSize = 0
        if let layout = CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: &layoutSize), layoutSize > 0 {
            channelLayout = Data(bytes: layout, count: layoutSize)
        } else {
            channelLayout = nil
        }

        // Ask for 32-bit floats, interleaved, at the track's own rate and channel count.
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: format.mSampleRate,
            AVNumberOfChannelsKey: format.mChannelsPerFrame,
        ]
        if format.mChannelsPerFrame > 2, let channelLayout {
            settings[AVChannelLayoutKey] = channelLayout
        }
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw ConversionError.unreadableFile(url, reason: error.localizedDescription)
        }
        output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw ConversionError.unreadableFile(url, reason: "Its sound couldn't be decoded.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw ConversionError.unreadableFile(
                url, reason: reader.error?.localizedDescription ?? "Its sound couldn't be decoded.")
        }
    }

    deinit {
        reader.cancelReading()
    }

    func readFloats(into buffer: UnsafeMutablePointer<Float>, frames: UInt32) throws -> UInt32 {
        let wanted = Int(frames) * Int(channels)
        var written = 0
        while written < wanted {
            if pendingStart == pending.count {
                guard try decodeNextChunk() else { break }
            }
            let count = min(wanted - written, pending.count - pendingStart)
            pending.withUnsafeBufferPointer { samples in
                if let start = samples.baseAddress {
                    (buffer + written).update(from: start + pendingStart, count: count)
                }
            }
            written += count
            pendingStart += count
        }
        return UInt32(written / Int(channels))
    }

    /// Decodes the next piece of the sound track into `pending`. Returns `false` at the end.
    private func decodeNextChunk() throws -> Bool {
        guard let sample = output.copyNextSampleBuffer() else {
            if reader.status == .failed {
                throw ConversionError.encoderFailed(
                    reader.error?.localizedDescription ?? "The video's sound couldn't be decoded.")
            }
            return false
        }
        guard let block = CMSampleBufferGetDataBuffer(sample) else {
            pending = []
            pendingStart = 0
            return true
        }
        let length = CMBlockBufferGetDataLength(block)
        pending = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        let status = pending.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let address = bytes.baseAddress else { return kAudioFileUnspecifiedError }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: address)
        }
        try AudioWriter.check(status, "The video's sound couldn't be decoded.")
        pendingStart = 0
        return true
    }
}
