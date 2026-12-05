import Foundation

// Effects (1.4, EFF in docs/1.4-backlog.md): one video effect per clip, made from the clip's own picture.
// Not stackable (Krystof 2026-11-27: "it's gonna be unstable"): adding one replaces the one before. Each effect
// remembers the settings last used (app-wide) and starts with them next time; Reset goes back to the factory ones.
// Not the Adjust "effects" (`Effects` in Look.swift: color and film), those stay where they are.

enum FXKind: String, Codable, CaseIterable, Identifiable {
    case cameraShake, mosaic, vhs, dadcam

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cameraShake: return "Camera Shake"
        case .mosaic: return "Mosaic Blur"
        case .vhs: return "VHS Overlay"
        case .dadcam: return "Dadcam"
        }
    }

    var icon: String {
        switch self {
        case .cameraShake: return "iphone.gen3.radiowaves.left.and.right"
        case .mosaic: return "square.grid.3x3.fill"
        case .vhs: return "tv"
        case .dadcam: return "video"
        }
    }
}

enum ShakeStyle: String, Codable, CaseIterable {
    case handheld, impact, earthquake

    var title: String {
        switch self {
        case .handheld: return "Handheld"
        case .impact: return "Impact"
        case .earthquake: return "Earthquake"
        }
    }
}

/// EFF-02: the picture shakes like a handheld camera, a hit or an earthquake.
struct CameraShakeFX: Codable, Hashable {
    var style = ShakeStyle.handheld
    var intensity = 0.4      // 0...1 how far it moves
    var frequency = 0.5      // 0...1 how fast
    var rotation = 0.3       // 0...1 how much it tilts
    var shutter = 180.0      // motion blur, shutter angle in degrees (0 = none, 180 = a normal camera)
    var seed = 1             // another seed, another shake
    var autoZoom = true      // zooms in just enough that the edges never show

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = CameraShakeFX()
        style = (try? c.decodeIfPresent(ShakeStyle.self, forKey: .style)) ?? base.style
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        frequency = (try? c.decodeIfPresent(Double.self, forKey: .frequency)) ?? base.frequency
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? base.rotation
        shutter = (try? c.decodeIfPresent(Double.self, forKey: .shutter)) ?? base.shutter
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
        autoZoom = (try? c.decodeIfPresent(Bool.self, forKey: .autoZoom)) ?? base.autoZoom
    }
}

/// EFF-04: the picture in big squares (a censor blur).
struct MosaicFX: Codable, Hashable {
    var blockSize = 0.3      // 0...1 small to big squares

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        blockSize = (try? c.decodeIfPresent(Double.self, forKey: .blockSize)) ?? MosaicFX().blockSize
    }
}

/// What the VHS overlay writes on the screen, like a VCR or a camcorder.
enum VHSText: String, Codable, CaseIterable {
    case off, play, rec

    var title: String {
        switch self {
        case .off: return "Off"
        case .play: return "PLAY"
        case .rec: return "REC"
        }
    }
}

/// EFF-03: the picture as if played from an old VHS tape: scanlines, tape noise, the rolling tracking band,
/// a shaky picture, colors bleeding sideways, and the VCR's screen text.
struct VHSFX: Codable, Hashable {
    var intensity = 0.7      // 0...1 the whole look
    var scanlines = 0.5      // 0...1 dark lines across
    var noise = 0.4          // 0...1 tape static
    var tracking = true      // the noisy band near the bottom
    var trackingAmount = 0.5 // 0...1 how big and wild it is
    var jitter = 0.4         // 0...1 the picture wobbles and tears sideways
    var bleed = 0.5          // 0...1 colors smear past their edges
    var text = VHSText.play  // PLAY / REC in the corner
    var date = true          // a date stamp in the corner

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = VHSFX()
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        scanlines = (try? c.decodeIfPresent(Double.self, forKey: .scanlines)) ?? base.scanlines
        noise = (try? c.decodeIfPresent(Double.self, forKey: .noise)) ?? base.noise
        tracking = (try? c.decodeIfPresent(Bool.self, forKey: .tracking)) ?? base.tracking
        trackingAmount = (try? c.decodeIfPresent(Double.self, forKey: .trackingAmount)) ?? base.trackingAmount
        jitter = (try? c.decodeIfPresent(Double.self, forKey: .jitter)) ?? base.jitter
        bleed = (try? c.decodeIfPresent(Double.self, forKey: .bleed)) ?? base.bleed
        text = (try? c.decodeIfPresent(VHSText.self, forKey: .text)) ?? base.text
        date = (try? c.decodeIfPresent(Bool.self, forKey: .date)) ?? base.date
    }
}

/// The effect on a clip. Only `kind` plays; the settings of the other kinds are not kept.
struct ClipFX: Codable, Hashable {
    var kind: FXKind
    var shake: CameraShakeFX?
    var mosaic: MosaicFX?
    var vhs: VHSFX?
    var dadcam: DadcamFX?

    /// A new effect with the settings last used for it (or the factory ones).
    static func remembered(_ kind: FXKind) -> ClipFX {
        var fx = ClipFX(kind: kind)
        switch kind {
        case .cameraShake: fx.shake = FXMemory.load(CameraShakeFX.self, kind) ?? CameraShakeFX()
        case .mosaic: fx.mosaic = FXMemory.load(MosaicFX.self, kind) ?? MosaicFX()
        case .vhs: fx.vhs = FXMemory.load(VHSFX.self, kind) ?? VHSFX()
        case .dadcam: fx.dadcam = FXMemory.load(DadcamFX.self, kind) ?? DadcamFX()
        }
        return fx
    }

    /// The same effect with its factory settings.
    static func factory(_ kind: FXKind) -> ClipFX {
        switch kind {
        case .cameraShake: return ClipFX(kind: kind, shake: CameraShakeFX())
        case .mosaic: return ClipFX(kind: kind, mosaic: MosaicFX())
        case .vhs: return ClipFX(kind: kind, vhs: VHSFX())
        case .dadcam: return ClipFX(kind: kind, dadcam: DadcamFX())
        }
    }

    /// Settings that are always there (an old or broken save falls back to the factory ones).
    var shakeSettings: CameraShakeFX { shake ?? CameraShakeFX() }
    var mosaicSettings: MosaicFX { mosaic ?? MosaicFX() }
    var vhsSettings: VHSFX { vhs ?? VHSFX() }
    var dadcamSettings: DadcamFX { dadcam ?? DadcamFX() }

    /// Remembered as the settings to start with next time.
    func remember() {
        switch kind {
        case .cameraShake: FXMemory.save(shakeSettings, kind)
        case .mosaic: FXMemory.save(mosaicSettings, kind)
        case .vhs: FXMemory.save(vhsSettings, kind)
        case .dadcam: FXMemory.save(dadcamSettings, kind)
        }
    }
}

/// The settings each effect was last used with (app-wide, kept across restarts).
enum FXMemory {
    private static func key(_ kind: FXKind) -> String { "fxLast." + kind.rawValue }

    static func load<T: Decodable>(_ type: T.Type, _ kind: FXKind) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key(kind)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func save<T: Encodable>(_ value: T, _ kind: FXKind) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key(kind)) }
    }
}

// MARK: Camera shake motion (pure)

enum ShakeMotion {
    /// The shake at `t` seconds into the clip: offset (canvas fractions) and turn (radians).
    static func offset(_ s: CameraShakeFX, at t: Double) -> (x: Double, y: Double, rotation: Double) {
        let amp = max(0, min(1, s.intensity))
        guard amp > 0.0001 else { return (0, 0, 0) }
        let f = max(0, min(1, s.frequency))
        var x = 0.0, y = 0.0, r = 0.0
        switch s.style {
        case .handheld:
            // slow, smooth drift with a little jitter: a camera held in the hand
            let hz = 0.6 + f * 3.4
            x = noise(t * hz, s.seed, 0) * 0.025
            y = noise(t * hz, s.seed, 1) * 0.025
            r = noise(t * hz * 0.8, s.seed, 2)
        case .impact:
            // hits that ring out quickly: a fast shake that dies away, again and again
            let every = 1.6 - f * 1.2                      // seconds between hits
            let since = t.truncatingRemainder(dividingBy: every)
            let decay = exp(-since * 9)
            let hz = 12 + f * 14
            x = sin(2 * .pi * hz * since + phase(s.seed, 3)) * 0.05 * decay
            y = sin(2 * .pi * hz * 1.13 * since + phase(s.seed, 4)) * 0.05 * decay
            r = sin(2 * .pi * hz * 0.9 * since + phase(s.seed, 5)) * decay
        case .earthquake:
            // fast rumble that never settles
            let hz = 5 + f * 9
            x = noise(t * hz, s.seed, 6) * 0.03
            y = noise(t * hz, s.seed, 7) * 0.04
            r = noise(t * hz * 0.7, s.seed, 8)
        }
        let maxTurn = 2.5 * Double.pi / 180 * max(0, min(1, s.rotation))
        return (x * amp, y * amp, r * maxTurn * amp)
    }

    /// How much bigger the picture is drawn so its edges never show while it shakes.
    static func zoom(_ s: CameraShakeFX, aspect: Double) -> Double {
        guard s.autoZoom else { return 1 }
        let amp = max(0, min(1, s.intensity))
        let peak: Double
        switch s.style {
        case .handheld: peak = 0.025 * 1.6
        case .impact: peak = 0.05
        case .earthquake: peak = 0.04 * 1.6
        }
        let turn = 2.5 * Double.pi / 180 * max(0, min(1, s.rotation)) * amp
        // a turned frame needs to be bigger to cover the corners (both sides of the canvas)
        let a = max(aspect, 1 / max(aspect, 0.01))
        let turnCover = cos(turn) + a * sin(turn)
        return (1 + 2 * peak * amp) * turnCover
    }

    /// Smooth noise in -1...1 (a few sines with fixed odd ratios and the seed's phases): no repeats you can see.
    private static func noise(_ u: Double, _ seed: Int, _ channel: Int) -> Double {
        let a = sin(u * 1.0 + phase(seed, channel * 3))
        let b = sin(u * 2.31 + phase(seed, channel * 3 + 1)) * 0.5
        let c = sin(u * 5.17 + phase(seed, channel * 3 + 2)) * 0.25
        return (a + b + c) / 1.75
    }

    private static func phase(_ seed: Int, _ k: Int) -> Double {
        var h = UInt64(bitPattern: Int64(seed &* 7919 &+ k &* 104_729))
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        return Double(h % 10_000) / 10_000 * 2 * .pi
    }
}
