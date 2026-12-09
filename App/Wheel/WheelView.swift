import AppKit
import ConverterCore
import SwiftUI

/// The wheel itself: glass slices around a glass centre that shows the dragged file.
///
/// On macOS 26 and later each slice is made of Liquid Glass, Apple's frosted, light-bending
/// material, and the slices sit in one glass container so they flow into each other like liquid.
/// Earlier macOS versions get the regular frosted material instead.
struct WheelView: View {
    let model: WheelModel
    /// The wheel's full width and height, in points.
    static let size = 360.0
    /// The gap between neighbouring slices, in points.
    static let gap = 5.0

    @State private var appeared = false

    var body: some View {
        let geometry = model.geometry
        let centre = CGPoint(x: Self.size / 2, y: Self.size / 2)

        ZStack {
            glassContainer {
                ZStack {
                    ForEach(Array(model.slices.enumerated()), id: \.offset) { index, _ in
                        let highlighted = model.hovered == .slice(index)
                        Color.clear
                            .frame(width: Self.size, height: Self.size)
                            .wheelGlass(
                                in: SliceShape(geometry: geometry, index: index, centre: centre, gap: Self.gap),
                                tint: highlighted ? .accentColor : nil
                            )
                            // The slice under the pointer slides outwards, keeping its gaps.
                            .offset(lift(index: index, geometry: geometry, highlighted: highlighted))
                    }
                    Color.clear
                        .frame(width: geometry.innerRadius * 2 - Self.gap, height: geometry.innerRadius * 2 - Self.gap)
                        .wheelGlass(in: Circle(), tint: model.hovered == .centre ? .red.opacity(0.6) : nil)
                }
            }

            ForEach(Array(model.slices.enumerated()), id: \.offset) { index, slice in
                let highlighted = model.hovered == .slice(index)
                SliceLabel(slice: slice, highlighted: highlighted)
                    .position(labelPosition(index: index, geometry: geometry, centre: centre))
                    .offset(lift(index: index, geometry: geometry, highlighted: highlighted))
            }

            CentreLabel(model: model)
                .frame(width: geometry.innerRadius * 2 - 16)
        }
        .frame(width: Self.size, height: Self.size)
        .scaleEffect(appeared ? 1 : 0.8)
        .opacity(appeared ? 1 : 0)
        .animation(.snappy(duration: 0.18), value: model.hovered)
        .onChange(of: model.openings, initial: true) {
            // Spring open each time the wheel appears.
            appeared = false
            Task { @MainActor in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { appeared = true }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Convert wheel")
        .accessibilityValue(model.centreText)
    }

    /// Groups the glass shapes so they blend where they meet, on macOS 26 and later.
    @ViewBuilder
    private func glassContainer(@ViewBuilder content: () -> some View) -> some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 8) { content() }
        } else {
            content()
        }
    }

    /// How far the slice under the pointer moves out from the centre, along its middle.
    private func lift(index: Int, geometry: WheelGeometry, highlighted: Bool) -> CGSize {
        guard highlighted else { return .zero }
        let angle = geometry.middleAngle(of: index)
        return CGSize(width: 7 * sin(angle), height: -7 * cos(angle))
    }

    /// Where a slice's label goes: halfway across the ring, through the slice's middle.
    private func labelPosition(index: Int, geometry: WheelGeometry, centre: CGPoint) -> CGPoint {
        let angle = geometry.middleAngle(of: index)
        let radius = (geometry.innerRadius + geometry.outerRadius) / 2
        // Clockwise from the top, with SwiftUI's y growing downwards.
        return CGPoint(x: centre.x + radius * sin(angle), y: centre.y - radius * cos(angle))
    }
}

extension View {
    /// Liquid Glass in `shape` on macOS 26 and later, the regular frosted material before that.
    /// `tint` colours the glass, for the slice under the pointer.
    @ViewBuilder
    func wheelGlass(in shape: some Shape, tint: Color?) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else if let tint {
            background(tint, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.separator, lineWidth: 1))
        }
    }
}

/// One slice of the ring, as a closed outline, with a gap on each side.
struct SliceShape: Shape {
    let geometry: WheelGeometry
    let index: Int
    let centre: CGPoint
    var gap = 0.0

    func path(in rect: CGRect) -> Path {
        let middle = geometry.middleAngle(of: index)
        let steps = 24
        // A point at `angle` (clockwise from the top) and `radius`, with y growing downwards.
        let point = { (angle: Double, radius: Double) in
            CGPoint(x: centre.x + radius * sin(angle), y: centre.y - radius * cos(angle))
        }
        // The edges of the slice at `radius`, pulled in by half the gap: an even gap of the same
        // width all the way out, rather than a wedge that widens.
        let edges = { (radius: Double) -> (Double, Double) in
            let inset = geometry.sliceCount > 1 ? (gap / 2) / radius : 0
            let half = geometry.sliceAngle / 2
            return (middle - half + inset, middle + half - inset)
        }
        var path = Path()
        let outer = geometry.outerRadius
        let inner = geometry.innerRadius + gap / 2
        let (outerStart, outerEnd) = edges(outer)
        for step in 0...steps {
            let angle = outerStart + (outerEnd - outerStart) * Double(step) / Double(steps)
            if step == 0 { path.move(to: point(angle, outer)) } else { path.addLine(to: point(angle, outer)) }
        }
        let (innerStart, innerEnd) = edges(inner)
        for step in (0...steps).reversed() {
            let angle = innerStart + (innerEnd - innerStart) * Double(step) / Double(steps)
            path.addLine(to: point(angle, inner))
        }
        path.closeSubpath()
        return path
    }
}

/// The icon and words on a slice: "MP4" large with "H.264" small underneath.
struct SliceLabel: View {
    let slice: WheelModel.Slice
    let highlighted: Bool

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.hierarchical)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .opacity(0.75)
            }
        }
        .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: 80)
    }

    /// "MP4 (H.264)" splits into "MP4" and "H.264".
    private var parts: (String, String?) {
        switch slice {
        case .more: return ("More", nil)
        case .back: return ("Back", nil)
        case .format(let format):
            let name = format.displayName
            guard let open = name.firstIndex(of: "("), name.hasSuffix(")") else { return (name, nil) }
            let title = name[..<open].trimmingCharacters(in: .whitespaces)
            let subtitle = name[name.index(after: open)..<name.index(before: name.endIndex)]
            return (title, String(subtitle))
        }
    }

    private var title: String { parts.0 }
    private var subtitle: String? { parts.1 }

    private var symbol: String {
        switch slice {
        case .more: return "ellipsis.circle"
        case .back: return "chevron.backward.circle"
        case .format(let format):
            if format == ImageFormats.combinedPDF { return "doc.on.doc" }
            switch format.family {
            case .image: return format.id.hasPrefix("still") ? "camera.viewfinder" : "photo"
            case .video: return "film"
            case .audio: return "waveform"
            case .document: return "doc.text"
            case .pdf: return "doc.richtext"
            case .subtitles: return "captions.bubble"
            case .table: return "tablecells"
            }
        }
    }
}

/// The middle of the wheel: the dragged file's icon and what a drop would do.
struct CentreLabel: View {
    let model: WheelModel

    var body: some View {
        VStack(spacing: 3) {
            if model.hovered == .centre {
                Image(systemName: "xmark")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            } else if let first = model.files.first {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.path(percentEncoded: false)))
                        .resizable()
                        .frame(width: 34, height: 34)
                    if model.files.count > 1 {
                        Text("\(model.files.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .background(Capsule().fill(Color.accentColor))
                            .offset(x: 4, y: 2)
                    }
                }
            }
            Text(model.hovered == .centre ? "Cancel" : model.centreText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(model.hovered == .centre ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
    }
}

#Preview("Image formats") {
    let model = WheelModel()
    model.load([URL(filePath: "/System/Library/CoreServices/Finder.app/Contents/Resources/Finder.icns")])
    return WheelView(model: model).padding()
}
