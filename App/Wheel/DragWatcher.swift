import AppKit

/// Watches for file drags anywhere on the Mac, and tells `onOpen` when the trigger key is tapped
/// during one, without needing any permission.
///
/// It listens for the mouse button going down (a global mouse monitor, which needs no
/// permission, unlike a keyboard monitor), then checks sixty times a second, only while the
/// button stays down: is it still down, has the drag clipboard changed, is the key held? Those
/// snapshots go to `DragTrigger`, which applies the rules.
@MainActor
final class DragWatcher {
    /// Called with the dragged files when the wheel should open.
    var onOpen: ([URL]) -> Void = { _ in }
    /// Called when the drag ends with the wheel open.
    var onClose: () -> Void = {}
    /// Read at the start of each drag, so changes in Settings apply straight away.
    var currentKey: () -> TriggerKey? = { .shift }

    private var trigger = DragTrigger()
    private var key: TriggerKey?
    private var monitors: [Any] = []
    private var timer: Timer?
    private let dragPasteboard = NSPasteboard(name: .drag)

    func start() {
        guard monitors.isEmpty else { return }
        // Global monitors see clicks in other apps; the local one sees clicks in this app.
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: .leftMouseDown,
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.mouseWentDown() }
            })
        {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: .leftMouseDown,
            handler: { [weak self] event in
                self?.mouseWentDown()
                return event
            })
        {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        stopChecking()
    }

    /// Forgets the current drag, after a drop on the wheel.
    func reset() {
        trigger.reset()
    }

    private func mouseWentDown() {
        key = currentKey()
        guard key != nil, timer == nil else { return }
        trigger = DragTrigger()
        check()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        // `.common` keeps it running while menus are open or a drag is tracked.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        let mouseDown = NSEvent.pressedMouseButtons & 1 != 0
        let snapshot = DragTrigger.Snapshot(
            mouseDown: mouseDown,
            dragCount: dragPasteboard.changeCount,
            keyDown: key.map { NSEvent.modifierFlags.contains($0.flag) } ?? false)

        switch trigger.update(snapshot) {
        case .open:
            let files = draggedFiles()
            if files.isEmpty {
                trigger.reset()  // Text or a picture from a web page: not files, so no wheel.
            } else {
                onOpen(files)
            }
        case .close:
            onClose()
        case nil:
            break
        }
        if !mouseDown {
            stopChecking()
        }
    }

    private func stopChecking() {
        timer?.invalidate()
        timer = nil
    }

    /// The files being dragged, read from the system's drag clipboard.
    private func draggedFiles() -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return dragPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}
