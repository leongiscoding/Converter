import AppKit

/// The app's link to older Mac events that SwiftUI doesn't cover directly.
///
/// macOS calls `application(_:open:)` when files are dropped on the Dock icon or opened with
/// Open With › Converter. The files are added to the same list as the window's.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Passed by `make uninstall`: remove the login item, then quit without opening a window.
    static let removeLoginItemArgument = "--remove-login-item"

    let model = ConversionModel()
    private lazy var wheel = WheelController(conversions: model)
    /// Set by "Quit Converter" in the menu bar menu, the one place that stops Converter fully.
    private var quittingCompletely = false
    /// Opens the main window, or brings it forward. Lent by the menu bar icon, because only
    /// SwiftUI views can open windows.
    var openMainWindow: () -> Void = {}

    /// The running app's delegate, for the menu bar menu. (SwiftUI puts its own object in front
    /// of it, so `NSApp.delegate` isn't this.)
    private(set) static weak var current: AppDelegate?

    override init() {
        super.init()
        Self.current = self
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains(Self.removeLoginItemArgument) {
            LoginItem.set(false)
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onFailure = { file, reason in
            FailureNotifier.notify(file: file, reason: reason)
        }
        // A video dropped on GIF on the wheel asks which part to use, in the window.
        model.onTrimRequested = { [weak self] in
            self?.openMainWindow()
            NSApp.activate()
            // macOS may not let Converter take over from the app in front, so the window is also
            // put on top of the others, once SwiftUI has opened it.
            DispatchQueue.main.async {
                for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
                    window.orderFrontRegardless()
                }
            }
        }
        FailureNotifier.askPermission()
        // Tests run inside the app; they don't need the wheel watching the mouse.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            wheel.start()
            // macOS may quietly quit an app with no open windows to save memory ("automatic
            // termination"). Converter runs with no window, watching for drags, so it opts out.
            ProcessInfo.processInfo.disableAutomaticTermination("Watching for file drags for the convert wheel")
        }
        showWheelIfAsked()
    }

    /// `--show-wheel <file> [slice]` shows the wheel without a drag, to look at its design.
    /// `--drop-on-wheel <file> <format id>` does what dropping the file on that slice does.
    private func showWheelIfAsked() {
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--drop-on-wheel"), arguments.indices.contains(flag + 2) {
            wheel.previewDrop(file: URL(filePath: arguments[flag + 1]), formatID: arguments[flag + 2])
            return
        }
        guard let flag = arguments.firstIndex(of: "--show-wheel"), arguments.indices.contains(flag + 1) else { return }
        let slice = arguments.indices.contains(flag + 2) ? Int(arguments[flag + 2]) : nil
        wheel.preview(file: URL(filePath: arguments[flag + 1]), hovered: slice)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.add(urls)
        NSApp.activate()
    }

    /// Closing the window keeps Converter running in the menu bar, ready for the wheel.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Quitting

    /// ⌘Q, and Quit in the Dock, close the windows and keep Converter running in the menu bar, so
    /// the wheel stays ready. It stops fully for "Quit Converter" in the menu bar menu, and when
    /// macOS logs out, restarts or shuts down.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quittingCompletely || isSystemQuit {
            return .terminateNow
        }
        closeToBackground()
        return .terminateCancel
    }

    /// Stops Converter completely, wheel included.
    func quitCompletely() {
        quittingCompletely = true
        NSApp.terminate(nil)
    }

    /// Closes Converter's windows; it carries on in the menu bar without a Dock icon.
    func closeToBackground() {
        for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
    }

    /// Whether macOS itself is asking: a log-out, restart or shutdown sends the quit with a
    /// reason attached ('why?'); ⌘Q and the Dock send it without one.
    private var isSystemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
            event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication)
        else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }
}
