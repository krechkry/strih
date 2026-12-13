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
    var file: String
    var t0: Double
    var t1: Double
    var anchor: Double        // source time the box was drawn at
    var box: CensorBox        // the box it followed
    var samples: [TrackSample]
}

/// Every face found in the clip, each with its own path (source time, normalized upright source boxes).
struct CensorFaceTrack: Codable, Hashable {
    var file: String
    var t0: Double
    var t1: Double
    var faces: [[TrackSample]]
}

/// What an analysis covers against what plays now.
enum CensorTrackState: Equatable {
    case none, ready, stale
}

struct CensorFX: Codable, Hashable {
    var blockSize = 0.3        // 0...1 strength: square size or blur radius
    var style = CensorStyle.pixels
    var area = CensorArea.whole
    var box = CensorBox()
    var anchor = 0.0           // source time the box was drawn at (tracking starts there)
    var track = false          // the drawn area follows what is under it
    var feather = 0.2          // 0...1 soft edge of the areas
    var faces = false          // every face in the clip
    var people = false         // whole people (person cut-out)
    var areaTrack: CensorAreaTrack?
    var faceTrack: CensorFaceTrack?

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
        feather = (try? c.decodeIfPresent(Double.self, forKey: .feather)) ?? base.feather
        faces = (try? c.decodeIfPresent(Bool.self, forKey: .faces)) ?? base.faces
        people = (try? c.decodeIfPresent(Bool.self, forKey: .people)) ?? base.people
        areaTrack = try? c.decodeIfPresent(CensorAreaTrack.self, forKey: .areaTrack)
        faceTrack = try? c.decodeIfPresent(CensorFaceTrack.self, forKey: .faceTrack)
    }

    /// The settings to remember for next time (the analyses belong to one clip).
    var remembered: CensorFX {
        var n = self
        n.areaTrack = nil
        n.faceTrack = nil
        n.track = false
        n.faces = false
        n.people = false
        if !n.area.drawn { n.area = .whole }
        return n
    }

    /// The whole picture, untouched by any area (the plain full-frame censor, as Mosaic Blur always was).
    var coversWhole: Bool { area == .whole }

    /// Nothing to cover at all.
    var coversNothing: Bool { area == .none && !faces && !people }

    // MARK: Analyses against what plays

    /// Half a frame of slack at both ends (like Magic Mask).
    static let reach = 0.08

    func areaState(file: String, t0: Double, t1: Double) -> CensorTrackState {
        guard let tr = areaTrack else { return .none }
        if tr.file != file || tr.box != box || abs(tr.anchor - anchor) > 1e-3 { return .stale }
        if t0 < tr.t0 - Self.reach || t1 > tr.t1 + Self.reach { return .stale }
        return .ready
    }

    func faceState(file: String, t0: Double, t1: Double) -> CensorTrackState {
        guard let tr = faceTrack else { return .none }
        if tr.file != file { return .stale }
        if t0 < tr.t0 - Self.reach || t1 > tr.t1 + Self.reach { return .stale }
        return .ready
    }

    // MARK: Areas at a moment

    /// The drawn box at source time `s`: moved and scaled the way the followed subject moved since the anchor
    /// (when followed and the analysis fits this file), else where it was drawn.
    func areaBox(at s: Double, file: String?) -> CGRect {
        guard track, let tr = areaTrack, let file, tr.file == file, tr.box == box, abs(tr.anchor - anchor) < 1e-3,
              let now = CensorFX.sample(tr.samples, at: s), let then = CensorFX.sample(tr.samples, at: tr.anchor)
        else { return box.rect }
        let kw = now.w / max(then.w, 1e-4), kh = now.h / max(then.h, 1e-4)
        let cx = box.x + box.w / 2 + (now.x - then.x), cy = box.y + box.h / 2 + (now.y - then.y)
        let w = box.w * kw, h = box.h * kh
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

    /// Every shape to cover at source time `s` (the whole picture and people are not shapes, see `coversWhole`
    /// and `people`).
    func regions(at s: Double, file: String?) -> [CensorRegion] {
        var out: [CensorRegion] = []
        if area.drawn { out.append(CensorRegion(rect: areaBox(at: s, file: file), ellipse: area == .ellipse)) }
        out += faceBoxes(at: s, file: file).map { CensorRegion(rect: $0, ellipse: true) }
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

// MARK: Geometry (pure)

enum CensorGeometry {
    /// A normalized upright box (top-left origin) in Core Image pixels (y up) on an upright picture of `size`.
    static func pixels(_ r: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
    }
}
