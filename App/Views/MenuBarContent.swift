import AppKit
import SwiftUI

/// The menu under the menu bar icon. The icon stays while the window is closed, which is what
/// keeps Converter running for the wheel.
struct MenuBarContent: View {
    let model: ConversionModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(status)
        Divider()
        Button("Open Converter Window") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Settings…") {
            // Without a Dock icon the app isn't in front, so bring it forward first, or the
            // Settings window would open behind other apps.
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Converter") {
            // The one menu item that stops Converter fully; ⌘Q elsewhere keeps it running.
            AppDelegate.current?.quitCompletely()
        }
        .keyboardShortcut("q")
    }

    private var status: String {
        switch model.activeCount {
        case 0: "No conversions running"
        case 1: "Converting 1 file…"
        case let count: "Converting \(count) files…"
        }
    }
}

/// The menu bar icon: the app icon's ring and document, in one colour.
///
/// macOS colours it to suit the menu bar, black on light and white on dark, because it's a
/// "template" image. While files convert, the slices light up one by one as progress.
struct MenuBarIcon: View {
    let model: ConversionModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let progress = model.overallProgress
        Image(nsImage: MenuBarGlyph.image(litSlices: MenuBarGlyph.litSlices(for: progress)))
            .accessibilityLabel(progress.map { "Converter, converting, \(Int($0 * 100)) percent" } ?? "Converter")
            // The icon is always on screen, so it lends the app SwiftUI's "open window" action,
            // for when the wheel needs the window while it's closed.
            .onAppear {
                AppDelegate.current?.openMainWindow = { openWindow(id: "main") }
            }
    }
}

/// Draws the menu bar icon.
enum MenuBarGlyph {
    static let sliceCount = 6
    /// See-through amount for slices not yet lit, so the whole ring stays visible.
    static let unlitAlpha = 0.35

    /// How many slices to light: all of them when nothing is converting, otherwise one sixth of
    /// the ring for each sixth of the work done.
    static func litSlices(for progress: Double?) -> Int {
        guard let progress else { return sliceCount }
        return min(sliceCount, max(0, Int((progress * Double(sliceCount)).rounded(.down))))
    }

    /// The icon, 18 points square, with the first `litSlices` slices (clockwise from the top) lit.
    static func image(litSlices: Int) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let centre = NSPoint(x: rect.midX, y: rect.midY)
            let outer = 8.6
            let inner = 5.4
            let gap = 9.0  // degrees between slices
            for index in 0..<sliceCount {
                // AppKit measures angles anticlockwise from 3 o'clock; slice 0 is centred at the top.
                let middle = 90 - Double(index) * 360 / Double(sliceCount)
                let half = 180 / Double(sliceCount)
                let slice = NSBezierPath()
                slice.appendArc(
                    withCenter: centre, radius: outer, startAngle: middle + half - gap / 2,
                    endAngle: middle - half + gap / 2, clockwise: true)
                slice.appendArc(
                    withCenter: centre, radius: inner, startAngle: middle - half + gap * 0.75,
                    endAngle: middle + half - gap * 0.75, clockwise: false)
                slice.close()
                NSColor.black.withAlphaComponent(index < litSlices ? 1 : unlitAlpha).setFill()
                slice.fill()
            }
            // A small page with its top-right corner folded, in the middle.
            let width = 4.6
            let height = 5.8
            let fold = 1.6
            let left = centre.x - width / 2
            let bottom = centre.y - height / 2
            let page = NSBezierPath()
            page.move(to: NSPoint(x: left, y: bottom))
            page.line(to: NSPoint(x: left + width, y: bottom))
            page.line(to: NSPoint(x: left + width, y: bottom + height - fold))
            page.line(to: NSPoint(x: left + width - fold, y: bottom + height))
            page.line(to: NSPoint(x: left, y: bottom + height))
            page.close()
            NSColor.black.setFill()
            page.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
