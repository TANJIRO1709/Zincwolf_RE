import AppKit

enum PadZone: Hashable { case left, right, bottom, top, center }

/// Where the zones sit on the pad, in normalized trackpad coordinates.
struct PadGeometry {
    var edge: Double
    var top: Double
    var bottom: Double  // 0 when there is no bottom slider
    var aspect: Double

    func zone(x: Double, y: Double, hasButtons: Bool, hasLeft: Bool, hasRight: Bool) -> PadZone {
        if hasLeft, x < edge { return .left }
        if hasRight, x > 1 - edge { return .right }
        if hasButtons, y > 1 - top { return .top }
        if bottom > 0, y < bottom { return .bottom }
        return .center
    }

    func buttonIndex(x: Double, count: Int, hasLeft: Bool, hasRight: Bool) -> Int {
        let lo = hasLeft ? edge : 0, hi = hasRight ? 1 - edge : 1
        let t = (x - lo) / max(hi - lo, 0.01)
        return min(max(Int(t * Double(count)), 0), count - 1)
    }
}

struct HUDState {
    var fingers: [CGPoint] = []
    var stroke: [CGPoint] = []
    var activeZone: PadZone?
    var pressedButton: Int?
    var levels: [PadZone: Double] = [:]
    var message: String?
    var training: String?
}

/// The on-screen pad shown while the trigger key is held.
final class HUD {
    enum Style: String { case full, minimal, none }

    var style: Style = .full
    private let panel: NSPanel
    private let view = HUDView()
    private var hideWork: DispatchWorkItem?
    private var messageWork: DispatchWorkItem?
    private(set) var isShown = false

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        panel.alphaValue = 0
    }

    func configure(layout: Layout, geometry: PadGeometry) {
        view.layout = layout
        view.geometry = geometry
        view.minimal = style == .minimal
        let size: NSSize = style == .minimal
            ? NSSize(width: 240, height: 46)
            : NSSize(width: 380, height: (380 / max(geometry.aspect, 1)).rounded())
        if panel.frame.size != size { panel.setContentSize(size) }
        view.needsDisplay = true
    }

    func show() {
        guard style != .none else { return }
        hideWork?.cancel()
        if !isShown {
            position()
            panel.orderFrontRegardless()
            isShown = true
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.08
            panel.animator().alphaValue = 1
        }
    }

    func hide(after delay: Double = 0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                self.panel.animator().alphaValue = 0
            }, completionHandler: {
                if self.panel.alphaValue == 0 {
                    self.panel.orderOut(nil)
                    self.isShown = false
                    self.view.state = HUDState()
                }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func update(_ mutate: (inout HUDState) -> Void) {
        mutate(&view.state)
        if isShown { view.needsDisplay = true }
    }

    /// Shows a short message, for example the action that just ran.
    func flash(_ text: String, duration: Double = 0.9) {
        messageWork?.cancel()
        update { $0.message = text }
        let work = DispatchWorkItem { [weak self] in self?.update { $0.message = nil } }
        messageWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    var hasMessage: Bool { view.state.message != nil }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        let s = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: vf.midX - s.width / 2, y: vf.minY + 60))
    }
}

private final class HUDView: NSView {
    var layout = Layout(buttons: [], gestures: [:], name: "default")
    var geometry = PadGeometry(edge: 0.15, top: 0.22, bottom: 0, aspect: 1.6)
    var state = HUDState()
    var minimal = false

    override var isFlipped: Bool { false }

    private func font(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    private func text(_ s: String, in r: NSRect, size: CGFloat, color: NSColor = .white, weight: NSFont.Weight = .medium) {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size, weight), .foregroundColor: color, .paragraphStyle: p]
        let h = (s as NSString).size(withAttributes: attrs).height
        (s as NSString).draw(in: NSRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h), withAttributes: attrs)
    }

    private func symbol(_ name: String, in r: NSRect, alpha: CGFloat) {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [.white])))
        else { return }
        let s = img.size
        img.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height),
                 from: .zero, operation: .sourceOver, fraction: alpha)
    }

    private static func icon(_ control: String) -> String {
        switch control {
        case "volume": return "speaker.wave.2.fill"
        case "brightness": return "sun.max.fill"
        case "scroll": return "arrow.up.and.down"
        case "zoom": return "plus.magnifyingglass"
        case "tabs": return "square.on.square"
        default: return "arrow.up.arrow.down"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.set()
        bounds.fill()
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: minimal ? 23 : 18, yRadius: minimal ? 23 : 18)
        NSColor(white: 0.07, alpha: 0.86).setFill()
        bg.fill()
        NSColor(white: 1, alpha: 0.12).setStroke()
        bg.lineWidth = 1
        bg.stroke()
        if minimal { drawMinimal() } else { drawFull() }
    }

    private func drawMinimal() {
        var line = state.training.map { "Training: \($0)" } ?? "TouchDeck"
        if let m = state.message {
            line = m
        } else if let z = state.activeZone, let spec = slider(z), let lvl = state.levels[z] {
            line = "\(spec.control.capitalized)  \(Int((lvl * 100).rounded()))%"
        } else if let b = state.pressedButton, b < layout.buttons.count {
            line = layout.buttons[b].label
        }
        text(line, in: bounds, size: 15, weight: .semibold)
    }

    private func slider(_ z: PadZone) -> SliderSpec? {
        switch z {
        case .left: return layout.left
        case .right: return layout.right
        case .bottom: return layout.bottom
        default: return nil
        }
    }

    private func drawFull() {
        let pad = bounds.insetBy(dx: 12, dy: 12)
        func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> NSRect {
            NSRect(x: pad.minX + x0 * pad.width, y: pad.minY + y0 * pad.height,
                   width: (x1 - x0) * pad.width, height: (y1 - y0) * pad.height)
        }
        func point(_ p: CGPoint) -> NSPoint {
            NSPoint(x: pad.minX + p.x * pad.width, y: pad.minY + p.y * pad.height)
        }
        let g = geometry
        let lo = layout.left != nil ? g.edge : 0
        let hi = layout.right != nil ? 1 - g.edge : 1
        let topY = layout.buttons.isEmpty ? 1 : 1 - g.top
        let botY = layout.bottom != nil ? g.bottom : 0
        let gap = 3.0 / Double(pad.width)

        // Vertical sliders on the edges.
        for (zone, x0, x1) in [(PadZone.left, 0.0, g.edge - gap), (PadZone.right, 1 - g.edge + gap, 1.0)] {
            guard let spec = slider(zone) else { continue }
            let r = rect(x0, 0, x1, 1)
            drawSlider(spec, zone: zone, in: r, vertical: true)
        }
        // Horizontal slider along the bottom.
        if let spec = layout.bottom {
            drawSlider(spec, zone: .bottom, in: rect(lo + gap, 0, hi - gap, botY - gap), vertical: false)
        }
        // Buttons along the top.
        let n = layout.buttons.count
        if n > 0 {
            let w = (hi - lo) / Double(n)
            for (i, b) in layout.buttons.enumerated() {
                let r = rect(lo + Double(i) * w + gap, topY + gap, lo + Double(i + 1) * w - gap, 1)
                let pressed = state.pressedButton == i
                let path = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
                NSColor(white: 1, alpha: pressed ? 0.42 : 0.10).setFill()
                path.fill()
                text(b.label, in: r.insetBy(dx: 3, dy: 0), size: 11, color: .white, weight: pressed ? .bold : .medium)
            }
        }
        // Draw pad in the middle.
        let center = rect(lo + gap, botY + gap, hi - gap, topY - gap)
        let cpath = NSBezierPath(roundedRect: center, xRadius: 10, yRadius: 10)
        NSColor(white: 1, alpha: state.activeZone == .center ? 0.09 : 0.045).setFill()
        cpath.fill()
        if state.stroke.isEmpty, state.message == nil {
            text(state.training.map { "Draw “\($0)”" } ?? "draw a shape", in: center,
                 size: state.training == nil ? 11 : 14, color: NSColor(white: 1, alpha: state.training == nil ? 0.35 : 0.9))
        }
        if state.stroke.count > 1 {
            let path = NSBezierPath()
            path.move(to: point(state.stroke[0]))
            for p in state.stroke.dropFirst() { path.line(to: point(p)) }
            path.lineWidth = 3
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.systemTeal.setStroke()
            path.stroke()
        }
        for f in state.fingers {
            let c = point(f)
            let dot = NSBezierPath(ovalIn: NSRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
            NSColor(white: 1, alpha: 0.9).setFill()
            dot.fill()
        }
        if let m = state.message {
            let r = NSRect(x: bounds.midX - 120, y: bounds.midY - 20, width: 240, height: 40)
            let p = NSBezierPath(roundedRect: r, xRadius: 20, yRadius: 20)
            NSColor(white: 0, alpha: 0.75).setFill()
            p.fill()
            text(m, in: r, size: 16, weight: .semibold)
        }
    }

    private func drawSlider(_ spec: SliderSpec, zone: PadZone, in r: NSRect, vertical: Bool) {
        let active = state.activeZone == zone
        let path = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
        NSColor(white: 1, alpha: active ? 0.16 : 0.08).setFill()
        path.fill()
        if let lvl = state.levels[zone] {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let fill = vertical
                ? NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height * lvl)
                : NSRect(x: r.minX, y: r.minY, width: r.width * lvl, height: r.height)
            NSColor(white: 1, alpha: active ? 0.55 : 0.3).setFill()
            fill.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let iconRect = vertical
            ? NSRect(x: r.minX, y: r.maxY - 26, width: r.width, height: 22)
            : NSRect(x: r.minX + 4, y: r.minY, width: 22, height: r.height)
        symbol(Self.icon(spec.control), in: iconRect, alpha: active ? 1 : 0.7)
    }
}
