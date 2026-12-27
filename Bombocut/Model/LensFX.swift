import CoreGraphics
import Foundation

// Lens distortion and Fisheye (iOS 1.6 12, Krystof 2026-12-26: "Lens distortion a Fisheye (circular efekt, distortion a
// okraje)"): the picture as if shot through another lens. Both are the lens, so they work before everything that
// happens to the finished picture (VHS, Dadcam, blurs, paper), whatever their place in the order. The settings are
// here, the math in `LensBend`, the drawing in `LensRenderer`.

/// The picture bent around its middle: one slider both ways, bulging out (barrel) or drawn in (pincushion).
struct LensDistortionFX: Codable, Hashable {
    var extra = Extra()
    var amount = 0.5          // -1...1: + bulges out (barrel), - draws in (pincushion), 0 nothing
    var fringe = 0.0          // 0...1 red and blue drift apart toward the edges
    var hideEdges = true      // zoomed in just enough that no empty corner shows; off: the bent edges are left visible

    init(amount: Double = 0.5, fringe: Double = 0, hideEdges: Bool = true) {
        self.amount = amount; self.fringe = fringe; self.hideEdges = hideEdges
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = LensDistortionFX()
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        fringe = (try? c.decodeIfPresent(Double.self, forKey: .fringe)) ?? base.fringe
        hideEdges = (try? c.decodeIfPresent(Bool.self, forKey: .hideEdges)) ?? base.hideEdges
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// The picture through a fisheye: a big bulging middle, bent straight lines, a circle and black around it.
struct FisheyeFX: Codable, Hashable {
    var extra = Extra()
    var amount = 0.8          // 0...1 how much it bulges (0: only the circle)
    var size = 0.0            // 0...1 from the whole circle inside the picture to a circle past its corners
    var softness = 0.2        // 0...1 the circle's soft edge
    var shade = 0.5           // 0...1 darker toward the circle's edge
    var fringe = 0.3          // 0...1 red and blue drift apart toward the circle's edge

    init(amount: Double = 0.8, size: Double = 0, softness: Double = 0.2, shade: Double = 0.5, fringe: Double = 0.3) {
        self.amount = amount; self.size = size; self.softness = softness; self.shade = shade; self.fringe = fringe
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = FisheyeFX()
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        size = (try? c.decodeIfPresent(Double.self, forKey: .size)) ?? base.size
        softness = (try? c.decodeIfPresent(Double.self, forKey: .softness)) ?? base.softness
        shade = (try? c.decodeIfPresent(Double.self, forKey: .shade)) ?? base.shade
        fringe = (try? c.decodeIfPresent(Double.self, forKey: .fringe)) ?? base.fringe
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// What a lens effect does to a frame of a given size, in the frame's own pixels: how far from the middle each pixel
/// takes its picture. A real lens: a straight (rectilinear) picture seen through a fisheye, tan(angle), and the same
/// turned around, atan, for the pincushion, so the two undo each other. It only ever depends on the distance from the
/// middle, so a circle stays a circle in any shape of frame.
struct LensBend: Hashable {
    enum Curve: Int { case none = 0, barrel = 1, pincushion = 2 }

    var curve = Curve.none
    var angle = 0.0           // how strong, radians (0..<pi / 2)
    var reach = 1.0           // where the curve is at its full angle, pixels from the middle
    var gain = 1.0            // zoom on top of the curve
    var fringe = 0.0          // how far red and blue drift at `reach`, a part of the distance
    /// The circle (0: none), its soft edge inside it, both in pixels, and how much darker it is at the edge.
    var circle = 0.0
    var soft = 0.0
    var shade = 0.0
    /// The picture keeps its outline and only bends inside it. Off: the outline bends too.
    var keepsOutline = true

    static let mostBarrel = 62.0 * Double.pi / 180
    static let mostFisheye = 76.0 * Double.pi / 180
    static let mostFringe = 0.016

    private static func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    var isNothing: Bool { circle <= 0 && fringe <= 0 && (curve == .none || angle < 0.001) }

    /// Where the picture at `r` pixels from the middle comes from (also pixels from the middle). Past `reach` it goes on
    /// evenly.
    func source(_ r: Double) -> Double {
        r <= reach ? gain * bent(r) : gain * bent(reach) + (r - reach)
    }

    private func bent(_ r: Double) -> Double {
        let u = r / max(reach, 0.001)
        switch curve {
        case .none: return r
        case .barrel: return reach * tan(u * angle) / tan(angle)
        case .pincushion: return reach * atan(u * tan(angle)) / angle
        }
    }

    /// How many times bigger the middle of the picture gets.
    var magnifies: Double {
        let r = reach * 0.001
        return r / max(source(r), 1e-9)
    }

    /// The bend normalized so that the picture at `r` stays at `r`.
    private mutating func hold(_ r: Double) {
        gain = 1
        let s = bent(r)
        gain = s > 0 ? r / s : 1
    }

    /// Lens distortion on a frame of `size` pixels. `seeThrough`: a picture with see-through parts (a GIF, a cut-out, a
    /// text): all of it bends, nothing is cut off.
    static func of(_ d: LensDistortionFX, size: CGSize, seeThrough: Bool = false) -> LensBend {
        var b = LensBend()
        let a = d.amount.isFinite ? min(max(d.amount, -1), 1) : 0
        let short = Double(min(size.width, size.height)) / 2, corner = Double(hypot(size.width, size.height)) / 2
        b.reach = max(corner, 0.001)
        b.angle = abs(a) * mostBarrel
        b.curve = b.angle < 0.001 ? .none : (a > 0 ? .barrel : .pincushion)
        b.fringe = unit(d.fringe) * mostFringe
        b.keepsOutline = d.hideEdges && !seeThrough
        // barrel: with the corners held in place the rest comes from further in, the frame stays full; with the nearest
        // edges held the whole picture shows and its corners come inside. Pincushion the other way around.
        b.hold((b.curve == .pincushion) == b.keepsOutline ? short : corner)
        // red drifts out: a hair more zoom, so it doesn't run out of picture at the edge
        if b.keepsOutline { b.gain /= 1 + b.fringe }
        return b
    }

    /// Fisheye on a frame of `size` pixels. On a picture with see-through parts only the bulge: a circle would cut a
    /// text or a GIF off.
    static func of(_ f: FisheyeFX, size: CGSize, seeThrough: Bool = false) -> LensBend {
        var b = LensBend()
        let short = Double(min(size.width, size.height)) / 2, corner = Double(hypot(size.width, size.height)) / 2
        b.angle = unit(f.amount) * mostFisheye
        b.curve = b.angle < 0.001 ? .none : .barrel
        b.fringe = unit(f.fringe) * mostFringe
        if seeThrough {
            b.reach = max(corner, 0.001)
            b.keepsOutline = false
            b.hold(short)
            return b
        }
        // a sharp circle still has a pixel and a half of smooth edge
        b.soft = max(short * 0.3 * unit(f.softness), 1.5)
        let whole = short * 0.98, past = corner + b.soft
        b.circle = whole + (past - whole) * unit(f.size)
        b.shade = unit(f.shade)
        b.reach = max(b.circle, 0.001)
        // the circle's edge shows what is there without the effect, a circle smaller than the frame a little more
        b.gain = max(b.circle, short) / b.circle / (1 + b.fringe)
        return b
    }
}

/// The part of a picture the lens looks at, in the picture's own pixels: what of it is on the canvas, so the circle is
/// whole on the screen whatever the shape of the footage and however it is zoomed. A picture smaller than the canvas (or
/// moving off it) takes the lens with it.
struct LensFrame: Hashable {
    var center: CGPoint
    /// Its size on the canvas, in canvas pixels.
    var size: CGSize
    /// Canvas pixels in one pixel of the picture, sideways and up.
    var scale: CGSize

    /// `picture`: where the picture is in its own pixels, `place`: from there onto the canvas.
    init(picture r: CGRect, place m: CGAffineTransform, canvas: CGSize) {
        let sx = max(hypot(m.a, m.b), 1e-6), sy = max(hypot(m.c, m.d), 1e-6)
        // the canvas as the picture sees it (turned past 45 degrees: its sides change places)
        let lying = abs(m.a) * sy >= abs(m.b) * sx
        let across = (lying ? canvas.width : canvas.height) / sx, up = (lying ? canvas.height : canvas.width) / sy
        let det = m.a * m.d - m.b * m.c
        let mid = abs(det) > 1e-9 ? CGPoint(x: canvas.width / 2, y: canvas.height / 2).applying(m.inverted()) : CGPoint(x: r.midX, y: r.midY)
        func fit(_ c: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ part: CGFloat) -> (CGFloat, CGFloat) {
            guard hi - lo > part else { return ((lo + hi) / 2, hi - lo) }
            return (min(max(c, lo + part / 2), hi - part / 2), part)
        }
        let x = fit(mid.x, r.minX, r.maxX, across), y = fit(mid.y, r.minY, r.maxY, up)
        center = CGPoint(x: x.0, y: y.0)
        size = CGSize(width: x.1 * sx, height: y.1 * sy)
        scale = CGSize(width: sx, height: sy)
    }
}

extension ClipFX {
    /// Lens distortion and Fisheye: what they do to a frame of `size`; nil for the other effects.
    func bend(size: CGSize, seeThrough: Bool) -> LensBend? {
        switch kind {
        case .lensDistortion: return LensBend.of(distortionSettings, size: size, seeThrough: seeThrough)
        case .fisheye: return LensBend.of(fisheyeSettings, size: size, seeThrough: seeThrough)
        default: return nil
        }
    }
}

extension CropRect {
    /// A shape the lens bends as it is, instead of bending the picture inside it.
    var bendsAsShape: Bool { !keepsAll && (kind == .curve || (kind == .ellipse && invert)) }

    /// The part of a picture of `size` pixels inside the crop (its bounding box, y up).
    func box(_ size: CGSize) -> CGRect {
        let full = CGRect(origin: .zero, size: size)
        guard !keepsAll, !bendsAsShape, size.height > 0 else { return full }
        var r = rect
        if kind == .ellipse {
            let e = ellipse(aspect: Double(size.width / size.height))
            let now = e.grown(growth, feather: feather, size.width, size.height)
            let rx = growth == 0 ? e.rx : (now?.rx ?? 0) / size.width, ry = growth == 0 ? e.ry : (now?.ry ?? 0) / size.height
            r = CGRect(x: e.cx - rx, y: e.cy - ry, width: 2 * rx, height: 2 * ry)
        }
        let b = CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
        let kept = b.intersection(full)
        return kept.width >= 2 && kept.height >= 2 ? kept : full
    }
}
