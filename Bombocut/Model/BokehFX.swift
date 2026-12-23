import Foundation

// iOS 1.5 16 (Krystof 2026-12-15): two lens blurs in the Effects tab, both a real bokeh (bright points open up into
// the shape of the lens's aperture, not a plain Gaussian smear).
// - Lens Blur: "možnost vybrat počet lamel a nedokonalosti + check button na 'použít subjekt' když chci rozmazávat
//   jakože hloubku". The number of blades, imperfections, and Use subject (the subject stays sharp, only the
//   background blurs, like shallow depth of field).
// - Helios: "rozmazání pozadí a efekt squirly lens jako staré objektivy helios". The old Soviet Helios 44: a sharp
//   Reworked the same day after the first test ("není to rozmazání blurry parts do boku, je to cirkulární bokeh
//   jehož tvary se samy o sobě stretchují, nikoliv obraz samotný"): a plain round bokeh in the background, and only
//   each disc's shape changes toward the edges, clipped into a cat's eye that runs along the circles around the
//   center. No smear of the picture itself.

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
    var extra = Extra()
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
        extra = try c.decode(Extra.self, forKey: .extra)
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
    var extra = Extra()
    var amount = 0.6          // 0...1 how blurred the outside gets
    var swirl = 0.6           // 0...1 how much the discs turn into cat's eyes along circles around the center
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
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    var params: BokehParams {
        let k = BokehParams.unit(swirl)
        var p = BokehParams()
        p.radius = BokehParams.radius(amount) * 1.5
        p.blades = 0
        p.highlight = min(BokehParams.highlight(highlights) + 0.08, 0.97)
        p.rim = 0.3 + 0.4 * BokehParams.unit(highlights)   // soap bubble rims
        p.helios = true
        p.vesica = 0.25 + 0.95 * k
        p.stretch = 0.35 * k
        p.center = 0.6
        let s = BokehParams.unit(sharpArea)
        p.sharp = s < 0.001 ? 0 : 0.02 + 0.3 * s
        p.falloff = 0.18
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
    var helios = false        // Helios: the discs change shape across the frame (the swirl)
    var vesica = 0.0          // Helios: how hard the disc is clipped into a cat's eye at the corner: the two
                              // clipping circles sit this far apart (in disc radii, 0 round, 2 nothing left)
    var stretch = 0.0         // Helios: cat's eyes a little longer still along the circles, at the corner
    var center = 1.0          // Helios: the discs' size in the middle as a part of their size at the edges
    var sharp = 0.0           // Helios: radius of the sharp middle (0: none)
    var falloff = 0.0         // Helios: how far past `sharp` the picture takes to fade into the bokeh
    var subject: BokehSubject?

    static func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    /// Amount to radius: up to 5 % of the short side, gentle at the bottom of the slider.
    static func radius(_ amount: Double) -> Double {
        let a = unit(amount)
        return a < 0.001 ? 0 : 0.003 + 0.047 * pow(a, 1.3)
    }

    static func highlight(_ h: Double) -> Double { 0.45 + 0.52 * unit(h) }

    /// How big the discs are at `d` (0 center, 1 corner), as a part of the full radius (the kernel's math).
    func size(at d: Double) -> Double {
        guard helios else { return 1 }
        let x = Self.unit(d)
        return center + (1 - center) * x * x * (3 - 2 * x)
    }

    /// A disc's cat's eye at `d`: width across and length along the circle, in disc radii (1 and 1: round).
    func catsEye(at d: Double) -> (width: Double, length: Double) {
        guard helios else { return (1, 1) }
        let cv = vesica * pow(Self.unit((d - 0.08) / 0.92), 1.15)
        let x = Self.unit(d)
        return (1 - cv / 2, (1 - cv * cv / 4).squareRoot() * (1 + stretch * x * x))
    }

    /// Nothing to do (no blur at all).
    var isOff: Bool { radius < 0.0005 }
}
