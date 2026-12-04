import Foundation

// Transition looks (1.4, TRANS in docs/1.4-backlog.md): Flash, Camera Shake, Film Light Leak and Glitch Flash.
// They sit on a cut as `CutTransition.style`, next to the plain kinds (crossfade, slides, zooms...). The cut's
// `kind` stays a crossfade underneath, so an app that doesn't know the style (Android for now, older versions)
// still plays a normal transition. Like effects, each one remembers the settings it was last used with (app-wide)
// and starts with them next time; Reset goes back to the factory ones.

enum CutStyleKind: String, Codable, CaseIterable, Identifiable {
    case flash, shake, lightLeak, glitch, flashMask

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flash: return "Flash"
        case .shake: return "Shake"
        case .lightLeak: return "Light Leak"
        case .glitch: return "Glitch"
        case .flashMask: return "Flash Mask"
        }
    }

    var icon: String {
        switch self {
        case .flash: return "bolt.fill"
        case .shake: return "iphone.gen3.radiowaves.left.and.right"
        case .lightLeak: return "sun.max.fill"
        case .glitch: return "square.grid.3x3.middle.filled"
        case .flashMask: return "person.fill"
        }
    }
}

/// TRANS-01: a quick flash to a bright color right at the cut.
struct FlashCut: Codable, Hashable {
    var color = RGBA.white
    var intensity = 0.9      // 0...1 how far it goes to the color
    var glow = 0.5           // 0...1 bloom around the bright parts as it flashes
    var peak = 0.5           // 0...1 where in the transition it is brightest (and the clips switch)

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = FlashCut()
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? base.color
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        glow = (try? c.decodeIfPresent(Double.self, forKey: .glow)) ?? base.glow
        peak = (try? c.decodeIfPresent(Double.self, forKey: .peak)) ?? base.peak
    }
}

/// TRANS-02: the picture shakes hard around the cut, peaking at it and settling after.
struct ShakeCut: Codable, Hashable {
    var intensity = 0.6      // 0...1 how far it moves
    var frequency = 0.5      // 0...1 how fast
    var rotation = 0.4       // 0...1 how much it tilts
    var shutter = 180.0      // motion blur, shutter angle in degrees
    var seed = 1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = ShakeCut()
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        frequency = (try? c.decodeIfPresent(Double.self, forKey: .frequency)) ?? base.frequency
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? base.rotation
        shutter = (try? c.decodeIfPresent(Double.self, forKey: .shutter)) ?? base.shutter
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
    }
}

/// The light colors of a light leak.
enum LeakPalette: String, Codable, CaseIterable {
    case warm, red, gold, pink

    var title: String {
        switch self {
        case .warm: return "Warm"
        case .red: return "Red"
        case .gold: return "Gold"
        case .pink: return "Pink"
        }
    }

    /// The leaks take turns through these (linear-ish RGB, bright).
    var colors: [RGBA] {
        switch self {
        case .warm: return [RGBA(r: 1, g: 0.45, b: 0.08), RGBA(r: 1, g: 0.2, b: 0.05), RGBA(r: 1, g: 0.78, b: 0.25)]
        case .red: return [RGBA(r: 1, g: 0.12, b: 0.05), RGBA(r: 0.9, g: 0.05, b: 0.15), RGBA(r: 1, g: 0.4, b: 0.1)]
        case .gold: return [RGBA(r: 1, g: 0.75, b: 0.2), RGBA(r: 1, g: 0.9, b: 0.45), RGBA(r: 1, g: 0.55, b: 0.1)]
        case .pink: return [RGBA(r: 1, g: 0.3, b: 0.5), RGBA(r: 1, g: 0.55, b: 0.3), RGBA(r: 0.85, g: 0.25, b: 0.8)]
        }
    }
}

/// TRANS-03: film stock light leaks, blurred patches of warm light racing across the frame; the cut hides
/// under the brightest moment.
struct LeakCut: Codable, Hashable {
    var intensity = 0.8      // 0...1
    var speed = 0.6          // 0...1 how fast the light crosses
    var count = 3            // 1...6 patches of light
    var palette = LeakPalette.warm
    var seed = 1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = LeakCut()
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? base.speed
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? base.count
        palette = (try? c.decodeIfPresent(LeakPalette.self, forKey: .palette)) ?? base.palette
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
    }
}

/// TRANS-04: the clip going out breaks into blocks of solid color that scramble, then they rebuild into the
/// clip coming in.
struct GlitchCut: Codable, Hashable {
    var blockSize = 0.4      // 0...1 small to big blocks
    var randomness = 0.6     // 0...1 how far the blocks jump
    var rgbSplit = 0.5       // 0...1 red and blue pulled apart
    var flash = true         // a white flash at the switch
    var seed = 1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = GlitchCut()
        blockSize = (try? c.decodeIfPresent(Double.self, forKey: .blockSize)) ?? base.blockSize
        randomness = (try? c.decodeIfPresent(Double.self, forKey: .randomness)) ?? base.randomness
        rgbSplit = (try? c.decodeIfPresent(Double.self, forKey: .rgbSplit)) ?? base.rgbSplit
        flash = (try? c.decodeIfPresent(Bool.self, forKey: .flash)) ?? base.flash
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
    }
}

/// TRANS-05: the person (or main subject) of the clip coming in, frozen as it is when the transition starts, lights
/// up as a glowing silhouette over the clip going out; then a hard cut to the new clip, which flashes.
struct FlashMaskCut: Codable, Hashable {
    var color = RGBA.white
    var glow = 0.6           // 0...1 glow around the silhouette
    var hold = 0.6           // 0.2...0.85 how long the silhouette shows before the cut (part of the transition)
    var fadeIn = 0.6         // 0...1 part of the hold time the silhouette takes to light up (0: it is just there)
    var pop = true           // the silhouette grows a little as it lights up (off: same size all the time)
    var flash = 0.8          // 0...1 the flash at the cut
    var flashLength = 0.6    // 0.1...1 how long the flash fades (part of the time after the cut)
    var subject = SubjectMask.Kind.person

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = FlashMaskCut()
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? base.color
        glow = (try? c.decodeIfPresent(Double.self, forKey: .glow)) ?? base.glow
        hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? base.hold
        fadeIn = (try? c.decodeIfPresent(Double.self, forKey: .fadeIn)) ?? base.fadeIn
        pop = (try? c.decodeIfPresent(Bool.self, forKey: .pop)) ?? base.pop
        flash = (try? c.decodeIfPresent(Double.self, forKey: .flash)) ?? base.flash
        flashLength = (try? c.decodeIfPresent(Double.self, forKey: .flashLength)) ?? base.flashLength
        subject = (try? c.decodeIfPresent(SubjectMask.Kind.self, forKey: .subject)) ?? base.subject
    }
}

/// The look of a transition. Only `kind` plays; the settings of the other kinds are not kept.
struct CutStyle: Codable, Hashable {
    var kind: CutStyleKind
    var flash: FlashCut?
    var shake: ShakeCut?
    var leak: LeakCut?
    var glitch: GlitchCut?
    var flashMask: FlashMaskCut?

    var flashSettings: FlashCut { flash ?? FlashCut() }
    var shakeSettings: ShakeCut { shake ?? ShakeCut() }
    var leakSettings: LeakCut { leak ?? LeakCut() }
    var glitchSettings: GlitchCut { glitch ?? GlitchCut() }
    var flashMaskSettings: FlashMaskCut { flashMask ?? FlashMaskCut() }

    /// With the settings last used for it (or the factory ones).
    static func remembered(_ kind: CutStyleKind) -> CutStyle {
        var s = CutStyle(kind: kind)
        switch kind {
        case .flash: s.flash = CutMemory.load(FlashCut.self, kind) ?? FlashCut()
        case .shake: s.shake = CutMemory.load(ShakeCut.self, kind) ?? ShakeCut()
        case .lightLeak: s.leak = CutMemory.load(LeakCut.self, kind) ?? LeakCut()
        case .glitch: s.glitch = CutMemory.load(GlitchCut.self, kind) ?? GlitchCut()
        case .flashMask: s.flashMask = CutMemory.load(FlashMaskCut.self, kind) ?? FlashMaskCut()
        }
        return s
    }

    static func factory(_ kind: CutStyleKind) -> CutStyle {
        switch kind {
        case .flash: return CutStyle(kind: kind, flash: FlashCut())
        case .shake: return CutStyle(kind: kind, shake: ShakeCut())
        case .lightLeak: return CutStyle(kind: kind, leak: LeakCut())
        case .glitch: return CutStyle(kind: kind, glitch: GlitchCut())
        case .flashMask: return CutStyle(kind: kind, flashMask: FlashMaskCut())
        }
    }

    /// Remembered as the settings to start with next time.
    func remember() {
        switch kind {
        case .flash: CutMemory.save(flashSettings, kind)
        case .shake: CutMemory.save(shakeSettings, kind)
        case .lightLeak: CutMemory.save(leakSettings, kind)
        case .glitch: CutMemory.save(glitchSettings, kind)
        case .flashMask: CutMemory.save(flashMaskSettings, kind)
        }
    }
}

/// The settings each transition look was last used with (app-wide, kept across restarts).
enum CutMemory {
    private static func key(_ kind: CutStyleKind) -> String { "cutLast." + kind.rawValue }

    static func load<T: Decodable>(_ type: T.Type, _ kind: CutStyleKind) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key(kind)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func save<T: Encodable>(_ value: T, _ kind: CutStyleKind) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key(kind)) }
    }
}

/// The snappiness and motion blur last used for a zoom, slide or pop (app-wide, kept across restarts).
enum CutMotionMemory {
    static var snap: Double {
        get { UserDefaults.standard.object(forKey: "cutLast.snap") as? Double ?? CutTransition.defaultSnap }
        set { UserDefaults.standard.set(newValue, forKey: "cutLast.snap") }
    }

    static var shutter: Double {
        get { UserDefaults.standard.object(forKey: "cutLast.shutter") as? Double ?? CutTransition.defaultShutter }
        set { UserDefaults.standard.set(newValue, forKey: "cutLast.shutter") }
    }
}

// MARK: Timing (pure, shared by the renderer and the tests)

enum CutStyleCurve {
    /// The snappy ease of the backlog's rules (like cubic-bezier(0.7, 0, 0.2, 1)): slow start, fast middle,
    /// soft landing. 0...1 in and out.
    static func snappy(_ p: Double) -> Double {
        bezier(min(max(p, 0), 1), 0.7, 0, 0.2, 1)
    }

    /// How bright a flash is `p` into the transition, peaking (1) at `peak`: a fast rise and a slower fade,
    /// both on the snappy curve.
    static func flash(_ p: Double, peak: Double) -> Double {
        let pk = min(max(peak, 0.1), 0.9)
        if p <= pk { return pow(snappy(p / pk), 2) }
        return pow(1 - snappy((p - pk) / (1 - pk)), 1.6)
    }

    /// The shake's strength `p` into the transition: strongest at the cut, gone at both ends.
    static func shake(_ p: Double) -> Double {
        let x = (min(max(p, 0), 1) - 0.5) / 0.5
        // a hard hit at the cut that settles: steeper after the switch
        let w = x < 0 ? 1 - x * x : pow(1 - x, 2.2)
        return max(0, w)
    }

    /// Cubic bezier easing from (0, 0) to (1, 1) through (x1, y1) and (x2, y2): y at x.
    static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        func cx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func cy(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        // x(t) always rises, so halving finds t
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if cx(mid) < x { lo = mid } else { hi = mid }
        }
        return cy((lo + hi) / 2)
    }
}
