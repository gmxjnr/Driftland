import AppKit

/// Saves a still of the current scene as the desktop picture, so the lock screen (and the
/// login window) show the same landscape. The original wallpaper is remembered and put back
/// when the option is turned off.
final class LockScreenWallpaper {
    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Driftland/Wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private let io = DispatchQueue(label: "driftland.wallpaper", qos: .utility)
    private let originalsKey = "originalWallpapers"
    private var lastKey = ""
    private var pendingKey = ""
    private var pendingSince = Date.distantPast

    /// Called every second; renders only after the scene has been stable for a few seconds.
    func update(screens: [NSScreen], controller: DesktopController, settings: AppSettings) {
        let rectsSig = controller.globalRects.map { "\(Int($0.minX)),\(Int($0.minY))" }.joined(separator: ";")
        let key = [settings.sceneID, String(Int(settings.daylight() * 10)), "\(settings.cloudShadows)",
                   rectsSig, screens.map { "\($0.displayID)" }.joined(separator: ",")].joined(separator: "|")
        guard key != lastKey else { return }
        if key != pendingKey { pendingKey = key; pendingSince = .now; return }
        guard Date.now.timeIntervalSince(pendingSince) > 4 else { return }
        lastKey = key
        render(screens: screens, controller: controller, settings: settings)
    }

    private func render(screens: [NSScreen], controller: DesktopController, settings: AppSettings) {
        rememberOriginals(screens)
        let stamp = Int(Date().timeIntervalSince1970)
        for screen in screens {
            let id = screen.displayID
            let size = screen.frame.size
            let scale = min(screen.backingScaleFactor, 2)
            guard let img = SceneRenderer.renderImage(
                scene: settings.scene,
                pixelSize: CGSize(width: size.width * scale, height: size.height * scale),
                virtualSize: size, rects: controller.localRects(screen: id),
                daylight: settings.daylight(), time: 60, drawIcons: false,
                clouds: settings.cloudShadows, particles: false, life: settings.life) else { continue }
            let url = folder.appendingPathComponent("driftland-\(id)-\(stamp).png")
            io.async { [folder] in
                writePNG(img, to: url)
                DispatchQueue.main.async {
                    guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
                    let opts = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
                    try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: opts)
                    // Remove older snapshots for this display.
                    let old = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                    for f in old where f.lastPathComponent.hasPrefix("driftland-\(id)-") && f != url {
                        try? FileManager.default.removeItem(at: f)
                    }
                }
            }
        }
    }

    private func rememberOriginals(_ screens: [NSScreen]) {
        var saved = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: String] ?? [:]
        for screen in screens {
            let key = "\(screen.displayID)"
            guard saved[key] == nil, let url = NSWorkspace.shared.desktopImageURL(for: screen),
                  !url.path.hasPrefix(folder.path) else { continue }
            saved[key] = url.absoluteString
        }
        UserDefaults.standard.set(saved, forKey: originalsKey)
    }

    func restoreOriginals() {
        let saved = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: String] ?? [:]
        for screen in NSScreen.screens {
            guard let s = saved["\(screen.displayID)"], let url = URL(string: s) else { continue }
            let opts = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: opts)
        }
        UserDefaults.standard.removeObject(forKey: originalsKey)
        lastKey = ""
        pendingKey = ""
    }
}
