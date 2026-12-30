import AppKit

/// Turns raw touches into slider moves, button taps and drawn shapes while the
/// trigger key is held. Runs on the main thread.
final class PadEngine {
    private enum Mode {
        case idle
        case slider(PadZone, last: Double)
        case button(Int, start: TimeInterval, origin: CGPoint, cancelled: Bool)
        case drawing
        case ignored  // more than one finger: leave it to macOS
    }

    var enabled = true
    var onTrainingChanged: (() -> Void)?

    private let config: ConfigStore
    private let gestures: GestureStore
    private let hud: HUD
    private let tap: InputTap
    private let aspect: (Int) -> Double

    private let activeLock = NSLock()
    private var _active = false
    private var active: Bool {
        get { activeLock.lock(); defer { activeLock.unlock() }; return _active }
        set { activeLock.lock(); _active = newValue; activeLock.unlock() }
    }

    private var chorded = false
    private var layout: Layout
    private var geometry: PadGeometry
    private var mode: Mode = .idle
    private var device: Int?
    private var stroke: [CGPoint] = []  // normalized, for the HUD
    private var levels: [PadZone: Double] = [:]
    private var stepAccum: [PadZone: Double] = [:]
    private var showWork: DispatchWorkItem?
    private(set) var training: (name: String, action: String?, samples: [[CGPoint]])?

    init(config: ConfigStore, gestures: GestureStore, hud: HUD, tap: InputTap, aspect: @escaping (Int) -> Double) {
        self.config = config
        self.gestures = gestures
        self.hud = hud
        self.tap = tap
        self.aspect = aspect
        layout = config.layout(for: nil)
        geometry = PadGeometry(edge: 0.15, top: 0.22, bottom: 0, aspect: 1.6)
    }

    // MARK: Trigger

    func triggerChanged(_ held: Bool) {
        if held {
            chorded = false
            if enabled { activate() }
        } else {
            if active { finish(); deactivate() }
            chorded = false
        }
    }

    /// The trigger is being used for a keyboard shortcut, so stand down.
    func chordKey() {
        chorded = true
        if active { cancel(); deactivate(immediate: true) }
    }

    private func activate() {
        guard !active, !chorded else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        layout = config.layout(for: app)
        geometry = PadGeometry(edge: config.edgeWidth, top: config.topHeight,
                               bottom: layout.bottom != nil ? config.bottomHeight : 0, aspect: 1.6)
        levels = [:]
        refreshLevel(.left); refreshLevel(.right); refreshLevel(.bottom)
        mode = .idle
        device = nil
        stroke = []
        hud.style = HUD.Style(rawValue: config.hudStyle) ?? .full
        hud.configure(layout: layout, geometry: geometry)
        hud.update { s in
            s = HUDState()
            s.levels = levels
            s.training = training?.name
        }
        tap.setSuppressed(true, freezeAt: CGEvent(source: nil)?.location)
        CGAssociateMouseAndMouseCursorPosition(0)
        active = true

        // Wait a moment before showing the pad, so ⌘C and other shortcuts
        // typed with the trigger key don't flash it. A touch shows it at once.
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            self.hud.show()
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func deactivate(immediate: Bool = false) {
        active = false
        showWork?.cancel()
        tap.setSuppressed(false, freezeAt: nil)
        CGAssociateMouseAndMouseCursorPosition(1)
        mode = .idle
        device = nil
        hud.hide(after: immediate ? 0 : (hud.hasMessage ? 0.6 : 0.05))
    }

    // MARK: Touches

    /// Called on the multitouch thread for every frame from every trackpad.
    func ingest(device: Int, contacts: [MTContact]) {
        guard active else { return }
        DispatchQueue.main.async { self.frame(device: device, contacts: contacts) }
    }

    private func frame(device dev: Int, contacts: [MTContact]) {
        guard active else { return }
        if let device, device != dev { return }
        let down = contacts.filter(\.isDown)
        if device == nil {
            guard !down.isEmpty else { return }
            device = dev
            geometry.aspect = aspect(dev)
            hud.configure(layout: layout, geometry: geometry)
        }
        if !hud.isShown { showWork?.cancel(); hud.show() }

        let invert = config.invertY
        let points = down.map { CGPoint(x: min(max($0.x, 0), 1), y: invert ? 1 - min(max($0.y, 0), 1) : min(max($0.y, 0), 1)) }
        hud.update { $0.fingers = points }

        if points.isEmpty {
            finish()
            device = nil
            return
        }
        if points.count > 1 {
            if case .ignored = mode {} else { cancel(); mode = .ignored }
            return
        }
        let p = points[0]
        switch mode {
        case .ignored:
            return
        case .idle:
            begin(at: p)
        case .slider(let zone, let last):
            let v = zone == .bottom ? Double(p.x) : Double(p.y)
            moveSlider(zone, by: v - last)
            mode = .slider(zone, last: v)
        case .button(let i, let start, let origin, let cancelled):
            let moved = Recognizer.dist(origin, p) > 0.09
            if moved, !cancelled {
                mode = .button(i, start: start, origin: origin, cancelled: true)
                hud.update { $0.pressedButton = nil }
            }
        case .drawing:
            if let last = stroke.last, Recognizer.dist(last, p) < 0.004 { return }
            stroke.append(p)
            hud.update { $0.stroke = stroke }
        }
    }

    private func begin(at p: CGPoint) {
        // While training, the whole pad is a drawing area.
        let zone = training != nil ? .center : geometry.zone(
            x: p.x, y: p.y, hasButtons: !layout.buttons.isEmpty,
            hasLeft: layout.left != nil, hasRight: layout.right != nil)
        hud.update { $0.activeZone = zone }
        switch zone {
        case .left, .right, .bottom:
            refreshLevel(zone)
            stepAccum[zone] = 0
            mode = .slider(zone, last: zone == .bottom ? Double(p.x) : Double(p.y))
        case .top:
            let i = geometry.buttonIndex(x: p.x, count: layout.buttons.count,
                                         hasLeft: layout.left != nil, hasRight: layout.right != nil)
            mode = .button(i, start: ProcessInfo.processInfo.systemUptime, origin: p, cancelled: false)
            hud.update { $0.pressedButton = i }
        case .center:
            stroke = [p]
            mode = .drawing
            hud.update { $0.stroke = stroke }
        }
    }

    /// The finger lifted (or the trigger was released): complete what it was doing.
    private func finish() {
        switch mode {
        case .button(let i, let start, _, let cancelled):
            if !cancelled, ProcessInfo.processInfo.systemUptime - start < 0.8, i < layout.buttons.count {
                let b = layout.buttons[i]
                Actions.run(b.action)
                hud.flash(b.label, duration: 0.6)
            }
        case .drawing:
            completeStroke()
        default:
            break
        }
        mode = .idle
        stroke = []
        hud.update { s in
            s.activeZone = nil
            s.pressedButton = nil
            s.stroke = []
        }
    }

    private func cancel() {
        mode = .idle
        stroke = []
        hud.update { s in
            s.activeZone = nil
            s.pressedButton = nil
            s.stroke = []
        }
    }

    // MARK: Sliders

    private func spec(_ zone: PadZone) -> SliderSpec? {
        switch zone {
        case .left: return layout.left
        case .right: return layout.right
        case .bottom: return layout.bottom
        default: return nil
        }
    }

    private func refreshLevel(_ zone: PadZone) {
        switch spec(zone)?.control {
        case "volume": levels[zone] = SystemAudio.volume.map { SystemAudio.isMuted ? 0 : $0 }
        case "brightness": levels[zone] = Brightness.level
        default: levels[zone] = nil
        }
        hud.update { $0.levels = levels }
    }

    private func moveSlider(_ zone: PadZone, by delta: Double) {
        guard let spec = spec(zone), delta != 0 else { return }
        let sens = spec.sensitivity ?? 1.2
        switch spec.control {
        case "volume":
            if let cur = levels[zone] {
                let v = min(max(cur + delta * sens, 0), 1)
                levels[zone] = v
                if !SystemAudio.setVolume(v) { levels[zone] = nil }
            } else {
                steps(zone, delta, step: 0.07, up: "volumeUp", down: "volumeDown")
            }
            hud.update { $0.levels = levels }
        case "brightness":
            if let cur = levels[zone] {
                let v = min(max(cur + delta * sens, 0), 1)
                levels[zone] = v
                Brightness.set(v)
            }
            hud.update { $0.levels = levels }
        case "scroll":
            let px = delta * sens * 900
            if zone == .bottom { Scroll.post(dx: px, dy: 0) } else { Scroll.post(dx: 0, dy: px) }
        case "zoom":
            steps(zone, delta, step: spec.step ?? 0.08, up: "zoomIn", down: "zoomOut")
        case "tabs":
            // Up or right goes to the next tab.
            steps(zone, delta, step: spec.step ?? 0.12, up: "nextTab", down: "prevTab")
        case "steps":
            steps(zone, delta, step: spec.step ?? 0.1, up: spec.up ?? "none", down: spec.down ?? "none")
        default:
            break
        }
    }

    private func steps(_ zone: PadZone, _ delta: Double, step: Double, up: String, down: String) {
        var acc = (stepAccum[zone] ?? 0) + delta
        let step = max(step, 0.02)
        while acc >= step { Actions.run(up); acc -= step }
        while acc <= -step { Actions.run(down); acc += step }
        stepAccum[zone] = acc
    }

    // MARK: Shapes

    private func completeStroke() {
        let a = geometry.aspect
        let scaled = stroke.map { CGPoint(x: $0.x * a, y: $0.y) }
        let length = Recognizer.pathLength(scaled)

        if var t = training {
            guard length > 0.15 else { hud.flash("Too short, draw it bigger"); return }
            t.samples.append(scaled)
            if t.samples.count >= 3 {
                gestures.addSamples(t.samples, for: t.name)
                if let action = t.action { config.setGesture(t.name, action: action) }
                training = nil
                hud.flash("Learned “\(t.name)”", duration: 1.4)
                hud.update { $0.training = nil }
            } else {
                training = t
                hud.flash("Good, \(3 - t.samples.count) more", duration: 0.8)
            }
            onTrainingChanged?()
            return
        }

        if length < 0.08 {
            if let tapAction = layout.centerTap, tapAction != "none" {
                Actions.run(tapAction)
                hud.flash(Actions.title(tapAction), duration: 0.6)
            }
            return
        }
        let templates = gestures.templates(for: layout.gestures.keys)
        guard let (name, score) = Recognizer.recognize(scaled, templates: templates),
              score >= config.gestureThreshold, let action = layout.gestures[name]
        else {
            hud.flash("?", duration: 0.5)
            return
        }
        Actions.run(action)
        hud.flash(Actions.title(action), duration: 0.8)
    }

    func startTraining(_ name: String, action: String?) {
        training = (name, action, [])
        onTrainingChanged?()
    }

    func stopTraining() {
        training = nil
        onTrainingChanged?()
    }
}
