import SwiftUI
import MetalKit

enum Pane: String, Hashable, CaseIterable, Identifiable {
    case general, scenes, atmosphere, life, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .scenes: "Scenes"
        case .atmosphere: "Atmosphere"
        case .life: "Life & Motion"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .scenes: "mountain.2.fill"
        case .atmosphere: "sun.max.fill"
        case .life: "leaf.fill"
        case .about: "info"
        }
    }
    var tint: Color {
        switch self {
        case .general: .gray
        case .scenes: .teal
        case .atmosphere: .orange
        case .life: .green
        case .about: .gray
        }
    }
}

struct SettingsRoot: View {
    @State private var pane: Pane? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                link(.general)
                Section("Scenery") {
                    link(.scenes)
                    link(.atmosphere)
                    link(.life)
                }
                Section("Driftland") {
                    link(.about)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ZStack {
                Group {
                    switch pane ?? .general {
                    case .general: GeneralPane()
                    case .scenes: ScenesPane()
                    case .atmosphere: AtmospherePane()
                    case .life: LifePane()
                    case .about: AboutPane()
                    }
                }
                .id(pane)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                        removal: .opacity))
            }
            .animation(.smooth(duration: 0.28), value: pane)
            .navigationTitle((pane ?? .general).title)
        }
    }

    private func link(_ p: Pane) -> some View {
        NavigationLink(value: p) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(p.tint.gradient)
                    .frame(width: 24, height: 24)
                    .overlay(Image(systemName: p.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
                Text(p.title)
            }
            .padding(.vertical, 2)
        }
    }
}

/// Section header with a tinted SF Symbol, like System Settings.
struct SectionTitle: View {
    let title: String
    let symbol: String
    var body: some View {
        Label {
            Text(title).font(.headline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.teal)
        }
    }
}

// MARK: General

struct GeneralPane: View {
    @Bindable private var s = AppSettings.shared
    private var runtime = Runtime.shared

    var body: some View {
        Form {
            if runtime.tracking != .starting, !isFollowing {
                Section {
                    HStack(spacing: 14) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("One step left").font(.headline)
                            Text("Let Driftland ask Finder where your icons are, and islands will grow around them.")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }
            Section {
                Toggle("Open at login", isOn: $s.openAtLogin)
                Toggle("Show on all displays", isOn: $s.showOnAllDisplays)
                Toggle(isOn: $s.growAfterUnlock) {
                    Text("Grow islands after unlocking")
                    Text("On: the islands clear away while your Mac is locked and grow back around your icons when you unlock.")
                }
                Toggle(isOn: $s.showOnLockScreen) {
                    Text("Show on lock screen")
                    Text("Saves a picture of your scene as your wallpaper so it greets you at login. Your current wallpaper comes back when you turn this off.")
                }
                Toggle("Pause in Low Power Mode", isOn: $s.pauseInLowPower)
                Toggle(isOn: $s.showMenuBarIcon) {
                    Text("Show in menu bar")
                    Text("When hidden, open Driftland again from Raycast, Spotlight or the Applications folder.")
                }
            } header: {
                SectionTitle(title: "Desktop", symbol: "menubar.dock.rectangle")
            }

            Section {
                Picker("Quality", selection: $s.smoothness) {
                    ForEach(Smoothness.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            } header: {
                SectionTitle(title: "Performance", symbol: "gauge.with.dots.needle.33percent")
            } footer: {
                Text(qualityFooter).font(.callout).foregroundStyle(.secondary)
            }

            Section {
                Picker("Go idle when", selection: $s.idleMode) {
                    ForEach(IdleMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                Picker("Change scene", selection: $s.rotation) {
                    ForEach(SceneRotation.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            } header: {
                SectionTitle(title: "Rest", symbol: "moon.zzz")
            } footer: {
                Text("Idle scenes glide to a stop and wake up when you return to the desktop. Fully hidden scenes always stop.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(statusColor).frame(width: 8, height: 8).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle)
                        Text(statusDetail).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Refresh") { DesktopController.shared.refreshIcons() }
                }
                if runtime.tracking == .denied {
                    Button("Open Automation Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                }
                Toggle(isOn: $s.widgetIslands) {
                    Text("Islands under widgets")
                    Text("Desktop widgets get their own islands, just like icons.")
                }
                .onChange(of: s.widgetIslands) { DesktopController.shared.refreshIcons() }
                if runtime.stacksNeedAccess {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "square.stack.3d.up").foregroundStyle(.orange).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Stacks are on")
                            Text("Finder only shares where Stacks sit through Accessibility. Allow Driftland in Privacy & Security › Accessibility so islands follow your Stacks.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Allow…") {
                            FinderStacks.requestAccess()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                SectionTitle(title: "Icon tracking", symbol: "viewfinder")
            }
        }
        .formStyle(.grouped)
        .animation(.smooth(duration: 0.35), value: runtime.tracking)
        .animation(.smooth(duration: 0.35), value: runtime.stacksNeedAccess)
    }

    private var qualityFooter: String {
        switch s.smoothness {
        case .batterySaver: "15 frames per second at reduced resolution. Lightest on your battery."
        case .balanced: "30 frames per second. A good fit for most Macs."
        case .smooth: "60 frames per second at higher resolution. Uses more power."
        }
    }

    private var statusColor: Color {
        switch runtime.tracking {
        case .following: .green
        case .starting: .yellow
        case .denied, .failed: .red
        }
    }
    private var isFollowing: Bool {
        if case .following = runtime.tracking { return true }
        return false
    }

    private var statusTitle: String {
        switch runtime.tracking {
        case .starting: "Looking for your icons…"
        case .following(let n): "Following \(n) item\(n == 1 ? "" : "s") on your desktop"
        case .denied: "Driftland isn't allowed to ask Finder"
        case .failed: "Couldn't read icon positions"
        }
    }
    private var statusDetail: String {
        switch runtime.tracking {
        case .denied: "Allow Driftland to control Finder in Privacy & Security › Automation."
        case .failed(let msg): msg
        default: "Reads where icons sit, never names or contents. Nothing leaves your Mac."
        }
    }
}

// MARK: Scenes

struct ScenesPane: View {
    @Bindable private var s = AppSettings.shared
    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 18)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(SceneCatalog.groups, id: \.self) { group in
                    Text(group).font(.title2.weight(.semibold)).padding(.top, 8)
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(SceneCatalog.all.filter { $0.group == group }) { scene in
                            Button {
                                withAnimation(.spring(duration: 0.35, bounce: 0.3)) { s.sceneID = scene.id }
                            } label: {
                                SceneCard(scene: scene, selected: s.sceneID == scene.id)
                            }
                            .buttonStyle(CardButtonStyle())
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

struct SceneCard: View {
    let scene: SceneDef
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScenePreview(sceneID: scene.id)
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.white.opacity(hovering ? 0.25 : 0.08),
                                      lineWidth: selected ? 3 : 1)
                )
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .shadow(color: .black.opacity(0.3), radius: 3)
                            .padding(8)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                // A SwiftUI layer above the Metal view so every click lands on the button.
                .overlay(Color.white.opacity(0.001))
                .shadow(color: .black.opacity(hovering ? 0.4 : 0.22), radius: hovering ? 12 : 4, y: hovering ? 6 : 2)
                .scaleEffect(hovering ? 1.03 : 1)
            Text(scene.name)
                .font(.headline)
                .foregroundStyle(selected ? Color.accentColor : .primary)
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.spring(duration: 0.3, bounce: 0.25)) { hovering = h } }
        .animation(.spring(duration: 0.35, bounce: 0.3), value: selected)
    }
}

/// Presses the card down a little while the mouse is held.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.45), value: configuration.isPressed)
    }
}

/// Live, miniature render of a scene on a fake desktop.
struct ScenePreview: NSViewRepresentable {
    let sceneID: String

    func makeCoordinator() -> SceneRenderer {
        let id = sceneID
        let r = SceneRenderer(inputs: {
            let s = AppSettings.shared
            return FrameInputs(scene: SceneCatalog.scene(id), daylight: s.daylight(), clouds: s.cloudShadows,
                               particles: s.particles, life: s.life, speed: s.baseSpeed, drawIcons: true)
        }, rects: { _ in SceneCatalog.demoRects })
        r.virtualWidth = SceneCatalog.demoSize.width
        return r
    }

    func makeNSView(context: Context) -> SceneView {
        let v = SceneView(frame: .zero)
        context.coordinator.attach(to: v, fps: 24)
        return v
    }

    func updateNSView(_ nsView: SceneView, context: Context) {}
}

// MARK: Atmosphere

struct AtmospherePane: View {
    @Bindable private var s = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Picker("Lighting", selection: $s.lighting) {
                    ForEach(LightingMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                Toggle(isOn: $s.darkWithDarkMode) {
                    Text("Go dark with Dark Mode")
                    Text("Shows the night version whenever macOS is in Dark Mode, whatever the time.")
                }
            } header: {
                SectionTitle(title: "Light", symbol: "sun.max")
            }
            Section {
                Toggle(isOn: $s.cloudShadows) {
                    Text("Drifting cloud shadows")
                    Text("Soft shadows that slide across the landscape.")
                }
                Toggle(isOn: $s.particles) {
                    Text("Weather and particles")
                    Text("Snow, petals, embers and fireflies, depending on the scene.")
                }
            } header: {
                SectionTitle(title: "Sky", symbol: "cloud.sun")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Life & Motion

struct LifePane: View {
    @Bindable private var s = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Picker("Motion", selection: $s.motion) {
                    ForEach(MotionMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                Toggle(isOn: $s.life) {
                    Text("Wildlife and traffic")
                    Text("Boats, gulls, fish, whales, planes and shooting stars, depending on the scene.")
                }
                Toggle(isOn: $s.cursorRipples) {
                    Text("Ripples under the cursor")
                    Text("The water ripples as your pointer passes over the desktop, and splashes when you click it.")
                }
                Toggle("Pause animation", isOn: $s.pauseAnimation)
            } header: {
                SectionTitle(title: "Animation", symbol: "wind")
            } footer: {
                Text("Calm slows everything down. Still keeps the scene but stops the movement.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: About

struct AboutPane: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 96, height: 96)
                    Text("Driftland").font(.title.weight(.semibold))
                    Text("Version \(updater.version)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    Text("Your icons become islands. Move an icon and the land follows it.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            if updater.isAvailable {
                Section {
                    Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                    HStack {
                        Text("Updates are downloaded from the Driftland releases page and checked against its signature before installing.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Check Now") { updater.checkForUpdates() }
                            .disabled(!updater.canCheck)
                    }
                } header: {
                    SectionTitle(title: "Updates", symbol: "arrow.down.circle")
                }
            }
            Section {
                LabeledContent("Next scene") { Text("⌘N in the menu bar menu").foregroundStyle(.secondary) }
                LabeledContent("Pause / resume") { Text("⌘P in the menu bar menu").foregroundStyle(.secondary) }
                LabeledContent("Open this window") { Text("Open Driftland from Raycast or Spotlight").foregroundStyle(.secondary) }
            } header: {
                SectionTitle(title: "Tips", symbol: "lightbulb")
            }
            Section {
                ForEach(URLCommands.list, id: \.0) { url, label in
                    LabeledContent(label) {
                        Text(url).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("Use these in Raycast Script Commands, Shortcuts (Open URL) or Terminal with `open -g`.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show Raycast Scripts") {
                        if let dir = Bundle.main.url(forResource: "Raycast", withExtension: nil) {
                            NSWorkspace.shared.activateFileViewerSelecting([dir])
                        }
                    }
                }
            } header: {
                SectionTitle(title: "Control from Raycast & Shortcuts", symbol: "command")
            }
            Section {
                HStack {
                    Button("Show Wallpaper Folder") {
                        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        NSWorkspace.shared.open(base.appendingPathComponent("Driftland"))
                    }
                    Spacer()
                    Button("Quit Driftland") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
