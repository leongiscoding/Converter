import AppKit
import ConverterCore
import SwiftUI
import os

/// Writes to the Mac's system log. To read it:
/// `/usr/bin/log show --last 5m --predicate 'subsystem == "io.github.leongiscoding.converter"' --info`
let wheelLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "io.github.leongiscoding.converter", category: "wheel")

/// The floating, see-through window the wheel is drawn in.
///
/// It never becomes the active window, so whichever app the drag came from stays in front, and
/// it floats above everything, on every desktop Space and over full-screen apps.
final class WheelPanel: NSPanel {
    init(content: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: WheelView.size, height: WheelView.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // macOS passes the mouse, and drags, through the see-through parts of a window to the
        // window behind. Liquid Glass is mostly see-through, so without this, drags slipped off the
        // wheel onto whatever was behind it: the cursor flickered and drops went astray. Saying
        // "false" outright makes the whole window catch them.
        ignoresMouseEvents = false
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The wheel window's content: the SwiftUI drawing, with a see-through drop catcher laid on top,
/// so the catcher alone receives the drag whatever the drawing does.
final class WheelContentView: NSView {
    init(model: WheelModel, dropView: WheelDropView) {
        super.init(frame: NSRect(x: 0, y: 0, width: WheelView.size, height: WheelView.size))
        let drawing = NSHostingView(rootView: WheelView(model: model))
        for view in [drawing, dropView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)  // Added last, the drop view is in front.
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not used from a storyboard")
    }
}

/// Receives the drag over the wheel: tells the model where the pointer is, and reports the drop.
/// It draws nothing.
final class WheelDropView: NSView {
    private let model: WheelModel
    var onDrop: (OutputFormat, [URL]) -> Void = { _, _ in }
    var onLeave: () -> Void = {}

    init(model: WheelModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: WheelView.size, height: WheelView.size))
        registerForDraggedTypes([.fileURL])
    }

    /// A nearly invisible disc over the wheel. Pixels that aren't fully see-through always catch
    /// the pointer, so drags can't slip through the glass, whatever the window setting does.
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.01).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2)).fill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not used from a storyboard")
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        follow(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        follow(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        let hovered = MainActor.assumeIsolated { model.hovered }
        wheelLog.debug("Drag-exit reported while over \(String(describing: hovered), privacy: .public)")
        onLeave()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let format = MainActor.assumeIsolated({ model.formatUnderPointer }) else { return false }
        let files = MainActor.assumeIsolated { model.files }
        onDrop(format, files)
        return true
    }

    /// Passes the pointer to the model. "Copy" tells the source app (such as Finder) that its file
    /// stays where it is; nothing ("[]") makes a drop on the middle slide back, cancelled.
    private func follow(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        return MainActor.assumeIsolated {
            let before = model.hovered
            model.pointerMoved(to: CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY))
            if model.hovered != before, model.hovered != .outside {
                // A light tap on a Force Touch trackpad as the pointer crosses into a new slice.
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            return model.formatUnderPointer == nil ? [] : .copy
        }
    }
}

/// Puts the pieces together: the drag watcher opens the wheel, the wheel hands drops to the
/// conversion queue.
@MainActor
final class WheelController {
    private let conversions: ConversionModel
    private let watcher = DragWatcher()
    private let model = WheelModel()
    private let panel: WheelPanel

    init(conversions: ConversionModel) {
        self.conversions = conversions
        let dropView = WheelDropView(model: model)
        panel = WheelPanel(content: WheelContentView(model: model, dropView: dropView))

        dropView.onDrop = { [weak self] format, files in self?.drop(files, on: format) }
        dropView.onLeave = { [weak self] in self?.closeIfPointerLeft() }
        watcher.currentKey = { AppSettings.wheelKey() }
        watcher.onOpen = { [weak self] files in self?.open(for: files) }
        watcher.onClose = { [weak self] in self?.closeAfterDrop() }
    }

    func start() {
        watcher.start()
    }

    /// What a drop on a slice does: converts the files (a video dropped on GIF first asks which
    /// part to use, in the window), then closes the wheel.
    private func drop(_ files: [URL], on format: OutputFormat) {
        wheelLog.notice("Dropped \(files.count) file(s) on \(format.displayName, privacy: .public)")
        conversions.convert(files, to: format, notifyOnFailure: true)
        close(because: "files were dropped")
    }

    /// Does what dropping `file` on the slice for format `formatID` does, without a drag. For
    /// trying a drop's results: `Converter --drop-on-wheel <file> <format id>`.
    func previewDrop(file: URL, formatID: String) {
        open(for: [file])
        guard let format = model.formats.first(where: { $0.id == formatID }) else {
            wheelLog.error("No slice for format \(formatID, privacy: .public)")
            return
        }
        drop([file], on: format)
    }

    /// Shows the wheel for `file` in the middle of the main screen, without a drag, with slice
    /// `hovered` highlighted. For looking at the design: `Converter --show-wheel <file> [slice]`.
    func preview(file: URL, hovered: Int?) {
        open(for: [file])
        if let hovered, model.slices.indices.contains(hovered) {
            let angle = model.geometry.middleAngle(of: hovered)
            model.pointerMoved(to: CGPoint(x: 110 * sin(angle), y: 110 * cos(angle)))
        }
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - WheelView.size / 2, y: screen.midY - WheelView.size / 2))
        }
    }

    private func open(for files: [URL]) {
        wheelLog.notice("Opened for \(files.count) file(s)")
        model.load(files)
        // Centre the wheel on the pointer, kept fully on the screen.
        let pointer = NSEvent.mouseLocation
        let size = WheelView.size
        var frame = NSRect(x: pointer.x - size / 2, y: pointer.y - size / 2, width: size, height: size)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) {
            let visible = screen.visibleFrame
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - size)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - size)
        }
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    private func close(because reason: String) {
        guard panel.isVisible else { return }
        wheelLog.notice("Closed: \(reason, privacy: .public)")
        panel.orderOut(nil)
        watcher.reset()
    }

    /// The mouse button came up. macOS delivers the drop a moment after that, so wait for it
    /// before hiding: hiding first would let the drop fall through to whatever is behind the
    /// wheel, such as a Finder window, which would then copy or move the file there.
    private func closeAfterDrop() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            close(because: "the mouse button was released")
        }
    }

    /// macOS says the drag left the wheel. Look a moment later where the pointer really is, and
    /// close only if it's beyond the ring or the button is up.
    ///
    /// The check matters: on macOS 26, testing showed several "left" reports a second while the
    /// pointer was still on the wheel. Closing on each of them shut the wheel mid-drag.
    private func closeIfPointerLeft() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard panel.isVisible else { return }
            let pointer = NSEvent.mouseLocation
            let dx = pointer.x - panel.frame.midX
            let dy = pointer.y - panel.frame.midY
            let distance = (dx * dx + dy * dy).squareRoot()
            if distance > model.geometry.outerRadius + 20 || NSEvent.pressedMouseButtons & 1 == 0 {
                close(because: "the pointer moved off the wheel")
            } else {
                wheelLog.notice("Ignored a drag-exit with the pointer still on the wheel")
            }
        }
    }
}
