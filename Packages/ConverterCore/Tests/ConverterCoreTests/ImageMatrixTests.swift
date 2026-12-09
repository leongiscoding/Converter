import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

/// Converts the test pattern from every image format to every other, and checks each result.
///
/// Run `make reports` to also write the results to docs/reports/image-matrix.md.
/// A test that runs longer than its limit fails, by name, instead of stalling the whole run.
@Suite(.timeLimit(.minutes(2)))
struct ImageMatrixTests {
    private enum Outcome: String {
        case passed = "✓"
        case failed = "✗"
        case sameFormat = "–"
        case notOffered = "not offered"
    }

    /// Formats an input can be written in. WebP isn't here because macOS can read it but not
    /// write it, so there's no way to make a WebP test file. Icons only hold square pictures of
    /// set sizes, so they can't hold the 64 × 32 pattern; `ImageConverterTests` reads them.
    private static let inputs = ImageTarget.available.filter { $0.type != .pdf && $0.iconSizes.isEmpty }

    @Test func convertsEveryImageFormatToEveryOther() async throws {
        let runner = JobRunner(registry: .standard)
        var results: [(input: ImageTarget, outcomes: [Outcome])] = []

        for input in Self.inputs {
            let outcomes = try await withTemporaryFolder { folder in
                let file = folder.appending(path: "pattern.\(input.format.fileExtension)")
                try ImageFixtures.write([ImageFixtures.pattern()], as: input.type, to: file)
                let inputFile = try InputFile(url: file)
                let offered = runner.registry.outputFormats(for: inputFile)

                var outcomes: [Outcome] = []
                for output in ImageTarget.available {
                    if output.format == input.format {
                        outcomes.append(.sameFormat)
                    } else if !offered.contains(output.format) {
                        Issue.record("\(input.format.displayName) → \(output.format.displayName) isn't offered")
                        outcomes.append(.notOffered)
                    } else {
                        let passed = await check(inputFile, to: output, with: runner)
                        outcomes.append(passed ? .passed : .failed)
                    }
                }
                return outcomes
            }
            results.append((input, outcomes))
        }
        try writeReport(results)
    }

    /// Converts `input` to `output` and checks the result's type, size and colours.
    private func check(_ input: InputFile, to output: ImageTarget, with runner: JobRunner) async -> Bool {
        let pair = "\(input.url.pathExtension.uppercased()) → \(output.format.displayName)"
        do {
            let result = try await runner.run(input, to: output.format)
            if output.type == .pdf {
                let pdf = try #require(CGPDFDocument(result as CFURL))
                let page = try #require(pdf.page(at: 1)).getBoxRect(.mediaBox)
                #expect(page.size == CGSize(width: 64, height: 32), "\(pair): page size")
                return page.size == CGSize(width: 64, height: 32)
            }
            let opened = try ImageFixtures.open(result)
            let type = CGImageSourceGetType(opened.source) as String?
            if !output.iconSizes.isEmpty {
                return try checkIcon(opened.image, type: type, as: output, pair: pair)
            }
            let colors = try ImageFixtures.colors(of: opened.image)
            let correct =
                type == output.type.identifier && opened.image.width == 64 && opened.image.height == 32
                && ImageFixtures.matches(colors, ImageFixtures.expected())
            #expect(correct, "\(pair): type \(type ?? "none"), \(opened.image.width)×\(opened.image.height), \(colors)")
            return correct
        } catch {
            Issue.record("\(pair) failed: \(error.localizedDescription)")
            return false
        }
    }

    /// An icon holds square pictures up to the image's own size: for the 64 × 32 pattern, the
    /// largest is the biggest icon size up to 64, with the pattern across its middle half.
    private func checkIcon(_ image: CGImage, type: String?, as output: ImageTarget, pair: String) throws -> Bool {
        let side = try #require(output.iconSizes.map(\.pixels).filter { $0 <= 64 }.max())
        let band = try #require(image.cropping(to: CGRect(x: 0, y: side / 4, width: side, height: side / 2)))
        let colors = try ImageFixtures.colors(of: band)
        let correct =
            type == output.type.identifier && image.width == side && image.height == side
            && ImageFixtures.matches(colors, ImageFixtures.expected())
        #expect(correct, "\(pair): type \(type ?? "none"), \(image.width)×\(image.height), \(colors)")
        return correct
    }

    /// Writes the results as a Markdown table, when `CONVERTER_REPORT_DIR` is set.
    private func writeReport(_ results: [(input: ImageTarget, outcomes: [Outcome])]) throws {
        guard let folder = ProcessInfo.processInfo.environment["CONVERTER_REPORT_DIR"] else { return }
        let outputs = ImageTarget.available.map(\.format.displayName)
        let notWritable = ImageTarget.all.filter { target in
            !ImageTarget.available.contains { $0.format == target.format }
        }

        var lines = [
            "# Image conversion matrix",
            "",
            "Generated by `make reports` from `ImageMatrixTests`. Each conversion turns a 64×32 test",
            "pattern into the target format and checks the file type, the size and the colour of",
            "each quarter.",
            "",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "",
            "✓ converts correctly · ✗ fails · – same format, not offered",
            "",
            "| From \\ To | " + outputs.joined(separator: " | ") + " |",
            "|---|" + String(repeating: "---|", count: outputs.count),
        ]
        for (input, outcomes) in results {
            lines.append("| \(input.format.displayName) | " + outcomes.map(\.rawValue).joined(separator: " | ") + " |")
        }
        lines += [
            "",
            "Icons only come in square, set sizes. ICO and ICNS results must hold the largest icon",
            "size up to 64 pixels, with the pattern across its middle half and see-through bands",
            "above and below. ICO and ICNS input is checked in `MoreFormatsTests`, because an icon",
            "can't hold the 64×32 pattern.",
            "",
            "Also read but not tested here: WebP, and other formats macOS can open but not write,",
            "so no test file can be made.",
        ]
        if !notWritable.isEmpty {
            lines.append("")
            lines.append(
                "Not writable on this Mac: " + notWritable.map(\.format.displayName).joined(separator: ", ") + ".")
        }

        let directory = URL(filePath: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(
            to: directory.appending(path: "image-matrix.md"), atomically: true, encoding: .utf8)
    }
}
