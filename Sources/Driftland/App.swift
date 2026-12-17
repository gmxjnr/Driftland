import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) var shared: AppDelegate!
    private var settingsWindow: NSWindow?

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    private var handledURL = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Handle driftland:// links ourselves (Raycast, Shortcuts, Terminal).
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURLEvent(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DesktopController.shared.start()
        _ = Updater.shared   // starts Sparkle's scheduled checks in release builds
        // Launched by the user (Finder, Raycast, Spotlight): show the window.
        // Launched at login or by a driftland:// command: stay quietly in the background.
        guard !launchedAsLoginItem else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.handledURL else { return }
            self.showSettings()
        }
    }

    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: s) else { return }
        handledURL = true
        URLCommands.run(url)
    }

    /// Opening the app again while it runs (Raycast, Dock, Finder) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication &&
            event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Driftland"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.minSize = CGSize(width: 780, height: 540)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setFrameAutosaveName("DriftlandSettings")
            if !w.setFrameUsingName("DriftlandSettings") { w.center() }
            settingsWindow = w
        }
        guard let w = settingsWindow else { return }
        // Fresh content each time: closed windows hold no live previews.
        if w.contentViewController == nil {
            w.contentViewController = NSHostingController(rootView: SettingsRoot())
        }
        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Drop the SwiftUI tree so the scene previews stop rendering, and leave the Dock.
        settingsWindow?.contentViewController = nil
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }
}

struct DriftlandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Bindable private var s = AppSettings.shared

    var body: some Scene {
        MenuBarExtra("Driftland", systemImage: "mountain.2.fill", isInserted: $s.showMenuBarIcon) {
            MenuContent()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { AppDelegate.shared.showSettings() }.keyboardShortcut(",")
            }
        }
    }
}

struct MenuContent: View {
    @Bindable private var s = AppSettings.shared

    var body: some View {
        Button("Open Driftland…") { AppDelegate.shared.showSettings() }
            .keyboardShortcut(",")
        Divider()
        Picker("Scene", selection: $s.sceneID) {
            ForEach(SceneCatalog.groups, id: \.self) { group in
                Section(group) {
                    ForEach(SceneCatalog.all.filter { $0.group == group }) { Text($0.name).tag($0.id) }
                }
            }
        }
        Button("Next Scene") { s.sceneID = SceneCatalog.next(after: s.sceneID).id }
            .keyboardShortcut("n")
        Toggle("Pause Animation", isOn: $s.pauseAnimation)
            .keyboardShortcut("p")
        Button("Refresh Icons") { DesktopController.shared.refreshIcons() }
            .keyboardShortcut("r")
        if Updater.shared.isAvailable {
            Button("Check for Updates…") { Updater.shared.checkForUpdates() }
                .disabled(!Updater.shared.canCheck)
        }
        Divider()
        Button("Quit Driftland") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
