import AppKit
import Metal
import MetalKit
import ImageIO

/// Loads the user's own desktop picture as a mipmapped Metal texture, for the "Your Wallpaper" scenes.
/// The mip chain doubles as a cheap blur for the frosted glass.
final class WallpaperSource {
    static let shared = WallpaperSource()

    private struct Entry { let url: URL?; let texture: MTLTexture }
    private var cache: [CGDirectDisplayID: Entry] = [:]
    private var lastCheck: [CGDirectDisplayID: CFTimeInterval] = [:]
    private lazy var fallback: MTLTexture = makeFallback()

    /// Texture for a display (nil = main screen). Re-checks the wallpaper every few seconds.
    func texture(display: CGDirectDisplayID?) -> MTLTexture {
        guard let screen = display.flatMap({ id in NSScreen.screens.first { $0.displayID == id } }) ?? NSScreen.main
        else { return fallback }
        let id = screen.displayID
        let now = CACurrentMediaTime()
        if let e = cache[id], now - (lastCheck[id] ?? 0) < 3 { return e.texture }
        lastCheck[id] = now

        let url = wallpaperURL(for: screen)
        if let e = cache[id], e.url == url { return e.texture }
        let tex = url.flatMap(load) ?? fallback
        cache[id] = Entry(url: url, texture: tex)
        return tex
    }

    /// The user's real wallpaper, skipping pictures Driftland set itself for the lock screen.
    private func wallpaperURL(for screen: NSScreen) -> URL? {
        let saved = UserDefaults.standard.dictionary(forKey: "originalWallpapers") as? [String: String] ?? [:]
        if let s = saved["\(screen.displayID)"], let url = URL(string: s) { return url }
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              !url.path.contains("/Driftland/Wallpapers/") else { return nil }
        return url
    }

    private func load(_ url: URL) -> MTLTexture? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return Self.texture(from: img)
    }

    /// A calm gradient for when the wallpaper can't be read (e.g. animated Aerial wallpapers).
    private func makeFallback() -> MTLTexture {
        let w = 512, h = 320
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(red: 0.16, green: 0.22, blue: 0.42, alpha: 1),
                      CGColor(red: 0.55, green: 0.35, blue: 0.55, alpha: 1),
                      CGColor(red: 0.95, green: 0.62, blue: 0.45, alpha: 1)] as CFArray
        let g = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.6, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: CGFloat(w), y: 0), options: [])
        return Self.texture(from: ctx.makeImage()!)!
    }

    /// Redraws any image (16-bit, Display P3, HDR…) into plain 8-bit sRGB RGBA and uploads it with a full mip chain.
    static func texture(from img: CGImage) -> MTLTexture? {
        let w = img.width, h = img.height
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let device = SceneRenderer.device
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        if let cb = SceneRenderer.queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        return tex
    }
}
