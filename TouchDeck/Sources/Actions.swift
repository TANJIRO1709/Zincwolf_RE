import AppKit
import AudioToolbox
import CoreAudio

/// Runs an action string from the config, for example:
///   "playPause", "missionControl", "keys:cmd+shift+t",
///   "open:/Applications/Safari.app", "open:https://example.com",
///   "shortcut:My Shortcut", "shell:say hello", "none"
enum Actions {
    static let named: [String: String] = [
        "spotlight": "keys:cmd+space",
        "lockScreen": "keys:ctrl+cmd+q",
        "screenshot": "keys:cmd+shift+4",
        "screenshotFull": "keys:cmd+shift+3",
        "screenshotTool": "keys:cmd+shift+5",
        "newTab": "keys:cmd+t",
        "closeTab": "keys:cmd+w",
        "reopenTab": "keys:cmd+shift+t",
        "nextTab": "keys:ctrl+tab",
        "prevTab": "keys:ctrl+shift+tab",
        "back": "keys:cmd+[",
        "forward": "keys:cmd+]",
        "reload": "keys:cmd+r",
        "undo": "keys:cmd+z",
        "redo": "keys:cmd+shift+z",
        "copy": "keys:cmd+c",
        "paste": "keys:cmd+v",
        "cut": "keys:cmd+x",
        "selectAll": "keys:cmd+a",
        "find": "keys:cmd+f",
        "save": "keys:cmd+s",
        "newWindow": "keys:cmd+n",
        "closeWindow": "keys:cmd+w",
        "minimize": "keys:cmd+m",
        "hideApp": "keys:cmd+h",
        "fullScreen": "keys:ctrl+cmd+f",
        "nextWindow": "keys:cmd+`",
        "zoomIn": "keys:cmd+=",
        "zoomOut": "keys:cmd+-",
        "actualSize": "keys:cmd+0",
        "emoji": "keys:ctrl+cmd+space",
        "escape": "keys:escape",
        "return": "keys:return",
    ]

    static func run(_ spec: String) {
        let spec = spec.trimmingCharacters(in: .whitespaces)
        if spec.isEmpty || spec == "none" { return }
        if let alias = named[spec] { return run(alias) }

        if let i = spec.firstIndex(of: ":") {
            let kind = spec[..<i].lowercased()
            let arg = String(spec[spec.index(after: i)...]).trimmingCharacters(in: .whitespaces)
            switch kind {
            case "keys": Keyboard.press(arg)
            case "open": open(arg)
            case "shortcut": launch("/usr/bin/shortcuts", ["run", arg])
            case "shell": launch("/bin/zsh", ["-lc", arg])
            default: NSLog("TouchDeck: unknown action \(spec)")
            }
            return
        }

        switch spec {
        case "playPause": MediaKey.post(MediaKey.play)
        case "next": MediaKey.post(MediaKey.next)
        case "previous": MediaKey.post(MediaKey.previous)
        case "mute": SystemAudio.toggleMute()
        case "volumeUp": SystemAudio.step(+0.0625)
        case "volumeDown": SystemAudio.step(-0.0625)
        case "brightnessUp": Brightness.step(+0.0625)
        case "brightnessDown": Brightness.step(-0.0625)
        case "missionControl": missionControl(nil)
        case "showDesktop": missionControl("1")
        case "appWindows": missionControl("2")
        default: NSLog("TouchDeck: unknown action \(spec)")
        }
    }

    /// The name shown on the HUD for an action.
    static func title(_ spec: String) -> String {
        if let i = spec.firstIndex(of: ":") { return String(spec[spec.index(after: i)...]) }
        var out = ""
        for ch in spec {
            if ch.isUppercase, !out.isEmpty { out.append(" ") }
            out.append(out.isEmpty ? Character(ch.uppercased()) : ch)
        }
        return out
    }

    private static func missionControl(_ arg: String?) {
        let path = "/System/Applications/Mission Control.app"
        if let arg {
            launch(path + "/Contents/MacOS/Mission Control", [arg])
        } else {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
        }
    }

    private static func open(_ target: String) {
        let expanded = (target as NSString).expandingTildeInPath
        if let url = URL(string: target), let scheme = url.scheme, scheme != "file", !scheme.isEmpty {
            NSWorkspace.shared.open(url)
        } else if FileManager.default.fileExists(atPath: expanded) {
            NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
        } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else {
            launch("/usr/bin/open", ["-a", target])
        }
    }

    private static func launch(_ path: String, _ args: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }
}

// MARK: - Keyboard shortcuts

enum Keyboard {
    static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "plus": 24, "equal": 24,
        "9": 25, "7": 26, "-": 27, "minus": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32,
        "[": 33, "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39,
        "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "tab": 48, "space": 49, "`": 50, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113,
        "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
    static let arrows: Set<CGKeyCode> = [123, 124, 125, 126, 115, 116, 117, 119, 121]

    /// "cmd+shift+t", "ctrl+up", "f11"
    static func press(_ combo: String) {
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        for raw in combo.lowercased().split(separator: "+", omittingEmptySubsequences: false) {
            let part = raw.trimmingCharacters(in: .whitespaces)
            switch part {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            case "": key = 24  // "cmd++" means the plus/equals key
            default: key = codes[part]
            }
        }
        guard let key else { NSLog("TouchDeck: unknown keys \(combo)"); return }
        if arrows.contains(key) { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
            ev.flags = flags
            ev.setIntegerValueField(.eventSourceUserData, value: InputTap.marker)
            ev.post(tap: .cgSessionEventTap)
        }
    }
}

// MARK: - Media keys

enum MediaKey {
    static let soundUp: Int32 = 0, soundDown: Int32 = 1, mute: Int32 = 7
    static let play: Int32 = 16, next: Int32 = 17, previous: Int32 = 18

    static func post(_ key: Int32) {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            let ev = NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: Int((key << 16) | Int32(state << 8)), data2: -1)
            ev?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Volume (CoreAudio, smooth and direct)

enum SystemAudio {
    private static func defaultOutput() -> AudioObjectID? {
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return st == noErr && id != 0 ? id : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// nil when the output device has no software volume (some HDMI/USB devices).
    static var volume: Double? {
        guard let dev = defaultOutput() else { return nil }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr else { return nil }
        return Double(v)
    }

    @discardableResult
    static func setVolume(_ value: Double) -> Bool {
        guard let dev = defaultOutput() else { return false }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(dev, &addr),
              AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue
        else { return false }
        var v = Float32(min(max(value, 0), 1))
        let ok = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
        setMuted(v < 0.001)
        return ok
    }

    static var isMuted: Bool {
        guard let dev = defaultOutput() else { return false }
        var addr = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m)
        return m != 0
    }

    static func setMuted(_ muted: Bool) {
        guard let dev = defaultOutput() else { return }
        var addr = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(dev, &addr) else { return }
        var m = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
    }

    static func toggleMute() {
        if defaultOutput() != nil, volume != nil { setMuted(!isMuted) } else { MediaKey.post(MediaKey.mute) }
    }

    static func step(_ delta: Double) {
        if let v = volume, setVolume(v + delta) { return }
        MediaKey.post(delta > 0 ? MediaKey.soundUp : MediaKey.soundDown)
    }
}

// MARK: - Display brightness (built-in display, via DisplayServices)

enum Brightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getFn: GetFn? = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetFn.self) }

    private static var display: CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) ?? CGMainDisplayID()
    }

    static var level: Double? {
        guard let getFn else { return nil }
        var v: Float = 0
        return getFn(display, &v) == 0 ? Double(v) : nil
    }

    @discardableResult
    static func set(_ value: Double) -> Bool {
        guard let setFn else { return false }
        return setFn(display, Float(min(max(value, 0), 1))) == 0
    }

    static func step(_ delta: Double) {
        if let v = level { set(v + delta) }
    }
}

// MARK: - Scrolling

enum Scroll {
    static func post(dx: Double, dy: Double) {
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                               wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)
        else { return }
        ev.setIntegerValueField(.eventSourceUserData, value: InputTap.marker)
        ev.post(tap: .cgSessionEventTap)
    }
}
