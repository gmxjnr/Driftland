import AppKit

/// Draws the app icon with the real scene renderer: a little atoll with desktop icons on it,
/// framed in the standard macOS squircle.
enum AppIconArt {
    static func superellipse(in r: CGRect, n: CGFloat = 5) -> CGPath {
        let path = CGMutablePath()
        let a = r.width / 2, b = r.height / 2, c = CGPoint(x: r.midX, y: r.midY)
        for i in 0...360 {
            let t = CGFloat(i) * .pi / 180
            let ct = cos(t), st = sin(t)
            let x = c.x + a * (ct >= 0 ? 1 : -1) * pow(abs(ct), 2 / n)
            let y = c.y + b * (st >= 0 ? 1 : -1) * pow(abs(st), 2 / n)
            i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
        }
        path.closeSubpath()
        return path
    }

    static func make(size: Int = 1024) -> CGImage? {
        let S = CGFloat(size)
        let inset = S * 100 / 1024
        let tile = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)

        // A small cluster of "icons" in the middle of a square virtual desktop.
        let v: CGFloat = 520
        var rects: [CGRect] = []
        let w: CGFloat = 78, h: CGFloat = 88
        let cols = 3, rows = 2
        let ox = (v - CGFloat(cols) * w) / 2 - 10, oy = (v - CGFloat(rows) * h) / 2 - 20
        for c in 0..<cols { for r in 0..<rows { rects.append(CGRect(x: ox + CGFloat(c) * w, y: oy + CGFloat(r) * h, width: w - 6, height: h - 6)) } }
        rects.append(CGRect(x: ox + 3 * w, y: oy + h, width: w - 6, height: h - 6))

        guard let scene = SceneRenderer.renderImage(scene: SceneCatalog.scene("atoll"),
                                                    pixelSize: tile.size, virtualSize: CGSize(width: v, height: v),
                                                    rects: rects, time: 23, drawIcons: true,
                                                    clouds: false, particles: false, life: false) else { return nil }

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let shape = superellipse(in: tile)

        // Drop shadow
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -S * 0.012), blur: S * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(shape); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
        ctx.restoreGState()

        // Scene
        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        ctx.draw(scene, in: tile)
        // Soft top light
        let gloss = CGGradient(colorsSpace: cs, colors: [NSColor.white.withAlphaComponent(0.22).cgColor,
                                                         NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                               locations: [0, 1])!
        ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.midY), options: [])
        ctx.restoreGState()

        // Hairline edge
        ctx.addPath(shape)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(S * 0.004)
        ctx.strokePath()
        return ctx.makeImage()
    }
}
