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

/// The menu bar icon, filled in while something is converting.
struct MenuBarIcon: View {
    let model: ConversionModel

    var body: some View {
        Image(
            systemName: model.activeCount > 0
                ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.triangle.2.circlepath")
    }
}
