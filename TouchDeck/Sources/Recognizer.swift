import Foundation

/// A shape recognizer in the style of the $1 Unistroke Recognizer
/// (Wobbrock et al.), adapted so direction matters: a swipe left and a swipe
/// right are different shapes, and straight lines are handled.
enum Recognizer {
    static let sampleCount = 64

    static func pathLength(_ pts: [CGPoint]) -> Double {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + dist($1.0, $1.1) }
    }

    static func dist(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(a.x - b.x), Double(a.y - b.y))
    }

    static func resample(_ input: [CGPoint], _ n: Int) -> [CGPoint] {
        guard input.count > 1 else { return Array(repeating: input.first ?? .zero, count: n) }
        let interval = pathLength(input) / Double(n - 1)
        guard interval > 0 else { return Array(repeating: input[0], count: n) }
        var pts = input
        var out = [pts[0]]
        var acc = 0.0
        var i = 1
        while i < pts.count {
            let d = dist(pts[i - 1], pts[i])
            if d > 0, acc + d >= interval {
                let t = (interval - acc) / d
                let q = CGPoint(x: pts[i - 1].x + t * (pts[i].x - pts[i - 1].x),
                                y: pts[i - 1].y + t * (pts[i].y - pts[i - 1].y))
                out.append(q)
                pts.insert(q, at: i)
                acc = 0
            } else {
                acc += d
            }
            i += 1
        }
        while out.count < n { out.append(pts[pts.count - 1]) }
        return Array(out.prefix(n))
    }

    /// Resample, scale uniformly to fit a unit box, and center on the centroid.
    static func normalize(_ input: [CGPoint]) -> [CGPoint]? {
        guard input.count >= 2, pathLength(input) > 0 else { return nil }
        let pts = resample(input, sampleCount)
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let size = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard size > 1e-6 else { return nil }
        let cx = xs.reduce(0, +) / CGFloat(pts.count), cy = ys.reduce(0, +) / CGFloat(pts.count)
        return pts.map { CGPoint(x: ($0.x - cx) / size, y: ($0.y - cy) / size) }
    }

    private static func rotate(_ pts: [CGPoint], _ angle: Double) -> [CGPoint] {
        let c = cos(angle), s = sin(angle)
        return pts.map { CGPoint(x: Double($0.x) * c - Double($0.y) * s, y: Double($0.x) * s + Double($0.y) * c) }
    }

    private static func meanDistance(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        zip(a, b).reduce(0) { $0 + dist($1.0, $1.1) } / Double(a.count)
    }

    /// Small rotations are tolerated so slightly tilted strokes still match.
    private static let angles: [Double] = [-0.26, -0.13, 0, 0.13, 0.26]

    /// Returns the best template name and a score from 0 to 1.
    static func recognize(_ stroke: [CGPoint], templates: [(name: String, points: [CGPoint])]) -> (name: String, score: Double)? {
        guard let cand = normalize(stroke), !templates.isEmpty else { return nil }
        let rotated = angles.map { rotate(cand, $0) }
        var best: (String, Double)?
        for t in templates {
            let d = rotated.map { meanDistance($0, t.points) }.min()!
            if best == nil || d < best!.1 { best = (t.name, d) }
        }
        guard let (name, d) = best else { return nil }
        return (name, max(0, 1 - d / (0.5 * 2.0.squareRoot())))
    }
}

/// Built-in shapes plus shapes the user trained (3 samples each), stored in
/// ~/Library/Application Support/TouchDeck/gestures.json.
final class GestureStore {
    private(set) var trained: [String: [[CGPoint]]] = [:]
    private var cache: [String: [[CGPoint]]] = [:]
    private let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("gestures.json")
        load()
    }

    var allNames: [String] { Array(Set(Self.builtins.keys).union(trained.keys)).sorted() }

    func templates(for names: some Sequence<String>) -> [(name: String, points: [CGPoint])] {
        var out: [(String, [CGPoint])] = []
        for name in names { for t in cache[name] ?? [] { out.append((name, t)) } }
        return out
    }

    func addSamples(_ samples: [[CGPoint]], for name: String) {
        trained[name, default: []].append(contentsOf: samples)
        save()
        rebuild()
    }

    func resetTrained(_ name: String? = nil) {
        if let name { trained[name] = nil } else { trained = [:] }
        save()
        rebuild()
    }

    private func load() {
        if let data = try? Data(contentsOf: url),
           let raw = try? JSONDecoder().decode([String: [[[Double]]]].self, from: data) {
            trained = raw.mapValues { $0.map { $0.compactMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } } }
        }
        rebuild()
    }

    private func save() {
        let raw = trained.mapValues { $0.map { $0.map { [Double($0.x), Double($0.y)] } } }
        if let data = try? JSONEncoder().encode(raw) { try? data.write(to: url, options: .atomic) }
    }

    private func rebuild() {
        var all = Self.builtins
        for (k, v) in trained { all[k, default: []].append(contentsOf: v) }
        cache = all.mapValues { $0.compactMap(Recognizer.normalize) }
    }

    // Shapes are in trackpad space: x to the right, y up.
    static let builtins: [String: [[CGPoint]]] = {
        func poly(_ p: [(Double, Double)]) -> [CGPoint] { p.map { CGPoint(x: $0.0, y: $0.1) } }
        func circle(_ start: Double, clockwise: Bool) -> [CGPoint] {
            (0...56).map { i in
                let t = start + (clockwise ? -1 : 1) * Double(i) / 56 * 2 * .pi * 0.97
                return CGPoint(x: cos(t), y: sin(t))
            }
        }
        let starts = (0..<8).map { Double($0) * .pi / 4 }
        return [
            "circle": starts.flatMap { [circle($0, clockwise: true), circle($0, clockwise: false)] },
            "swipeLeft": [poly([(1, 0), (0, 0)])],
            "swipeRight": [poly([(0, 0), (1, 0)])],
            "swipeUp": [poly([(0, 0), (0, 1)])],
            "swipeDown": [poly([(0, 1), (0, 0)])],
            "check": [poly([(0, 0.5), (0.3, 0), (1, 1)]), poly([(0, 0.4), (0.35, 0), (0.9, 1)])],
            "zigzag": [poly([(0, 1), (1, 1), (0, 0), (1, 0)])],
            "caret": [poly([(0, 0), (0.5, 1), (1, 0)])],
            "vee": [poly([(0, 1), (0.5, 0), (1, 1)])],
        ]
    }()
}
