import AppKit

/// The keys that can open the wheel. Only modifier keys: macOS lets any app read which of these
/// are held, while reading other keys needs the Input Monitoring permission.
enum TriggerKey: String, CaseIterable, Identifiable, Sendable {
    case shift, control, option, command

    var id: String { rawValue }

    var name: String {
        switch self {
        case .shift: "Shift (⇧)"
        case .control: "Control (⌃)"
        case .option: "Option (⌥)"
        case .command: "Command (⌘)"
        }
    }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift: .shift
        case .control: .control
        case .option: .option
        case .command: .command
        }
    }
}

/// Decides when the wheel opens and closes, from snapshots of the mouse, the system's drag
/// clipboard and the trigger key.
///
/// The rules:
/// - A drag has started when, while the mouse button is held, the drag clipboard's change count
///   moves on. Clicking without dragging, or dragging a window, doesn't change it.
/// - The wheel opens when the trigger key goes down during a drag.
/// - A key already held when the drag started doesn't count until it's let go and pressed again,
///   so a drag that began with Shift held behaves as it always has.
/// - The wheel closes when the mouse button comes up.
///
/// This holds no timers or system calls, so every rule can be tested with made-up snapshots.
struct DragTrigger {
    /// The state of things at one moment.
    struct Snapshot: Equatable {
        var mouseDown: Bool
        /// The drag clipboard's change count.
        var dragCount: Int
        var keyDown: Bool
    }

    enum Event: Equatable {
        case open
        case close
    }

    private enum Phase: Equatable {
        case idle
        /// The button is down; no drag yet. `dragCount` is the count when it went down.
        case pressed(dragCount: Int)
        /// A drag is under way. `armed` is false while a key held from the start is still down.
        case dragging(armed: Bool)
        case open
    }

    private var phase = Phase.idle

    var isOpen: Bool { phase == .open }

    /// Takes the next snapshot and says whether the wheel should open or close.
    mutating func update(_ now: Snapshot) -> Event? {
        switch phase {
        case .idle:
            if now.mouseDown {
                phase = .pressed(dragCount: now.dragCount)
            }
            return nil

        case .pressed(let startCount):
            if !now.mouseDown {
                phase = .idle
            } else if now.dragCount != startCount {
                // A drag began. A key already down at this point has to be released first.
                phase = .dragging(armed: !now.keyDown)
            }
            return nil

        case .dragging(let armed):
            if !now.mouseDown {
                phase = .idle
            } else if !now.keyDown {
                phase = .dragging(armed: true)
            } else if armed {
                phase = .open
                return .open
            }
            return nil

        case .open:
            if !now.mouseDown {
                phase = .idle
                return .close
            }
            return nil
        }
    }

    /// Forgets the current drag, such as after the wheel was dropped on.
    mutating func reset() {
        phase = .idle
    }
}
