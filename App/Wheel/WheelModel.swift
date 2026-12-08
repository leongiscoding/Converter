import ConverterCore
import Foundation
import Observation

/// What the wheel shows: the formats the dragged files can become, which slice is under the
/// pointer, and the words in the middle.
@MainActor
@Observable
final class WheelModel {
    /// One slice of the ring.
    enum Slice: Equatable {
        case format(OutputFormat)
        /// Opens the ring of the remaining formats.
        case more
        /// Returns to the first ring.
        case back
    }

    /// How many formats fit on the first ring before the rest go under More.
    static let firstRingSize = 7

    private(set) var files: [URL] = []
    private(set) var formats: [OutputFormat] = []
    private(set) var showingMore = false
    private(set) var hovered: WheelGeometry.Target = .centre
    /// Counts how often the wheel has opened, so the view can play its opening animation.
    private(set) var openings = 0

    @ObservationIgnored private var inputs: [InputFile] = []
    @ObservationIgnored let registry: ConverterRegistry
    /// How long the pointer rests on More or Back before the ring changes.
    @ObservationIgnored var restTime: Duration = .milliseconds(450)
    @ObservationIgnored private var resting: Task<Void, Never>?

    init(registry: ConverterRegistry = .standard) {
        self.registry = registry
    }

    /// Prepares the wheel for `urls`: the formats every one of them can become.
    func load(_ urls: [URL]) {
        files = urls
        inputs = urls.compactMap { try? InputFile(url: $0) }
        var formats = inputs.count == urls.count ? registry.commonOutputFormats(for: inputs) : []
        if inputs.count > 1 && inputs.count == urls.count {
            formats += registry.combinedFormats(for: inputs)
        }
        self.formats = formats
        showingMore = false
        hovered = .centre
        resting?.cancel()
        openings += 1
    }

    /// The slices of the ring showing now.
    var slices: [Slice] {
        guard formats.count > Self.firstRingSize + 1 else { return formats.map(Slice.format) }
        if showingMore {
            return formats.dropFirst(Self.firstRingSize).map(Slice.format) + [.back]
        }
        return formats.prefix(Self.firstRingSize).map(Slice.format) + [.more]
    }

    var geometry: WheelGeometry { WheelGeometry(sliceCount: slices.count) }

    /// The slice under the pointer, if it's over one.
    var hoveredSlice: Slice? {
        guard case .slice(let index) = hovered, slices.indices.contains(index) else { return nil }
        return slices[index]
    }

    /// The format a drop would convert to now, or `nil` if a drop would cancel.
    var formatUnderPointer: OutputFormat? {
        if case .format(let format) = hoveredSlice { return format }
        return nil
    }

    /// Updates which slice is under the pointer, from a point measured from the centre (y up).
    func pointerMoved(to point: CGPoint) {
        let target = geometry.target(at: point)
        guard target != hovered else { return }
        hovered = target
        resting?.cancel()
        if hoveredSlice == .more || hoveredSlice == .back {
            // Resting on More or Back switches the ring.
            let wait = restTime
            resting = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, let self else { return }
                self.showingMore.toggle()
                self.hovered = .centre
            }
        }
    }

    /// The words in the middle: what a drop here would make, or why nothing can be done.
    var centreText: String {
        if files.isEmpty { return "" }
        if formats.isEmpty {
            if files.count == 1 {
                return "This file can't be converted"
            }
            let everyFileConverts =
                inputs.count == files.count && inputs.allSatisfy { !registry.outputFormats(for: $0).isEmpty }
            return everyFileConverts ? "These files have no format in common" : "Some of these files can't be converted"
        }
        switch hoveredSlice {
        case .format(let format):
            return resultName(for: format)
        case .more:
            return "More formats…"
        case .back:
            return "Back"
        case nil:
            return draggedName
        }
    }

    /// "IMG_2041.heic", or "3 files".
    private var draggedName: String {
        files.count == 1 ? files[0].lastPathComponent : "\(files.count) files"
    }

    /// The name the result would get, such as "IMG_2041.jpg", or "3 files to JPEG".
    private func resultName(for format: OutputFormat) -> String {
        if inputs.count == 1 || registry.combinedFormats(for: inputs).contains(format), let first = inputs.first {
            return OutputNamer.name(base: first.baseName, fileExtension: format.fileExtension, attempt: 1)
        }
        return "\(inputs.count) files to \(format.displayName)"
    }
}
