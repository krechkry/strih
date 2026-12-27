import CoreGraphics
import Foundation

// A drawn mask of several shapes (iOS 1.6 13, Krystof 2026-12-26: "I want to draw more shapes in Draw mode. The
// operation between them is Merge."). The mask keeps what is inside any of them: they overlap without holes, however
// many there are and whichever way they were drawn. Feather and Invert belong to the whole mask.
//
// In the file the first shape stays where it always was (`points`, `closed`), the others are in `moreShapes`, which is
// there only when there are some. A project that shows more than one asks for `crop.shapes` (ProjectFormat): older
// versions would play only the first one.
//
// Shapes that cross are merged into one with a clean outline as soon as the finger lifts (`CurveMerge`).
//
// With keyframes a mask has the same shapes with the same points on all of them, only their places differ. So adding or
// deleting a point or a shape happens on every keyframe (`Keyframed.editCurve`), and the mask goes on moving.

/// One shape of a drawn mask.
struct CropShape: Codable, Hashable {
    var extra = Extra()
    var points: [CropPoint]
    /// Finished. An open one gets the next tapped point after its last one.
    var closed: Bool
    /// The empty middle of a ring: it is cut out of the last shape before it that isn't a hole. nil: a shape.
    var hole: Bool?

    init(points: [CropPoint], closed: Bool) { (self.points, self.closed) = (points, closed) }

    enum CodingKeys: String, CodingKey { case extra, points, closed, hole }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        points = try c.decode([CropPoint].self, forKey: .points)
        closed = (try? c.decodeIfPresent(Bool.self, forKey: .closed)) ?? (points.count >= 3)
        hole = try? c.decodeIfPresent(Bool.self, forKey: .hole)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// It has an inside: something to keep.
    var drawn: Bool { points.count >= 3 }
    /// It still waits for its next point.
    var open: Bool { !closed || !drawn }
    var isHole: Bool { hole == true }
    /// The points where a Smooth line has a corner.
    var corners: Set<Int> { Set(points.indices.filter { points[$0].isCorner }) }

    /// A shape with the holes cut out of it (their places in the list).
    struct Region: Equatable {
        var outline: Int
        var holes: [Int]
    }

    static func regions(_ all: [CropShape]) -> [Region] { regions(holes: all.map(\.isHole)) }

    static func regions(holes: [Bool]) -> [Region] {
        var out: [Region] = []
        for (n, hole) in holes.enumerated() {
            if hole, !out.isEmpty { out[out.count - 1].holes.append(n) } else { out.append(Region(outline: n, holes: [])) }
        }
        return out
    }

    /// Between two keyframes: a shape moves when both have the same points in it.
    static func mix(_ a: [CropShape], _ b: [CropShape], _ f: Double) -> [CropShape] {
        a.enumerated().map { n, from in
            guard n < b.count, b[n].points.count == from.points.count else { return from }
            var s = from
            s.points = zip(from.points, b[n].points).map { $0.at($0.x + ($1.x - $0.x) * f, $0.y + ($1.y - $0.y) * f) }
            return s
        }
    }
}

/// A change of which shapes and points a drawn mask has. (Moving a point isn't one, that belongs to one keyframe.)
enum CurveEdit {
    /// One more shape: a whole one drawn with a finger, or the first point of one being tapped together.
    case add(CropShape)
    /// The next point of an open shape.
    case append(CropPoint, shape: Int)
    case close(shape: Int)
    /// A point put on a finished line at index `at`, `along` (0...1) the side it was tapped on.
    case insert(CropPoint, shape: Int, at: Int, along: Double)
    /// A finished shape left with less than three points has no inside any more: all of it goes.
    case remove(shape: Int, at: Int)
}

extension CropRect {
    /// All the shapes of the drawn mask, in the order they were drawn.
    var shapes: [CropShape] {
        get { (points.isEmpty ? [] : [CropShape(points: points, closed: closed)]) + (moreShapes ?? []).filter { !$0.points.isEmpty } }
        set {
            let all = newValue.filter { !$0.points.isEmpty }
            points = all.first?.points ?? []
            closed = all.first?.closed ?? false
            moreShapes = all.count > 1 ? Array(all.dropFirst()) : nil
        }
    }

    /// The change made here. `placed`: the new point goes exactly where it says. On the other keyframes of the mask it
    /// goes to the same part of the line, so what they show stays.
    mutating func apply(_ e: CurveEdit, placed: Bool = true) {
        var all = shapes
        switch e {
        case .add(let s):
            all.append(s)
        case .append(let p, let s):
            guard all.indices.contains(s) else { return }
            all[s].points.append(p)
            all[s].closed = false
        case .close(let s):
            guard all.indices.contains(s) else { return }
            all[s].closed = true
        case .insert(let p, let s, let at, let along):
            guard all.indices.contains(s), at > 0, at <= all[s].points.count else { return }
            var new = p
            if !placed {
                let q = CropCurve.point(all[s].points.map { CGPoint(x: $0.x, y: $0.y) }, side: at - 1, along: along, choppy: choppy,
                                        corners: all[s].corners)
                (new.x, new.y) = (Double(q.x), Double(q.y))
            }
            all[s].points.insert(new, at: at)
        case .remove(let s, let at):
            guard all.indices.contains(s), all[s].points.indices.contains(at) else { return }
            let finished = !all[s].open
            all[s].points.remove(at: at)
            if finished && !all[s].drawn {
                // (its holes with it)
                let holes = CropShape.regions(all).first { $0.outline == s }?.holes ?? []
                for n in ([s] + holes).sorted(by: >) { all.remove(at: n) }
            }
        }
        shapes = all
    }

    /// `e`, made on a keyframe that shows `other`, means the same thing here.
    /// What it keeps is drawn as more than one shape, or with corners in a Smooth line: older versions would show it wrong.
    var needsShapes: Bool {
        guard kind == .curve else { return false }
        return moreShapes?.contains(where: \.drawn) == true || (!choppy && points.count >= 3 && points.contains(where: \.isCorner))
    }

    fileprivate func matches(_ other: CropRect, for e: CurveEdit) -> Bool {
        let mine = shapes, theirs = other.shapes
        guard mine.map(\.isHole) == theirs.map(\.isHole) else { return false }
        switch e {
        case .add: return true
        case .append(_, let s), .close(let s), .insert(_, let s, _, _), .remove(let s, _):
            return mine.indices.contains(s) && mine[s].points.count == theirs[s].points.count
        }
    }

    /// The drawn mask starts over (Reset): no shapes, a hard edge, the inside is kept.
    mutating func clearCurve() {
        shapes = []
        guard kind == .curve else { return }
        feather = 0
        grow = nil
        invert = false
    }
}

extension CropCurve {
    /// The place on side `side` (from that point to the next one) of a finished line, `along` 0...1 of it.
    static func point(_ pts: [CGPoint], side: Int, along t: Double, choppy: Bool, corners: Set<Int> = []) -> CGPoint {
        let n = pts.count
        guard n > 0 else { return .zero }
        func at(_ i: Int) -> CGPoint { pts[((i % n) + n) % n] }
        let p1 = at(side), p2 = at(side + 1)
        let t = CGFloat(min(max(t, 0), 1)), u = 1 - t
        guard !choppy, n >= 3 else { return CGPoint(x: p1.x * u + p2.x * t, y: p1.y * u + p2.y * t) }
        let i = ((side % n) + n) % n
        let p0 = corners.contains(i) ? p1 : at(side - 1), p3 = corners.contains((i + 1) % n) ? p2 : at(side + 2)
        func mix(_ v: KeyPath<CGPoint, CGFloat>) -> CGFloat {
            let a = p1[keyPath: v], d = p2[keyPath: v]
            let b = a + (d - p0[keyPath: v]) / 6
            let c = d - (p3[keyPath: v] - a) / 6
            let first: CGFloat = u * u * u * a + 3 * u * u * t * b
            let second: CGFloat = 3 * u * t * t * c + t * t * t * d
            return first + second
        }
        return CGPoint(x: mix(\.x), y: mix(\.y))
    }
}

extension Keyframed {
    /// Shapes and points of the drawn mask added or deleted at time `s`: there, and on every other keyframe of the mask
    /// that has the same ones. One where they already differ (an older project) stays as it is.
    mutating func editCurve(at s: Double, _ e: CurveEdit) {
        guard case .crop(let was) = editedValue(.crop, at: s) else { return }
        // (here first: between two keyframes it starts from what they show now)
        editCrop(at: s) { $0.apply(e) }
        let here = isHere(s)
        for k in keyframes.indices where !here(keyframes[k].t) {
            guard var c = keyframes[k].crop, c.matches(was, for: e) else { continue }
            c.apply(e, placed: false)
            keyframes[k].crop = c
        }
    }

    func shapes(at s: Double) -> [CropShape] {
        guard case .crop(let c) = editedValue(.crop, at: s) else { return [] }
        return c.shapes
    }

    /// Shapes that cross become one with a clean outline (`CurveMerge`), on all keyframes of the mask or on none.
    /// `aspect`: the picture's width / height. `clean`: this shape's own crossings go, too.
    mutating func mergeCurve(aspect: Double, clean: Int? = nil) {
        func merged(_ all: [CropRect]) -> [[CropShape]]? {
            guard let c = all.first, all.allSatisfy({ $0.choppy == c.choppy }) else { return nil }
            return CurveMerge.merged(all.map(\.shapes), choppy: c.choppy, aspect: aspect, clean: clean)
        }
        if keyframes.has(.crop) {
            let keys = keyframes.indices.filter { keyframes[$0].group == .crop }
            guard let new = merged(keys.compactMap { keyframes[$0].crop }) else { return }
            for (k, s) in zip(keys, new) { keyframes[k].crop?.shapes = s }
        } else if var c = crop, let new = merged([c]) {
            c.shapes = new[0]
            crop = c
        }
    }

    /// The drawn mask starts over, on all its keyframes.
    mutating func clearCurve(at s: Double) {
        for k in keyframes.indices {
            guard var c = keyframes[k].crop else { continue }
            c.clearCurve()
            keyframes[k].crop = c
        }
        if !keyframes.has(.crop) { editCrop(at: s) { $0.clearCurve() } }
    }
}
