import AppKit

/// Watches the pointer over the desktop and keeps a short list of ripples:
/// small ones trail the cursor, a click on bare desktop makes a splash.
/// Uses global event monitors for mouse events, which need no extra permission.
final class CursorRipples {
    struct Ripple {
        let point: CGPoint          // Cocoa global coordinates (bottom-left origin)
        let start: CFTimeInterval
        let strength: Float
    }

    static let lifetime: CFTimeInterval = 2.4
    static let maxCount = 16

    var isEnabled: () -> Bool = { true }
    var onSpawn: (() -> Void)?

    private(set) var items: [Ripple] = []
    private var lastPoint: CGPoint?
    private var lastSpawn: CFTimeInterval = 0
    private var windowCache: (time: CFTimeInterval, rects: [CGRect]) = (0, [])
    private var monitors: [Any] = []

    func start() {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.moved() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in self?.clicked() }) {
            monitors.append(m)
        }
    }

    /// Ripples still alive, oldest first.
    func live(now: CFTimeInterval = CACurrentMediaTime()) -> [Ripple] {
        items.removeAll { now - $0.start > Self.lifetime }
        return items
    }

    private func moved() {
        guard isEnabled() else { return }
        let p = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        if let lp = lastPoint, hypot(p.x - lp.x, p.y - lp.y) < 34 { return }
        guard now - lastSpawn > 0.07 else { return }
        lastPoint = p
        guard !isOverWindow(p, now: now) else { return }
        lastSpawn = now
        add(Ripple(point: p, start: now, strength: 0.35))
    }

    private func clicked() {
        guard isEnabled() else { return }
        let p = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        guard !isOverWindow(p, now: now, fresh: true) else { return }
        add(Ripple(point: p, start: now, strength: 1))
        // A second, softer ring a moment later makes it read as a splash.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.add(Ripple(point: p, start: CACurrentMediaTime(), strength: 0.55))
        }
    }

    private func add(_ r: Ripple) {
        _ = live()
        items.append(r)
        if items.count > Self.maxCount { items.removeFirst(items.count - Self.maxCount) }
        onSpawn?()
    }

    /// True when an ordinary app window covers the point, so ripples never leak out from under windows.
    private func isOverWindow(_ p: CGPoint, now: CFTimeInterval, fresh: Bool = false) -> Bool {
        if fresh || now - windowCache.time > 0.4 {
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            let me = getpid()
            let rects: [CGRect] = info.compactMap { w in
                guard (w[kCGWindowLayer as String] as? Int) == 0,
                      (w[kCGWindowOwnerPID as String] as? pid_t) != me,
                      let b = w[kCGWindowBounds as String] as? NSDictionary,
                      let r = CGRect(dictionaryRepresentation: b) else { return nil }
                return r
            }
            windowCache = (now, rects)
        }
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGPoint(x: p.x, y: primaryH - p.y)
        return windowCache.rects.contains { $0.contains(cg) }
    }
}
