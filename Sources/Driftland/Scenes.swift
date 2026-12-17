import Foundation
import CoreGraphics

/// Rendering style understood by the shader.
enum SceneStyle: Int { case water = 0, frost = 1, lava = 2, clouds = 3, contour = 4, silk = 5, city = 6, dunes = 7, hex = 8, space = 9, glass = 10 }

/// Weather/particle effect understood by the shader.
enum ParticleKind: Int { case none = 0, snow = 1, embers = 2, fireflies = 3, petals = 4 }

struct SceneDef: Identifiable, Hashable {
    let id: String
    let name: String
    let group: String
    let style: SceneStyle
    let particle: ParticleKind
    /// deep, shallow, foam/glow, shore, land, land detail, particle, life
    let palette: [UInt32]

    var colors: [SIMD3<Float>] { palette.map(rgb) }
}

private func rgb(_ v: UInt32) -> SIMD3<Float> {
    SIMD3(Float((v >> 16) & 0xff) / 255, Float((v >> 8) & 0xff) / 255, Float(v & 0xff) / 255)
}

enum SceneCatalog {
    static let groups = ["Nature", "After Dark", "Minimal", "Your Wallpaper"]

    static let all: [SceneDef] = [
        SceneDef(id: "atoll", name: "Atoll", group: "Nature", style: .water, particle: .none,
                 palette: [0x0B3A63, 0x23A4B5, 0xEAF8F4, 0xE8D7A0, 0x5E9F48, 0x2E6A32, 0xFFFFFF, 0xF5F0E6]),
        SceneDef(id: "frost", name: "Frost Isles", group: "Nature", style: .frost, particle: .snow,
                 palette: [0x14233B, 0x3D6488, 0xDCEAF5, 0xBFD0E0, 0xEEF3F8, 0xB4C5D6, 0xFFFFFF, 0x9A3B2E]),
        SceneDef(id: "ember", name: "Ember Fields", group: "Nature", style: .lava, particle: .embers,
                 palette: [0x1A0703, 0xE2471B, 0xFFB238, 0x3B2C27, 0x2A211F, 0x463630, 0xFFAA44, 0x000000]),
        SceneDef(id: "marsh", name: "Firefly Marsh", group: "Nature", style: .water, particle: .fireflies,
                 palette: [0x0F2A22, 0x2F6150, 0xA8D9BE, 0x7A845A, 0x41703C, 0x254A2B, 0xE6FF8F, 0xD9CBA8]),
        SceneDef(id: "cloudbank", name: "Cloudbank", group: "Nature", style: .clouds, particle: .none,
                 palette: [0x5F9150, 0x86B467, 0xFFFFFF, 0xC3CEE6, 0xF3F6FC, 0xDDE4F2, 0xFFFFFF, 0x000000]),
        SceneDef(id: "blossom", name: "Blossom Bay", group: "Nature", style: .water, particle: .petals,
                 palette: [0x18213D, 0x34507F, 0xF5E3F0, 0xE7C1D8, 0xD58BBE, 0xA9609A, 0xFFC5E2, 0xF7EFE8]),

        SceneDef(id: "autumn", name: "Autumn Lakes", group: "Nature", style: .water, particle: .petals,
                 palette: [0x1C2E3A, 0x3F6670, 0xE6EEE8, 0xC9B48A, 0xC7792F, 0x8E3F1E, 0xF0A04B, 0xF4EDE0]),
        SceneDef(id: "sunset-lagoon", name: "Sunset Lagoon", group: "Nature", style: .water, particle: .none,
                 palette: [0x3A2350, 0xD9776A, 0xFFE3C2, 0xF2C48D, 0x7FA34E, 0x3F6B35, 0xFFFFFF, 0xFFF4E6]),
        SceneDef(id: "glacier", name: "Glacier Bay", group: "Nature", style: .frost, particle: .snow,
                 palette: [0x0E3B4F, 0x3FA3B8, 0xF2FBFF, 0xD6E9F2, 0xFFFFFF, 0xC5DDEA, 0xFFFFFF, 0x2D3A44]),
        SceneDef(id: "oasis", name: "Oasis Dunes", group: "Nature", style: .dunes, particle: .petals,
                 palette: [0xC98E4E, 0xEDC489, 0x2FB3B0, 0xA9773F, 0x5E9A3E, 0x2F5E2A, 0xF3D9A8, 0x000000]),
        SceneDef(id: "lavender", name: "Lavender Fields", group: "Nature", style: .clouds, particle: .petals,
                 palette: [0x7C68B0, 0xA48FD0, 0xFFFFFF, 0xD0C8E8, 0xF7F4FC, 0xE4DDF3, 0xE9DDFF, 0x000000]),
        SceneDef(id: "rainforest", name: "Rainforest River", group: "Nature", style: .water, particle: .fireflies,
                 palette: [0x173C2E, 0x3E7D5A, 0xCBE8D2, 0x6E7445, 0x2D6B2E, 0x123F1C, 0xD8FF7A, 0xC9A36A]),

        SceneDef(id: "neon-city", name: "Neon City", group: "After Dark", style: .city, particle: .none,
                 palette: [0x07090F, 0x1A2233, 0x4FD8FF, 0, 0x0B1020, 0, 0xFFD27A, 0xFF4D5E]),
        SceneDef(id: "golden-city", name: "Golden City", group: "After Dark", style: .city, particle: .none,
                 palette: [0x0F0B08, 0x2E241B, 0xFFB65C, 0, 0x16110C, 0, 0xFFC873, 0xFF6040]),
        SceneDef(id: "deep-space", name: "Deep Space", group: "After Dark", style: .space, particle: .none,
                 palette: [0x03040B, 0x23307A, 0x7FD1FF, 0, 0x5A5560, 0x2A2730, 0xFFFFFF, 0]),
        SceneDef(id: "nebula", name: "Nebula", group: "After Dark", style: .space, particle: .none,
                 palette: [0x07030F, 0x7A2A86, 0xFF8AD8, 0, 0x5E4A63, 0x2B2030, 0xFFF0FA, 0]),
        SceneDef(id: "biolume", name: "Glowing Bay", group: "After Dark", style: .water, particle: .fireflies,
                 palette: [0x020B1A, 0x06324A, 0x4CF2FF, 0x1B3A44, 0x123A35, 0x0A2420, 0x6EF8FF, 0x9AE8FF]),
        SceneDef(id: "volcano-night", name: "Volcano Night", group: "After Dark", style: .lava, particle: .embers,
                 palette: [0x0A0302, 0xB3200E, 0xFF6A2B, 0x1E1614, 0x151010, 0x2A1F1C, 0xFF7B3A, 0]),

        SceneDef(id: "gold-contours", name: "Gold Contours", group: "Minimal", style: .contour, particle: .none,
                 palette: [0x1E1A0C, 0x3A3115, 0xD8B44A, 0, 0x2A2410, 0, 0, 0]),
        SceneDef(id: "neon-contours", name: "Neon Contours", group: "Minimal", style: .contour, particle: .none,
                 palette: [0x1A0410, 0x3A0A22, 0xFF3D7F, 0, 0x22060F, 0, 0, 0]),
        SceneDef(id: "silk", name: "Silk", group: "Minimal", style: .silk, particle: .none,
                 palette: [0x241046, 0x6A2E8F, 0xE58BD8, 0, 0x1A0C33, 0, 0, 0]),
        SceneDef(id: "deep-arcs", name: "Deep Arcs", group: "Minimal", style: .silk, particle: .none,
                 palette: [0x0A1A3F, 0x2457A8, 0x8EC5FF, 0, 0x081430, 0, 0, 0]),
        SceneDef(id: "ocean-contours", name: "Ocean Contours", group: "Minimal", style: .contour, particle: .none,
                 palette: [0x061A2B, 0x0D3550, 0x5CC8F2, 0, 0x08223A, 0, 0, 0]),
        SceneDef(id: "moss-contours", name: "Moss Contours", group: "Minimal", style: .contour, particle: .none,
                 palette: [0x101A10, 0x22351F, 0x9FD47A, 0, 0x162414, 0, 0, 0]),
        SceneDef(id: "sunset-silk", name: "Sunset Silk", group: "Minimal", style: .silk, particle: .none,
                 palette: [0x3B1030, 0xE0664A, 0xFFD08A, 0, 0x2A0B24, 0, 0, 0]),
        SceneDef(id: "mint-silk", name: "Mint Silk", group: "Minimal", style: .silk, particle: .none,
                 palette: [0x0B2B2A, 0x2E9E8A, 0xB8FFE6, 0, 0x08201F, 0, 0, 0]),
        SceneDef(id: "hex-glow", name: "Hex Glow", group: "Minimal", style: .hex, particle: .none,
                 palette: [0x070B16, 0x1C3A7A, 0x5AA8FF, 0, 0x0A1224, 0, 0, 0]),
        SceneDef(id: "amber-hex", name: "Amber Hex", group: "Minimal", style: .hex, particle: .none,
                 palette: [0x120A04, 0x6A3A0E, 0xFFAE3C, 0, 0x1A0F06, 0, 0, 0]),

        // Your own desktop picture, with glass islands behind the icons.
        // land detail = (tint amount, dim outside, blur level / 10)
        SceneDef(id: "wall-frost", name: "Frosted Glass", group: "Your Wallpaper", style: .glass, particle: .none,
                 palette: [0, 0, 0xFFFFFF, 0x000000, 0xF4F7FB, 0x4D0058, 0, 0]),
        SceneDef(id: "wall-smoke", name: "Smoked Glass", group: "Your Wallpaper", style: .glass, particle: .none,
                 palette: [0, 0, 0xB8C4D6, 0x000000, 0x0C1016, 0x730058, 0, 0]),
        SceneDef(id: "wall-aqua", name: "Sea Glass", group: "Your Wallpaper", style: .glass, particle: .none,
                 palette: [0, 0, 0xCFFFF6, 0x00141A, 0x7FE0D8, 0x4D0050, 0, 0]),
        SceneDef(id: "wall-spotlight", name: "Spotlight", group: "Your Wallpaper", style: .glass, particle: .none,
                 palette: [0, 0, 0xFFFFFF, 0x000000, 0xFFFFFF, 0x08700A, 0, 0]),
    ]

    static func scene(_ id: String) -> SceneDef { all.first { $0.id == id } ?? all[0] }

    static func next(after id: String) -> SceneDef {
        let i = all.firstIndex { $0.id == id } ?? 0
        return all[(i + 1) % all.count]
    }

    /// A fake desktop (1440 × 900 points) used for previews: a big block of icons
    /// on the left and a small column on the right, like a typical Mac desktop.
    static let demoSize = CGSize(width: 1440, height: 900)
    static let demoRects: [CGRect] = {
        var r: [CGRect] = []
        let w: CGFloat = 92, h: CGFloat = 104
        for col in 0..<4 {
            let rows = col == 3 ? 4 : 7
            for row in 0..<rows {
                r.append(CGRect(x: 24 + CGFloat(col) * w, y: 40 + CGFloat(row) * h, width: w - 8, height: h - 8))
            }
        }
        for col in 0..<2 {
            for row in 2..<(col == 0 ? 7 : 6) {
                r.append(CGRect(x: 1440 - 24 - CGFloat(2 - col) * w, y: 40 + CGFloat(row) * h, width: w - 8, height: h - 8))
            }
        }
        return r
    }()
}
