import AppKit

struct SliderSpec: Codable, Equatable {
    /// volume | brightness | scroll | zoom | tabs | steps | none
    var control: String
    var sensitivity: Double?
    /// For "steps": actions run each time the finger moves `step` of the pad.
    var up: String?
    var down: String?
    var step: Double?
}

struct ButtonSpec: Codable, Equatable {
    var label: String
    var action: String
}

struct LayoutSpec: Codable {
    var left: SliderSpec?
    var right: SliderSpec?
    var bottom: SliderSpec?
    var buttons: [ButtonSpec]?
    var gestures: [String: String]?
    var centerTap: String?
}

struct ConfigFile: Codable {
    var trigger: String?
    var hud: String?
    var edgeWidth: Double?
    var topHeight: Double?
    var bottomHeight: Double?
    var gestureThreshold: Double?
    var invertY: Bool?
    var layouts: [String: LayoutSpec]?
}

/// The layout in use, after an app's layout is laid over the default one.
struct Layout {
    var left: SliderSpec?
    var right: SliderSpec?
    var bottom: SliderSpec?
    var buttons: [ButtonSpec]
    var gestures: [String: String]
    var centerTap: String?
    var name: String
}

final class ConfigStore {
    let directory: URL
    let url: URL
    private(set) var file = ConfigFile()
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadWork: DispatchWorkItem?
    private var lastData: Data?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("TouchDeck", isDirectory: true)
        url = directory.appendingPathComponent("config.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Self.defaultJSON.data(using: .utf8)!.write(to: url)
        }
        load(notify: false)
        watch()
    }

    var trigger: String { file.trigger ?? "rightCommand" }
    var hudStyle: String { file.hud ?? "full" }
    var edgeWidth: Double { min(max(file.edgeWidth ?? 0.15, 0.05), 0.35) }
    var topHeight: Double { min(max(file.topHeight ?? 0.22, 0.08), 0.45) }
    var bottomHeight: Double { min(max(file.bottomHeight ?? 0.18, 0.08), 0.4) }
    var gestureThreshold: Double { file.gestureThreshold ?? 0.78 }
    var invertY: Bool { file.invertY ?? false }

    func layout(for bundleID: String?) -> Layout {
        let layouts = file.layouts ?? [:]
        let base = layouts["default"] ?? LayoutSpec()
        var out = Layout(
            left: base.left, right: base.right, bottom: base.bottom,
            buttons: base.buttons ?? [], gestures: base.gestures ?? [:],
            centerTap: base.centerTap, name: "default")
        if let id = bundleID, let app = layouts[id] {
            if let v = app.left { out.left = v }
            if let v = app.right { out.right = v }
            if let v = app.bottom { out.bottom = v }
            if let v = app.buttons { out.buttons = v }
            if let v = app.centerTap { out.centerTap = v }
            for (k, v) in app.gestures ?? [:] { out.gestures[k] = v }
            out.name = id
        }
        for keyPath in [\Layout.left, \Layout.right, \Layout.bottom] where out[keyPath: keyPath]?.control == "none" {
            out[keyPath: keyPath] = nil
        }
        out.buttons = Array(out.buttons.prefix(8))
        out.gestures = out.gestures.filter { $0.value != "none" }
        return out
    }

    func load(notify: Bool = true) {
        guard let data = try? Data(contentsOf: url) else { return }
        if notify, data == lastData { return }
        lastData = data
        do {
            file = try JSONDecoder().decode(ConfigFile.self, from: data)
            if notify { onChange?() }
        } catch {
            onError?("config.json has an error, so the previous settings are kept.\n\n\(Self.describe(error))")
        }
    }

    /// Maps a shape to an action in the default layout, keeping the rest of the file.
    func setGesture(_ name: String, action: String) {
        guard let data = try? Data(contentsOf: url),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        var layouts = root["layouts"] as? [String: Any] ?? [:]
        var def = layouts["default"] as? [String: Any] ?? [:]
        var g = def["gestures"] as? [String: Any] ?? [:]
        g[name] = action
        def["gestures"] = g
        layouts["default"] = def
        root["layouts"] = layouts
        if let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? out.write(to: url, options: .atomic)
            load()
        }
    }

    /// Reload automatically whenever config.json is saved (editors often replace the file).
    private func watch() {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            self?.reloadWork?.cancel()
            let work = DispatchWorkItem { self?.load() }
            self?.reloadWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    private static func describe(_ error: Error) -> String {
        switch error as? DecodingError {
        case .dataCorrupted(let c): return c.debugDescription + " " + (c.underlyingError.map { "\($0)" } ?? "")
        case .keyNotFound(let k, let c): return "Missing \"\(k.stringValue)\" at \(c.codingPath.map(\.stringValue).joined(separator: "."))"
        case .typeMismatch(_, let c), .valueNotFound(_, let c):
            return "Wrong value at \(c.codingPath.map(\.stringValue).joined(separator: ".")): \(c.debugDescription)"
        default: return error.localizedDescription
        }
    }

    static let defaultJSON = """
    {
      "trigger": "rightCommand",
      "hud": "full",
      "edgeWidth": 0.15,
      "topHeight": 0.22,
      "bottomHeight": 0.18,
      "gestureThreshold": 0.78,
      "invertY": false,
      "layouts": {
        "default": {
          "left": { "control": "brightness", "sensitivity": 1.2 },
          "right": { "control": "volume", "sensitivity": 1.2 },
          "bottom": { "control": "none" },
          "buttons": [
            { "label": "Previous", "action": "previous" },
            { "label": "Play/Pause", "action": "playPause" },
            { "label": "Next", "action": "next" }
          ],
          "gestures": {
            "circle": "missionControl",
            "swipeUp": "appWindows",
            "swipeDown": "showDesktop",
            "swipeLeft": "prevTab",
            "swipeRight": "nextTab",
            "check": "spotlight",
            "zigzag": "undo",
            "caret": "screenshotTool",
            "vee": "mute"
          },
          "centerTap": "none"
        },
        "com.apple.Safari": {
          "buttons": [
            { "label": "Back", "action": "back" },
            { "label": "New Tab", "action": "newTab" },
            { "label": "Close Tab", "action": "closeTab" },
            { "label": "Forward", "action": "forward" }
          ],
          "bottom": { "control": "tabs", "step": 0.12 },
          "gestures": { "swipeDown": "reload", "caret": "reopenTab" }
        },
        "com.google.Chrome": {
          "buttons": [
            { "label": "Back", "action": "back" },
            { "label": "New Tab", "action": "newTab" },
            { "label": "Close Tab", "action": "closeTab" },
            { "label": "Forward", "action": "forward" }
          ],
          "bottom": { "control": "tabs", "step": 0.12 },
          "gestures": { "swipeDown": "reload", "caret": "reopenTab" }
        },
        "com.apple.finder": {
          "buttons": [
            { "label": "Back", "action": "back" },
            { "label": "New Window", "action": "newWindow" },
            { "label": "Forward", "action": "forward" }
          ]
        },
        "com.apple.Preview": {
          "left": { "control": "zoom", "step": 0.08 },
          "buttons": [
            { "label": "Zoom Out", "action": "zoomOut" },
            { "label": "Actual Size", "action": "actualSize" },
            { "label": "Zoom In", "action": "zoomIn" }
          ]
        }
      }
    }

    """
}
