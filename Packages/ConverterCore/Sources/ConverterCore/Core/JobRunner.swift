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
        let folder = input.folder
        guard FileManager.default.isWritableFile(atPath: folder.path(percentEncoded: false)) else {
            throw ConversionError.destinationNotWritable(folder, reason: "The folder is read-only.")
        }

        let staging = try makeStagingFolder(near: folder)
        // `defer` runs however this function ends: success, error or cancellation.
        defer { try? FileManager.default.removeItem(at: staging) }

        let stagedName = OutputNamer.name(base: input.baseName, fileExtension: format.fileExtension, attempt: 1)
        let staged = staging.appending(path: stagedName)
        let reporter = ProgressReporter(progress)
        reporter.report(0)

        do {
            try Task.checkCancellation()
            try await converter.convert(
                input, to: format, options: options, destination: staged,
                progress: { reporter.report($0) })
            // A converter that ignored cancellation still doesn't get its result saved.
            try Task.checkCancellation()
        } catch is CancellationError {
            throw ConversionError.cancelled
        } catch let error as ConversionError {
            throw error
        } catch {
            throw ConversionError.encoderFailed(error.localizedDescription)
        }

        guard FileManager.default.fileExists(atPath: staged.path(percentEncoded: false)) else {
            throw ConversionError.encoderFailed("No file was produced.")
        }
        let result = try place(staged, in: folder, base: input.baseName, fileExtension: format.fileExtension)
        reporter.report(1)
        return result
    }

    /// A new empty folder on the same disk as `folder`, so the finished result can be moved
    /// into place instantly instead of copied.
    private func makeStagingFolder(near folder: URL) throws -> URL {
        do {
            return try FileManager.default.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        } catch {
            throw ConversionError.destinationNotWritable(folder, reason: error.localizedDescription)
        }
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
            try? FileManager.default.removeItem(at: destination)
            throw ConversionError.destinationNotWritable(
                destination.deletingLastPathComponent(), reason: error.localizedDescription)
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
