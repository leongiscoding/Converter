import SwiftUI

@main
struct ConverterApp: App {
    /// Receives files opened from Finder, and starts the convert wheel.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // One main window: every file goes into the same list.
        Window("Converter", id: "main") {
            ContentView(model: appDelegate.model)
        }
        .defaultSize(width: 640, height: 520)
        .commands {
            // ⌘Q keeps Converter running, so the menu says so; ⌥⌘Q stops it completely.
            CommandGroup(replacing: .appTermination) {
                Button("Close and Keep Running") { appDelegate.closeToBackground() }
                    .keyboardShortcut("q")
                Button("Quit Converter Completely") { appDelegate.quitCompletely() }
                    .keyboardShortcut("q", modifiers: [.command, .option])
            }
        }

        // The menu bar icon keeps the app running after the window is closed, for the wheel.
        MenuBarExtra {
            MenuBarContent(model: appDelegate.model)
        } label: {
            MenuBarIcon(model: appDelegate.model)
        }

        Settings {
            SettingsView()
        }
    }
}
