import SwiftUI

@main
struct ConverterApp: App {
    /// Receives files opened from Finder: dropped on the Dock icon, or chosen with Open With.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // One main window: every file goes into the same list.
        Window("Converter", id: "main") {
            ContentView(model: appDelegate.model)
        }
        .defaultSize(width: 640, height: 520)

        Settings {
            SettingsView()
        }
    }
}
