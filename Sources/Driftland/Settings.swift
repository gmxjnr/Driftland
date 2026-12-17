import AppKit
import Observation
import ServiceManagement

enum LightingMode: String, CaseIterable, Identifiable {
    case followClock, alwaysDay, alwaysNight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .followClock: "Follow the clock"
        case .alwaysDay: "Always day"
        case .alwaysNight: "Always night"
        }
    }
    var symbol: String {
        switch self {
        case .followClock: "clock"
        case .alwaysDay: "sun.max"
        case .alwaysNight: "moon.stars"
        }
    }
}

enum IdleMode: String, CaseIterable, Identifiable {
    case otherAppFocused, never
    var id: String { rawValue }
    var title: String { self == .otherAppFocused ? "Another app is in focus" : "Never" }
    var symbol: String { self == .otherAppFocused ? "macwindow" : "nosign" }
}

enum SceneRotation: String, CaseIterable, Identifiable {
    case never, hourly, daily
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: "Never"
        case .hourly: "Every hour"
        case .daily: "Every day"
        }
    }
    var symbol: String {
        switch self {
        case .never: "nosign"
        case .hourly: "clock.arrow.circlepath"
        case .daily: "calendar"
        }
    }
    var interval: TimeInterval? {
        switch self {
        case .never: nil
        case .hourly: 3600
        case .daily: 86400
        }
    }
}

enum MotionMode: String, CaseIterable, Identifiable {
    case lively, calm, still
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .lively: "hare"
        case .calm: "tortoise"
        case .still: "pause.circle"
        }
    }
    var speed: Float {
        switch self {
        case .lively: 1
        case .calm: 0.35
        case .still: 0
        }
    }
}

enum Smoothness: String, CaseIterable, Identifiable {
    case batterySaver, balanced, smooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .batterySaver: "Battery saver"
        case .balanced: "Balanced"
        case .smooth: "Smooth"
        }
    }
    var symbol: String {
        switch self {
        case .batterySaver: "leaf"
        case .balanced: "circle.lefthalf.filled"
        case .smooth: "sparkles"
        }
    }
    var fps: Int {
        switch self {
        case .batterySaver: 15
        case .balanced: 30
        case .smooth: 60
        }
    }
    /// Pixels per point for the desktop scenery.
    var renderScale: CGFloat {
        switch self {
        case .batterySaver: 0.75
        case .balanced: 1
        case .smooth: 1.5
        }
    }
}

enum TrackingStatus: Equatable {
    case starting
    case following(Int)
    case denied
    case failed(String)
}

/// All user preferences, persisted to UserDefaults.
@Observable
final class AppSettings {
    static let shared = AppSettings()
    @ObservationIgnored private let d = UserDefaults.standard

    var sceneID: String { didSet { d.set(sceneID, forKey: "sceneID") } }
    var openAtLogin: Bool { didSet { applyLoginItem() } }
    var showOnAllDisplays: Bool { didSet { d.set(showOnAllDisplays, forKey: "showOnAllDisplays") } }
    var growAfterUnlock: Bool { didSet { d.set(growAfterUnlock, forKey: "growAfterUnlock") } }
    var pauseInLowPower: Bool { didSet { d.set(pauseInLowPower, forKey: "pauseInLowPower") } }
    var idleMode: IdleMode { didSet { d.set(idleMode.rawValue, forKey: "idleMode") } }
    var rotation: SceneRotation { didSet { d.set(rotation.rawValue, forKey: "rotation") } }
    var lighting: LightingMode { didSet { d.set(lighting.rawValue, forKey: "lighting") } }
    var darkWithDarkMode: Bool { didSet { d.set(darkWithDarkMode, forKey: "darkWithDarkMode") } }
    var cloudShadows: Bool { didSet { d.set(cloudShadows, forKey: "cloudShadows") } }
    var particles: Bool { didSet { d.set(particles, forKey: "particles") } }
    var motion: MotionMode { didSet { d.set(motion.rawValue, forKey: "motion") } }
    var life: Bool { didSet { d.set(life, forKey: "life") } }
    var pauseAnimation: Bool { didSet { d.set(pauseAnimation, forKey: "pauseAnimation") } }
    var lastRotation: Date { didSet { d.set(lastRotation, forKey: "lastRotation") } }
    var widgetIslands: Bool { didSet { d.set(widgetIslands, forKey: "widgetIslands") } }
    var cursorRipples: Bool { didSet { d.set(cursorRipples, forKey: "cursorRipples") } }
    var showMenuBarIcon: Bool { didSet { d.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    var showOnLockScreen: Bool { didSet { d.set(showOnLockScreen, forKey: "showOnLockScreen") } }
    var smoothness: Smoothness { didSet { d.set(smoothness.rawValue, forKey: "smoothness") } }

    private init() {
        let d = UserDefaults.standard
        func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
        sceneID = d.string(forKey: "sceneID") ?? SceneCatalog.all[0].id
        openAtLogin = SMAppService.mainApp.status == .enabled
        showOnAllDisplays = bool("showOnAllDisplays", true)
        growAfterUnlock = bool("growAfterUnlock", true)
        pauseInLowPower = bool("pauseInLowPower", true)
        idleMode = IdleMode(rawValue: d.string(forKey: "idleMode") ?? "") ?? .otherAppFocused
        rotation = SceneRotation(rawValue: d.string(forKey: "rotation") ?? "") ?? .never
        lighting = LightingMode(rawValue: d.string(forKey: "lighting") ?? "") ?? .followClock
        darkWithDarkMode = bool("darkWithDarkMode", false)
        cloudShadows = bool("cloudShadows", true)
        particles = bool("particles", true)
        motion = MotionMode(rawValue: d.string(forKey: "motion") ?? "") ?? .lively
        life = bool("life", true)
        pauseAnimation = bool("pauseAnimation", false)
        lastRotation = d.object(forKey: "lastRotation") as? Date ?? .now
        showMenuBarIcon = bool("showMenuBarIcon", true)
        cursorRipples = bool("cursorRipples", false)
        widgetIslands = bool("widgetIslands", true)
        showOnLockScreen = bool("showOnLockScreen", false)
        smoothness = Smoothness(rawValue: d.string(forKey: "smoothness") ?? "") ?? .balanced
    }

    var scene: SceneDef { SceneCatalog.scene(sceneID) }

    /// Target animation speed from the user's motion settings (before idle rules).
    var baseSpeed: Float { pauseAnimation ? 0 : motion.speed }

    /// 0 = night, 1 = full day.
    func daylight(at date: Date = .now) -> Float {
        if darkWithDarkMode,
           NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return 0
        }
        switch lighting {
        case .alwaysDay: return 1
        case .alwaysNight: return 0
        case .followClock:
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            let h = Float(c.hour ?? 12) + Float(c.minute ?? 0) / 60
            let sunrise = smoothstep(5.5, 7.5, h)
            let sunset = 1 - smoothstep(18.5, 20.5, h)
            return min(sunrise, sunset)
        }
    }

    private func applyLoginItem() {
        let service = SMAppService.mainApp
        do {
            if openAtLogin, service.status != .enabled { try service.register() }
            if !openAtLogin, service.status == .enabled { try service.unregister() }
        } catch {
            NSLog("Driftland: login item change failed: \(error)")
        }
    }
}

/// Live, non-persisted state shared between the desktop and the settings UI.
@Observable
final class Runtime {
    static let shared = Runtime()
    var tracking: TrackingStatus = .starting
    var isIdle = false
    /// Finder Stacks are on, but Driftland needs Accessibility access to see them.
    var stacksNeedAccess = false
}

func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}
