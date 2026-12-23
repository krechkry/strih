import Foundation
import CoreGraphics

// iOS 1.5 09 Censor Blur (Krystof 2026-12-13, was Mosaic Blur): covers a part of the clip's own picture. The area
// is the whole picture, a rectangle or an ellipse drawn on the preview (it can follow what is under it: the AREA
// moves, the picture stays where it is, unlike an overlay that tracks), every face in the clip (found and followed
// automatically), or whole people (the person cut-out, frame by frame). Squares (pixels) or a blur.
// All areas live on the upright source picture (normalized, top-left origin, like TrackSample), so they stay on the
// face whatever the clip's placement, crop or keyframes do, and preview and export read the same numbers.

enum CensorStyle: String, Codable, CaseIterable {
    case pixels, blur

    var title: String { self == .pixels ? "Squares" : "Blur" }
}

/// The drawn area. `none`: no drawn area (only faces and / or people).
enum CensorArea: String, Codable, CaseIterable {
    case whole, rect, ellipse, none

    var title: String {
        switch self {
        case .whole: return "Whole picture"
        case .rect: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .none: return "None"
        }
    }

    var drawn: Bool { self == .rect || self == .ellipse }
}

/// A box on the upright source picture, normalized, top-left origin (x, y: its top-left corner).
struct CensorBox: Codable, Hashable {
    var extra = Extra()
    var x = 0.35
    var y = 0.2
    var w = 0.3
    var h = 0.35

    init(x: Double = 0.35, y: Double = 0.2, w: Double = 0.3, h: Double = 0.35) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }

    init(_ r: CGRect) { self.init(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)) }

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }

    /// Kept on the picture, at least 2 % each way.
    var tidy: CensorBox {
        let ww = min(max(w, 0.02), 1), hh = min(max(h, 0.02), 1)
        return CensorBox(x: min(max(x, 0), 1 - ww), y: min(max(y, 0), 1 - hh), w: ww, h: hh)
    }
}

/// One shape to cover at a moment (normalized upright source, top-left origin).
struct CensorRegion: Hashable {
    var rect: CGRect
    var ellipse: Bool
}

/// The drawn area followed through the clip (Vision object tracking from the drawn box). Kept with the effect for
/// the footage it was made on: another file, another drawn box or a trim longer than what was followed makes it stale.
struct CensorAreaTrack: Codable, Hashable {
    var extra = Extra()
    var file: String
    var t0: Double
    var t1: Double
    var anchor: Double        // source time the box was drawn at
    var box: CensorBox        // the box it followed
    var samples: [TrackSample]
}

/// Every face found in the clip, each with its own path (source time, normalized upright source boxes).
struct CensorFaceTrack: Codable, Hashable {
    var extra = Extra()
    var file: String
    var t0: Double
    var t1: Double
    var faces: [[TrackSample]]
}

/// Where two eyes are at a moment (normalized upright source, top-left origin): a person's, a cat's or a dog's.
struct EyeSample: Codable, Hashable {
    var extra = Extra()
    var t: Double
    var lx: Double   // one eye
    var ly: Double
    var rx: Double   // the other
    var ry: Double

    var x: Double { (lx + rx) / 2 }
    var y: Double { (ly + ry) / 2 }
    /// How far apart the eyes are (normalized, roughly: only for telling subjects apart).
    var size: Double { max(hypot(rx - lx, ry - ly), 0.005) }

    static func mix(_ a: EyeSample, _ b: EyeSample, _ f: Double, t: Double) -> EyeSample {
        EyeSample(t: t, lx: a.lx + (b.lx - a.lx) * f, ly: a.ly + (b.ly - a.ly) * f,
                  rx: a.rx + (b.rx - a.rx) * f, ry: a.ry + (b.ry - a.ry) * f)
    }
}

/// Every pair of eyes found in the clip, one path each (Censor stripe).
struct CensorEyeTrack: Codable, Hashable {
    var extra = Extra()
    var file: String
    var t0: Double
    var t1: Double
    var eyes: [[EyeSample]]
}

/// One bar over a pair of eyes, in Core Image pixels (y up): its middle, length along the eye line, thickness
/// and turn (radians, counter-clockwise).
struct EyeBar: Hashable {
    var center: CGPoint
    var length: CGFloat
    var thickness: CGFloat
    var angle: CGFloat
}

/// What an analysis covers against what plays now.
enum CensorTrackState: Equatable {
    case none, ready, stale
}

struct CensorFX: Codable, Hashable {
    var extra = Extra()
    var blockSize = 0.3        // 0...1 strength: square size or blur radius
    var style = CensorStyle.pixels
    var area = CensorArea.whole
    var box = CensorBox()
    var anchor = 0.0           // source time the followed box was placed at (tracking starts there)
    var track = false          // the drawn area follows what is under it
    var target: CensorBox?     // iOS 1.5 11: what to follow, picked apart from the area (nil: what is under the area)
    var boxAt: Double?         // source time the area was placed at when it follows a target of its own (nil: anchor)
    var scale = false          // the area grows and shrinks with what it follows (off: it keeps its size)
    var feather = 0.2          // 0...1 soft edge of the areas
    var faces = false          // every face in the clip
    var people = false         // whole people (person cut-out)
    var eyes = false           // Censor stripe: a bar over the eyes of every person, cat and dog
    var eyeBlur = false        // iOS 1.5 11: squares or blur only over the eyes (the same eyes as the bar)
    var barThickness = 0.4     // 0...1 how tall the bar is (for the eyes' distance)
    var barWidth = 0.4         // 0...1 how far past the eyes it reaches
    var barColor = RGBA.black
    var areaTrack: CensorAreaTrack?
    var faceTrack: CensorFaceTrack?
    var eyeTrack: CensorEyeTrack?

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = CensorFX()
        blockSize = (try? c.decodeIfPresent(Double.self, forKey: .blockSize)) ?? base.blockSize
        style = (try? c.decodeIfPresent(CensorStyle.self, forKey: .style)) ?? base.style
        area = (try? c.decodeIfPresent(CensorArea.self, forKey: .area)) ?? base.area
        box = (try? c.decodeIfPresent(CensorBox.self, forKey: .box)) ?? base.box
        anchor = (try? c.decodeIfPresent(Double.self, forKey: .anchor)) ?? base.anchor
        track = (try? c.decodeIfPresent(Bool.self, forKey: .track)) ?? base.track
        target = try? c.decodeIfPresent(CensorBox.self, forKey: .target)
        boxAt = try? c.decodeIfPresent(Double.self, forKey: .boxAt)
        scale = (try? c.decodeIfPresent(Bool.self, forKey: .scale)) ?? base.scale
        feather = (try? c.decodeIfPresent(Double.self, forKey: .feather)) ?? base.feather
        faces = (try? c.decodeIfPresent(Bool.self, forKey: .faces)) ?? base.faces
        people = (try? c.decodeIfPresent(Bool.self, forKey: .people)) ?? base.people
        eyes = (try? c.decodeIfPresent(Bool.self, forKey: .eyes)) ?? base.eyes
        eyeBlur = (try? c.decodeIfPresent(Bool.self, forKey: .eyeBlur)) ?? base.eyeBlur
        barThickness = (try? c.decodeIfPresent(Double.self, forKey: .barThickness)) ?? base.barThickness
        barWidth = (try? c.decodeIfPresent(Double.self, forKey: .barWidth)) ?? base.barWidth
        barColor = (try? c.decodeIfPresent(RGBA.self, forKey: .barColor)) ?? base.barColor
        eyeTrack = try? c.decodeIfPresent(CensorEyeTrack.self, forKey: .eyeTrack)
        areaTrack = try? c.decodeIfPresent(CensorAreaTrack.self, forKey: .areaTrack)
        faceTrack = try? c.decodeIfPresent(CensorFaceTrack.self, forKey: .faceTrack)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// The settings to remember for next time (the analyses belong to one clip).
    var remembered: CensorFX {
        var n = self
        n.areaTrack = nil
        n.faceTrack = nil
        n.eyeTrack = nil
        n.eyes = false
        n.eyeBlur = false
        n.track = false
        n.target = nil
        n.boxAt = nil
        n.faces = false
        n.people = false
        if !n.area.drawn { n.area = .whole }
        return n
    }

    /// The whole picture, untouched by any area (the plain full-frame censor, as Mosaic Blur always was).
    var coversWhole: Bool { area == .whole }

    /// Nothing to cover at all.
    var coversNothing: Bool { area == .none && !faces && !people && !eyes && !eyeBlur }

    /// Censor Bar (iOS 1.5 11, "Cenzura 2"): the same settings read as the bar over the eyes alone.
    var asBar: CensorFX {
        var n = self
        n.area = .none
        n.faces = false
        n.people = false
        n.eyeBlur = false
        n.track = false
        n.eyes = true
        return n
    }

    /// An old Censor Blur that was only the bar over the eyes (before the bar became its own effect).
    var onlyBar: Bool { eyes && area == .none && !faces && !people && !eyeBlur }

    /// The box the tracker follows: the picked target, or the area itself.
    var followed: CensorBox { target ?? box }

    /// Where the area was placed (the moment its offset from the followed thing is measured at).
    var placedAt: Double { target == nil ? anchor : (boxAt ?? anchor) }

    // MARK: Analyses against what plays

    /// Half a frame of slack at both ends (like Magic Mask).
    static let reach = 0.08

    func areaState(file: String, t0: Double, t1: Double) -> CensorTrackState {
        guard let tr = areaTrack else { return .none }
        if tr.file != file || tr.box != followed || abs(tr.anchor - anchor) > 1e-3 { return .stale }
        if t0 < tr.t0 - Self.reach || t1 > tr.t1 + Self.reach { return .stale }
        return .ready
    }

    func faceState(file: String, t0: Double, t1: Double) -> CensorTrackState {
        guard let tr = faceTrack else { return .none }
        if tr.file != file { return .stale }
        if t0 < tr.t0 - Self.reach || t1 > tr.t1 + Self.reach { return .stale }
        return .ready
    }

    func eyeState(file: String, t0: Double, t1: Double) -> CensorTrackState {
        guard let tr = eyeTrack else { return .none }
        if tr.file != file { return .stale }
        if t0 < tr.t0 - Self.reach || t1 > tr.t1 + Self.reach { return .stale }
        return .ready
    }

    /// The eye bars at source time `s` on an upright picture of `size` pixels (Core Image, y up).
    func eyeBars(at s: Double, file: String?, size: CGSize) -> [EyeBar] {
        guard eyes else { return [] }
        return eyesNow(at: s, file: file).map { CensorEyes.bar($0, size: size, thickness: barThickness, width: barWidth) }
    }

    /// Every pair of eyes seen around source time `s`.
    func eyesNow(at s: Double, file: String?) -> [EyeSample] {
        guard let tr = eyeTrack, let file, tr.file == file else { return [] }
        return tr.eyes.compactMap { path in
            guard let first = path.first, let last = path.last,
                  s >= first.t - CensorFaces.hold, s <= last.t + CensorFaces.hold else { return nil }
            return CensorEyes.sample(path, at: s)
        }
    }

    /// Eyes only (iOS 1.5 11): a soft ellipse over each pair of eyes, on an upright picture of `size` pixels.
    func eyeAreas(at s: Double, file: String?, size: CGSize) -> [CGRect] {
        guard eyeBlur else { return [] }
        return eyesNow(at: s, file: file).map { CensorEyes.area($0, size: size) }
    }

    // MARK: Areas at a moment

    /// The drawn area at source time `s`: moved the way the followed thing moved since the area was placed (and
    /// grown or shrunk with it only when `scale` is on), when followed and the analysis fits; else where it was drawn.
    func areaBox(at s: Double, file: String?) -> CGRect {
        moved(box, from: placedAt, to: s, file: file)
    }

    /// The picked target at source time `s` (where the tracker sees it), nil when the area follows itself.
    func targetBox(at s: Double, file: String?) -> CGRect? {
        guard let target else { return nil }
        return moved(target, from: anchor, to: s, file: file)
    }

    private func moved(_ b: CensorBox, from ref: Double, to s: Double, file: String?) -> CGRect {
        guard track, let tr = areaTrack, let file, tr.file == file, tr.box == followed, abs(tr.anchor - anchor) < 1e-3,
              let now = CensorFX.sample(tr.samples, at: s), let then = CensorFX.sample(tr.samples, at: ref)
        else { return b.rect }
        var w = b.w, h = b.h
        if scale {
            // one ratio for both sides (the tracker's box breathes unevenly), kept within reason
            let k = min(max(sqrt((now.w * now.h) / max(then.w * then.h, 1e-8)), 0.33), 3)
            w *= k
            h *= k
        }
        let cx = b.x + b.w / 2 + (now.x - then.x), cy = b.y + b.h / 2 + (now.y - then.y)
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// The face boxes at source time `s` (each a little bigger than the face Vision finds, to cover hair and chin).
    func faceBoxes(at s: Double, file: String?) -> [CGRect] {
        guard faces, let tr = faceTrack, let file, tr.file == file else { return [] }
        return tr.faces.compactMap { path in
            guard let first = path.first, let last = path.last,
                  s >= first.t - CensorFaces.hold, s <= last.t + CensorFaces.hold,
                  let b = CensorFX.sample(path, at: s) else { return nil }
            return CensorFaces.cover(b)
        }
    }

    /// Every shape to cover at source time `s` on an upright picture of `size` pixels (the whole picture and
    /// people are not shapes, see `coversWhole` and `people`).
    func regions(at s: Double, file: String?, size: CGSize) -> [CensorRegion] {
        var out: [CensorRegion] = []
        if area.drawn { out.append(CensorRegion(rect: areaBox(at: s, file: file), ellipse: area == .ellipse)) }
        out += faceBoxes(at: s, file: file).map { CensorRegion(rect: $0, ellipse: true) }
        out += eyeAreas(at: s, file: file, size: size).map { CensorRegion(rect: $0, ellipse: true) }
        return out
    }

    /// A path at `s`, eased between its samples (held at the ends).
    static func sample(_ path: [TrackSample], at s: Double) -> TrackSample? {
        guard let first = path.first, let last = path.last else { return nil }
        if s <= first.t { return first }
        if s >= last.t { return last }
        var lo = 0, hi = path.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if path[mid].t <= s { lo = mid } else { hi = mid }
        }
        let a = path[lo], b = path[hi]
        let f = (s - a.t) / max(b.t - a.t, 1e-9)
        return TrackSample(t: s, x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f,
                           w: a.w + (b.w - a.w) * f, h: a.h + (b.h - a.h) * f)
    }
}

// MARK: Faces (pure)

/// Joins the faces found frame by frame into one path per face.
enum CensorFaces {
    /// How long a face stays covered past its last sighting (a turned head, a blink of the detector).
    static let hold = 0.4
    /// How far apart two sightings may be and still be the same face (seconds).
    static let gap = 0.6

    /// A face box made bigger for the censor: wider by a third, taller by a half (forehead, hair, chin), the
    /// middle a little higher.
    static func cover(_ b: TrackSample) -> CGRect {
        let w = b.w * 1.35, h = b.h * 1.5
        let cy = b.y - b.h * 0.08
        return CGRect(x: b.x - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// Frames of found faces (time, boxes as TrackSample centers) to paths: each face joins the path whose last
    /// box is nearest (centers closer than the face's size), a face nobody claims starts a new path. Paths with a
    /// single sighting are kept (a short glimpse is still a face).
    static func link(_ frames: [(t: Double, boxes: [TrackSample])]) -> [[TrackSample]] {
        var paths: [[TrackSample]] = []
        for f in frames.sorted(by: { $0.t < $1.t }) {
            var taken = Set<Int>()
            // biggest faces first: they are the surest
            for b in f.boxes.sorted(by: { $0.w * $0.h > $1.w * $1.h }) {
                var best: (i: Int, d: Double)?
                for (i, p) in paths.enumerated() where !taken.contains(i) {
                    guard let last = p.last, f.t - last.t <= gap, f.t > last.t else { continue }
                    let d = hypot(b.x - last.x, b.y - last.y)
                    let size = max(max(b.w, b.h), max(last.w, last.h))
                    let ratio = (b.w * b.h) / max(last.w * last.h, 1e-6)
                    guard d < size, ratio > 0.4, ratio < 2.5 else { continue }
                    if best == nil || d < best!.d { best = (i, d) }
                }
                var s = b
                s.t = f.t
                if let best {
                    paths[best.i].append(s)
                    taken.insert(best.i)
                } else {
                    paths.append([s])
                    taken.insert(paths.count - 1)
                }
            }
        }
        return paths.map(smooth)
    }

    /// A light moving average (3 sightings), so the box doesn't jitter with the detector.
    static func smooth(_ p: [TrackSample]) -> [TrackSample] {
        guard p.count > 2 else { return p }
        return p.indices.map { i in
            let lo = max(0, i - 1), hi = min(p.count - 1, i + 1)
            let part = p[lo...hi]
            let n = Double(part.count)
            return TrackSample(t: p[i].t, x: part.map(\.x).reduce(0, +) / n, y: part.map(\.y).reduce(0, +) / n,
                               w: part.map(\.w).reduce(0, +) / n, h: part.map(\.h).reduce(0, +) / n)
        }
    }
}

// MARK: Eyes (pure)

/// Censor stripe: pairs of eyes joined into paths, and the bar over them.
enum CensorEyes {
    /// The bar over eyes `e` on a picture of `size` pixels: along the line through both eyes (turned with the
    /// head), as long as 1.6 to 2.8 times the eyes' distance, as tall as 0.3 to 1.1 times it.
    static func bar(_ e: EyeSample, size: CGSize, thickness: Double, width: Double) -> EyeBar {
        let w = Double(size.width), h = Double(size.height)
        // pixels, y up
        let ax = e.lx * w, ay = (1 - e.ly) * h, bx = e.rx * w, by = (1 - e.ry) * h
        var dx = bx - ax, dy = by - ay
        if dx < 0 { dx = -dx; dy = -dy }   // the same bar whichever eye is "left"
        let d = max(hypot(dx, dy), 1)
        let k = min(max(width, 0), 1), t = min(max(thickness, 0), 1)
        return EyeBar(center: CGPoint(x: (ax + bx) / 2, y: (ay + by) / 2),
                      length: CGFloat(d * (1.6 + 1.2 * k)), thickness: CGFloat(d * (0.3 + 0.8 * t)),
                      angle: CGFloat(atan2(dy, dx)))
    }

    /// The patch over eyes `e` for Eyes only (normalized, top-left origin, on a picture of `size` pixels): an
    /// upright box around the turned band over both eyes, 2.4 times the eyes' distance long, 1.1 times it tall.
    static func area(_ e: EyeSample, size: CGSize) -> CGRect {
        let w = max(Double(size.width), 1), h = max(Double(size.height), 1)
        let dx = (e.rx - e.lx) * w, dy = (e.ry - e.ly) * h
        let d = max(hypot(dx, dy), 1)
        let a = atan2(dy, dx)
        let len = d * 2.4, tall = d * 1.1
        let bw = abs(cos(a)) * len + abs(sin(a)) * tall, bh = abs(sin(a)) * len + abs(cos(a)) * tall
        let cx = e.x * w, cy = e.y * h
        return CGRect(x: (cx - bw / 2) / w, y: (cy - bh / 2) / h, width: bw / w, height: bh / h)
    }

    /// A path at `s`, eased between its samples (held at the ends).
    static func sample(_ path: [EyeSample], at s: Double) -> EyeSample? {
        guard let first = path.first, let last = path.last else { return nil }
        if s <= first.t { return first }
        if s >= last.t { return last }
        var lo = 0, hi = path.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if path[mid].t <= s { lo = mid } else { hi = mid }
        }
        let a = path[lo], b = path[hi]
        return EyeSample.mix(a, b, (s - a.t) / max(b.t - a.t, 1e-9), t: s)
    }

    /// Frames of found eye pairs to paths, the same way as faces (`CensorFaces.link`): nearest pair within a few
    /// eye distances, similar size, a pair nobody claims starts a new path. Each pair keeps its eyes in the same
    /// order as the path's last one, so the bar never flips.
    static func link(_ frames: [(t: Double, pairs: [EyeSample])]) -> [[EyeSample]] {
        var paths: [[EyeSample]] = []
        for f in frames.sorted(by: { $0.t < $1.t }) {
            var taken = Set<Int>()
            for e in f.pairs.sorted(by: { $0.size > $1.size }) {
                var best: (i: Int, d: Double)?
                for (i, p) in paths.enumerated() where !taken.contains(i) {
                    guard let last = p.last, f.t - last.t <= CensorFaces.gap, f.t > last.t else { continue }
                    let d = hypot(e.x - last.x, e.y - last.y)
                    let ratio = e.size / last.size
                    guard d < 2.5 * max(e.size, last.size), ratio > 0.5, ratio < 2 else { continue }
                    if best == nil || d < best!.d { best = (i, d) }
                }
                var s = e
                s.t = f.t
                if let best {
                    let last = paths[best.i][paths[best.i].count - 1]
                    // the eye nearer to the last "left" eye is "left" again
                    if hypot(s.lx - last.lx, s.ly - last.ly) > hypot(s.rx - last.lx, s.ry - last.ly) {
                        s = EyeSample(t: s.t, lx: s.rx, ly: s.ry, rx: s.lx, ry: s.ly)
                    }
                    paths[best.i].append(s)
                    taken.insert(best.i)
                } else {
                    paths.append([s])
                    taken.insert(paths.count - 1)
                }
            }
        }
        return paths.map(smooth)
    }

    /// A light moving average (3 sightings), so the bar doesn't jitter.
    static func smooth(_ p: [EyeSample]) -> [EyeSample] {
        guard p.count > 2 else { return p }
        return p.indices.map { i in
            let part = p[max(0, i - 1)...min(p.count - 1, i + 1)]
            let n = Double(part.count)
            return EyeSample(t: p[i].t, lx: part.map(\.lx).reduce(0, +) / n, ly: part.map(\.ly).reduce(0, +) / n,
                             rx: part.map(\.rx).reduce(0, +) / n, ry: part.map(\.ry).reduce(0, +) / n)
        }
    }
}

// MARK: Geometry (pure)

enum CensorGeometry {
    /// A normalized upright box (top-left origin) in Core Image pixels (y up) on an upright picture of `size`.
    static func pixels(_ r: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
    }
}

// MARK: Steady path (pure)

/// iOS 1.5 11 (Krystof 2026-12-14: the followed area "keeps resizing and jumping"): the tracker's path made calm
/// before the area rides on it. A median over a few frames drops one-frame jumps (the tracker grabbing something
/// else for a moment), then a moving average over a short time smooths the shake. The size gets a longer average:
/// it only matters when the area grows and shrinks with what it follows.
enum CensorPath {
    static func steady(_ p: [TrackSample], spike: Int = 2, move: Double = 0.2, size: Double = 0.6) -> [TrackSample] {
        guard p.count > 2 else { return p }
        let s = p.sorted { $0.t < $1.t }
        func median(_ v: [Double], _ i: Int) -> Double {
            let part = v[max(0, i - spike)...min(v.count - 1, i + spike)].sorted()
            return part[part.count / 2]
        }
        let xs = s.map(\.x), ys = s.map(\.y), ws = s.map(\.w), hs = s.map(\.h)
        let mx = xs.indices.map { median(xs, $0) }, my = ys.indices.map { median(ys, $0) }
        let mw = ws.indices.map { median(ws, $0) }, mh = hs.indices.map { median(hs, $0) }
        let ts = s.map(\.t)
        func average(_ v: [Double], _ i: Int, _ r: Double) -> Double {
            var lo = i, hi = i
            while lo > 0, ts[i] - ts[lo - 1] <= r { lo -= 1 }
            while hi < v.count - 1, ts[hi + 1] - ts[i] <= r { hi += 1 }
            // the same reach both ways, so the ends don't drift
            let k = min(i - lo, hi - i)
            let part = v[(i - k)...(i + k)]
            return part.reduce(0, +) / Double(part.count)
        }
        return s.indices.map { i in
            TrackSample(t: ts[i], x: average(mx, i, move), y: average(my, i, move),
                        w: average(mw, i, size), h: average(mh, i, size))
        }
    }
}

// MARK: On an adjustment layer (iOS 1.5.2 28)

/// What Censor finds in one finished frame under an adjustment layer (`LiveCensor`): the faces (TrackSample boxes,
/// normalized, top-left origin) and the pairs of eyes. There is no clip file to analyse ahead there, so the frame
/// itself is looked at as it plays (preview) or is written (export), and a face missed for a frame or two is kept
/// from the frames just before (`merged`), so the cover never blinks off.
struct CensorSight: Hashable {
    var faces: [TrackSample] = []
    var eyes: [EyeSample] = []

    /// How long a face or a pair of eyes stays covered after the detector last saw it (seconds).
    static let hold = 0.35

    /// This frame's sightings plus the ones from `recent` frames (each with its time, before `t`, within `hold`)
    /// that nothing in this frame stands for (a face no box of this frame touches, eyes no pair of this frame is
    /// near). The newest of them wins.
    static func merged(_ now: CensorSight, at t: Double, recent: [(t: Double, sight: CensorSight)]) -> CensorSight {
        var out = now
        for r in recent.sorted(by: { $0.t > $1.t }) where r.t < t - 1e-6 && r.t >= t - hold - 1e-6 {
            for f in r.sight.faces {
                let b = CensorFaces.cover(f)
                if !out.faces.contains(where: { CensorFaces.cover($0).intersects(b) }) { out.faces.append(f) }
            }
            for e in r.sight.eyes {
                if !out.eyes.contains(where: { hypot($0.x - e.x, $0.y - e.y) < 2 * max($0.size, e.size) }) { out.eyes.append(e) }
            }
        }
        return out
    }
}

extension CensorFX {
    /// The shapes to cover in a finished frame of `size` pixels: the drawn area (on the frame, normalized, top-left
    /// origin, it is not followed there: the adjustment layer's own Area and Track do that), the faces and the eyes
    /// found in it.
    func liveRegions(_ s: CensorSight, size: CGSize) -> [CensorRegion] {
        var out: [CensorRegion] = []
        if area.drawn { out.append(CensorRegion(rect: box.tidy.rect, ellipse: area == .ellipse)) }
        if faces { out += s.faces.map { CensorRegion(rect: CensorFaces.cover($0), ellipse: true) } }
        if eyeBlur { out += s.eyes.map { CensorRegion(rect: CensorEyes.area($0, size: size), ellipse: true) } }
        return out
    }

    /// The bars over the eyes found in the frame (Core Image pixels, y up).
    func liveBars(_ s: CensorSight, size: CGSize) -> [EyeBar] {
        guard eyes else { return [] }
        return s.eyes.map { CensorEyes.bar($0, size: size, thickness: barThickness, width: barWidth) }
    }

    /// What has to be looked for in the frame.
    var looksForFaces: Bool { faces && !coversWhole }
    var looksForEyes: Bool { eyes || (eyeBlur && !coversWhole) }
}
