import AppKit

/// One borderless window per display, sitting above the wallpaper and below the icons.
final class DesktopWindow {
    let window: NSWindow
    let renderer: SceneRenderer
    let view: SceneView
    let screenID: CGDirectDisplayID
    var hiddenPaused = false

    init(screen: NSScreen, renderer: SceneRenderer, fps: Int, scale: CGFloat) {
        self.renderer = renderer
        screenID = screen.displayID
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.hasShadow = false
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none

        view = SceneView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.renderScale = scale
        window.contentView = view
        renderer.autoPause = true
        renderer.attach(to: view, fps: fps)
        window.orderFront(nil)
    }

    func apply(fps: Int, scale: CGFloat) {
        if view.preferredFramesPerSecond != fps { view.preferredFramesPerSecond = fps }
        if view.renderScale != scale { view.renderScale = scale; renderer.wake() }
    }

    func close() {
        view.isPaused = true
        window.orderOut(nil)
        window.close()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

final class DesktopController {
    static let shared = DesktopController()

    private let settings = AppSettings.shared
    private let runtime = Runtime.shared
    private let tracker = IconTracker()
    private let lockScreen = LockScreenWallpaper()
    private let cursor = CursorRipples()
    private var windows: [DesktopWindow] = []
    private(set) var globalRects: [CGRect] = []
    private var tick: Timer?
    private var locked = false
    private var lastSceneID = ""
    private var lastKey = ""
    private var currentSpeed: Float = 1
    private var lockScreenWasOn = false

    func start() {
        lastSceneID = settings.sceneID
        lockScreenWasOn = settings.showOnLockScreen
        rebuildWindows()

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildWindows()
        }
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.evaluate()
        }
        nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.evaluate()
        }
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.evaluate()
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.evaluate()
            self?.tracker.poll()
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.tracker.poll()
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setLocked(true)
        }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.setLocked(true)
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.setLocked(false)
        }

        tracker.onUpdate = { [weak self] rects, status in
            guard let self else { return }
            if self.runtime.tracking != status { self.runtime.tracking = status }
            if self.runtime.stacksNeedAccess != self.tracker.stacksNeedAccess {
                self.runtime.stacksNeedAccess = self.tracker.stacksNeedAccess
            }
            if rects != self.globalRects {
                self.globalRects = rects
                self.windows.forEach { $0.renderer.wake() }
            }
        }
        tracker.includeWidgets = { [weak self] in self?.settings.widgetIslands ?? true }
        tracker.start(interval: 3)

        cursor.isEnabled = { [weak self] in
            guard let self else { return false }
            return self.settings.cursorRipples && !self.locked &&
                !(self.settings.pauseInLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled)
        }
        cursor.onSpawn = { [weak self] in self?.windows.forEach { $0.renderer.wake() } }
        cursor.start()

        tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.evaluate() }
        tick?.tolerance = 0.3
        evaluate()
    }

    func refreshIcons() { tracker.poll() }

    private func setLocked(_ value: Bool) {
        guard value != locked else { return }
        locked = value
        if value {
            if settings.growAfterUnlock { windows.forEach { $0.renderer.clearIslands() } }
        } else {
            windows.forEach { $0.renderer.growIslands() }
            tracker.poll()
        }
        evaluate()
    }

    // MARK: windows

    private var desiredScreens: [NSScreen] {
        let all = NSScreen.screens
        return settings.showOnAllDisplays ? all : Array(all.prefix(1))
    }

    private func rebuildWindows() {
        windows.forEach { $0.close() }
        let (fps, scale) = quality()
        windows = desiredScreens.map { screen in
            let id = screen.displayID
            let renderer = SceneRenderer(inputs: { [weak self] in self?.frameInputs() ?? .fallback },
                                         rects: { [weak self] _ in self?.localRects(screen: id) ?? [] })
            renderer.ripples = { [weak self] in self?.localRipples(screen: id) ?? [] }
            renderer.wallpaper = { WallpaperSource.shared.texture(display: id) }
            return DesktopWindow(screen: screen, renderer: renderer, fps: fps, scale: scale)
        }
    }

    /// Converts Finder's global top-left coordinates into the given screen's local top-left space.
    func localRects(screen id: CGDirectDisplayID) -> [CGRect] {
        guard let primary = NSScreen.screens.first,
              let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return [] }
        let f = screen.frame
        let ph = primary.frame.height
        let bounds = CGRect(origin: .zero, size: f.size).insetBy(dx: -200, dy: -200)
        return globalRects.compactMap { r in
            let cocoaTop = ph - r.minY
            let local = CGRect(x: r.minX - f.minX, y: f.maxY - cocoaTop, width: r.width, height: r.height)
            return local.intersects(bounds) ? local : nil
        }
    }

    /// Live ripples converted into the given screen's local top-left space.
    private func localRipples(screen id: CGDirectDisplayID) -> [SIMD4<Float>] {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return [] }
        let f = screen.frame
        let now = CACurrentMediaTime()
        return cursor.live(now: now).compactMap { r in
            guard f.insetBy(dx: -250, dy: -250).contains(r.point) else { return nil }
            return SIMD4(Float(r.point.x - f.minX), Float(f.maxY - r.point.y), Float(now - r.start), r.strength)
        }
    }

    private func frameInputs() -> FrameInputs {
        FrameInputs(scene: settings.scene, daylight: settings.daylight(), clouds: settings.cloudShadows,
                    particles: settings.particles, life: settings.life, speed: currentSpeed, drawIcons: false)
    }

    /// Frame rate and render scale, scaled back when the Mac is hot or in Low Power Mode.
    private func quality() -> (Int, CGFloat) {
        var fps = settings.smoothness.fps
        var scale = settings.smoothness.renderScale
        if settings.motion == .calm { fps = min(fps, 24) }
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: fps = min(fps, 15); scale = min(scale, 0.75)
        case .fair: fps = min(fps, 30)
        default: break
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { fps = min(fps, 15) }
        return (fps, scale)
    }

    // MARK: rules (runs every second and on relevant events)

    private func evaluate() {
        if windows.map(\.screenID) != desiredScreens.map(\.displayID) { rebuildWindows() }

        if let interval = settings.rotation.interval, Date.now.timeIntervalSince(settings.lastRotation) >= interval {
            settings.sceneID = SceneCatalog.next(after: settings.sceneID).id
            settings.lastRotation = .now
        }
        if settings.sceneID != lastSceneID {
            // The renderer dissolves into the new scene by itself; just make sure it's awake.
            lastSceneID = settings.sceneID
            windows.forEach { $0.renderer.wake() }
        }

        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let finderFront = front == "com.apple.finder"
        let desktopInFocus = finderFront || front == Bundle.main.bundleIdentifier
        var speed = settings.baseSpeed
        if settings.idleMode == .otherAppFocused && !desktopInFocus { speed = 0 }
        if settings.pauseInLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled { speed = 0 }
        if locked { speed = 0 }
        currentSpeed = speed
        if runtime.isIdle != (speed == 0) { runtime.isIdle = speed == 0 }

        // Icons only move while Finder is in front, so poll quickly then and lazily otherwise.
        // Finder or Notification Center (editing widgets) in front: follow moves closely.
        let editing = finderFront || front == "com.apple.notificationcenterui"
        tracker.setInterval(locked ? nil : (editing ? 0.6 : 4))

        let (fps, scale) = quality()
        let key = [settings.sceneID, String(Int(settings.daylight() * 50)), "\(settings.cloudShadows)",
                   "\(settings.particles)", "\(settings.life)", "\(speed)"].joined(separator: "|")
        let changed = key != lastKey
        lastKey = key

        for w in windows {
            w.apply(fps: fps, scale: scale)
            if !w.window.occlusionState.contains(.visible) {
                w.view.isPaused = true // fully hidden scenes always stop
                w.hiddenPaused = true
            } else if changed || speed > 0 || w.hiddenPaused {
                w.hiddenPaused = false
                w.renderer.wake()
            }
        }

        // Lock screen wallpaper
        if settings.showOnLockScreen {
            lockScreen.update(screens: desiredScreens, controller: self, settings: settings)
        } else if lockScreenWasOn {
            lockScreen.restoreOriginals()
        }
        lockScreenWasOn = settings.showOnLockScreen
    }
}

extension FrameInputs {
    static var fallback: FrameInputs {
        FrameInputs(scene: SceneCatalog.all[0], daylight: 1, clouds: false, particles: false, life: false,
                    speed: 0, drawIcons: false)
    }
}
