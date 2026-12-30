import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let config = ConfigStore()
    private lazy var gestures = GestureStore(directory: config.directory)
    private let hud = HUD()
    private let tap = InputTap()
    private var multitouch: MultitouchManager?
    private var engine: PadEngine!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        multitouch = MultitouchManager()
        let mt = multitouch
        engine = PadEngine(config: config, gestures: gestures, hud: hud, tap: tap,
                           aspect: { mt?.aspect(of: $0) ?? 1.6 })
        engine.enabled = UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true
        engine.onTrainingChanged = { [weak self] in self?.updateIcon() }

        tap.setTrigger(config.trigger)
        tap.onTrigger = { [weak self] held in self?.engine.triggerChanged(held) }
        tap.onChordKey = { [weak self] in self?.engine.chordKey() }

        config.onChange = { [weak self] in
            guard let self else { return }
            self.tap.setTrigger(self.config.trigger)
        }
        config.onError = { [weak self] msg in self?.alert("Settings not loaded", msg) }

        let engine = engine!
        multitouch?.start { device, contacts in engine.ingest(device: device, contacts: contacts) }

        // Trackpads stop sending touches after sleep; start them again.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.multitouch?.restart() }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        if multitouch == nil {
            alert("Trackpad not available", "TouchDeck couldn't load macOS's multitouch framework, so it can't read the trackpad.")
        }
        startTap(prompt: true)
    }

    // MARK: Permission

    private func startTap(prompt: Bool) {
        if tap.start() { permissionTimer?.invalidate(); permissionTimer = nil; updateIcon(); return }
        if prompt {
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        updateIcon()
        if permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.startTap(prompt: false)
            }
        }
    }

    private func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    // MARK: Menu

    private func updateIcon() {
        let name: String
        if !tap.isRunning { name = "exclamationmark.triangle" }
        else if engine?.training != nil { name = "scribble.variable" }
        else if engine?.enabled == false { name = "rectangle.slash" }
        else { name = "rectangle.and.hand.point.up.left.filled" }
        statusItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "TouchDeck")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let key = config.trigger
        let header = NSMenuItem(title: "Hold \(key) to use the pad", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if !tap.isRunning {
            menu.addItem(.separator())
            menu.addItem(item("⚠︎ Allow TouchDeck in Privacy & Security…", #selector(grantPermission)))
        }
        if multitouch == nil || multitouch?.deviceCount == 0 {
            let m = NSMenuItem(title: "No trackpad found", action: nil, keyEquivalent: "")
            m.isEnabled = false
            menu.addItem(m)
        }

        menu.addItem(.separator())
        let enabled = item("Enabled", #selector(toggleEnabled))
        enabled.state = engine.enabled ? .on : .off
        menu.addItem(enabled)

        let hudMenu = NSMenu()
        for (title, value) in [("Whole pad", "full"), ("Small label", "minimal"), ("Nothing", "none")] {
            let i = item(title, #selector(setHUD(_:)))
            i.representedObject = value
            i.state = config.hudStyle == value ? .on : .off
            hudMenu.addItem(i)
        }
        let hudItem = NSMenuItem(title: "On screen", action: nil, keyEquivalent: "")
        hudItem.submenu = hudMenu
        menu.addItem(hudItem)

        let train = NSMenu()
        if engine.training != nil {
            train.addItem(item("Stop training", #selector(stopTraining)))
            train.addItem(.separator())
        }
        for name in gestures.allNames {
            let i = item(name, #selector(trainExisting(_:)))
            i.representedObject = name
            if gestures.trained[name] != nil { i.state = .on }
            train.addItem(i)
        }
        train.addItem(.separator())
        train.addItem(item("New shape…", #selector(trainNew)))
        train.addItem(item("Forget all trained shapes", #selector(resetTrained)))
        let trainItem = NSMenuItem(title: engine.training.map { "Training “\($0.name)”…" } ?? "Teach a shape", action: nil, keyEquivalent: "")
        trainItem.submenu = train
        menu.addItem(trainItem)

        menu.addItem(.separator())
        menu.addItem(item("Edit settings (config.json)", #selector(openConfig), key: ","))
        menu.addItem(item("Show settings folder", #selector(openFolder)))
        menu.addItem(item("Restart trackpads", #selector(restartTrackpads)))
        let login = item("Open at login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit TouchDeck", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func grantPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openPrivacySettings()
    }

    @objc private func toggleEnabled() {
        engine.enabled.toggle()
        UserDefaults.standard.set(engine.enabled, forKey: "enabled")
        updateIcon()
    }

    @objc private func setHUD(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? String else { return }
        setConfigValue("hud", v)
    }

    @objc private func trainExisting(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        engine.startTraining(name, action: nil)
        showTrainingHelp(name)
    }

    @objc private func trainNew() {
        let a = NSAlert()
        a.messageText = "Teach TouchDeck a new shape"
        a.informativeText = "Give the shape a name and the action it should run, for example missionControl, keys:cmd+shift+t, open:/Applications/Notes.app or shortcut:My Shortcut."
        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        stack.orientation = .vertical
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        name.placeholderString = "Name, e.g. star"
        let action = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        action.placeholderString = "Action, e.g. open:/Applications/Notes.app"
        stack.addArrangedSubview(name)
        stack.addArrangedSubview(action)
        a.accessoryView = stack
        a.addButton(withTitle: "Start")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        a.window.initialFirstResponder = name
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let n = name.stringValue.trimmingCharacters(in: .whitespaces)
        let act = action.stringValue.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        engine.startTraining(n, action: act.isEmpty ? "none" : act)
        showTrainingHelp(n)
    }

    private func showTrainingHelp(_ name: String) {
        alert("Draw “\(name)” 3 times",
              "Hold \(config.trigger) and draw the shape anywhere on the trackpad, then lift your finger. Do it 3 times.")
    }

    @objc private func stopTraining() { engine.stopTraining() }

    @objc private func resetTrained() {
        gestures.resetTrained()
    }

    @objc private func openConfig() {
        NSWorkspace.shared.open(config.url)
    }

    @objc private func openFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([config.url])
    }

    @objc private func restartTrackpads() { multitouch?.restart() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert("Couldn't change Open at login", error.localizedDescription)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func setConfigValue(_ key: String, _ value: Any) {
        guard let data = try? Data(contentsOf: config.url),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        root[key] = value
        if let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? out.write(to: config.url, options: .atomic)
            config.load()
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    func applicationWillTerminate(_ notification: Notification) {
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

if CommandLine.arguments.contains("--selftest") {
    SelfTest.run()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
