import AppKit

/// The app's link to older Mac events that SwiftUI doesn't cover directly.
///
/// macOS calls `application(_:open:)` when files are dropped on the Dock icon or opened with
/// Open With › Converter. The files are added to the same list as the window's.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ConversionModel()

    func application(_ application: NSApplication, open urls: [URL]) {
        model.add(urls)
        NSApp.activate()
    }
}
