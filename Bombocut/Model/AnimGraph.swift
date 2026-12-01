import Foundation

// MARK: Mac graph editor (block 22): what the Animation band under the timeline reads and edits
//
// Everything here reads the project's own keyframes and does the same math as playback: a clip's look through
// `Retime.source(atLocal:)` and `LookState.look(atSource:)` (like `FrameCompositor`), a layer's through
// `Overlay.pose(at:)` and `Overlay.effects(at:)` (like `OverlayRenderer`), a Stack's through `ClipStack.look(at:)`.
// So the graph shows what really plays, never a drawing of its own. Edits go back into the same fields, no new
// field in the project (block 22 only uses the four ready-made curve shapes, `Ease`).

/// Whose animation the band shows.
enum AnimTarget: Hashable {
    case clip(UUID), overlay(UUID), stack(UUID)
}

/// One value the graph can draw (Position X, Scale, Exposure...), shown in the panels' own units.
struct AnimChannel: Identifiable, Hashable {
    enum Group { case position, scale, rotation, opacity, shape, depth, adjust, speed }

    let id: String
    /// English, shown through `loc`.
    let title: String
    /// After the number: "%", "°" or nothing.
    let unit: String
    /// Shown value = stored value x this (a fraction of the canvas shows as %, radians as degrees).
    let scale: Double
    let group: Group
    let get: (Look) -> Double
    let set: (inout Look, Double) -> Void

    static func == (a: AnimChannel, b: AnimChannel) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// The value in its shown units.
    func shown(_ l: Look) -> Double { get(l) * scale }
    func setShown(_ l: inout Look, _ v: Double) { set(&l, v / scale) }

    /// "135 %", "12°", "+0.30".
    func text(_ v: Double) -> String {
        var digits = 2
        if abs(v) >= 10 { digits = 1 }
        if abs(v) >= 100 { digits = 0 }
        if unit == "%" || unit == "°" { digits = min(digits, 1) }
        let n = String(format: "%.\(digits)f", v)
        if unit.isEmpty { return n }
        if unit == "°" { return n + unit }
        return n + " " + unit
    }

    private static func tr(_ id: String, _ title: String, _ unit: String, _ scale: Double, _ g: Group,
                           _ kp: WritableKeyPath<ClipTransform, Double>) -> AnimChannel {
        AnimChannel(id: id, title: title, unit: unit, scale: scale, group: g,
                    get: { $0.transform[keyPath: kp] }, set: { $0.transform[keyPath: kp] = $1 })
    }

    static let deg = 180 / Double.pi

    /// Every keyframed value, in the order the band lists them (placement first, then Adjust).
    static let all: [AnimChannel] = {
        var list: [AnimChannel] = [
            tr("x", "Position X", "%", 100, .position, \.x),
            tr("y", "Position Y", "%", 100, .position, \.y),
            AnimChannel(id: "scale", title: "Scale", unit: "%", scale: 100, group: .scale,
                        get: { $0.transform.scale }, set: { $0.transform.scale = min(max($1, 0.01), 20) }),
            tr("rotation", "Rotation", "°", deg, .rotation, \.rotation),
            AnimChannel(id: "opacity", title: "Opacity", unit: "%", scale: 100, group: .opacity,
                        get: { $0.opacity }, set: { $0.opacity = min(max($1, 0), 1) }),
            AnimChannel(id: "stretchX", title: "Stretch X", unit: "%", scale: 100, group: .shape,
                        get: { $0.transform.stretchX }, set: { $0.transform.stretchX = min(max($1, 0.01), 20) }),
            AnimChannel(id: "stretchY", title: "Stretch Y", unit: "%", scale: 100, group: .shape,
                        get: { $0.transform.stretchY }, set: { $0.transform.stretchY = min(max($1, 0.01), 20) }),
            tr("anchorX", "Anchor X", "%", 100, .shape, \.anchorX),
            tr("anchorY", "Anchor Y", "%", 100, .shape, \.anchorY),
            tr("tiltX", "Tilt X", "°", deg, .depth, \.tiltX),
            tr("tiltY", "Tilt Y", "°", deg, .depth, \.tiltY),
            tr("roll", "Roll", "°", deg, .depth, \.roll),
            tr("depth", "Depth", "%", 100, .depth, \.depth),
            tr("perspective", "Perspective", "", 100, .depth, \.perspective),
        ]
        for p in LookParam.allCases where p != .opacity {
            list.append(AnimChannel(id: "fx." + p.rawValue, title: p.title, unit: "", scale: 100, group: .adjust,
                                    get: { p.get($0) }, set: { p.set(&$0, $1) }))
        }
        return list
    }()

    /// The clip's speed curve (its own points, like the Speed panel), drawn on the Speed panel's scale.
    static let speed = AnimChannel(id: "speed", title: "Speed", unit: "x", scale: 1, group: .speed,
                                   get: { _ in 1 }, set: { _, _ in })

    static func named(_ id: String) -> AnimChannel? { id == speed.id ? speed : all.first { $0.id == id } }
}

/// One item's animation on the timeline: its keyframes in timeline seconds and its look at any moment, worked out
/// exactly like playback does.
struct AnimTrack {
    struct Key: Identifiable, Hashable {
        let id: UUID
        /// Timeline seconds.
        let time: Double
        let look: Look
        /// The shape from this keyframe to the next.
        let ease: Ease
        let dir: EaseDir
    }

    /// A clip's speed curve: its points (0...1 along the clip's source) and where each lands on the timeline.
    struct Speed {
        let points: [SpeedPoint]
        /// Timeline seconds of position u (0...1 of the source range).
        let time: (Double) -> Double
        /// Position u (0...1) shown at timeline time t.
        let along: (Double) -> Double
        /// The clip's length now (timeline seconds).
        let length: Double

        /// The curve's speed at u (the same function `Retime` builds the clip's pieces from).
        func value(at u: Double) -> Double { SpeedCurve.value(points, at: u) }
    }

    let target: AnimTarget
    /// Where the item starts and ends on the timeline.
    let start: Double
    let end: Double
    let keys: [Key]
    let speed: Speed?
    private let lookAt: (Double) -> Look

    /// The look at timeline time t (what the preview and export draw then).
    func look(at t: Double) -> Look { lookAt(t) }

    /// A channel's value at timeline time t, in its shown units.
    func value(_ ch: AnimChannel, at t: Double) -> Double {
        if ch.group == .speed, let s = speed { return s.value(at: s.along(t)) }
        return ch.shown(look(at: t))
    }

    /// The values that really change between the keyframes (the ones worth a row), in list order.
    var animated: [AnimChannel] {
        var out: [AnimChannel] = []
        if speed != nil { out.append(AnimChannel.speed) }
        guard keys.count >= 2 else { return out }
        for ch in AnimChannel.all {
            let vs = keys.map { ch.get($0.look) }
            if let lo = vs.min(), let hi = vs.max(), hi - lo > 1e-6 { out.append(ch) }
        }
        return out
    }

    /// Points to draw a channel's curve from `t0` to `t1` (timeline seconds), one every `step` seconds plus every
    /// keyframe (so a corner is never cut off). The same values `value(_:at:)` gives, which is what plays.
    func samples(_ ch: AnimChannel, from t0: Double, to t1: Double, step: Double) -> [(t: Double, v: Double)] {
        let a = max(t0, start), b = min(t1, end)
        guard b > a, step > 0 else { return [] }
        var ts: [Double] = []
        var t = a
        while t < b { ts.append(t); t += step }
        ts.append(b)
        if ch.group == .speed, let s = speed {
            ts += s.points.map { s.time($0.t) }.filter { $0 > a && $0 < b }
        } else {
            ts += keys.map(\.time).filter { $0 > a && $0 < b }
        }
        ts.sort()
        return ts.map { ($0, value(ch, at: $0)) }
    }

    /// The key whose segment (to the next key) holds timeline time t.
    func segmentKey(at t: Double) -> Key? {
        guard keys.count >= 2 else { return nil }
        let k = keys.lastIndex { $0.time <= t } ?? 0
        return keys[min(k, keys.count - 2)]
    }

    init?(project p: Project, target: AnimTarget) {
        self.target = target
        switch target {
        case .clip(let id):
            guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return nil }
            let c = p.clips[i]
            let s0 = p.clipStarts[i]
            let rt = c.retime
            let state = c.lookState
            start = s0
            end = s0 + c.duration
            keys = c.keyframes.map { (k: Keyframe) -> Key in
                let time: Double = s0 + rt.local(atSource: k.t)
                return Key(id: k.id, time: time, look: k.look, ease: k.ease, dir: k.easeDir ?? EaseDir.both)
            }
            // what the compositor does for every frame (FrameCompositor.prepare)
            lookAt = { t in state.look(atSource: rt.source(atLocal: t - s0)) }
            if let pts = c.speedCurve, c.hasCurve {
                let a = c.inPoint, len = max(c.outPoint - c.inPoint, 1e-9)
                speed = Speed(points: pts,
                              time: { u in s0 + rt.local(atSource: a + min(max(u, 0), 1) * len) },
                              along: { t in min(max((rt.source(atLocal: t - s0) - a) / len, 0), 1) },
                              length: c.duration)
            } else {
                speed = nil
            }
        case .overlay(let id):
            guard let o = p.overlays.first(where: { $0.id == id }) else { return nil }
            start = o.start
            end = o.end
            keys = o.keys.map { (k: OverlayKey) -> Key in
                let fx: Effects = k.effects ?? o.effects
                let look = Look(transform: k.transform, opacity: k.opacity, effects: fx)
                return Key(id: k.id, time: o.start + k.t, look: look, ease: k.ease, dir: k.easeDir ?? EaseDir.both)
            }
            // what the layer renderer does (OverlayRenderer: pose and Adjust at the frame's time)
            lookAt = { t in
                let pose = o.pose(at: t)
                return Look(transform: pose.transform, opacity: pose.opacity, effects: o.effects(at: t))
            }
            speed = nil
        case .stack(let id):
            guard let st = p.stacks.first(where: { $0.id == id }), let span = p.stackTime(st) else { return nil }
            start = span.start
            end = span.end
            keys = st.keyframes.map { (k: Keyframe) -> Key in
                Key(id: k.id, time: span.start + k.t, look: k.look, ease: k.ease, dir: k.easeDir ?? EaseDir.both)
            }
            lookAt = { t in st.look(at: t - span.start) }
            speed = nil
        }
    }
}

// MARK: Edits (each one is one undo step in `EditorModel`)

extension Project {
    /// The shortest gap kept between two keyframes (timeline seconds).
    static let animKeyGap = 1.0 / 60

    /// Keyframes `ids` of `target` move by `dt` timeline seconds (never past an unselected neighbour or out of the
    /// item) and, with a channel, that value changes by `dv` in its shown units.
    mutating func animMove(_ target: AnimTarget, keys ids: Set<UUID>, by dt: Double,
                           channel: AnimChannel? = nil, dv: Double = 0) {
        guard let tr = AnimTrack(project: self, target: target), !ids.isEmpty else { return }
        let d = Self.animClampedShift(tr, ids, dt)
        func moved(_ l: Look) -> Look {
            guard let ch = channel, ch.group != .speed, dv != 0 else { return l }
            var l = l
            ch.setShown(&l, ch.shown(l) + dv)
            return l
        }
        let newTime = Dictionary(uniqueKeysWithValues: tr.keys.filter { ids.contains($0.id) }.map { ($0.id, $0.time + d) })
        switch target {
        case .clip(let id):
            guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
            let rt = clips[i].retime, s0 = clipStarts[i]
            for k in clips[i].keyframes.indices where ids.contains(clips[i].keyframes[k].id) {
                if d != 0, let t = newTime[clips[i].keyframes[k].id] { clips[i].keyframes[k].t = rt.source(atLocal: t - s0) }
                clips[i].keyframes[k].look = moved(clips[i].keyframes[k].look)
            }
            clips[i].keyframes.sort { $0.t < $1.t }
        case .overlay(let id):
            guard let j = overlays.firstIndex(where: { $0.id == id }) else { return }
            let o = overlays[j]
            for k in o.keys.indices where ids.contains(o.keys[k].id) {
                var key = o.keys[k]
                if let t = newTime[key.id] { key.t = t - o.start }
                let before = Look(transform: key.transform, opacity: key.opacity, effects: key.effects ?? o.effects)
                let after = moved(before)
                key.transform = after.transform
                key.opacity = after.opacity
                if after.effects != before.effects { key.effects = after.effects }
                overlays[j].keys[k] = key
            }
            overlays[j].keys.sort { $0.t < $1.t }
        case .stack(let id):
            guard let s = stacks.firstIndex(where: { $0.id == id }) else { return }
            for k in stacks[s].keyframes.indices where ids.contains(stacks[s].keyframes[k].id) {
                if let t = newTime[stacks[s].keyframes[k].id] { stacks[s].keyframes[k].t = t - tr.start }
                stacks[s].keyframes[k].look = moved(stacks[s].keyframes[k].look)
            }
            stacks[s].keyframes.sort { $0.t < $1.t }
        }
    }

    /// `dt` cut down so the moved keys keep their order with the others and stay inside the item.
    static func animClampedShift(_ tr: AnimTrack, _ ids: Set<UUID>, _ dt: Double) -> Double {
        var lo = -Double.infinity, hi = Double.infinity
        let keys = tr.keys
        for (k, key) in keys.enumerated() where ids.contains(key.id) {
            // the nearest keyframe before and after that stays (or the item's ends)
            var prev: Double = tr.start - animKeyGap
            var j = k - 1
            while j >= 0 { if !ids.contains(keys[j].id) { prev = keys[j].time; break }; j -= 1 }
            var next: Double = tr.end + animKeyGap
            j = k + 1
            while j < keys.count { if !ids.contains(keys[j].id) { next = keys[j].time; break }; j += 1 }
            lo = max(lo, prev + animKeyGap - key.time)
            hi = min(hi, next - animKeyGap - key.time)
        }
        guard lo <= hi else { return 0 }
        return min(max(dt, lo), hi)
    }

    /// The shape from each of keyframes `ids` to the next one.
    mutating func animSetEase(_ target: AnimTarget, keys ids: Set<UUID>, _ e: Ease, _ dir: EaseDir) {
        let d: EaseDir? = dir == .both ? nil : dir
        switch target {
        case .clip(let id):
            guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
            for k in clips[i].keyframes.indices where ids.contains(clips[i].keyframes[k].id) {
                clips[i].keyframes[k].ease = e
                clips[i].keyframes[k].easeDir = d
            }
        case .overlay(let id):
            guard let j = overlays.firstIndex(where: { $0.id == id }) else { return }
            for k in overlays[j].keys.indices where ids.contains(overlays[j].keys[k].id) {
                overlays[j].keys[k].ease = e
                overlays[j].keys[k].easeDir = d
            }
        case .stack(let id):
            guard let s = stacks.firstIndex(where: { $0.id == id }) else { return }
            for k in stacks[s].keyframes.indices where ids.contains(stacks[s].keyframes[k].id) {
                stacks[s].keyframes[k].ease = e
                stacks[s].keyframes[k].easeDir = d
            }
        }
    }

    /// Deletes keyframes `ids`. When none are left the item keeps the look of the first one deleted (like the
    /// diamond button does with the last keyframe).
    mutating func animDelete(_ target: AnimTarget, keys ids: Set<UUID>) {
        switch target {
        case .clip(let id):
            guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
            let gone = clips[i].keyframes.filter { ids.contains($0.id) }
            clips[i].keyframes.removeAll { ids.contains($0.id) }
            if clips[i].keyframes.isEmpty, let f = gone.first { clips[i].staticLook = f.look }
        case .overlay(let id):
            guard let j = overlays.firstIndex(where: { $0.id == id }) else { return }
            let gone = overlays[j].keys.filter { ids.contains($0.id) }
            overlays[j].keys.removeAll { ids.contains($0.id) }
            if overlays[j].keys.isEmpty, let f = gone.first {
                overlays[j].transform = f.transform
                overlays[j].opacity = f.opacity
                if let e = f.effects { overlays[j].effects = e }
            }
        case .stack(let id):
            guard let s = stacks.firstIndex(where: { $0.id == id }) else { return }
            let gone = stacks[s].keyframes.filter { ids.contains($0.id) }
            stacks[s].keyframes.removeAll { ids.contains($0.id) }
            if stacks[s].keyframes.isEmpty, let f = gone.first { stacks[s].look = f.look }
        }
    }

    /// A new keyframe at timeline time t holding what plays there (nothing on screen changes). Its id, or nil when
    /// t is outside the item or right on another keyframe.
    @discardableResult
    mutating func animAddKey(_ target: AnimTarget, at t: Double) -> UUID? {
        guard let tr = AnimTrack(project: self, target: target), t >= tr.start, t <= tr.end,
              !tr.keys.contains(where: { abs($0.time - t) < Self.animKeyGap }) else { return nil }
        let look = tr.look(at: t)
        // the new key takes the shape of the segment it lands in, so the rest of the curve keeps its kind
        let seg = tr.segmentKey(at: t)
        let id = UUID()
        switch target {
        case .clip(let cid):
            guard let i = clips.firstIndex(where: { $0.id == cid }) else { return nil }
            let s = clips[i].retime.source(atLocal: t - clipStarts[i])
            var k = Keyframe(id: id, t: s, look: look)
            if let seg { k.ease = seg.ease; k.easeDir = seg.dir == .both ? nil : seg.dir }
            clips[i].keyframes.append(k)
            clips[i].keyframes.sort { $0.t < $1.t }
        case .overlay(let oid):
            guard let j = overlays.firstIndex(where: { $0.id == oid }) else { return nil }
            var k = overlays[j].keyHere(at: t, t: t - overlays[j].start)
            k.id = id
            if let seg { k.ease = seg.ease; k.easeDir = seg.dir == .both ? nil : seg.dir }
            overlays[j].keys.append(k)
            overlays[j].keys.sort { $0.t < $1.t }
        case .stack(let sid):
            guard let s = stacks.firstIndex(where: { $0.id == sid }) else { return nil }
            var k = Keyframe(id: id, t: t - tr.start, look: look)
            if let seg { k.ease = seg.ease; k.easeDir = seg.dir == .both ? nil : seg.dir }
            stacks[s].keyframes.append(k)
            stacks[s].keyframes.sort { $0.t < $1.t }
        }
        return id
    }
}

// MARK: Speed points (the clip's speed curve, edited in the band like in the Speed panel)

enum AnimSpeed {
    /// The ends stay at 0 and 1, the points in between keep this far from their neighbours (like the Speed panel).
    static let gap = 0.02

    /// Points `sel` moved by `du` along the clip (0...1) and `dy` on the Speed panel's scale (`SpeedSheet.graphY`,
    /// 0 at 15x, 1 at 0.05x). The ends only change their speed.
    static func moved(_ pts: [SpeedPoint], _ sel: Set<Int>, du: Double, dy: Double) -> [SpeedPoint] {
        var out = pts
        // how far all inner selected points can go without passing an unselected one
        var lo = -Double.infinity, hi = Double.infinity
        for i in sel where i > 0 && i < pts.count - 1 {
            // the nearest point before and after that stays (the ends always stay put)
            var p = i - 1
            while p > 0 && sel.contains(p) { p -= 1 }
            var n = i + 1
            while n < pts.count - 1 && sel.contains(n) { n += 1 }
            let prev: Double = pts[p].t
            let next: Double = pts[n].t
            lo = max(lo, prev + gap - pts[i].t)
            hi = min(hi, next - gap - pts[i].t)
        }
        let d = lo <= hi ? min(max(du, lo), hi) : 0
        for i in sel where out.indices.contains(i) {
            if i > 0 && i < pts.count - 1 { out[i].t = pts[i].t + d }
            let y = SpeedGraph.y(pts[i].v) + dy
            out[i].v = (SpeedGraph.value(y) * 100).rounded() / 100
        }
        return out
    }

    /// Points `sel` gone (never the ends, a curve needs at least two points).
    static func deleted(_ pts: [SpeedPoint], _ sel: Set<Int>) -> [SpeedPoint] {
        pts.enumerated().filter { !sel.contains($0.offset) || $0.offset == 0 || $0.offset == pts.count - 1 }.map(\.element)
    }

    /// A new point at u holding the curve's speed there (nothing changes), and its index.
    static func added(_ pts: [SpeedPoint], at u: Double) -> ([SpeedPoint], Int)? {
        guard u > gap, u < 1 - gap, !pts.contains(where: { abs($0.t - u) < gap }) else { return nil }
        let p = SpeedPoint(t: u, v: (SpeedCurve.value(pts, at: u) * 100).rounded() / 100)
        var out = pts + [p]
        out.sort { $0.t < $1.t }
        return (out, out.firstIndex(of: p) ?? 0)
    }
}

/// The Speed panel's vertical scale (15x at the top, 1x a little above the middle, 0.05x at the bottom, slow
/// motion stretched), shared so the iPhone panel and the Mac graph draw the same shape.
enum SpeedGraph {
    private static let logTop = log10(SpeedCurve.maxV), logBottom = log10(SpeedCurve.minV)
    private static let bend = 0.53
    /// Where 1x is, from the top (0...1).
    static var oneAt: Double { logTop / (logTop - logBottom) }

    static func y(_ v: Double) -> Double {
        let l = log10(max(v, 1e-6))
        if l >= 0 { return (logTop - l) / (logTop - logBottom) }
        let f = pow(min(-l / -logBottom, 1), bend)
        return oneAt + f * (1 - oneAt)
    }

    static func value(_ y: Double) -> Double {
        let y = min(max(y, 0), 1)
        let l: Double
        if y <= oneAt {
            l = logTop - y * (logTop - logBottom)
        } else {
            l = -pow((y - oneAt) / (1 - oneAt), 1 / bend) * -logBottom
        }
        return min(max(pow(10, l), SpeedCurve.minV), SpeedCurve.maxV)
    }
}
