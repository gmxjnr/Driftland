import AppKit

/// `driftland://` commands, for Raycast, Shortcuts ("Open URL") or Terminal (`open -g driftland://next`).
///
///   driftland://next              next scene
///   driftland://previous          previous scene
///   driftland://random            random scene
///   driftland://scene/<name>      a scene by id or name, e.g. driftland://scene/neon-city
///   driftland://pause             pause / resume / toggle-pause
///   driftland://ripples           toggle cursor ripples
///   driftland://refresh           re-read icon positions
///   driftland://settings          open the settings window
enum URLCommands {
    static let list: [(String, String)] = [
        ("driftland://next", "Next scene"),
        ("driftland://previous", "Previous scene"),
        ("driftland://random", "Random scene"),
        ("driftland://scene/neon-city", "A specific scene, by name"),
        ("driftland://toggle-pause", "Pause or resume"),
        ("driftland://settings", "Open this window"),
    ]

    static func run(_ url: URL) {
        let s = AppSettings.shared
        let command = (url.host ?? "").lowercased()
        let arg = url.pathComponents.dropFirst().first?.removingPercentEncoding ?? ""
        let all = SceneCatalog.all
        let index = all.firstIndex { $0.id == s.sceneID } ?? 0

        switch command {
        case "next": s.sceneID = all[(index + 1) % all.count].id
        case "previous", "prev": s.sceneID = all[(index - 1 + all.count) % all.count].id
        case "random", "shuffle":
            s.sceneID = all.filter { $0.id != s.sceneID }.randomElement()?.id ?? s.sceneID
        case "scene":
            if let scene = find(arg) { s.sceneID = scene.id } else { NSSound.beep() }
        case "pause": s.pauseAnimation = true
        case "resume", "play": s.pauseAnimation = false
        case "toggle-pause", "toggle": s.pauseAnimation.toggle()
        case "ripples": s.cursorRipples.toggle()
        case "refresh": DesktopController.shared.refreshIcons()
        case "settings", "open", "": AppDelegate.shared.showSettings()
        default: NSSound.beep()
        }
    }

    /// Matches an id ("neon-city"), a name ("Neon City") or a unique prefix ("neon c").
    static func find(_ query: String) -> SceneDef? {
        let q = query.lowercased().replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let norm: (SceneDef) -> String = { $0.name.lowercased() }
        let all = SceneCatalog.all
        return all.first { $0.id == query.lowercased() }
            ?? all.first { norm($0) == q }
            ?? all.first { norm($0).hasPrefix(q) }
            ?? all.first { norm($0).contains(q) }
    }
}
