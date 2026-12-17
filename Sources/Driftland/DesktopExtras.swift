import AppKit
import ApplicationServices

/// Desktop widgets (macOS 14+) are windows owned by Notification Center just above the desktop icons.
/// Their frames are readable without any permission.
enum DesktopWidgets {
    private static let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))

    /// Widget frames in global top-left coordinates, padded so the island hugs them.
    static func rects() -> [CGRect] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let screens = NSScreen.screens.map(\.frame)
        return info.compactMap { w -> CGRect? in
            guard let layer = w[kCGWindowLayer as String] as? Int,
                  layer > iconLevel, layer < 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.notificationcenterui",
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b),
                  r.width >= 40, r.height >= 40
            else { return nil }
            // Skip anything screen-sized (Notification Center's own panels).
            if screens.contains(where: { r.width >= $0.width * 0.9 && r.height >= $0.height * 0.9 }) { return nil }
            return r.insetBy(dx: -14, dy: -14)
        }
    }
}

/// Finder Stacks: the stacks themselves only show up in Finder's accessibility tree,
/// so this needs the Accessibility permission.
enum FinderStacks {
    static func enabled() -> Bool {
        guard let v = CFPreferencesCopyAppValue("DesktopViewSettings" as CFString, "com.apple.finder" as CFString)
                as? [String: Any],
              let group = v["GroupBy"] as? String else { return false }
        return group.lowercased() != "none"
    }

    /// Frames of every icon Finder currently shows on the desktop (stacks and loose files),
    /// as island rects in global top-left coordinates. nil if Finder's tree can't be read.
    static func rects() -> [CGRect]? {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let screens = NSScreen.screens
        let primaryH = screens.first?.frame.height ?? 0
        // Screen frames in top-left global coordinates, to recognise the desktop scroll areas.
        let desktops = screens.map { CGRect(x: $0.frame.minX, y: primaryH - $0.frame.maxY,
                                            width: $0.frame.width, height: $0.frame.height) }

        var out: [CGRect] = []
        var found = false
        func visit(_ e: AXUIElement, depth: Int, inDesktop: Bool) {
            guard depth < 7 else { return }
            let role = string(e, kAXRoleAttribute)
            var here = inDesktop
            if role == kAXScrollAreaRole, let f = frame(e),
               desktops.contains(where: { abs($0.minX - f.minX) < 2 && abs($0.minY - f.minY) < 40 &&
                                          abs($0.width - f.width) < 2 }) {
                here = true; found = true
            }
            if here, role == kAXImageRole, let f = frame(e), f.width > 8, f.height > 8 {
                // The image element is the icon itself; size the island from it like Finder's icons.
                out.append(IconTracker.rect(center: CGPoint(x: f.midX, y: f.midY), iconSize: min(f.width, f.height)))
                return
            }
            for c in children(e) { visit(c, depth: depth + 1, inDesktop: here) }
        }
        visit(app, depth: 0, inDesktop: false)
        return found ? out : nil
    }

    private static func value(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    private static func string(_ e: AXUIElement, _ a: String) -> String? { value(e, a) as? String }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pos)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }

    /// Opens the Accessibility pane with Driftland listed (the user still has to switch it on).
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}
