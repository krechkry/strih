import CoreGraphics
import Foundation
import Vision
import simd

/// What the tracker is on (iOS 1.6 06): it decides by itself from what is in the picked box.
enum TrackKind: String, Equatable {
    /// A face: points on it, found again by the face detector.
    case face
    /// A whole person or animal: it bends and walks, points would settle on the background. Vision's box alone.
    case person
    /// A thing that stands out (a car, a phone): points on it only, never on what is behind it.
    case object
    /// A spot on something bigger, or nothing that stands out: points.
    case surface
}

/// What the tracker really used on one frame, for the preview to draw. Normalized, top-left origin.
struct TrackLook: Equatable {
    struct Spot: Equatable {
        var id: Int
        var x: Double
        var y: Double
        /// Counted in this frame's fit (else it is on the way out).
        var used: Bool
    }
    var kind: TrackKind
    /// Followed by Vision's box, there are no points.
    var boxOnly: Bool
    /// The area's corners (top-left, top-right, bottom-right, bottom-left), turned and sized with the subject.
    var quad: [CGPoint]
    var spots: [Spot]
    /// Let go on this frame, where they were last seen.
    var dropped: [Spot]
    var sure: Bool

    var used: Int { spots.lazy.filter(\.used).count }
    var all: Int { spots.count + dropped.count }
    var center: CGPoint {
        CGPoint(x: quad.map(\.x).reduce(0, +) / 4, y: quad.map(\.y).reduce(0, +) / 4)
    }
}

/// Vision says which thing it is, the points say exactly how it moves, turns and grows, and the look of the place
/// says whether it is still the same thing. Where points can't do it (a person walking, something smooth) Vision's
/// box does it alone, as before 1.6. Measured against the two older trackers in docs/decisions.md (2026-12-25).
final class SmartFollower: SubjectFollower {
    private let vision: Analyzer.Follower
    private var points: PointFollower
    private(set) var kind = TrackKind.surface
    /// Vision's box alone, no points.
    private(set) var boxOnly = false
    /// Corners firm enough to hold on to on the picked frame.
    private(set) var firm = 0
    /// Points on the picked frame with no firm corner under them.
    private(set) var weak: Set<Int> = []
    private(set) var sure = true
    /// Frames in a row it is not known where the subject is (it stays where it was last seen meanwhile).
    private(set) var lostFrames = 0
    /// How many of those mean it is gone: covered for a moment it is found again, Vision's box alone is not.
    var patience: Int { boxOnly && person0 == nil ? 8 : 45 }

    /// Covered, or its box went off with something else: where it is on this frame is a guess.
    var holding: Bool { waiting || strange > 0 }
    var watchColors: Bool { boxOnly && person0 == nil }
    var shown: TrackLook? { look }

    private let W: Double, H: Double
    private var box0: CGRect            // top-left origin
    private var frames = 0
    private var bad = 0
    private var waiting = false
    private var calm = 0

    /// `box`: normalized, top-left origin. `size`: the frames' pixel size.
    init(box: CGRect, size: CGSize) {
        W = Double(size.width)
        H = Double(size.height)
        box0 = box
        vision = Analyzer.Follower(box: Self.flipped(box))
        points = PointFollower(box: box, size: size)
    }

    // MARK: Where it is

    /// Vision coordinates.
    var box: CGRect {
        let k: Double = exp(points.z)
        let w: Double = Double(box0.width) * k, h: Double = Double(box0.height) * k
        return CGRect(x: points.cx / W - w / 2, y: 1 - points.cy / H - h / 2, width: w, height: h)
    }

    func pin(_ t: Double) -> PinSample {
        PinSample(t: t, x: points.cx / W, y: points.cy / H, a: points.a, z: points.z)
    }

    var look: TrackLook {
        func spot(_ p: PointFollower.Point) -> TrackLook.Spot {
            TrackLook.Spot(id: p.id, x: Double(p.at.x) / W, y: Double(p.at.y) / H, used: p.used)
        }
        return TrackLook(kind: kind, boxOnly: boxOnly, quad: points.corners.map { CGPoint(x: $0.x / W, y: $0.y / H) },
                         spots: boxOnly ? [] : points.points.map(spot), dropped: boxOnly ? [] : points.dropped.map(spot), sure: sure)
    }

    private static func flipped(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height) }
    private var seen: SIMD2<Double> { SIMD2(Double(vision.box.midX) * W, Double(1 - vision.box.midY) * H) }
    private var middle: SIMD2<Double> { SIMD2(points.cx, points.cy) }

    /// Vision's box onto where the area is now.
    private func aimVision() {
        let k: Double = exp(points.z)
        let w: Double = 2 * points.hw * k, h: Double = 2 * points.hh * k
        let x: Double = (points.cx - w / 2) / W, y: Double = 1 - (points.cy + h / 2) / H
        vision.restart(CGRect(x: x, y: y, width: w / W, height: h / H))
    }

    // MARK: What it is

    private var face0: CGRect?          // the face on the picked frame, seen from the area's middle (pixels)
    private var person0: CGRect?        // the person on the picked frame (Vision coordinates)
    private var personBox0 = CGRect.zero
    private var halfBody = false

    private func recognize(_ cg: CGImage) {
        let px = CGRect(x: box0.minX * W, y: box0.minY * H, width: box0.width * W, height: box0.height * H)
        if let f = faces(cg).max(by: { Analyzer.iou($0, px) < Analyzer.iou($1, px) }), Analyzer.iou(f, px) > 0.25 {
            kind = .face
            face0 = f.offsetBy(dx: -px.midX, dy: -px.midY)
        }
        mask(cg, first: true)
        guard kind == .object else { return }
        let v = vision.box
        for half in [false, true] where kind == .object {
            if let p = Self.nearest(people(cg, half: half), v), Analyzer.iou(p, v) > 0.35 {
                kind = .person
                halfBody = half
                person0 = p
                personBox0 = v
                clothes = ColorPrint(cg, box: Self.flipped(v))
            }
        }
        let animals = VNRecognizeAnimalsRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([animals])
        if (animals.results ?? []).contains(where: { Analyzer.iou($0.boundingBox, v) > 0.35 }) { kind = .person }
    }

    private static func nearest(_ all: [CGRect], _ r: CGRect) -> CGRect? {
        all.max { Analyzer.iou($0, r) < Analyzer.iou($1, r) }
    }

    /// Faces in the frame (pixels, top-left origin).
    private func faces(_ cg: CGImage) -> [CGRect] {
        let r = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])
        return (r.results ?? []).map {
            let b = Self.flipped($0.boundingBox)
            return CGRect(x: b.minX * W, y: b.minY * H, width: b.width * W, height: b.height * H)
        }
    }

    private func people(_ cg: CGImage, half: Bool) -> [CGRect] {
        let r = VNDetectHumanRectanglesRequest()
        r.upperBodyOnly = half
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])
        return (r.results ?? []).map(\.boundingBox)
    }

    /// Vision's things in front, one number per spot (0: background).
    private struct Things {
        let w: Int, h: Int
        let label: [UInt8]

        init?(_ cg: CGImage) {
            let r = VNGenerateForegroundInstanceMaskRequest()
            guard (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])) != nil,
                  let m = r.results?.first?.instanceMask else { return nil }
            CVPixelBufferLockBaseAddress(m, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(m, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(m) else { return nil }
            let w = CVPixelBufferGetWidth(m), h = CVPixelBufferGetHeight(m), row = CVPixelBufferGetBytesPerRow(m)
            let b = base.assumingMemoryBound(to: UInt8.self)
            var l = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w { l[y * w + x] = b[y * row + x] } }
            self.w = w
            self.h = h
            label = l
        }

        /// The thing that fills most of `r` (normalized, top-left origin), how much of `r` it fills and how much
        /// of it is in `r`.
        func most(in r: CGRect) -> (label: UInt8, fills: Double, inside: Double)? {
            var here = [Int](repeating: 0, count: 256), all = here, area = 0
            for y in 0..<h {
                let v = (Double(y) + 0.5) / Double(h)
                for x in 0..<w {
                    let l = Int(label[y * w + x])
                    all[l] += 1
                    if r.contains(CGPoint(x: (Double(x) + 0.5) / Double(w), y: v)) { here[l] += 1; area += 1 }
                }
            }
            guard area > 0, let l = (1..<256).max(by: { here[$0] < here[$1] }), here[l] > 0 else { return nil }
            return (UInt8(l), Double(here[l]) / Double(area), Double(here[l]) / Double(all[l]))
        }

        func at(_ x: Double, _ y: Double) -> UInt8 {
            label[min(max(Int(y * Double(h)), 0), h - 1) * w + min(max(Int(x * Double(w)), 0), w - 1)]
        }
    }

    private var maskAge = 0
    /// Which spots belong to the thing (nothing stands out: everything in the area does).
    private func mask(_ cg: CGImage, first: Bool) {
        guard first || kind != .surface else { return }
        maskAge = 0
        points.belongs = nil
        let q = points.corners
        let xs = q.map { $0.x / W }, ys = q.map { $0.y / H }
        let x0 = xs.min() ?? 0, y0 = ys.min() ?? 0
        let r = CGRect(x: x0, y: y0, width: (xs.max() ?? 0) - x0, height: (ys.max() ?? 0) - y0)
        guard let things = Things(cg), let m = things.most(in: r), m.fills > 0.3 else { return }
        if first, kind == .surface {
            // a thing of its own only when most of it is in the box (else it is a spot on something bigger)
            guard m.inside > 0.6 else { return }
            kind = .object
        }
        let width = W, height = H
        let ex = 3 / Double(things.w), ey = 3 / Double(things.h)
        points.belongs = { p in
            // a little in from its outline
            let x = Double(p.x) / width, y = Double(p.y) / height
            return things.at(x, y) == m.label && things.at(x - ex, y) == m.label && things.at(x + ex, y) == m.label
                && things.at(x, y - ey) == m.label && things.at(x, y + ey) == m.label
        }
    }

    // MARK: Its look

    private var first: [Float]?         // on the picked frame
    private var rough: [Float]?         // the same, coarse
    private var recent: [[Float]] = []
    /// How alike it usually is while it holds (lower in grain).
    private var usual: Float = 0.9
    /// The last place it surely was.
    private var good: (at: SIMD2<Double>, a: Double, z: Double)?

    private static func dot(_ p: [Float], _ q: [Float]) -> Float {
        guard p.count == q.count else { return 0 }
        var s: Float = 0
        for i in p.indices { s += p[i] * q[i] }
        return s
    }
    private func score(_ p: [Float]?) -> Float {
        guard let p, let first else { return 0 }
        return recent.reduce(Self.dot(p, first)) { max($0, Self.dot(p, $1)) }
    }
    private func learn(_ g: GrayImage) {
        first = points.look(g, at: middle, a: points.a, z: points.z)
        rough = points.look(g, at: middle, a: points.a, z: points.z, n: 8)
        recent = []
    }

    // MARK: Following

    static let firmness: Float = 300
    static let enough = 14

    @discardableResult
    func step(_ cg: CGImage) -> CGRect {
        let was = vision.box
        if frames == 0 { recognize(cg) }
        _ = vision.step(cg)
        defer { frames += 1 }
        maskAge += 1
        if boxOnly {
            stepByBox(cg, was)
            return box
        }
        let fresh = frames == 0
        points.hold = waiting
        if !fresh, kind == .object, !waiting, points.wantsMore, maskAge >= 4 { mask(cg, first: false) }
        // new points only by a mask of this very frame
        points.fresh = kind != .object || maskAge == 0 || fresh
        let old = (at: middle, a: points.a, z: points.z)
        points.step(cg)
        guard let g = points.seenFrame, let half = points.seenHalf else { return box }
        if fresh {
            learn(half)
            let solid = firmCorners(g)
            firm = solid.count
            weak = Set(points.points.filter { p in !solid.contains { simd_distance($0, p.at) < 6 } }.map(\.id))
            boxOnly = kind == .person || (kind == .object && firm < Self.enough)
            return box
        }
        // (covered, Vision may have gone off with what covers it: then its look decides)
        if kind == .object, !waiting { checkAgainstVision(cg) }
        if first == nil { learn(half) }
        let size = min(points.hw, points.hh) * 2 * exp(points.z)
        if waiting {
            points.move(to: old.at, zoom: old.z, turn: old.a)   // stays where it was last seen
            lostFrames += 1
            find(half, cg, size: size)
            return box
        }
        // it holds when the points agree and the picture under them still looks like the subject
        let mine = points.look(half, at: middle, a: points.a, z: points.z)
        let like = score(mine)
        let agree = points.agreement > 0.5 && points.lostFrames == 0
        let ok = agree && like > (kind == .face ? 0.35 : 0.5) * usual
        bad = ok ? max(0, bad - 1) : bad + (like < 0.3 * usual ? 2 : 1)
        sure = bad < 2
        points.adds = ok
        if ok, like > 0.7 * usual {
            good = (middle, points.a, points.z)
            usual += (min(like, 1) - usual) * 0.05
            if like > 0.75 * usual, frames % 6 == 0, let mine {
                recent.append(mine)
                if recent.count > 8 { recent.removeFirst() }
            }
        }
        lostFrames = sure ? 0 : lostFrames + 1
        if kind == .face, frames % 15 == 0 || !sure, let f = faceNow(cg, within: 1.3 * size) {
            if simd_length(f.at - middle) > 0.16 * size || abs(f.z - points.z) > 0.3 {
                points.move(to: f.at, zoom: f.z)
                points.repick()
                bad = 1
                aimVision()
            } else if agree {
                bad = 0
                sure = true
                lostFrames = 0
            }
        }
        if bad >= 5 {
            waiting = true
            calm = 0
            sure = false
            good0 = good
            if let q = good { points.move(to: q.at, zoom: q.z, turn: q.a) } else { points.move(to: middle) }
        } else if ok, kind != .face {
            settle(half, like, size: size)
        }
        return box
    }

    /// The picture cut to another shot: the likeliest same subject near where it was, then all over again.
    func cut(_ cg: CGImage) {
        vision.cut(cg)
        let b = Self.flipped(vision.box)
        box0 = b
        points = PointFollower(box: b, size: CGSize(width: W, height: H))
        kind = .surface
        boxOnly = false
        face0 = nil
        person0 = nil
        lastPerson = nil
        clothes = nil
        first = nil
        good = nil
        good0 = nil
        settling = 0
        recent = []
        usual = 0.9
        (frames, bad, strange, lostFrames, calm, checkAt) = (0, 0, 0, 0, 0, 0)
        waiting = false
        sure = true
    }

    /// Corners in the area firm enough to hold on to (pixels).
    private func firmCorners(_ g: GrayImage) -> [SIMD2<Float>] {
        let w = 1.8 * points.hw, h = 1.8 * points.hh
        let r = CGRect(x: points.cx - w / 2, y: points.cy - h / 2, width: w, height: h)
        return g.corners(in: r, cells: 9, threshold: Self.firmness * (points.grainy ? 5 : 1)).filter { points.belongs?($0) ?? true }
    }

    // MARK: A thing that moves by itself

    private var apart = SIMD2<Double>(0, 0)
    private var checkAt = 0
    /// When Vision's box and the points part, what stands in front says which of them is on the thing.
    private func checkAgainstVision(_ cg: CGImage) {
        guard vision.confidence > 0.6 else { return }
        if frames == 1 { apart = seen - middle }
        let size = min(points.hw, points.hh) * 2 * exp(points.z)
        let d = seen - middle - apart * exp(points.z)
        guard simd_length(d) > 0.18 * size, frames >= checkAt else { return }
        checkAt = frames + 4
        guard let things = Things(cg), let m = things.most(in: Self.flipped(vision.box)), m.fills > 0.35 else { return }
        let used = points.points.filter(\.used)
        let on = used.filter { things.at(Double($0.at.x) / W, Double($0.at.y) / H) == m.label }.count
        guard Double(on) < 0.6 * Double(used.count) || used.isEmpty else { return }
        let grown: Double = Double(vision.box.width * vision.box.height) / Double(box0.width * box0.height)
        let z: Double = Foundation.log(grown) / 2
        points.move(to: seen - apart * exp(z), zoom: z, turn: 0)
        mask(cg, first: false)
        points.repick()
        first = nil
        bad = 0
        sure = true
    }

    // MARK: By Vision's box alone

    private var clothes: ColorPrint?
    private var lastPerson: CGRect?
    private var strange = 0

    private func stepByBox(_ cg: CGImage, _ was: CGRect) {
        // the box's own steps, so where it was placed at the start doesn't matter
        let now = vision.box
        let grown: Double = Double(now.width * now.height) / Double(was.width * was.height)
        let z: Double = Foundation.log(grown) / 2
        points.move(to: middle + SIMD2(Double(now.midX - was.midX) * W, Double(was.midY - now.midY) * H), zoom: points.z + z)
        sure = vision.confidence > 0.5
        checkPerson(cg)
        lostFrames = max(vision.lostFrames, strange >= 3 ? strange : 0)
    }

    /// Now and then the people in the frame are looked at. A box with nobody in it, and other colors (it went off
    /// with whatever passed in front), goes back to the one who is near where it was.
    private func checkPerson(_ cg: CGImage) {
        guard let p0 = person0, frames % 6 == 0 || strange > 0 else { return }
        let old = lastPerson ?? personBox0
        let now = people(cg, half: halfBody)
        if let p = Self.nearest(now, vision.box), Analyzer.iou(p, vision.box) > 0.3 {
            strange = 0
            lastPerson = vision.box
            return
        }
        // a person can be there and not be recognized: their colors still are
        if strange == 0 || strange == 2, let c = clothes, let n = ColorPrint(cg, box: Self.flipped(vision.box)), c.likeness(n) > 0.75 {
            strange = 0
            return
        }
        strange += 1
        guard strange >= 3 else { return }
        sure = false
        let reach = max(old.width, old.height) * min(0.6 + 0.02 * CGFloat(strange), 1.4)
        func far(_ r: CGRect) -> CGFloat {
            let dx: CGFloat = r.midX - old.midX, dy: CGFloat = r.midY - old.midY
            return (dx * dx + dy * dy).squareRoot()
        }
        let near = now.filter { far($0) < reach && $0.height > old.height * 0.45 && $0.height < old.height * 2.2 }
        guard let p = near.min(by: { far($0) < far($1) }) else { return }
        // the box sits on them as it did on the picked frame
        let s: CGFloat = (p.width / p0.width + p.height / p0.height) / 2
        let w = personBox0.width * s, h = personBox0.height * s
        let x: CGFloat = p.midX + (personBox0.midX - p0.midX) * s - w / 2
        let y: CGFloat = p.midY + (personBox0.midY - p0.midY) * s - h / 2
        let b = CGRect(x: x, y: y, width: w, height: h)
        vision.restart(b)
        lastPerson = b
        strange = 0
        let zoom: Double = Foundation.log(Double(s))
        points.move(to: SIMD2(Double(b.midX) * W, Double(1 - b.midY) * H), zoom: zoom)
    }

    // MARK: Covered or gone

    private func faceNow(_ cg: CGImage, within reach: Double) -> (at: SIMD2<Double>, z: Double)? {
        guard let f0 = face0 else { return nil }
        // plain Doubles throughout: older compilers can't pick between the CGFloat and Double math here
        let h0 = Double(f0.height), x0 = Double(f0.midX), y0 = Double(f0.midY)
        let h: Double = h0 * exp(points.z)
        func far(_ f: CGRect) -> Double {
            let dx: Double = Double(f.midX) - points.cx, dy: Double = Double(f.midY) - points.cy
            return (dx * dx + dy * dy).squareRoot()
        }
        let near = faces(cg).filter { f in
            let now = Double(f.height)
            return now > 0.45 * h && now < 2.2 * h && far(f) < reach
        }
        guard let f = near.min(by: { far($0) < far($1) }) else { return nil }
        let k: Double = Double(f.height) / h0
        let c: Double = cos(points.a) * k, s: Double = sin(points.a) * k
        let off = SIMD2<Double>(c * x0 - s * y0, s * x0 + c * y0)
        return (SIMD2<Double>(Double(f.midX), Double(f.midY)) - off, Foundation.log(k))
    }

    /// The face detector, Vision's box and the look of the place say when it is back.
    private func find(_ g: GrayImage, _ cg: CGImage, size: Double) {
        sure = false
        if kind == .face, let f = faceNow(cg, within: 2 * size) {
            calm = simd_length(f.at - middle) < 0.12 * size ? calm + 1 : 0
            points.move(to: f.at, zoom: f.z)
            if calm >= 3 { back() }
            return
        }
        guard let rough else { return }
        // a rough look around first (small patches), then closer
        var best: (s: Float, c: SIMD2<Double>, z: Double, a: Double) = (0, middle, points.z, points.a)
        let here = middle, a0 = points.a, z0 = points.z
        let reach = min(0.35 + 0.05 * Double(lostFrames), 1.6) * size, step = max(4, size / 8)
        for t in [-0.2, 0, 0.2] {
            for k in [-0.15, 0.05] {
                for y in stride(from: -reach, through: reach, by: step) {
                    for x in stride(from: -reach, through: reach, by: step) {
                        let c = here + SIMD2(x, y)
                        guard c.x > 0, c.y > 0, c.x < W, c.y < H,
                              let p = points.look(g, at: c, a: a0 + t, z: z0 + k, n: 8) else { continue }
                        let s = Self.dot(p, rough)
                        if s > best.s { best = (s, c, z0 + k, a0 + t) }
                    }
                }
            }
        }
        // the best of that, right where it was, and where Vision has it
        let found = closer(g, from: [(best.c, best.z, best.a), (here, z0, a0), (seen, z0, a0)], step: step / 2)
        calm = found.s > 0.72 * usual ? calm + 1 : 0
        if calm >= 2 {
            points.move(to: found.c, zoom: found.z, turn: found.a)
            back()
            settling = 24
        }
    }

    /// The spot around `from` that looks most like the subject, in smaller and smaller steps (pixels).
    private func closer(_ g: GrayImage, from: [(c: SIMD2<Double>, z: Double, a: Double)], step: Double)
        -> (s: Float, c: SIMD2<Double>, z: Double, a: Double) {
        var best: (s: Float, c: SIMD2<Double>, z: Double, a: Double) = (-1, middle, points.z, points.a)
        func attempt(_ c: SIMD2<Double>, _ z: Double, _ a: Double) {
            let s = score(points.look(g, at: c, a: a, z: z))
            if s > best.s { best = (s, c, z, a) }
        }
        for f in from { attempt(f.c, f.z, f.a) }
        var d = step
        for _ in 0..<5 {
            let b = best
            for v in [SIMD2(d, 0), SIMD2(-d, 0), SIMD2(0, d), SIMD2(0, -d)] { attempt(b.c + v, b.z, b.a) }
            for q in [0.06, -0.06] {
                attempt(b.c, b.z + q, b.a)
                attempt(b.c, b.z, b.a + q)
            }
            d *= 0.6
        }
        return best
    }

    /// Frames left in which a place found again is still corrected: it may have been found half covered.
    private var settling = 0
    private func settle(_ g: GrayImage, _ like: Float, size: Double) {
        guard settling > 0 else { return }
        settling -= 1
        guard settling % 4 == 0 else { return }
        let here = (c: middle, z: points.z, a: points.a)
        var from = [here]
        // also as it was before it got covered: around here, at its old size and turn
        if let q = good0 {
            from.append((q.at, q.z, q.a))
            from.append((middle, q.z, q.a))
        }
        let b = closer(g, from: from, step: size / 8)
        guard b.s > like + 0.04 else { return }
        points.move(to: b.c, zoom: b.z, turn: b.a)
        points.repick()
        aimVision()
    }
    private var good0: (at: SIMD2<Double>, a: Double, z: Double)?

    private func back() {
        waiting = false
        points.hold = false
        points.belongs = nil
        points.repick()
        bad = 1
        sure = true
        lostFrames = 0
        aimVision()
    }
}
