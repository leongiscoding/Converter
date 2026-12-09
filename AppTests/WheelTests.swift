import AppKit
import ConverterCore
import Foundation
import ImageIO
import SwiftUI
import Testing

@testable import Converter

// MARK: - When the wheel opens

struct DragTriggerTests {
    private typealias Snapshot = DragTrigger.Snapshot

    /// Feeds snapshots in order and collects what the trigger said.
    private func run(_ snapshots: [Snapshot]) -> [DragTrigger.Event] {
        var trigger = DragTrigger()
        return snapshots.compactMap { trigger.update($0) }
    }

    private func up(_ count: Int = 0, key: Bool = false) -> Snapshot {
        Snapshot(mouseDown: false, dragCount: count, keyDown: key)
    }

    private func down(_ count: Int, key: Bool = false) -> Snapshot {
        Snapshot(mouseDown: true, dragCount: count, keyDown: key)
    }

    @Test func opensWhenTheKeyIsTappedDuringADrag() {
        // Press, start dragging (the drag clipboard changes), tap Shift, release.
        let events = run([up(), down(1), down(2), down(2, key: true), down(2, key: false), up(2)])
        #expect(events == [.open, .close])
    }

    @Test func staysClosedForAPlainDrag() {
        #expect(run([up(), down(1), down(2), down(2), up(2)]).isEmpty)
    }

    @Test func staysClosedForAClickOrAWindowDrag() {
        // The drag clipboard never changes, so it isn't a file drag, even with Shift tapped.
        #expect(run([up(), down(5), down(5, key: true), down(5), up(5)]).isEmpty)
    }

    @Test func ignoresAKeyHeldFromTheStartOfTheDrag() {
        // Shift-dragging as usual: held before the drag, held throughout.
        #expect(run([up(key: true), down(1, key: true), down(2, key: true), down(2, key: true), up(2)]).isEmpty)
    }

    @Test func opensWhenAHeldKeyIsLetGoAndPressedAgain() {
        let events = run([down(1, key: true), down(2, key: true), down(2), down(2, key: true), up(2)])
        #expect(events == [.open, .close])
    }

    @Test func ignoresATapBeforeTheDragStarts() {
        // Shift tapped while the button is down but before anything is dragged.
        let events = run([down(1), down(1, key: true), down(1), down(2), down(2), up(2)])
        #expect(events.isEmpty)
    }

    @Test func opensOnlyOncePerDrag() {
        let events = run([down(1), down(2), down(2, key: true), down(2), down(2, key: true), up(2)])
        #expect(events == [.open, .close])
    }

    @Test func startsAfreshAfterAReset() {
        var trigger = DragTrigger()
        _ = [down(1), down(2), down(2, key: true)].map { trigger.update($0) }
        #expect(trigger.isOpen)
        trigger.reset()
        #expect(!trigger.isOpen)
        #expect(trigger.update(up(2)) == nil)  // No close for a wheel already closed by a drop.
    }
}

// MARK: - The wheel's shape

struct WheelGeometryTests {
    @Test(arguments: [
        (CGPoint(x: 0, y: 100), 0),  // Straight up: the first slice.
        (CGPoint(x: 100, y: 0), 1),  // Right.
        (CGPoint(x: 0, y: -100), 2),  // Down.
        (CGPoint(x: -100, y: 0), 3),  // Left.
        (CGPoint(x: 60, y: 70), 0),  // Up and slightly right: still the top slice.
        (CGPoint(x: 80, y: 70), 1),  // Past the diagonal: the right slice.
    ])
    func findsTheSliceUnderAPoint(point: CGPoint, slice: Int) {
        #expect(WheelGeometry(sliceCount: 4).target(at: point) == .slice(slice))
    }

    @Test func treatsTheMiddleAsCancelAndBeyondTheRingAsOutside() {
        let geometry = WheelGeometry(sliceCount: 6)
        #expect(geometry.target(at: CGPoint(x: 10, y: 10)) == .centre)
        #expect(geometry.target(at: CGPoint(x: 0, y: 200)) == .outside)
    }

    @Test func coversTheWholeRingWithEverySliceCount() {
        for count in 1...12 {
            let geometry = WheelGeometry(sliceCount: count)
            var seen: Set<Int> = []
            for degrees in stride(from: 0.0, to: 360, by: 1) {
                let angle = degrees * .pi / 180
                if case .slice(let index) = geometry.target(at: CGPoint(x: 100 * sin(angle), y: 100 * cos(angle))) {
                    seen.insert(index)
                }
            }
            #expect(seen == Set(0..<count), "\(count) slices")
        }
    }
}

// MARK: - What the wheel offers

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WheelModelTests {
    @Test func putsTheFirstSevenFormatsOnTheRingAndTheRestUnderMore() async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel(registry: ConverterRegistry([ManyFormatsConverter()]))
            model.load([try makeTextFile("notes.txt", in: folder)])
            try #require(model.formats.count == 12)

            #expect(model.slices.count == WheelModel.firstRingSize + 1)
            #expect(model.slices.last == .more)
            #expect(model.slices.first == .format(model.formats[0]))
        }
    }

    @Test func showsTheRestAfterRestingOnMore() async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel(registry: ConverterRegistry([ManyFormatsConverter()]))
            model.restTime = .milliseconds(20)
            model.load([try makeTextFile("notes.txt", in: folder)])
            let more = try #require(model.slices.firstIndex(of: .more))

            model.pointerMoved(to: point(onSlice: more, of: model.slices.count))
            #expect(model.centreText == "More formats…")
            try await Task.sleep(for: .milliseconds(200))

            #expect(model.showingMore)
            #expect(model.slices.last == .back)
            #expect(model.slices.first == .format(model.formats[WheelModel.firstRingSize]))
        }
    }

    @Test func namesTheResultForTheSliceUnderThePointer() async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel()
            model.load([try makeImage("IMG_2041.png", in: folder)])
            #expect(model.centreText == "IMG_2041.png")  // The view shows "Cancel" over the middle.
            #expect(model.formatUnderPointer == nil)

            model.pointerMoved(to: point(onSlice: 0, of: model.slices.count))
            let format = try #require(model.formatUnderPointer)
            #expect(model.centreText == "IMG_2041.\(format.fileExtension)")
        }
    }

    @Test func offersOnlyFormatsEveryDraggedFileCanBecome() async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel()
            model.load([try makeImage("a.png", in: folder), try makeTextFile("notes.txt", in: folder)])
            // A picture and a text file can both become a PDF, and nothing else.
            #expect(model.formats == [ImageFormats.pdf])
        }
    }

    @Test func keepsSevenOrEightFormatsOnOneRing() async throws {
        try await withTemporaryFolder { folder in
            // An MP3 offers seven audio formats: no need for a More slice.
            let model = WheelModel()
            model.load([try makeTextFile("song.mp3", in: folder, contents: "")])
            #expect(model.formats.count == 7)
            #expect(model.slices.count == model.formats.count)
            #expect(!model.slices.contains(.more))
        }
    }

    @Test func keepsTheEverydayImageFormatsOnTheFirstRing() async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel()
            model.load([try makeImage("photo.png", in: folder)])
            let first = model.slices.compactMap { slice -> String? in
                if case .format(let format) = slice { format.displayName } else { nil }
            }
            #expect(first == ["JPEG", "HEIC", "AVIF", "TIFF", "GIF", "BMP", "PDF"])
            #expect(model.slices.last == .more)
        }
    }

    @Test func explainsWhenNothingCanBeDone() async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel()
            model.load([try makeTextFile("bundle.zip", in: folder, contents: "PK")])
            #expect(model.slices.isEmpty)
            #expect(model.centreText == "This file can't be converted")
        }
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func drawsInLightAndDarkMode(scheme: ColorScheme) async throws {
        try await withTemporaryFolder { folder in
            let model = WheelModel()
            model.load([try makeImage("photo.png", in: folder)])
            let renderer = ImageRenderer(content: WheelView(model: model).environment(\.colorScheme, scheme))
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width == Int(WheelView.size) * 2 && image.height == Int(WheelView.size) * 2)

            // Set WHEEL_PICTURES (TEST_RUNNER_WHEEL_PICTURES for xcodebuild) to save the pictures.
            if let folder = ProcessInfo.processInfo.environment["WHEEL_PICTURES"] {
                let url = URL(filePath: folder).appending(path: "wheel-\(scheme == .dark ? "dark" : "light").png")
                let destination = try #require(
                    CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
        }
    }

    /// A point in the middle of slice `index` of `count`, measured from the centre, y up.
    private func point(onSlice index: Int, of count: Int) -> CGPoint {
        let angle = WheelGeometry(sliceCount: count).middleAngle(of: index)
        return CGPoint(x: 100 * sin(angle), y: 100 * cos(angle))
    }
}

// MARK: - Conversions started from the wheel

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WheelConversionTests {
    @Test func convertsDroppedFilesWhileOtherConversionsRun() async throws {
        try await withTemporaryFolder { folder in
            for index in 1...2 {
                try makeTextFile("slow \(index).txt", in: folder)
            }
            let photo = try makeImage("photo.png", in: folder)
            let registry = ConverterRegistry([SlowConverter(), ImageConverter()])
            let model = ConversionModel(runner: JobRunner(registry: registry), options: { ConversionOptions() })
            model.add((1...2).map { folder.appending(path: "slow \($0).txt") })
            model.convert()  // Two slow conversions take both places.

            model.convert([photo], to: ImageFormats.jpeg)  // Dropped on the wheel meanwhile.
            #expect(model.items.count == 3)
            #expect(model.items.last?.status == .waiting)

            model.cancel()
            await model.waitUntilFinished()
            #expect(model.items.map(\.status) == [.cancelled, .cancelled, .cancelled])

            model.convert([photo], to: ImageFormats.jpeg)
            await model.waitUntilFinished()
            guard case .done(let result) = model.items.last?.status else {
                Issue.record("\(String(describing: model.items.last?.status))")
                return
            }
            #expect(result.lastPathComponent == "photo.jpg")
        }
    }

    @Test func readsTheWheelSettings() throws {
        let defaults = try #require(UserDefaults(suiteName: "ConverterWheelTests-\(UUID().uuidString)"))
        #expect(AppSettings.wheelKey(from: defaults) == .shift)
        defaults.set(TriggerKey.option.rawValue, forKey: SettingsKey.wheelKey)
        #expect(AppSettings.wheelKey(from: defaults) == .option)
        defaults.set(false, forKey: SettingsKey.wheelEnabled)
        #expect(AppSettings.wheelKey(from: defaults) == nil)
    }
}

// MARK: - The menu bar icon

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct MenuBarIconTests {
    @Test(arguments: [(nil, 6), (0.0, 0), (0.2, 1), (0.5, 3), (0.99, 5), (1.0, 6)] as [(Double?, Int)])
    func lightsASliceForEachSixthOfTheWork(progress: Double?, lit: Int) {
        #expect(MenuBarGlyph.litSlices(for: progress) == lit)
    }

    @Test func drawsATemplateImageMacOSCanRecolour() {
        let image = MenuBarGlyph.image(litSlices: 3)
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
    }

    @Test func reportsProgressOnlyWhileConverting() async throws {
        try await withTemporaryFolder { folder in
            try makeTextFile("slow.txt", in: folder)
            let model = ConversionModel(
                runner: JobRunner(registry: ConverterRegistry([SlowConverter()])), options: { ConversionOptions() })
            model.add([folder.appending(path: "slow.txt")])
            #expect(model.overallProgress == nil)

            model.convert()
            let during = try #require(model.overallProgress)
            #expect(during >= 0 && during < 1)

            model.cancel()
            await model.waitUntilFinished()
            #expect(model.overallProgress == nil)
        }
    }
}
