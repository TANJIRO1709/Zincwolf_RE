import AppKit

/// A low-level event tap, run on its own thread so it never waits on the UI.
/// It watches the trigger key and, while the pad is active, keeps the pointer
/// still and swallows clicks.
final class InputTap {
    static let marker: Int64 = 0x5444_4B31  // stamped on events TouchDeck posts itself

    /// Called on the main thread.
    var onTrigger: ((Bool) -> Void)?
    var onChordKey: (() -> Void)?

    private let lock = NSLock()
    private var _suppress = false
    private var _freezeAt: CGPoint?
    private var _triggerGroups: [UInt64] = [Trigger.bits["rightcommand"]!]

    private var tap: CFMachPort?
    private var thread: Thread?
    private var triggerHeld = false
    private var swallowed = Set<Int64>()

    var isRunning: Bool { tap != nil }

    func setTrigger(_ spec: String) {
        let groups = Trigger.parse(spec)
        lock.lock(); _triggerGroups = groups; lock.unlock()
    }

    /// While suppressed, pointer movement and clicks from the trackpad are dropped.
    func setSuppressed(_ on: Bool, freezeAt: CGPoint?) {
        lock.lock(); _suppress = on; _freezeAt = on ? freezeAt : nil; lock.unlock()
    }

    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [
            .flagsChanged, .keyDown, .mouseMoved,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let me = Unmanaged<InputTap>.fromOpaque(refcon!).takeUnretainedValue()
            return me.handle(type, event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "TouchDeck.InputTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        self.thread = thread
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == InputTap.marker { return pass }

        lock.lock()
        let suppress = _suppress, freezeAt = _freezeAt, groups = _triggerGroups
        lock.unlock()

        switch type {
        case .flagsChanged:
            let flags = event.flags.rawValue
            let held = !groups.isEmpty && groups.allSatisfy { flags & $0 != 0 }
            if held != triggerHeld {
                triggerHeld = held
                DispatchQueue.main.async { self.onTrigger?(held) }
            }
        case .keyDown:
            // Trigger + a normal key is a keyboard shortcut (⌘C...), not pad use.
            if triggerHeld, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                DispatchQueue.main.async { self.onChordKey?() }
            }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if suppress {
                if let p = freezeAt, abs(event.location.x - p.x) > 0.5 || abs(event.location.y - p.y) > 0.5 {
                    CGWarpMouseCursorPosition(p)
                }
                return nil
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if suppress {
                swallowed.insert(event.getIntegerValueField(.mouseEventButtonNumber))
                return nil
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if swallowed.remove(event.getIntegerValueField(.mouseEventButtonNumber)) != nil { return nil }
        default:
            break
        }
        return pass
    }
}

enum Trigger {
    /// Device-dependent modifier bits from IOKit (NX_DEVICE*KEYMASK).
    static let bits: [String: UInt64] = [
        "leftcontrol": 0x0001, "rightcontrol": 0x2000, "control": 0x2001, "ctrl": 0x2001,
        "leftshift": 0x0002, "rightshift": 0x0004, "shift": 0x0006,
        "leftcommand": 0x0008, "rightcommand": 0x0010, "command": 0x0018, "cmd": 0x0018,
        "leftoption": 0x0020, "rightoption": 0x0040, "option": 0x0060, "opt": 0x0060, "alt": 0x0060,
        "fn": CGEventFlags.maskSecondaryFn.rawValue,
    ]

    /// "rightCommand" or "rightCommand+rightOption": every part must be held.
    static func parse(_ spec: String) -> [UInt64] {
        let groups = spec.lowercased().split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "") }
            .compactMap { bits[$0] }
        return groups.isEmpty ? [bits["rightcommand"]!] : groups
    }
}
