import AppKit

/// Asks Finder (via Apple Events) where the desktop icons sit. Only positions and
/// the icon size are read; never names or contents.
///
/// Rects are returned in global coordinates with a top-left origin on the primary
/// screen, which is what Finder reports.
final class IconTracker {
    var onUpdate: (([CGRect], TrackingStatus) -> Void)?
    /// Read on the main thread before each poll.
    var includeWidgets: () -> Bool = { true }
    /// Set when Finder Stacks are on but Driftland can't see them (no Accessibility access).
    private(set) var stacksNeedAccess = false

    private let queue = DispatchQueue(label: "driftland.icons", qos: .utility)
    private var script: NSAppleScript?
    private var timer: Timer?
    private var inFlight = false

    private static let source = """
    tell application "Finder"
        set s to 64
        try
            set s to icon size of icon view options of window of desktop
        end try
        set out to (s as text)
        repeat with p in (get desktop position of every item of desktop)
            set out to out & ";" & (item 1 of p as text) & "," & (item 2 of p as text)
        end repeat
        return out
    end tell
    """

    private var interval: TimeInterval?

    func start(interval: TimeInterval = 3) {
        poll()
        setInterval(interval)
    }

    /// nil stops polling (e.g. while the screen is locked).
    func setInterval(_ value: TimeInterval?) {
        guard value != interval else { return }
        interval = value
        timer?.invalidate()
        timer = nil
        guard let value else { return }
        timer = Timer.scheduledTimer(withTimeInterval: value, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = value * 0.2
    }

    func poll() {
        guard !inFlight else { return }
        inFlight = true
        let widgets = includeWidgets()
        queue.async { [weak self] in
            guard let self else { return }
            var (rects, status) = self.fetchItems()
            if widgets { rects += DesktopWidgets.rects() }
            if case .following = status { status = .following(rects.count) }
            DispatchQueue.main.async {
                self.inFlight = false
                self.onUpdate?(rects, status)
            }
        }
    }

    // Runs on `queue` only.
    /// Icons, or Stacks when Finder groups the desktop into Stacks.
    private func fetchItems() -> ([CGRect], TrackingStatus) {
        let stacks = FinderStacks.enabled()
        if stacks {
            if AXIsProcessTrusted(), let rects = FinderStacks.rects(), !rects.isEmpty {
                stacksNeedAccess = false
                return (rects, .following(rects.count))
            }
            stacksNeedAccess = !AXIsProcessTrusted()
        } else {
            stacksNeedAccess = false
        }
        return fetch()
    }

    private func fetch() -> ([CGRect], TrackingStatus) {
        if script == nil { script = NSAppleScript(source: Self.source) }
        var err: NSDictionary?
        let result = script!.executeAndReturnError(&err)
        if let err {
            let code = err[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 || code == -1744 { return ([], .denied) }
            return ([], .failed(err[NSAppleScript.errorMessage] as? String ?? "Finder error \(code)"))
        }
        guard let text = result.stringValue else { return ([], .failed("No answer from Finder")) }

        var parts = text.split(separator: ";")
        let iconSize = CGFloat(Double(parts.first ?? "64") ?? 64)
        if !parts.isEmpty { parts.removeFirst() }
        let rects: [CGRect] = parts.compactMap { pair in
            let xy = pair.split(separator: ",")
            guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]) else { return nil }
            return Self.rect(center: CGPoint(x: x, y: y), iconSize: iconSize)
        }
        return (rects, .following(rects.count))
    }

    /// Finder's "desktop position" is the centre of the icon image; the label hangs below it.
    static func rect(center c: CGPoint, iconSize s: CGFloat) -> CGRect {
        let w = max(s + 36, 96)
        return CGRect(x: c.x - w / 2, y: c.y - s / 2 - 6, width: w, height: s + 46)
    }
}
