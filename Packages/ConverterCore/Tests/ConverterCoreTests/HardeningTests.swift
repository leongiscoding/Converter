import Foundation
import ImageIO
import Testing

@testable import ConverterCore

/// Where results go and what comes in: real disks of other kinds (made as small disk images and
/// mounted for the test), a full disk, giant images, copy-protected media and iCloud files.
@Suite(.serialized, .timeLimit(.minutes(3)))
struct HardeningTests {
    private let runner = JobRunner(registry: .standard)

    // MARK: - Other disks

    /// USB drives and memory cards often use FAT or exFAT, which can't do everything a Mac disk
    /// can, such as moving a file into place in one step.
    @Test(arguments: ["MS-DOS", "ExFAT"])
    func savesResultsOnOtherKindsOfDisk(format: String) async throws {
        try await withMountedDisk(format: format, megabytes: 40) { disk in
            let picture = try ImageFixtures.writePattern(named: "photo.png", in: disk)
            let jpeg = try await runner.run(InputFile(url: picture), to: ImageFormats.jpeg)
            #expect(jpeg.deletingLastPathComponent().standardizedFileURL == disk.standardizedFileURL)
            #expect(try ImageFixtures.open(jpeg).image.width == 64)

            // A folder of results moves across too: one image per page of a PDF.
            let pdf = disk.appending(path: "pages.pdf")
            try DocumentFixtures.writePDF(pages: ["One", "Two"], to: pdf)
            let pages = try await runner.run(InputFile(url: pdf), to: ImageFormats.png)
            #expect(try fileNames(in: pages) == ["page 1.png", "page 2.png"])
            #expect(try visibleNames(in: disk) == ["pages (pages)", "pages.pdf", "photo.jpg", "photo.png"])
        }
    }

    @Test func saysWhenTheDiskIsFullAndLeavesNothing() async throws {
        try await withMountedDisk(format: "HFS+", megabytes: 2) { disk in
            // A minute of AAC is about 1 MB; as uncompressed WAV it's over 10 MB, more than fits.
            let song = disk.appending(path: "song.m4a")
            try AudioFixtures.writeTone(to: song, seconds: 60, lossless: false)
            let error = await #expect(throws: ConversionError.self) {
                try await runner.run(InputFile(url: song), to: AudioFormats.wav)
            }
            #expect(error?.localizedDescription.contains("disk is full") == true, "\(String(describing: error))")
            #expect(try visibleNames(in: disk) == ["song.m4a"])
        }
    }

    // MARK: - What comes in

    @Test func refusesImagesTooLargeForThisMac() throws {
        try withTemporaryFolderSync { folder in
            // Real giant photos take gigabytes to make, so the limit is lowered for the test.
            let file = try ImageFixtures.writePattern(named: "photo.png", in: folder)
            #expect(throws: ConversionError.self) { try ImageReader.open(file, maximumPixels: 64 * 32 - 1) }
            do {
                _ = try ImageReader.open(file, maximumPixels: 64 * 32 - 1)
            } catch {
                #expect(error.localizedDescription.contains("too large"), "\(error)")
            }
            #expect(try ImageReader.open(file, maximumPixels: 64 * 32).frameCount == 1)
        }
        // At least 200 megapixels on any Mac; 1.5 GB of memory is enough for that.
        #expect((200_000_000...1_000_000_000).contains(ImageReader.maximumPixels))
    }

    @Test func explainsCopyProtectedMedia() throws {
        #expect(InputFile.isCopyProtectedType(URL(filePath: "/Music/Song.m4p")))
        #expect(!InputFile.isCopyProtectedType(URL(filePath: "/Music/Song.m4a")))
        #expect(InputFile.copyProtectedReason.contains("copy-protected"))
    }

    @Test func explainsFilesInICloudThatArentDownloaded() {
        #expect(InputFile.cloudProblem(inCloud: true, status: .notDownloaded)?.contains("Download Now") == true)
        #expect(InputFile.cloudProblem(inCloud: true, status: .current) == nil)
        #expect(InputFile.cloudProblem(inCloud: true, status: .downloaded) == nil)
        #expect(InputFile.cloudProblem(inCloud: false, status: nil) == nil)
    }

    // MARK: - Helpers

    /// Makes a disk image of `format` ("HFS+", "MS-DOS" or "ExFAT"), mounts it for `body`, then
    /// unmounts it. (exFAT volume names can't be longer than 11 characters here.)
    private func withMountedDisk(format: String, megabytes: Int, _ body: (URL) async throws -> Void) async throws {
        try await withTemporaryFolder { folder in
            let image = folder.appending(path: "disk.dmg")
            let mountPoint = folder.appending(path: "mounted", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            try Self.hdiutil([
                "create", "-size", "\(megabytes)m", "-fs", format, "-volname", "CONVTEST", "-layout", "NONE",
                image.path(percentEncoded: false),
            ])
            try Self.hdiutil([
                "attach", "-nobrowse", "-noverify", "-mountpoint", mountPoint.path(percentEncoded: false),
                image.path(percentEncoded: false),
            ])
            defer { try? Self.hdiutil(["detach", "-force", mountPoint.path(percentEncoded: false)]) }
            // Make sure it's the new disk, not just the empty folder it's mounted on.
            let capacity = try mountPoint.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity
            try #require((capacity ?? .max) <= megabytes * 1_048_576, "the disk image didn't mount")
            try await body(mountPoint)
        }
    }

    private static func hdiutil(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = arguments + ["-quiet"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "hdiutil \(arguments.first ?? "") failed")
    }

    /// Names in `folder`, leaving out the hidden ones a disk keeps for itself (".fseventsd").
    private func visibleNames(in folder: URL) throws -> [String] {
        try fileNames(in: folder).filter { !$0.hasPrefix(".") }
    }

    private func withTemporaryFolderSync(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "HardeningTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }
}
