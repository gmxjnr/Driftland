import AppKit
import MetalKit

/// MTKView that renders at a chosen scale and lets clicks fall through.
final class SceneView: MTKView {
    /// Pixels per point for the drawable. 0 = follow the screen's backing scale.
    var renderScale: CGFloat = 0 { didSet { updateDrawable() } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); updateDrawable() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); updateDrawable() }

    func updateDrawable() {
        let s = renderScale > 0 ? renderScale : (window?.backingScaleFactor ?? 2)
        drawableSize = CGSize(width: max(1, bounds.width * s), height: max(1, bounds.height * s))
    }
}

struct FrameInputs {
    var scene: SceneDef
    var daylight: Float
    var clouds: Bool
    var particles: Bool
    var life: Bool
    var speed: Float
    var drawIcons: Bool
}

/// One island anchor, animated with springs so islands glide, swell in and melt away.
struct AnimRect {
    var c: SIMD2<Double>, s: SIMD2<Double>          // centre, half size
    var tc: SIMD2<Double>, ts: SIMD2<Double>        // targets
    var vc = SIMD2<Double>.zero, vs = SIMD2<Double>.zero
    var a: Double, va: Double = 0, ta: Double = 1   // presence
    var delay: Double = 0

    init(rect r: CGRect, presence: Double, delay: Double = 0) {
        c = SIMD2(r.midX, r.midY); s = SIMD2(r.width / 2, r.height / 2)
        tc = c; ts = s; a = presence; self.delay = delay
    }
    var rect: CGRect { CGRect(x: c.x - s.x, y: c.y - s.y, width: s.x * 2, height: s.y * 2) }
}

@inline(__always)
private func spring(_ x: inout SIMD2<Double>, _ v: inout SIMD2<Double>, _ t: SIMD2<Double>,
                    _ dt: Double, omega: Double, zeta: Double) {
    v += (-2 * zeta * omega * v - omega * omega * (x - t)) * dt
    x += v * dt
}

@inline(__always)
private func spring(_ x: inout Double, _ v: inout Double, _ t: Double, _ dt: Double, omega: Double, zeta: Double) {
    v += (-2 * zeta * omega * v - omega * omega * (x - t)) * dt
    x += v * dt
}

/// Eases a value toward a target at `rate` per second (exponential).
@inline(__always)
private func approach(_ x: inout Float, _ target: Float, _ dt: Float, rate: Float) -> Bool {
    x += (target - x) * min(1, dt * rate)
    if abs(x - target) < 0.002 { x = target; return false }
    return true
}

final class SceneRenderer: NSObject, MTKViewDelegate {
    static let device: MTLDevice = MTLCreateSystemDefaultDevice()!
    static let queue: MTLCommandQueue = device.makeCommandQueue()!
    static let pipelines: (scene: MTLRenderPipelineState, field: MTLRenderPipelineState) = {
        do {
            let lib = try device.makeLibrary(source: shaderSource, options: nil)
            func make(_ frag: String, _ fmt: MTLPixelFormat) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: "vmain")
                d.fragmentFunction = lib.makeFunction(name: frag)
                d.colorAttachments[0].pixelFormat = fmt
                return try device.makeRenderPipelineState(descriptor: d)
            }
            return (try make("sceneFrag", .bgra8Unorm), try make("fieldFrag", .r16Float))
        } catch {
            fatalError("Driftland: shader compile failed: \(error)")
        }
    }()

    /// Size of one distance-field texel, in points.
    static let fieldCell: CGFloat = 4
    /// Keeps the field uniforms under Metal's 4 KB inline-bytes limit.
    static let maxRects = 200
    static let transitionSeconds = 2.2

    var inputs: () -> FrameInputs
    /// Icon rects in the renderer's (virtual) point space, top-left origin.
    var rects: (CGSize) -> [CGRect]
    /// Live ripples in this view's point space: (x, y, age in seconds, strength).
    var ripples: () -> [SIMD4<Float>] = { [] }
    /// The user's desktop picture, for the "Your Wallpaper" scenes.
    var wallpaper: () -> MTLTexture = { WallpaperSource.shared.texture(display: nil) }
    private var activeRipples: [SIMD4<Float>] = []
    static let maxRipples = 16
    /// If set, the view is treated as a desktop this many points wide (for previews).
    var virtualWidth: CGFloat?
    /// Pause the view once animation has settled (desktop windows).
    var autoPause = false
    weak var view: MTKView?

    private(set) var time = Double.random(in: 0..<500)
    private var speed: Float = 1
    private var day: Float = -1
    private var clouds: Float = -1, parts: Float = -1, life: Float = -1
    private var growthLinear: Float = 0
    private var growthTarget: Float = 1

    private var anim: [AnimRect] = []
    private var lastTargets: [CGRect]?
    private var fieldTex: MTLTexture?
    private var fieldDirty = true

    private var current: SceneDef?
    private var previous: SceneDef?
    private var transition: Double = 1

    private var last = CACurrentMediaTime()

    init(inputs: @escaping () -> FrameInputs, rects: @escaping (CGSize) -> [CGRect]) {
        self.inputs = inputs
        self.rects = rects
        super.init()
    }

    func attach(to view: SceneView, fps: Int) {
        view.device = Self.device
        view.colorPixelFormat = .bgra8Unorm
        view.autoResizeDrawable = false
        view.framebufferOnly = true
        view.preferredFramesPerSecond = fps
        view.delegate = self
        view.updateDrawable()
        self.view = view
    }

    // MARK: control

    func wake() {
        guard let view, view.isPaused else { return }
        last = CACurrentMediaTime()
        view.isPaused = false
    }

    /// Islands sink away (e.g. while locked).
    func clearIslands() { growthTarget = 0; wake() }
    /// Islands sprout back.
    func growIslands(from zero: Bool = false) {
        if zero { growthLinear = 0 }
        growthTarget = 1
        wake()
    }

    // MARK: island animation

    /// Matches new icon positions to existing islands so each one glides to its new spot;
    /// unmatched icons sprout new islands, vanished icons melt away.
    private func retarget(_ targets: [CGRect]) {
        guard targets != lastTargets else { return }
        lastTargets = targets
        let tc = targets.map { SIMD2(Double($0.midX), Double($0.midY)) }
        let live = anim.indices.filter { anim[$0].ta > 0 }

        var pairs: [(Double, Int, Int)] = []
        pairs.reserveCapacity(tc.count * live.count)
        for (ti, t) in tc.enumerated() {
            for ai in live {
                let d = simd_length(anim[ai].tc - t)
                if d < 900 { pairs.append((d, ti, ai)) }
            }
        }
        pairs.sort { $0.0 < $1.0 }
        var usedT = [Bool](repeating: false, count: tc.count)
        var usedA = Set<Int>()
        var relocated: [Int] = []
        for (d, ti, ai) in pairs where !usedT[ti] && !usedA.contains(ai) {
            usedT[ti] = true; usedA.insert(ai)
            if d > Self.hopDistance {
                // A real move: the island sinks where the icon was and rises again at the new spot.
                anim[ai].ta = 0
                relocated.append(ti)
            } else {
                // Small nudges (grid snapping, label size changes) just glide.
                anim[ai].tc = tc[ti]
                anim[ai].ts = SIMD2(Double(targets[ti].width / 2), Double(targets[ti].height / 2))
            }
        }
        for ai in live where !usedA.contains(ai) { anim[ai].ta = 0 }

        for (k, ti) in relocated.enumerated() {
            // Rise once the old island has mostly gone; several moved icons ripple in one by one.
            anim.append(AnimRect(rect: targets[ti], presence: 0, delay: Self.riseDelay + Double(min(k, 12)) * 0.05))
        }

        let fresh = targets.indices.filter { !usedT[$0] }
        // Many islands at once (launch, new Space): let them pop up one after another.
        let stagger = fresh.count > 3
        for ti in fresh {
            anim.append(AnimRect(rect: targets[ti], presence: 0,
                                 delay: stagger ? Double.random(in: 0...0.7) : 0))
        }
    }

    /// Moves further than this (points) sink and re-rise instead of gliding.
    static let hopDistance = 36.0
    /// How long a moved island waits under water before rising at its new spot.
    static let riseDelay = 0.38

    /// Advances all springs. Returns true while anything is still moving.
    private func stepIslands(_ dt: Double) -> Bool {
        guard !anim.isEmpty else { return false }
        let steps = max(1, Int(ceil(dt / (1.0 / 120))))
        let h = dt / Double(steps)
        var moving = false
        for i in anim.indices {
            var r = anim[i]
            for _ in 0..<steps {
                spring(&r.c, &r.vc, r.tc, h, omega: 9, zeta: 0.78)
                spring(&r.s, &r.vs, r.ts, h, omega: 9, zeta: 0.9)
                if r.delay > 0 {
                    r.delay -= h
                } else if r.ta == 0 {
                    spring(&r.a, &r.va, 0, h, omega: 8, zeta: 0.95)   // sink: quick and clean
                } else {
                    spring(&r.a, &r.va, r.ta, h, omega: 7, zeta: 0.5)  // rise: overshoot a little, settle
                }
            }
            let err = simd_length(r.c - r.tc) + simd_length(r.s - r.ts) + abs(r.a - r.ta)
            let vel = simd_length(r.vc) + simd_length(r.vs) + abs(r.va)
            if err > 0.05 || vel > 0.05 || r.delay > 0 {
                moving = true
            } else {
                r.c = r.tc; r.s = r.ts; r.a = r.ta; r.vc = .zero; r.vs = .zero; r.va = 0
            }
            anim[i] = r
        }
        anim.removeAll { $0.ta == 0 && $0.a < 0.02 && abs($0.va) < 0.1 }
        return moving
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { fieldDirty = true }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dtd = min(now - last, 0.1)
        let dt = Float(dtd)
        last = now
        let inp = inputs()
        var busy = false

        // Speed glides to a stop / back up again.
        busy = approach(&speed, inp.speed, dt, rate: 2.0) || busy
        time += Double(dt * speed)

        // Day and night ease like a slow sunset; toggled effects fade in and out.
        if day < 0 { day = inp.daylight; clouds = inp.clouds ? 1 : 0; parts = inp.particles ? 1 : 0; life = inp.life ? 1 : 0 }
        busy = approach(&day, inp.daylight, dt, rate: 0.9) || busy
        busy = approach(&clouds, inp.clouds ? 1 : 0, dt, rate: 2.2) || busy
        busy = approach(&parts, inp.particles ? 1 : 0, dt, rate: 2.2) || busy
        busy = approach(&life, inp.life ? 1 : 0, dt, rate: 2.2) || busy

        if growthLinear < growthTarget { growthLinear = min(growthTarget, growthLinear + dt / 2.2); busy = true }
        if growthLinear > growthTarget { growthLinear = max(growthTarget, growthLinear - dt / 0.8); busy = true }

        // Scene changes dissolve from one to the next.
        if current == nil { current = inp.scene }
        if inp.scene.id != current?.id {
            previous = transition < 0.5 ? previous : current
            current = inp.scene
            transition = 0
        }
        if transition < 1 {
            transition = min(1, transition + dtd / Self.transitionSeconds)
            if transition >= 1 { previous = nil }
            busy = true
        }

        let b = view.bounds.size
        guard b.width > 0, b.height > 0 else { return }
        let vw = virtualWidth ?? b.width
        let vSize = CGSize(width: vw, height: b.height * vw / b.width)

        activeRipples = Array(ripples().prefix(Self.maxRipples))
        if !activeRipples.isEmpty { busy = true }

        retarget(Array(rects(vSize).prefix(Self.maxRects)))
        if stepIslands(dtd) { fieldDirty = true; busy = true }

        guard let drawable = view.currentDrawable,
              let rpd = view.currentRenderPassDescriptor,
              let cb = Self.queue.makeCommandBuffer() else { return }

        encode(cb: cb, target: rpd, pixelSize: view.drawableSize, virtualSize: vSize, drawIcons: inp.drawIcons)
        cb.present(drawable)
        cb.commit()

        if autoPause, !busy, speed == 0, !fieldDirty {
            view.isPaused = true
        }
    }

    // MARK: encoding

    private func ensureField(virtualSize: CGSize) -> MTLTexture {
        let w = max(1, Int(ceil(virtualSize.width / Self.fieldCell)))
        let h = max(1, Int(ceil(virtualSize.height / Self.fieldCell)))
        if let t = fieldTex, t.width == w, t.height == h { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        let t = Self.device.makeTexture(descriptor: d)!
        fieldTex = t
        fieldDirty = true
        return t
    }

    private static func pack(_ scene: SceneDef, into u: inout [SIMD4<Float>], at base: Int) {
        for (i, c) in scene.colors.prefix(8).enumerated() { u[base + i] = SIMD4(c, 1) }
        u[base + 8] = SIMD4(Float(scene.style.rawValue), Float(scene.particle.rawValue), 0, 0)
    }

    func encode(cb: MTLCommandBuffer, target: MTLRenderPassDescriptor, pixelSize: CGSize, virtualSize: CGSize,
                drawIcons: Bool) {
        let field = ensureField(virtualSize: virtualSize)
        if fieldDirty {
            fieldDirty = false
            let fp = MTLRenderPassDescriptor()
            fp.colorAttachments[0].texture = field
            fp.colorAttachments[0].loadAction = .dontCare
            fp.colorAttachments[0].storeAction = .store
            let n = anim.count
            var fu = [SIMD4<Float>](repeating: .zero, count: 1 + n + (n + 3) / 4)
            fu[0] = SIMD4(Float(Self.fieldCell), Float(n), 0, 0)
            for (i, r) in anim.enumerated() {
                fu[1 + i] = SIMD4(Float(r.c.x), Float(r.c.y), Float(r.s.x), Float(r.s.y))
                fu[1 + n + i / 4][i % 4] = Float(r.a)
            }
            if let enc = cb.makeRenderCommandEncoder(descriptor: fp) {
                enc.setRenderPipelineState(Self.pipelines.field)
                enc.setFragmentBytes(fu, length: fu.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
        }

        let cur = current ?? SceneCatalog.all[0]
        let icons = drawIcons ? anim.filter { $0.ta > 0 }.prefix(64).map(\.rect) : []
        var u = [SIMD4<Float>](repeating: .zero, count: 39)
        u[22] = SIMD4(Float(activeRipples.count), 0, 0, 0)
        for (i, r) in activeRipples.enumerated() { u[23 + i] = r }
        u[0] = SIMD4(Float(pixelSize.width), Float(pixelSize.height),
                     Float(pixelSize.width / virtualSize.width), Float(time.truncatingRemainder(dividingBy: 20000)))
        u[1] = SIMD4(smoothstep(0, 1, growthLinear), max(day, 0), Float(icons.count), 0)
        let eased = Float(transition * transition * (3 - 2 * transition))
        u[2] = SIMD4(max(clouds, 0), max(parts, 0), max(life, 0), previous == nil ? 1 : eased)
        let usesWallpaper = cur.style == .glass || previous?.style == .glass
        let wall: MTLTexture? = usesWallpaper ? wallpaper() : nil
        u[3] = SIMD4(drawIcons ? 1 : 0, wall.map { Float($0.width) / Float($0.height) } ?? 1,
                     Float(CGFloat(field.width) * Self.fieldCell), Float(CGFloat(field.height) * Self.fieldCell))
        Self.pack(cur, into: &u, at: 4)
        Self.pack(previous ?? cur, into: &u, at: 13)
        u += icons.map { SIMD4(Float($0.minX), Float($0.minY), Float($0.width), Float($0.height)) }

        target.colorAttachments[0].loadAction = .dontCare
        if let enc = cb.makeRenderCommandEncoder(descriptor: target) {
            enc.setRenderPipelineState(Self.pipelines.scene)
            enc.setFragmentBytes(u, length: u.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
            enc.setFragmentTexture(field, index: 0)
            enc.setFragmentTexture(wall ?? field, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
    }

    // MARK: offscreen

    /// Renders one still frame to a CGImage.
    /// - virtualSize: the desktop size in points the rects live in.
    /// - pixelSize: output size in pixels.
    static func renderImage(scene: SceneDef, pixelSize: CGSize, virtualSize: CGSize, rects: [CGRect],
                            daylight: Float = 1, time: Double = 40, drawIcons: Bool = false,
                            clouds: Bool = true, particles: Bool = true, life: Bool = true) -> CGImage? {
        let inp = FrameInputs(scene: scene, daylight: daylight, clouds: clouds, particles: particles,
                              life: life, speed: 0, drawIcons: drawIcons)
        let r = SceneRenderer(inputs: { inp }, rects: { _ in rects })
        r.anim = rects.prefix(maxRects).map { AnimRect(rect: $0, presence: 1) }
        r.current = scene
        r.time = time
        r.day = daylight
        r.clouds = clouds ? 1 : 0; r.parts = particles ? 1 : 0; r.life = life ? 1 : 0
        r.growthLinear = 1
        let w = Int(pixelSize.width), h = Int(pixelSize.height)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: td), let cb = queue.makeCommandBuffer() else { return nil }
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = tex
        rpd.colorAttachments[0].storeAction = .store
        r.encode(cb: cb, target: rpd, pixelSize: pixelSize, virtualSize: virtualSize, drawIcons: drawIcons)
        cb.commit()
        cb.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return bytes.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)?.makeImage()
        }
    }

    /// Debug: frames from a scene dissolve and from islands sprouting.
    static func renderAnimationFrames(to dir: URL) {
        let size = CGSize(width: 1440, height: 900)
        let rects = SceneCatalog.demoRects
        for (i, prog) in [0.25, 0.5, 0.75].enumerated() {
            let r = SceneRenderer(inputs: { .fallback }, rects: { _ in rects })
            r.anim = rects.map { AnimRect(rect: $0, presence: 1) }
            r.current = SceneCatalog.scene("frost"); r.previous = SceneCatalog.scene("atoll")
            r.transition = prog; r.time = 40; r.day = 1; r.clouds = 1; r.parts = 1; r.life = 1; r.growthLinear = 1
            if let img = r.snapshot(size: size) { writePNG(img, to: dir.appendingPathComponent("dissolve-\(i).png")) }
        }
        // Wildlife & ripples: find moments when a bird flock / the whale are on screen.
        func fract(_ x: Float) -> Float { x - floor(x) }
        func h21(_ x: Float, _ y: Float) -> Float {
            var px = fract(x * 123.34), py = fract(y * 456.21)
            let d = px * (px + 45.32) + py * (py + 45.32)
            px += d; py += d
            return fract(px * py)
        }
        func h22(_ x: Float, _ y: Float) -> SIMD2<Float> { let n = h21(x, y); return SIMD2(n, h21(x + n * 19.19, y + n * 19.19)) }
        let S = SIMD2<Float>(1440, 900)
        func flockCentre(_ f: Float, _ t: Float) -> SIMD2<Float> {
            let h = h22(f, 33)
            let a = h.x * 6.2831
            let span = S + 1800
            let raw = h * span + SIMD2(cos(a), sin(a)) * t * (38 + h.y * 14)
            return raw - span * SIMD2(floor(raw.x / span.x), floor(raw.y / span.y)) - 900
        }
        var birdT: Float = 40
        for t in stride(from: Float(0), to: 2000, by: 0.5) {
            let c = flockCentre(0, t)
            if c.x > 600 && c.x < 900 && c.y > 300 && c.y < 600 { birdT = t; break }
        }
        let shots: [(String, String, Float, Float)] = [("life-birds", "atoll", birdT, 1), ("life-frost", "frost", birdT, 1),
                                                       ("life-city", "neon-city", 30.5, 0), ("life-space", "deep-space", 6 * 7 + 0.4, 0)]
        for (name, id, t, dayV) in shots {
            let r = SceneRenderer(inputs: { .fallback }, rects: { _ in rects })
            r.anim = rects.map { AnimRect(rect: $0, presence: 1) }
            r.current = SceneCatalog.scene(id); r.time = Double(t); r.day = dayV; r.clouds = 1; r.parts = 0; r.life = 1
            r.growthLinear = 1
            r.activeRipples = [SIMD4(700, 450, 0.6, 1), SIMD4(760, 470, 1.2, 0.35), SIMD4(820, 430, 0.3, 0.35)]
            if let img = r.snapshot(size: size) { writePNG(img, to: dir.appendingPathComponent("\(name).png")) }
        }
        print("birds on screen at t=\(birdT)")

        // Move two icons to the middle of the screen and film the sink / rise.
        var moved = rects
        moved[0] = moved[0].offsetBy(dx: 560, dy: 300)
        moved[1] = moved[1].offsetBy(dx: 660, dy: 300)
        let mover = SceneRenderer(inputs: { .fallback }, rects: { _ in rects })
        mover.current = SceneCatalog.scene("atoll"); mover.time = 40; mover.day = 1; mover.clouds = 1
        mover.parts = 0; mover.life = 0; mover.growthLinear = 1
        mover.retarget(rects)
        for r in mover.anim.indices { mover.anim[r].a = 1; mover.anim[r].delay = 0 }
        mover.retarget(moved)
        var clock = 0.0
        for (i, stop) in [0.12, 0.3, 0.5, 0.7, 0.9, 1.6].enumerated() {
            while clock < stop { _ = mover.stepIslands(1.0 / 60); clock += 1.0 / 60 }
            mover.fieldDirty = true
            if let img = mover.snapshot(size: size) { writePNG(img, to: dir.appendingPathComponent("move-\(i).png")) }
        }
        for (i, a) in [0.3, 0.7, 1.1].enumerated() {
            let r = SceneRenderer(inputs: { .fallback }, rects: { _ in rects })
            r.anim = rects.enumerated().map { j, rc in AnimRect(rect: rc, presence: j % 3 == 0 ? a : min(1, a * 1.4)) }
            r.current = SceneCatalog.scene("atoll"); r.time = 40; r.day = 1; r.clouds = 1; r.parts = 0; r.life = 1; r.growthLinear = 1
            if let img = r.snapshot(size: size) { writePNG(img, to: dir.appendingPathComponent("sprout-\(i).png")) }
        }
    }

    private func snapshot(size: CGSize) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
        guard let tex = Self.device.makeTexture(descriptor: td), let cb = Self.queue.makeCommandBuffer() else { return nil }
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = tex; rpd.colorAttachments[0].storeAction = .store
        encode(cb: cb, target: rpd, pixelSize: size, virtualSize: size, drawIcons: true)
        cb.commit(); cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return bytes.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)?.makeImage()
        }
    }

    static func renderPNG(scene: SceneDef, to url: URL, daylight: Float = 1, time: Double = 40) {
        let size = SceneCatalog.demoSize
        guard let img = renderImage(scene: scene, pixelSize: size, virtualSize: size, rects: SceneCatalog.demoRects,
                                    daylight: daylight, time: time, drawIcons: true) else { return }
        writePNG(img, to: url)
    }
}

func writePNG(_ img: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}
