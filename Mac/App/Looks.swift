import Foundation
@testable import Bombocut

// How a clip, a picture or a text looks, read and changed the same way on every track, also while it moves by keyframes.
// Plain arithmetic: no player, no window (see LooksTests).

/// (SwiftUI has a type of that name too)
typealias Blend = Bombocut.BlendMode

/// What clips on any track and pictures over the video have in common.
struct Looks {
    var id: UUID
    var filter: LookFilter?
    var fxs: [ClipFX]
    var effects: Effects
    var transform: ClipTransform
    var opacity: Double
    var volume = 1.0
    var speech: SpeechFX?
    var audioFX: [AudioFXItem]?
    /// Only clips fill the frame or fit into it, a picture has its own size.
    var fill: Bool?
    var anim: AnimPair
    var autoZoom: AutoZoom?
    var crop: CropRect?
    var key: ChromaKey?
    var mask: SubjectMask?
    /// How it mixes with what is under it (under the first track that is the background). nil: an adjustment layer, it
    /// has no picture.
    var blend: Blend?

    /// `at`: a moment of its footage when it moves by keyframes.
    init(_ c: Clip, at: Double? = nil) {
        let first = at.map { c.look(atSource: $0) } ?? c.keyframes.first?.look ?? c.staticLook
        (id, filter, fxs, effects, transform, opacity) = (c.id, c.filter, c.fxs, first.effects, first.transform, first.opacity)
        (volume, speech, fill, anim, autoZoom, blend) = (c.volume, c.speech, c.fill, c.anim, c.autoZoom, c.blend ?? .normal)
        audioFX = c.audioFX
        (crop, key, mask) = (at.map { c.crop(atSource: $0) } ?? c.keyframes.lazy.compactMap(\.crop).first ?? c.crop, c.key, c.mask)
    }
    /// `at`: a moment of the video when it moves by keyframes.
    init(_ o: Overlay, at: Double? = nil) {
        let now = at.map { o.pose(at: $0) } ?? (o.transform, o.opacity)
        (id, filter, fxs, effects, transform, opacity) = (o.id, o.filter, o.fxs, o.effects, now.0, now.1)
        (volume, anim, autoZoom, blend) = (o.volume, o.anim, o.autoZoom, o.isAdjustment ? nil : o.blend)
        (speech, audioFX) = (o.speech, o.audioFX)
        (crop, key, mask) = (at.map { o.crop(at: $0) } ?? o.keys.lazy.compactMap(\.crop).first ?? o.crop, o.key, o.mask)
    }
}
extension Project {
    /// `at`: things that move by keyframes as they are then.
    func looks(_ ids: Set<UUID>, at: Double? = nil) -> [Looks] {
        guard !ids.isEmpty else { return [] }
        let A = canvas.aspect
        return clips.filter { ids.contains($0.id) && !$0.isGap }.map { c in Looks(c, at: at.flatMap { c.keyed(at: $0, from: clipStart(c.id)) }) } + overlays.filter { ids.contains($0.id) }.map { o in
            guard let c = o.asClip(canvas: A) else { return Looks(o, at: at.flatMap { o.keyed(at: $0) }) }
            var l = Looks(c, at: at.flatMap { c.keyed(at: $0, from: o.start) })
            l.id = o.id
            return l
        } + stackLooks(ids, at: at)
    }
    /// Changes them. What moves by keyframes and is under `at` gets the change into the keyframe there (a new one when
    /// there is none). Otherwise it keeps its movement, all its keyframes change by the same.
    mutating func eachLook(_ ids: Set<UUID>, at: Double? = nil, _ body: (inout Looks) -> Void) {
        let A = canvas.aspect
        func change(_ c: inout Clip, start: Double?) {
            let src = at.flatMap { c.keyed(at: $0, from: start) }, was = Looks(c, at: src)
            var n = was
            body(&n)
            c.blend = n.blend == .normal ? nil : n.blend
            (c.filter, c.fxs, c.volume, c.speech, c.anim, c.autoZoom, c.key, c.mask) = (n.filter, n.fxs, n.volume, n.speech, n.anim, n.autoZoom, n.key, n.mask)
            c.audioFX = n.audioFX
            if let f = n.fill { c.fill = f }
            if let src {
                guard n.effects != was.effects || n.opacity != was.opacity || n.transform != was.transform || n.crop != was.crop else { return }
                let k = c.setKey(at: src, id: .made(from: c.id.uuidString, "key", String(Int((src * 1000).rounded()))))
                c.keyframes[k].look = Bombocut.Look(transform: n.transform, opacity: n.opacity, effects: n.effects)
                if n.crop != was.crop {
                    for i in c.keyframes.indices where c.keyframes[i].crop == nil { c.keyframes[i].crop = c.crop ?? CropRect() }
                    c.keyframes[k].crop = n.crop ?? CropRect()
                }
                return
            }
            if n.effects != was.effects { c.effects = n.effects; for k in c.keyframes.indices { c.keyframes[k].look.effects = n.effects } }
            if n.opacity != was.opacity { c.opacity = n.opacity; for k in c.keyframes.indices { c.keyframes[k].look.opacity = n.opacity } }
            if n.crop != was.crop { c.crop = n.crop; for k in c.keyframes.indices where c.keyframes[k].crop != nil { c.keyframes[k].crop = n.crop } }
            if n.transform != was.transform {
                c.transform = c.transform.moved(from: was.transform, to: n.transform)
                for k in c.keyframes.indices { c.keyframes[k].look.transform = c.keyframes[k].look.transform.moved(from: was.transform, to: n.transform) }
            }
        }
        for i in clips.indices where ids.contains(clips[i].id) && !clips[i].isGap { change(&clips[i], start: at == nil ? nil : clipStart(clips[i].id)) }
        for i in overlays.indices where ids.contains(overlays[i].id) {
            var o = overlays[i]
            if var c = o.asClip(canvas: A) {
                let was = c
                change(&c, start: o.start)
                if c != was { o = .of(c, at: o.start, canvas: A, was: o) }
                overlays[i] = o
                continue
            }
            let now = at.flatMap { o.keyed(at: $0) }, was = Looks(o, at: now)
            var n = was
            body(&n)
            (o.filter, o.fxs, o.volume, o.effects, o.anim, o.autoZoom, o.key, o.mask) = (n.filter, n.fxs, n.volume, n.effects, n.anim, n.autoZoom, n.key, n.mask)
            if o.kind.isVideo { (o.speech, o.audioFX) = (n.speech, n.audioFX) }
            if !o.isAdjustment { o.blend = n.blend ?? .normal }
            if let now {
                if n.opacity != was.opacity || n.transform != was.transform { o.changePose(at: now) { ($0, $1) = (n.transform, n.opacity) } }
                if n.crop != was.crop { o.editCrop(at: now) { $0 = n.crop ?? CropRect() } }
                overlays[i] = o
                continue
            }
            if n.opacity != was.opacity { o.opacity = n.opacity; for k in o.keys.indices { o.keys[k].opacity = n.opacity } }
            if n.crop != was.crop { o.crop = n.crop; for k in o.keys.indices where o.keys[k].crop != nil { o.keys[k].crop = n.crop } }
            if n.transform != was.transform {
                o.transform = o.transform.moved(from: was.transform, to: n.transform)
                for k in o.keys.indices { o.keys[k].transform = o.keys[k].transform.moved(from: was.transform, to: n.transform) }
            }
            overlays[i] = o
        }
        eachStackLook(ids, at: at, body)
    }
}
extension ClipTransform {
    func moved(from a: ClipTransform, to b: ClipTransform) -> ClipTransform {
        var n = self
        (n.x, n.y, n.rotation) = (x + b.x - a.x, y + b.y - a.y, rotation + b.rotation - a.rotation)
        n.scale = scale * b.scale / max(0.001, a.scale)
        // (each only when it was changed, so nothing else of a movement gets lost in rounding)
        if a.stretchX != b.stretchX { n.stretchX = stretchX * b.stretchX / max(0.001, a.stretchX) }
        if a.stretchY != b.stretchY { n.stretchY = stretchY * b.stretchY / max(0.001, a.stretchY) }
        for k in [\ClipTransform.anchorX, \.anchorY, \.tiltX, \.tiltY, \.roll, \.perspective, \.depth] where a[keyPath: k] != b[keyPath: k] { n[keyPath: k] = self[keyPath: k] + b[keyPath: k] - a[keyPath: k] }
        if a.hideBack != b.hideBack { n.hideBack = b.hideBack }
        return n
    }
}

// MARK: Keyframes

/// One keyframe as the window shows it. `at`: seconds of the video.
struct KeyMark: Equatable, Identifiable { var id: UUID; var at: Double; var ease: Ease; var dir: EaseDir? }

extension Project {
    /// The keyframes of a clip on any track, of a picture or of a text, those that are seen.
    func keyMarks(_ id: UUID) -> [KeyMark] {
        if let c = clipAnywhere(id) {
            guard !c.keyframes.isEmpty, let start = clipStart(id) else { return [] }
            let rt = c.retime
            return c.keyframes.filter { $0.t >= c.inPoint - 0.001 && $0.t <= c.outPoint + 0.001 }.map { KeyMark(id: $0.id, at: start + rt.local(atSource: $0.t), ease: $0.ease, dir: $0.easeDir) }
        }
        if let s = stack(named: id) { return stackMarks(s) }
        guard let o = overlays.first(where: { $0.id == id }) else { return [] }
        return o.keys.filter { $0.t >= -0.001 && $0.t <= o.duration + 0.001 }.map { KeyMark(id: $0.id, at: o.start + $0.t, ease: $0.ease, dir: $0.easeDir) }
    }
    /// It moves by keyframes (also when all of them were cut off).
    func hasKeys(_ id: UUID) -> Bool { clips.contains { $0.id == id && !$0.keyframes.isEmpty } || overlays.contains { $0.id == id && !$0.keys.isEmpty } || stack(named: id)?.keyframes.isEmpty == false }
    func clipStart(_ id: UUID) -> Double? { placedClips.first { $0.clip.id == id }?.start ?? overlays.first { $0.id == id }?.start ?? stack(named: id).flatMap(stackTime)?.start }

    /// Keeps how it is at `t`: from there it can change.
    mutating func addKey(_ id: UUID, at t: Double, key: UUID) {
        if stackKeys(id, at: t, { $0.setKey(at: $1, id: key) }) { return }
        guard let start = clipStart(id) else { return }
        if clipAnywhere(id) != nil {
            editClips([id]) { c in c.setKey(at: c.retime.source(atLocal: t - start), id: key) }
        } else if let k = overlays.firstIndex(where: { $0.id == id }), overlays[k].key(at: t) == nil {
            var n = overlays[k].cutKey(at: t)
            n.id = key
            overlays[k].keys = (overlays[k].keys + [n]).sorted { $0.t < $1.t }
        }
    }
    /// The last one gone: it stays as it was there.
    mutating func removeKey(_ id: UUID, _ key: UUID) {
        if stackKeys(id, { s, _ in s.removeKey(key) }) { return }
        if clipAnywhere(id) != nil {
            editClips([id]) { c in
                guard let k = c.keyframes.firstIndex(where: { $0.id == key }) else { return }
                let gone = c.keyframes.remove(at: k)
                if c.keyframes.isEmpty { c.rest(gone.look, gone.crop) }
            }
        } else if let k = overlays.firstIndex(where: { $0.id == id }), let n = overlays[k].keys.firstIndex(where: { $0.id == key }) {
            let gone = overlays[k].keys.remove(at: n)
            if overlays[k].keys.isEmpty { (overlays[k].transform, overlays[k].opacity) = (gone.transform, gone.opacity); if let c = gone.crop { overlays[k].crop = c.isEmpty ? nil : c } }
        }
    }
    /// Without keyframes, as it is at `t`.
    mutating func removeKeys(_ id: UUID, at t: Double) {
        if stackKeys(id, at: t, { s, t in let (l, c) = (s.look(at: t), s.crop(at: t)); s.keyframes = []; s.rest(l, c ?? CropRect()) }) { return }
        guard let start = clipStart(id) else { return }
        if clipAnywhere(id) != nil {
            editClips([id]) { c in
                let s = c.retime.source(atLocal: t - start), look = c.look(atSource: s), crop = c.crop(atSource: s)
                c.keyframes = []
                c.rest(look, crop ?? CropRect())
            }
        } else if let k = overlays.firstIndex(where: { $0.id == id }) {
            let p = overlays[k].pose(at: t), crop = overlays[k].crop(at: t)
            overlays[k].keys = []
            (overlays[k].transform, overlays[k].opacity, overlays[k].crop) = (p.transform, p.opacity, crop)
        }
    }
    /// How it goes from this keyframe to the next one.
    mutating func easeKey(_ id: UUID, _ key: UUID, _ e: Ease, _ dir: EaseDir?) {
        if stackKeys(id, { s, _ in if let k = s.keyframes.firstIndex(where: { $0.id == key }) { (s.keyframes[k].ease, s.keyframes[k].easeDir) = (e, dir) } }) { return }
        if clipAnywhere(id) != nil {
            editClips([id]) { c in if let k = c.keyframes.firstIndex(where: { $0.id == key }) { (c.keyframes[k].ease, c.keyframes[k].easeDir) = (e, dir) } }
        } else if let k = overlays.firstIndex(where: { $0.id == id }), let n = overlays[k].keys.firstIndex(where: { $0.id == key }) {
            (overlays[k].keys[n].ease, overlays[k].keys[n].easeDir) = (e, dir)
        }
    }
}

extension Clip {
    /// The keyframe at a moment of the footage, a new one that changes nothing when there is none.
    @discardableResult mutating func setKey(at s: Double, id: UUID) -> Int {
        let rt = retime, here = rt.local(atSource: s)
        if let k = keyframes.firstIndex(where: { abs(rt.local(atSource: $0.t) - here) < 0.025 }) { return k }
        var n = Keyframe(t: s, look: look(atSource: s))
        n.id = id
        if keyframes.contains(where: { $0.crop != nil }) || crop != nil { n.crop = crop(atSource: s) ?? CropRect() }
        // (the ones from before keep the crop that was fixed until now)
        if n.crop != nil { for k in keyframes.indices where keyframes[k].crop == nil { keyframes[k].crop = crop ?? CropRect() } }
        keyframes.append(n)
        keyframes.sort { $0.t < $1.t }
        return keyframes.firstIndex { $0.id == id }!
    }
    fileprivate mutating func rest(_ look: Bombocut.Look, _ crop: CropRect?) {
        staticLook = look
        if let crop { self.crop = crop.isEmpty ? nil : crop }
    }
}

extension Clip {
    /// The moment of its footage under `t` when it moves by keyframes and is there then.
    func keyed(at t: Double, from start: Double?) -> Double? {
        guard !keyframes.isEmpty, let start, t > start - 0.001, t < start + duration + 0.001 else { return nil }
        return retime.source(atLocal: min(max(0, t - start), duration))
    }
}
extension Overlay {
    func keyed(at t: Double) -> Double? { !keys.isEmpty && t > start - 0.001 && t < end + 0.001 ? t : nil }
}

// MARK: A crop as a box

/// The box of a crop as it is seen (mirrored with the picture), in parts of the whole picture from its top left.
struct CropBox: Equatable {
    var x0: Double, y0: Double, x1: Double, y1: Double

    init(x0: Double, y0: Double, x1: Double, y1: Double) { (self.x0, self.y0, self.x1, self.y1) = (x0, y0, x1, y1) }
    init(_ c: CropRect, aspect: Double) {
        if c.kind == .ellipse {
            let e = c.ellipse(aspect: aspect)
            (x0, y0, x1, y1) = (e.cx - e.rx, e.cy - e.ry, e.cx + e.rx, e.cy + e.ry)
        } else { (x0, y0, x1, y1) = (c.left, c.top, 1 - c.right, 1 - c.bottom) }
        mirror(c)
    }
    private mutating func mirror(_ c: CropRect) {
        if c.flipX { (x0, x1) = (1 - x1, 1 - x0) }
        if c.flipY { (y0, y1) = (1 - y1, 1 - y0) }
    }
    /// Written into the crop.
    func put(_ c: inout CropRect) {
        var b = self
        b.mirror(c)
        if c.kind == .ellipse {
            c.ellipse = CropEllipse(extra: c.ellipse?.extra ?? Extra(), cx: (b.x0 + b.x1) / 2, cy: (b.y0 + b.y1) / 2, rx: (b.x1 - b.x0) / 2, ry: (b.y1 - b.y0) / 2)
        } else {
            (c.left, c.top, c.right, c.bottom) = (max(0, b.x0), max(0, b.y0), max(0, 1 - b.x1), max(0, 1 - b.y1))
        }
    }

    /// The edges that a grip holds (-1 the first, 0 none, 1 the second) come to a place. Not smaller than a twentieth.
    func pulled(_ ex: Int, _ ey: Int, to x: Double, _ y: Double, free: Bool) -> CropBox {
        var b = self
        let least = 0.05, low = free ? -0.5 : 0, high = free ? 1.5 : 1
        if ex < 0 { b.x0 = min(max(low, x), x1 - least) } else if ex > 0 { b.x1 = max(min(high, x), x0 + least) }
        if ey < 0 { b.y0 = min(max(low, y), y1 - least) } else if ey > 0 { b.y1 = max(min(high, y), y0 + least) }
        return b
    }
    /// Moved whole. A rectangle stays inside the picture, of an ellipse its middle.
    func moved(_ dx: Double, _ dy: Double, free: Bool) -> CropBox {
        let ax = free ? (x1 - x0) / 2 : 0, ay = free ? (y1 - y0) / 2 : 0
        let dx = min(max(dx, -x0 - ax), 1 - x1 + ax), dy = min(max(dy, -y0 - ay), 1 - y1 + ay)
        return CropBox(x0: x0 + dx, y0: y0 + dy, x1: x1 + dx, y1: y1 + dy)
    }
}

// MARK: - Slip

extension Clip {
    /// There is footage before or after the part that plays.
    var canSlip: Bool { !still && !isGap && gifLoop == nil && sourceDuration - (outPoint - inPoint) > 0.05 }
    /// Another part of the same footage in the same place, just as long (the iPhone's Slip): it starts at `at`, in seconds
    /// of the footage.
    mutating func slip(to at: Double) {
        let was = self, long = outPoint - inPoint, new = min(max(0, at), max(0, sourceDuration - long)), d = new - inPoint
        (inPoint, outPoint) = (new, new + long)
        if hasCurve, sticksCurve { speedCurve = stuckCurve(from: was) }
        // (keyframes stay where they are in the clip, they are kept in the time of the footage)
        for k in keyframes.indices { keyframes[k].t += d }
    }
}
extension AudioItem {
    /// (a robo song carries the grid of the project, that stays on the iPhone)
    var canSlip: Bool { !isRobo && sourceDuration - duration * speed > 0.05 }
}

// MARK: - Pivot and AutoZoom

extension Project {
    /// Its placement with the pivot elsewhere and the picture where it was.
    func pivoted(_ l: Looks, _ x: Double, _ y: Double) -> ClipTransform {
        let A = canvas.aspect, size = CGSize(width: 1000 * A, height: 1000)
        let b: CGSize = clipAnywhere(l.id).map { c in let f = c.baseFraction(canvasAspect: A); return CGSize(width: f.width * size.width, height: f.height * size.height) }
            ?? overlays.first { $0.id == l.id }.map { OverlayRenderer.shared.baseSize($0, canvas: size, canvasAspect: A) } ?? size
        // (o' = o + (L - I)(a' - a): the offset makes up for the pivot that moved)
        var t = l.transform
        let was = t.anchorPoint(b.width, b.height), turned = CGAffineTransform(scaleX: t.scale * t.stretchX, y: t.scale * t.stretchY).concatenating(CGAffineTransform(rotationAngle: t.rotation))
        (t.anchorX, t.anchorY) = (x, y)
        let now = t.anchorPoint(b.width, b.height), d = CGPoint(x: now.x - was.x, y: now.y - was.y), ld = d.applying(turned)
        t.x += Double((ld.x - d.x) / size.width)
        t.y += Double((ld.y - d.y) / size.height)
        return t
    }
}

extension AutoZoom {
    /// The other way round: the two frames change places.
    func turned(closer: Bool) -> AutoZoom {
        guard (end.zoom >= start.zoom) != closer || abs(end.zoom - start.zoom) < 0.01 else { return self }
        var n = self
        swap(&n.start, &n.end)
        if abs(n.end.zoom - n.start.zoom) < 0.01 { if closer { n.end.zoom = min(4, n.start.zoom * 1.2) } else { n.start.zoom = min(4, n.end.zoom * 1.2) } }
        return n
    }
}
