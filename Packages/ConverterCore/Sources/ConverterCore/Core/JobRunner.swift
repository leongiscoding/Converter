import Foundation
import os

/// Runs one conversion safely.
///
/// The converter writes into a private staging folder. Only a finished result is moved next to
/// the original, under a name that isn't taken, so:
///
/// - the original file is never touched,
/// - an existing file is never overwritten, even one created while the conversion was running,
/// - a failed or cancelled conversion leaves nothing behind.
public struct JobRunner: Sendable {
    /// After this many taken names ("photo 2.jpg" up to "photo 10000.jpg"), give up.
    static let maximumAttempts = 10_000

    public let registry: ConverterRegistry

    public init(registry: ConverterRegistry) {
        self.registry = registry
    }

    /// Converts `input` to `format` and saves the result in the same folder as `input`.
    ///
    /// - Returns: Where the result was saved.
    /// - Throws: `ConversionError`. Cancelling the task throws `ConversionError.cancelled`.
    @discardableResult
    public func run(
        _ input: InputFile,
        to format: OutputFormat,
        options: ConversionOptions = ConversionOptions(),
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> URL {
        guard let converter = registry.converter(for: input, to: format) else {
            throw ConversionError.unsupportedConversion(
                fileName: input.url.lastPathComponent, format: format.displayName)
        }
        return try await produce(
            in: input.folder, baseName: input.baseName, fileExtension: format.fileExtension, progress: progress
        ) { destination, report in
            try await converter.convert(input, to: format, options: options, destination: destination, progress: report)
        }
    }

    /// Combines `inputs`, in order, into one file of `format`, such as several images into one
    /// PDF. The result is saved next to the first input and named after it.
    ///
    /// - Returns: Where the result was saved.
    /// - Throws: `ConversionError`. Cancelling the task throws `ConversionError.cancelled`.
    @discardableResult
    public func combine(
        _ inputs: [InputFile],
        to format: OutputFormat,
        options: ConversionOptions = ConversionOptions(),
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> URL {
        guard let first = inputs.first, let combiner = registry.combiner(for: inputs, to: format) else {
            let fileName = inputs.count == 1 ? inputs[0].url.lastPathComponent : "These \(inputs.count) files"
            throw ConversionError.unsupportedConversion(fileName: fileName, format: format.displayName)
        }
        return try await produce(
            in: first.folder, baseName: first.baseName, fileExtension: format.fileExtension, progress: progress
        ) { destination, report in
            try await combiner.combine(inputs, to: format, options: options, destination: destination, progress: report)
        }
    }

    /// Runs `work` against a staging file and moves the finished result into `folder`.
    ///
    /// This is where every safety rule is enforced, for single conversions and combinations alike.
    private func produce(
        in folder: URL,
        baseName: String,
        fileExtension: String,
        progress: @escaping ProgressHandler,
        work: (_ destination: URL, _ progress: @escaping ProgressHandler) async throws -> Void
    ) async throws -> URL {
        guard FileManager.default.isWritableFile(atPath: folder.path(percentEncoded: false)) else {
            throw ConversionError.destinationNotWritable(folder, reason: "The folder is read-only.")
        }

        let staging = try makeStagingFolder(near: folder)
        // `defer` runs however this function ends: success, error or cancellation.
        defer { try? FileManager.default.removeItem(at: staging) }

        let staged = staging.appending(path: OutputNamer.name(base: baseName, fileExtension: fileExtension, attempt: 1))
        let reporter = ProgressReporter(progress)
        reporter.report(0)

        do {
            try Task.checkCancellation()
            try await work(staged) { reporter.report($0) }
            // A converter that ignored cancellation still doesn't get its result saved.
            try Task.checkCancellation()
        } catch is CancellationError {
            throw ConversionError.cancelled
        } catch {
            // Whatever the converter reported, a full disk is the real reason. It's checked
            // before the staging folder is removed, while the partial result still takes space.
            if Self.isFull(staging) {
                throw ConversionError.destinationNotWritable(folder, reason: Self.diskFullReason)
            }
            if let error = error as? ConversionError { throw error }
            throw ConversionError.encoderFailed(error.localizedDescription)
        }

        let produced = try producedItem(in: staging)
        let result = try place(produced.url, in: folder, base: produced.base, fileExtension: produced.fileExtension)
        reporter.report(1)
        return result
    }

    /// The one file or folder the converter left in `staging`, with its name split for numbering.
    ///
    /// Usually that's the file at the suggested destination. A converter that makes several
    /// files, such as one image per PDF page, puts them in one folder instead, so the whole
    /// result still moves into place in a single step.
    private func producedItem(in staging: URL) throws -> (url: URL, base: String, fileExtension: String) {
        let items =
            (try? FileManager.default.contentsOfDirectory(
                at: staging, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        guard let item = items.first else {
            throw ConversionError.encoderFailed("No file was produced.")
        }
        guard items.count == 1 else {
            throw ConversionError.encoderFailed("The converter produced more than one item.")
        }
        if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            // A folder keeps its whole name: "v1.2 notes (pages)" has no extension.
            return (item, item.lastPathComponent, "")
        }
        return (item, item.deletingPathExtension().lastPathComponent, item.pathExtension)
    }

    /// A new empty folder on the same disk as `folder`, so the finished result can be moved
    /// into place instantly instead of copied. Some disks, such as network shares and some USB
    /// drives, can't hold one; then the Mac's own temporary folder is used, and the result is
    /// copied across at the end.
    private func makeStagingFolder(near folder: URL) throws -> URL {
        if let nearby = try? FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        {
            return nearby
        }
        let fallback = FileManager.default.temporaryDirectory.appending(
            path: "Converter-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
            return fallback
        } catch {
            throw ConversionError.destinationNotWritable(folder, reason: error.localizedDescription)
        }
    }

    static let diskFullReason = "The disk is full. Make some space and try again."

    /// Whether the disk holding `url` has (almost) no space left.
    static func isFull(_ url: URL) -> Bool {
        guard let available = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return false }
        return available < 1_048_576
    }

    /// Moves `staged` into `folder` under the first free name, never replacing a file.
    private func place(_ staged: URL, in folder: URL, base: String, fileExtension: String) throws -> URL {
        for attempt in 1...Self.maximumAttempts {
            let name = OutputNamer.name(base: base, fileExtension: fileExtension, attempt: attempt)
            let candidate = folder.appending(path: name)
            let code = moveExclusively(staged, to: candidate)
            switch code {
            case 0:
                return candidate
            case EEXIST:
                continue  // The name is taken: try the next number.
            case EXDEV, ENOTSUP:
                // A different disk, or a disk that can't do an exclusive move: copy instead.
                if try copyIfFree(staged, to: candidate) {
                    return candidate
                }
            default:
                let reason = String(cString: strerror(code))
                throw ConversionError.destinationNotWritable(folder, reason: reason)
            }
        }
        throw ConversionError.destinationNotWritable(folder, reason: "Too many files have the same name.")
    }

    /// Renames `source` to `destination` in one step that fails with `EEXIST` instead of
    /// replacing an existing file. Returns 0 on success, or the error code.
    private func moveExclusively(_ source: URL, to destination: URL) -> Int32 {
        source.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return EINVAL }
                return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
    }

    /// Copies `source` to `destination` unless the name is taken. Returns `false` if it was.
    private func copyIfFree(_ source: URL, to destination: URL) throws -> Bool {
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            return false
        }
        do {
            // `copyItem` also refuses to replace a file that appeared since the check above.
            try FileManager.default.copyItem(at: source, to: destination)
            return true
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            return false
        } catch {
            // The copy started and failed part-way: remove the partial file it left.
            let folder = destination.deletingLastPathComponent()
            let full = (error as? CocoaError)?.code == .fileWriteOutOfSpace || Self.isFull(folder)
            try? FileManager.default.removeItem(at: destination)
            throw ConversionError.destinationNotWritable(
                folder, reason: full ? Self.diskFullReason : error.localizedDescription)
        }
    }
}

/// Passes progress on, kept between 0 and 1 and never going backwards, so a progress bar never
/// jumps back.
private final class ProgressReporter: Sendable {
    private let handler: ProgressHandler
    private let latest = OSAllocatedUnfairLock(initialState: -1.0)

    init(_ handler: @escaping ProgressHandler) {
        self.handler = handler
    }

    func report(_ value: Double) {
        let value = value.clamped(to: 0...1)
        let isNewer = latest.withLock { latest in
            guard value > latest else { return false }
            latest = value
            return true
        }
        if isNewer {
            handler(value)
        }
    }
}
