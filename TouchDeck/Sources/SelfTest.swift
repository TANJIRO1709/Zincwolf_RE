import AppKit

/// `TouchDeck --selftest` checks the parts that don't need a finger on the trackpad.
enum SelfTest {
    static func run() {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok   \(what)" : "  FAIL \(what)")
            if !ok { failures += 1 }
        }

        print("Trackpads")
        let mt = MultitouchManager()
        check(mt != nil, "multitouch framework loads")
        if let mt {
            mt.start { _, _ in }
            check(mt.deviceCount > 0, "trackpads found: \(mt.deviceCount)")
            mt.restart()
            check(mt.deviceCount > 0, "trackpads restart")
        }

        print("System controls")
        let vol = SystemAudio.volume
        check(vol != nil, "read volume: \(vol.map { String(format: "%.2f", $0) } ?? "n/a")")
        let b = Brightness.level
        check(b != nil, "read brightness: \(b.map { String(format: "%.2f", $0) } ?? "n/a")")
        if let b { check(Brightness.set(b), "set brightness (unchanged value)") }

        print("Config")
        let data = ConfigStore.defaultJSON.data(using: .utf8)!
        let file = try? JSONDecoder().decode(ConfigFile.self, from: data)
        check(file != nil, "default config parses")
        check(Trigger.parse("rightCommand") == [0x10], "trigger rightCommand")
        check(Trigger.parse("rightCommand+rightOption") == [0x10, 0x40], "trigger combination")
        let unknown = Actions.named.values.filter { v in
            v.hasPrefix("keys:") && !v.dropFirst(5).lowercased().split(separator: "+", omittingEmptySubsequences: false).allSatisfy {
                ["cmd", "shift", "ctrl", "opt", ""].contains(String($0)) || Keyboard.codes[String($0)] != nil
            }
        }
        check(unknown.isEmpty, "every named shortcut has known keys \(unknown)")

        print("Shapes (noisy strokes, drawn at trackpad proportions)")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("touchdeck-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = GestureStore(directory: dir)
        let templates = store.templates(for: GestureStore.builtins.keys)
        var rng = SystemRandomNumberGenerator()
        func noisy(_ pts: [CGPoint], scale: Double, tilt: Double) -> [CGPoint] {
            let dense = Recognizer.resample(pts, 40)
            let c = cos(tilt), s = sin(tilt)
            return dense.map { p in
                let x = Double(p.x) * scale, y = Double(p.y) * scale
                return CGPoint(x: x * c - y * s + Double.random(in: -0.012...0.012, using: &rng),
                               y: x * s + y * c + Double.random(in: -0.012...0.012, using: &rng))
            }
        }
        let cases: [(String, [CGPoint])] = [
            ("circle", (0...40).map { CGPoint(x: cos(1.0 + Double($0) / 40 * 6.1), y: 0.8 * sin(1.0 + Double($0) / 40 * 6.1)) }),
            ("circle", (0...40).map { CGPoint(x: cos(4.0 - Double($0) / 40 * 6.0), y: sin(4.0 - Double($0) / 40 * 6.0)) }),
            ("swipeLeft", [CGPoint(x: 1, y: 0.05), CGPoint(x: 0, y: 0)]),
            ("swipeRight", [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0.1)]),
            ("swipeUp", [CGPoint(x: 0, y: 0), CGPoint(x: 0.08, y: 1)]),
            ("swipeDown", [CGPoint(x: 0, y: 1), CGPoint(x: -0.05, y: 0)]),
            ("check", [CGPoint(x: 0, y: 0.45), CGPoint(x: 0.32, y: 0.02), CGPoint(x: 0.95, y: 0.9)]),
            ("zigzag", [CGPoint(x: 0, y: 1), CGPoint(x: 0.9, y: 0.95), CGPoint(x: 0.05, y: 0.05), CGPoint(x: 1, y: 0)]),
            ("caret", [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.9), CGPoint(x: 1, y: 0.05)]),
            ("vee", [CGPoint(x: 0, y: 1), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1)]),
        ]
        var correct = 0, total = 0
        for (expected, shape) in cases {
            var hits = 0
            var minScore = 1.0
            for _ in 0..<40 {
                let stroke = noisy(shape, scale: Double.random(in: 0.3...0.9, using: &rng), tilt: Double.random(in: -0.15...0.15, using: &rng))
                if let (name, score) = Recognizer.recognize(stroke, templates: templates), name == expected, score >= 0.78 {
                    hits += 1
                    minScore = min(minScore, score)
                }
                total += 1
            }
            correct += hits
            check(hits >= 38, "\(expected): \(hits)/40 recognized, lowest score \(String(format: "%.2f", minScore))")
        }
        // Scribbles should mostly be rejected rather than run something.
        var falsePositives = 0
        for _ in 0..<100 {
            let pts = (0..<8).map { _ in CGPoint(x: Double.random(in: 0...1, using: &rng), y: Double.random(in: 0...1, using: &rng)) }
            if let (_, score) = Recognizer.recognize(pts, templates: templates), score >= 0.78 { falsePositives += 1 }
        }
        check(falsePositives <= 10, "random scribbles rejected: \(100 - falsePositives)/100")
        try? FileManager.default.removeItem(at: dir)

        print("Speed")
        let stroke = noisy(cases[0].1, scale: 0.6, tilt: 0)
        let t0 = Date()
        for _ in 0..<200 { _ = Recognizer.recognize(stroke, templates: templates) }
        let ms = Date().timeIntervalSince(t0) / 200 * 1000
        check(ms < 5, String(format: "one shape recognized in %.2f ms", ms))

        print(failures == 0 ? "\nAll checks passed (\(correct)/\(total) shapes)." : "\n\(failures) check(s) failed.")
    }
}
