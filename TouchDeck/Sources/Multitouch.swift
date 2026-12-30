import Foundation

/// One finger on a trackpad, in normalized coordinates (0...1, y = 0 at the bottom edge).
struct MTContact {
    var id: Int32
    var state: Int32
    var x: Double
    var y: Double
    var size: Double

    /// States 4 ("make touch") and 5 ("touching") mean the finger is on the surface.
    var isDown: Bool { state == 4 || state == 5 }
}

typealias MTFrameHandler = (_ device: Int, _ contacts: [MTContact]) -> Void

private typealias MTContactCallback = @convention(c) (
    UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32
) -> Int32

/// Set once before devices start; read on the multitouch thread.
nonisolated(unsafe) private var mtHandler: MTFrameHandler?

/// Layout of MultitouchSupport's MTTouch struct (96 bytes per touch).
private let mtTouchStride = 96

private let mtCallback: MTContactCallback = { device, touches, count, _, _ in
    guard let handler = mtHandler else { return 0 }
    var list: [MTContact] = []
    if let touches, count > 0 {
        list.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let base = touches.advanced(by: i * mtTouchStride)
            list.append(MTContact(
                id: base.load(fromByteOffset: 16, as: Int32.self),
                state: base.load(fromByteOffset: 20, as: Int32.self),
                x: Double(base.load(fromByteOffset: 32, as: Float.self)),
                y: Double(base.load(fromByteOffset: 36, as: Float.self)),
                size: Double(base.load(fromByteOffset: 48, as: Float.self))
            ))
        }
    }
    handler(Int(bitPattern: device), list)
    return 0
}

/// Reads raw finger positions from every trackpad (built-in and Magic Trackpad)
/// through Apple's private MultitouchSupport framework.
final class MultitouchManager {
    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFMutableArray>?
    private typealias RegisterFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias StartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias StopFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias DimFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32

    private let createList: CreateListFn
    private let register: RegisterFn
    private let unregister: RegisterFn
    private let startDevice: StartFn
    private let stopDevice: StopFn
    private let dimensions: DimFn?

    private var devices: CFArray?
    private var aspects: [Int: Double] = [:]
    private let aspectLock = NSLock()
    private var watchTimer: Timer?

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let c = dlsym(h, "MTDeviceCreateList"),
              let r = dlsym(h, "MTRegisterContactFrameCallback"),
              let u = dlsym(h, "MTUnregisterContactFrameCallback"),
              let s = dlsym(h, "MTDeviceStart"),
              let t = dlsym(h, "MTDeviceStop")
        else { return nil }
        createList = unsafeBitCast(c, to: CreateListFn.self)
        register = unsafeBitCast(r, to: RegisterFn.self)
        unregister = unsafeBitCast(u, to: RegisterFn.self)
        startDevice = unsafeBitCast(s, to: StartFn.self)
        stopDevice = unsafeBitCast(t, to: StopFn.self)
        dimensions = dlsym(h, "MTDeviceGetSensorSurfaceDimensions").map { unsafeBitCast($0, to: DimFn.self) }
    }

    var deviceCount: Int { devices.map(CFArrayGetCount) ?? 0 }

    /// Width / height of a trackpad's surface, so drawn shapes keep their proportions.
    func aspect(of device: Int) -> Double {
        aspectLock.lock(); defer { aspectLock.unlock() }
        return aspects[device] ?? 1.6
    }

    func start(_ handler: @escaping MTFrameHandler) {
        mtHandler = handler
        startDevices()
        // Pick up a Magic Trackpad that is connected or disconnected later.
        watchTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self, let list = self.createList()?.takeRetainedValue() else { return }
            if CFArrayGetCount(list) != self.deviceCount { self.restart() }
        }
    }

    func restart() {
        stopDevices()
        startDevices()
    }

    private func startDevices() {
        guard let list = createList()?.takeRetainedValue() else { return }
        devices = list
        var newAspects: [Int: Double] = [:]
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            if let dimensions {
                var w: Int32 = 0, h: Int32 = 0
                _ = dimensions(dev, &w, &h)
                if w > 0, h > 0 { newAspects[Int(bitPattern: dev)] = Double(w) / Double(h) }
            }
            register(dev, mtCallback)
            _ = startDevice(dev, 0)
        }
        aspectLock.lock(); aspects = newAspects; aspectLock.unlock()
    }

    private func stopDevices() {
        guard let list = devices else { return }
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            unregister(dev, mtCallback)
            _ = stopDevice(dev)
        }
        devices = nil
    }
}
