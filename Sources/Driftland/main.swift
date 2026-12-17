import Foundation
import ApplicationServices

// `Driftland --render <dir>` writes a PNG of every scene and exits (handy for checking the shader).
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
    let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for scene in SceneCatalog.all {
        SceneRenderer.renderPNG(scene: scene, to: dir.appendingPathComponent("\(scene.id).png"))
    }
    SceneRenderer.renderPNG(scene: SceneCatalog.all[0], to: dir.appendingPathComponent("atoll-night.png"), daylight: 0)
    SceneRenderer.renderAnimationFrames(to: dir)
    print("Rendered \(SceneCatalog.all.count + 1) images to \(dir.path)")
    exit(0)
}

// `Driftland --icon <file.png>` writes the 1024 px app icon.
if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
    guard let img = AppIconArt.make() else { print("icon render failed"); exit(1) }
    writePNG(img, to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

// `Driftland --probe` prints what the desktop trackers see (widgets, Stacks).
if args.contains("--probe") {
    print("widgets:", DesktopWidgets.rects().map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" })
    print("stacks on:", FinderStacks.enabled(), " accessibility:", AXIsProcessTrusted())
    exit(0)
}

DriftlandApp.main()
