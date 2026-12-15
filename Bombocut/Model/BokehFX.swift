import Foundation

// iOS 1.5 16 (Krystof 2026-12-15): two lens blurs in the Effects tab, both a real bokeh (bright points open up into
// the shape of the lens's aperture, not a plain Gaussian smear).
// - Lens Blur: "možnost vybrat počet lamel a nedokonalosti + check button na 'použít subjekt' když chci rozmazávat
//   jakože hloubku". The number of blades, imperfections, and Use subject (the subject stays sharp, only the
//   background blurs, like shallow depth of field).
// - Helios: "rozmazání pozadí a efekt squirly lens jako staré objektivy helios". The old Soviet Helios 44: a sharp
//   middle, and bokeh squashed into ovals that run along circles around the frame's center (the swirl).

/// The aperture's shape: round, or a polygon with this many blades.
enum BokehBlades: Int, Codable, CaseIterable {
    case round = 0, five = 5, six = 6, seven = 7, eight = 8, nine = 9

    var title: String { self == .round ? "Round" : "\(rawValue)" }
}

/// What stays sharp with Use subject: people (Vision's person mask) or the main subject (anything in front).
enum BokehSubject: String, Codable, CaseIterable {
    case person, subject

    var title: String { self == .person ? "People" : "Main subject" }

    var maskKind: SubjectMask.Kind { self == .person ? .person : .subject }
}

/// Lens Blur's settings.
struct LensBlurFX: Codable, Hashable {
    var amount = 0.5          // 0...1 how big the blur (and the bokeh discs) get
    var blades = BokehBlades.six
    var imperfections = 0.3   // 0...1 cat eye toward the edges, onion rings, color fringes, a brighter rim
    var highlights = 0.6      // 0...1 how much the bright points light up into discs
    var useSubject = false    // the subject stays sharp, only the background blurs
    var subject = BokehSubject.person

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = LensBlurFX()
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        blades = (try? c.decodeIfPresent(BokehBlades.self, forKey: .blades)) ?? base.blades
        imperfections = (try? c.decodeIfPresent(Double.self, forKey: .imperfections)) ?? base.imperfections
        highlights = (try? c.decodeIfPresent(Double.self, forKey: .highlights)) ?? base.highlights
        useSubject = (try? c.decodeIfPresent(Bool.self, forKey: .useSubject)) ?? base.useSubject
        subject = (try? c.decodeIfPresent(BokehSubject.self, forKey: .subject)) ?? base.subject
    }

    var params: BokehParams {
        let k = BokehParams.unit(imperfections)
        var p = BokehParams()
        p.radius = BokehParams.radius(amount)
        p.blades = blades.rawValue
        p.highlight = BokehParams.highlight(highlights)
        p.rim = 0.2 + 0.5 * k
        p.onion = 0.5 * k
        p.fringe = 0.06 * k
        p.catEye = 0.6 * k
        p.uneven = 0.6 * k
        p.subject = useSubject ? subject : nil
        return p
    }
}

/// Helios's settings.
struct HeliosFX: Codable, Hashable {
    var amount = 0.6          // 0...1 how blurred the outside gets
    var swirl = 0.6           // 0...1 how much the bokeh turns into ovals along circles around the center
    var sharpArea = 0.35      // 0...1 how big the sharp middle is
    var highlights = 0.7      // 0...1 how much the bright points light up (soap bubble rims)
    var useSubject = true     // the subject stays sharp too
    var subject = BokehSubject.person

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = HeliosFX()
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        swirl = (try? c.decodeIfPresent(Double.self, forKey: .swirl)) ?? base.swirl
        sharpArea = (try? c.decodeIfPresent(Double.self, forKey: .sharpArea)) ?? base.sharpArea
        highlights = (try? c.decodeIfPresent(Double.self, forKey: .highlights)) ?? base.highlights
        useSubject = (try? c.decodeIfPresent(Bool.self, forKey: .useSubject)) ?? base.useSubject
        subject = (try? c.decodeIfPresent(BokehSubject.self, forKey: .subject)) ?? base.subject
    }

    var params: BokehParams {
        let k = BokehParams.unit(swirl)
        var p = BokehParams()
        p.radius = BokehParams.radius(amount) * 1.15
        p.blades = 0
        p.highlight = BokehParams.highlight(highlights)
        p.rim = 0.35 + 0.45 * BokehParams.unit(highlights)
        p.catEye = 0.15 + 0.25 * k
        p.squash = 0.82 * k
        p.stretch = 0.7 * k
        p.sharp = 0.04 + 0.5 * BokehParams.unit(sharpArea)
        p.falloff = 0.55
        p.subject = useSubject ? subject : nil
        return p
    }
}

/// The numbers the bokeh kernel works with (pure, tested). Distances in the frame are fractions of its half diagonal
/// from the center (0 middle, 1 corner); the blur radius is a fraction of the picture's short side.
struct BokehParams: Hashable {
    var radius = 0.0          // fraction of the short side
    var blades = 0            // 0 round, else 5...9
    var rotation = 0.3        // radians, how the polygon sits
    var highlight = 0.7       // 0...0.97 how much the brights are lifted before blurring (they become discs)
    var rim = 0.2             // brighter edge of each disc
    var onion = 0.0           // rings inside the disc (aspherical lens elements)
    var fringe = 0.0          // red and blue edges (fraction of the disc)
    var catEye = 0.0          // discs cut into cat eyes toward the edges
    var uneven = 0.0          // one side of each disc brighter
    var squash = 0.0          // Helios: discs squashed toward the center (across), at the frame's corner
    var stretch = 0.0         // Helios: discs stretched along the circles, at the corner
    var sharp = 0.0           // Helios: radius of the sharp middle (0: the whole frame blurs)
    var falloff = 0.0         // Helios: how far the blur takes to reach its full size past `sharp` (0: no middle)
    var subject: BokehSubject?

    static func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    /// Amount to radius: up to 5 % of the short side, gentle at the bottom of the slider.
    static func radius(_ amount: Double) -> Double {
        let a = unit(amount)
        return a < 0.001 ? 0 : 0.003 + 0.047 * pow(a, 1.3)
    }

    static func highlight(_ h: Double) -> Double { 0.45 + 0.52 * unit(h) }

    /// How big the blur is at `d` (0 center, 1 corner), as a part of the full radius.
    func grow(at d: Double) -> Double {
        guard falloff > 0 else { return 1 }
        let x = Self.unit((d - sharp) / falloff)
        return x * x * (3 - 2 * x)
    }

    /// Nothing to do (no blur at all).
    var isOff: Bool { radius < 0.0005 }
}
