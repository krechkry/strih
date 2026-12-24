import Foundation
@testable import Bombocut

// What a clip, a picture, a text, a whole Stack or a sound is dressed in, copied from one thing to others of any kind.
// Everybody takes what they can (the iPhone's Apply to, from any type to any other), and here also with keyframes. Plain
// arithmetic, no window (see AttributesTests). The panel with the choice is in PastePanel.swift.

/// One property that can be copied. In the order of the panel.
enum Attribute: String, CaseIterable, Codable {
    case transform, crop, zoom, composite, colors, filter, effects, mask, key, blur, anim, cut, style, speed, volume, speech, audio, fades
    /// They change along the way when the thing has keyframes.
    var moves: Bool { [.transform, .crop, .composite, .colors].contains(self) }
    /// A look or a move: with those alone nothing on the timeline changes its place.
    var retimes: Bool { self == .speed || self == .cut }
}

/// The picture at one moment of a thing, counted from its start on the timeline.
struct PoseKey: Equatable {
    var t: Double, look: Bombocut.Look, crop: CropRect?, ease = Ease.smooth, dir: EaseDir? = nil
}

/// A copy of everything one thing wears.
struct Attributes {
    enum Source: Equatable { case clip, picture, text, layer, stack, sound }
    var from: Source, name = ""
    /// The footage it was copied from: a mask painted by hand fits no other.
    var media: String?
    var looks: Looks
    /// How it moves, empty when it doesn't. `length`: how long the thing was.
    var keys: [PoseKey] = [], length = 1.0
    var blur: (on: Bool, amount: Double, way: BlurDirection)?
    var speed: (constant: Double, curve: [SpeedPoint]?, pitch: Bool, smooth: Bool)?
    var fades: (in: Double, out: Double)?
    var cut: CutTransition?
    var style: CaptionStyle?
    /// Effects on its sound, Autotune is among them for people.
    var audio: (fx: [AudioFXItem]?, tune: SpeechFX?)?
    /// A layer has another size at 100 % than a clip, see `scale(to:)`.
    fileprivate var isLayer = false

    /// What it has differently than a new thing: that is what one wants when copying.
    var own: Set<Attribute> {
        var out: Set<Attribute> = []
        func when(_ on: Bool, _ a: Attribute) { if on { out.insert(a) } }
        let plain = ClipTransform(), all = keys.isEmpty ? [PoseKey(t: 0, look: Bombocut.Look(transform: looks.transform, opacity: looks.opacity, effects: looks.effects), crop: looks.crop)] : keys
        when(all.contains { k in var t = k.look.transform; if isLayer, abs(t.scale - 1 / 0.7) < 0.001 { t.scale = 1 }; return t != plain }, .transform)
        when(all.contains { !($0.crop?.isEmpty ?? true) }, .crop)
        when(all.contains { $0.look.opacity < 0.999 } || looks.blend ?? .normal != .normal, .composite)
        when(all.contains { $0.look.effects != Effects() }, .colors)
        when(looks.autoZoom != nil, .zoom); when(looks.filter != nil, .filter); when(!looks.fxs.isEmpty, .effects); when(looks.mask != nil, .mask); when(looks.key != nil, .key)
        when(blur?.on == true, .blur); when(!looks.anim.isNone, .anim); when(cut != nil, .cut); when(style != nil, .style)
        when(speed.map { $0.curve != nil || abs($0.constant - 1) > 0.001 } ?? false, .speed)
        when(from != .text && from != .layer && abs(looks.volume - 1) > 0.001, .volume); when(looks.speech != nil && SpeechFX.voiceCopy(looks.speech, onto: nil) != nil, .speech); when(audio.map { $0.fx?.isEmpty == false || SpeechFX.tuneCopy($0.tune, onto: nil) != nil } ?? false, .audio); when(fades.map { $0.in + $0.out > 0.001 } ?? false, .fades)
        return out
    }
    /// What there is to copy at all from a thing of this kind.
    var there: Set<Attribute> {
        var out: Set<Attribute>
        switch from {
        case .sound: return [.speed, .volume, .speech, .audio, .fades]
        case .text: out = [.transform, .zoom, .composite, .colors, .effects, .anim, .style]
        case .layer: out = [.composite, .colors, .filter, .effects, .anim]
        case .picture: out = [.transform, .crop, .zoom, .composite, .colors, .filter, .effects, .mask, .key, .anim]
        case .stack: out = [.transform, .crop, .zoom, .composite, .colors, .filter, .effects, .mask, .key, .blur, .anim, .speed, .volume, .fades]
        case .clip: out = [.transform, .crop, .zoom, .composite, .colors, .filter, .effects, .mask, .key, .blur, .anim, .speed, .volume, .speech, .fades]
        }
        if speed == nil { out.subtract([.speed, .blur, .volume, .speech, .fades]) }
        if audio != nil { out.insert(.audio) }
        return cut == nil ? out : out.union([.cut])
    }
    var isMoving: Bool { keys.count > 1 }
}

extension Project {
    /// Everything `id` wears. `t`: the playhead, a thing that moves is copied as it is there when only that is wanted.
    func attributes(of id: UUID, at t: Double) -> Attributes? {
        if let a = audio.first(where: { $0.id == id }) {
            var c = Clip(mediaFile: a.file, sourceDuration: 1)
            (c.volume, c.speech) = (a.volume, a.speech)
            var x = Attributes(from: .sound, media: a.file, looks: Looks(c))
            (x.fades, x.speed, x.audio) = (a.fades, (a.speed, nil, true, false), (a.audioFX, a.speech))
            return x
        }
        guard let l = looks([id], at: t).first else { return nil }
        let pose = poses(id)
        if let s = stack(named: id) {
            var x = Attributes(from: .stack, looks: l, keys: pose?.keys ?? [], length: pose?.length ?? 1)
            (x.blur, x.speed, x.fades) = ((s.motionBlurOn, s.motionBlur, s.blurDirection), stackRange(s) == nil ? nil : (s.speed, nil, true, false), (s.fadeIn, s.fadeOut))
            x.audio = clips.first { s.clipIDs.contains($0.id) && !$0.still }.map { ($0.audioFX, $0.speech) }
            return x
        }
        if let c = clipAnywhere(id) {
            var x = Attributes(from: c.still ? .picture : .clip, media: c.mediaFile, looks: l, keys: pose?.keys ?? [], length: pose?.length ?? 1)
            x.blur = (c.motionBlurOn, c.motionBlur, c.blurDirection)
            if !c.still { (x.speed, x.fades, x.audio) = ((c.speed, c.hasCurve ? c.speedCurve : nil, c.pitchCorrect, c.smoothSlowMo), c.fades, (c.audioFX, c.speech)) }
            x.cut = joints.first { $0.id == id }?.cut
            return x
        }
        guard let o = overlays.first(where: { $0.id == id }) else { return nil }
        var x = Attributes(from: o.isText ? .text : o.isAdjustment ? .layer : .picture, media: o.kind.mediaFile, looks: l, keys: pose?.keys ?? [], length: pose?.length ?? 1)
        x.style = o.isText ? o.style : nil
        x.isLayer = o.isMedia && !o.kind.isSticker
        return x
    }

    /// Which of these `id` can take.
    func takes(_ a: Attributes, _ some: Set<Attribute>, on id: UUID) -> Set<Attribute> {
        some.intersection(a.there).filter { takes(a, $0, on: id) }
    }
    private func takes(_ a: Attributes, _ k: Attribute, on id: UUID) -> Bool {
        if audio.contains(where: { $0.id == id }) { return [.volume, .speech, .audio, .fades].contains(k) || k == .speed && a.speed?.curve == nil }
        // (a mask painted by hand fits only the footage it was painted on)
        func painted(_ media: String?) -> Bool { a.looks.mask.map { $0.kind.painted && $0.picks != nil && media != a.media } ?? false }
        if let s = stack(named: id) {
            let loud = stackRange(s).map { r in clips[r].contains { !$0.still } } ?? false
            switch k {
            case .style, .cut: return false
            case .effects: return a.looks.fxs.isEmpty || a.looks.fxs.contains { $0.kind.fitsStack }
            case .mask: return a.looks.mask?.kind.painted != true
            case .speed: return loud && a.speed?.curve == nil
            case .volume, .speech, .audio, .fades, .blur: return loud
            default: return true
            }
        }
        if let c = clipAnywhere(id) {
            switch k {
            case .style: return false
            case .cut: return joints.contains { $0.id == id }
            case .mask: return !painted(c.mediaFile)
            case .speed: return !c.still && c.gifLoop == nil
            case .volume, .speech, .audio, .fades, .blur: return !c.still
            default: return true
            }
        }
        guard let o = overlays.first(where: { $0.id == id }) else { return false }
        switch k {
        case .transform, .zoom: return !o.isAdjustment
        case .crop, .key: return o.isMedia
        case .mask: return o.isMedia && !painted(o.kind.mediaFile)
        case .filter: return o.takesFilter
        case .effects: return a.looks.fxs.isEmpty || a.looks.fxs.contains { $0.kind.fits(o) }
        case .style: return o.isText
        case .volume: return o.kind.isVideo
        case .audio: return o.hasSound
        case .composite, .colors, .anim: return true
        case .blur, .speed, .speech, .fades, .cut: return false
        }
    }

    /// Puts what they can take of `some` on these things. `moving`: with the keyframes, `stretch`: they spread over the whole
    /// length of the new thing instead of keeping their pace. `close`: what comes after a faster clip moves up.
    mutating func dress(_ ids: Set<UUID>, in a: Attributes, _ some: Set<Attribute>, moving: Bool = true, stretch: Bool = false, close: Bool = false) throws {
        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            let k = takes(a, some, on: id)
            guard !k.isEmpty else { continue }
            if let n = audio.firstIndex(where: { $0.id == id }) {
                if k.contains(.volume) { audio[n].volume = a.looks.volume }
                if k.contains(.speed), let v = a.speed { soundSpeed([id], v.constant) }
                if k.contains(.speech) { audio[n].speech = SpeechFX.voiceCopy(a.looks.speech, onto: audio[n].speech) }
                if k.contains(.audio), let v = a.audio { (audio[n].audioFX, audio[n].speech) = (v.fx, SpeechFX.tuneCopy(v.tune, onto: audio[n].speech)) }
                if k.contains(.fades), let f = a.fades { (audio[n].fadeIn, audio[n].fadeOut) = (f.in > 0.001 ? f.in : nil, f.out > 0.001 ? f.out : nil) }
                continue
            }
            let o = overlays.first { $0.id == id }
            // (what comes along: everything that doesn't change along the way)
            eachLook([id]) { l in
                if k.contains(.filter) { l.filter = a.looks.filter }
                if k.contains(.effects) { l.fxs = a.looks.fxs.filter { x in o.map { x.kind.fits($0) } ?? true } }
                if k.contains(.zoom) { l.autoZoom = a.looks.autoZoom }
                if k.contains(.anim) { l.anim = o?.isAdjustment == true ? a.looks.anim.fadesOnly : a.looks.anim }
                if k.contains(.mask) { l.mask = a.looks.mask }
                if k.contains(.key) { l.key = a.looks.key }
                if k.contains(.volume) { l.volume = a.looks.volume }
                if k.contains(.speech) { l.speech = SpeechFX.voiceCopy(a.looks.speech, onto: l.speech) }
                if k.contains(.composite), l.blend != nil { l.blend = a.looks.blend ?? .normal }
            }
            // (a layer's own kind of transition and look of the letters)
            if k.contains(.style), let st = a.style, let n = overlays.firstIndex(where: { $0.id == id }) {
                var s = st
                (s.x, s.y, s.rotation) = (overlays[n].style.x, overlays[n].style.y, overlays[n].style.rotation)
                overlays[n].style = s
            }
            if k.contains(.blur), let b = a.blur {
                editClips([id]) { ($0.motionBlurOn, $0.motionBlur, $0.blurDirection) = (b.on, b.amount, b.way) }
                editStacks([id]) { ($0.motionBlurOn, $0.motionBlur, $0.blurDirection) = (b.on, b.amount, b.way) }
            }
            if k.contains(.audio), let v = a.audio {
                let own = stack(named: id).map { s in Set(clips.filter { s.clipIDs.contains($0.id) && !$0.still }.map(\.id)) } ?? [id]
                editClips(own) { ($0.audioFX, $0.speech) = (v.fx, SpeechFX.tuneCopy(v.tune, onto: $0.speech)) }
                if clipAnywhere(id) == nil, let n = overlays.firstIndex(where: { $0.id == id }) { (overlays[n].audioFX, overlays[n].speech) = (v.fx, SpeechFX.tuneCopy(v.tune, onto: overlays[n].speech)) }
            }
            if k.contains(.fades), let f = a.fades {
                editClips([id]) { ($0.fadeIn, $0.fadeOut) = f }
                editStacks([id]) { ($0.fadeIn, $0.fadeOut) = f }
            }
            if k.contains(.speed), let v = a.speed {
                if stack(named: id) != nil { setStackSpeed(id, v.constant, close: close) } else {
                    retime([id], close: close) { ($0.speed, $0.speedCurve, $0.pitchCorrect, $0.smoothSlowMo) = (v.constant, v.curve, v.pitch, v.smooth) }
                }
            }
            if k.contains(.cut) { try setCut(id, a.cut) }
            // (last: a move keeps its pace whatever the speed is now)
            pose(id, k.filter(\.moves), a, moving: moving, stretch: stretch)
        }
    }

    // MARK: Moves

    /// How a thing is without keyframes, and its keyframes in seconds from its start.
    private func poses(_ id: UUID) -> (still: PoseKey, keys: [PoseKey], length: Double)? {
        if let s = stack(named: id) {
            return (PoseKey(t: 0, look: s.look, crop: s.crop), s.keyframes.map { PoseKey(t: $0.t, look: $0.look, crop: $0.crop ?? s.crop, ease: $0.ease, dir: $0.easeDir) }, stackLength(id) ?? 1)
        }
        if let c = clipAnywhere(id) {
            let rt = c.retime
            return (PoseKey(t: 0, look: c.staticLook, crop: c.crop), c.keyframes.map { PoseKey(t: rt.local(atSource: $0.t), look: $0.look, crop: $0.crop ?? c.crop, ease: $0.ease, dir: $0.easeDir) }, c.duration)
        }
        guard let o = overlays.first(where: { $0.id == id }) else { return nil }
        func look(_ t: ClipTransform, _ v: Double) -> Bombocut.Look { Bombocut.Look(transform: t, opacity: v, effects: o.effects) }
        return (PoseKey(t: 0, look: look(o.transform, o.opacity), crop: o.crop), o.keys.map { PoseKey(t: $0.t, look: look($0.transform, $0.opacity), crop: $0.crop ?? o.crop, ease: $0.ease, dir: $0.easeDir) }, o.duration)
    }
    /// Between two keyframes, as it is drawn.
    private static func pose(_ still: PoseKey, _ keys: [PoseKey], at t: Double) -> PoseKey {
        guard let first = keys.first, let last = keys.last else { var k = still; k.t = t; return k }
        let state = LookState(fill: false, look: still.look, keyframes: keys.map { k in var n = Keyframe(t: k.t, look: k.look); (n.ease, n.easeDir, n.crop) = (k.ease, k.dir, k.crop); return n }, crop: still.crop)
        let before = keys.last { $0.t <= t } ?? first
        return PoseKey(t: t, look: state.look(atSource: min(max(t, first.t), last.t)), crop: state.crop(atSource: t), ease: before.ease, dir: before.dir)
    }

    private mutating func pose(_ id: UUID, _ some: Set<Attribute>, _ a: Attributes, moving: Bool, stretch: Bool) {
        guard !some.isEmpty, let mine = poses(id) else { return }
        // the size of a layer is counted from 70 % of the canvas, a clip's from the whole of it
        let o = overlays.first { $0.id == id }, layer = o.map { $0.isMedia && !$0.kind.isSticker && clipAnywhere(id) == nil } ?? false, whole = a.from == .text || o?.isText == true || o?.kind.isSticker == true
        let k = whole || layer == a.isLayer ? 1 : layer ? 1 / 0.7 : 0.7
        func put(_ from: PoseKey, on to: PoseKey) -> PoseKey {
            var n = to
            if some.contains(.transform) { n.look.transform = from.look.transform; n.look.transform.scale *= k }
            if some.contains(.composite) { n.look.opacity = from.look.opacity }
            if some.contains(.colors) { n.look.effects = from.look.effects }
            if some.contains(.crop) { n.crop = from.crop }
            return n
        }
        let now = PoseKey(t: 0, look: Bombocut.Look(transform: a.looks.transform, opacity: a.looks.opacity, effects: a.looks.effects), crop: a.looks.crop)
        guard moving, !a.keys.isEmpty else {
            return write(id, put(now, on: mine.still), mine.keys.map { put(now, on: $0) })
        }
        // at their pace from the start, or spread over the whole of it
        let f = stretch ? mine.length / max(0.01, a.length) : 1
        var theirs = a.keys.map { q in var n = q; n.t *= f; return n }
        if let last = theirs.last(where: { $0.t <= mine.length + 0.001 }), last.t < mine.length - 0.03, theirs.contains(where: { $0.t > mine.length + 0.001 }) {
            // the move goes on past the end of a shorter thing: as far as it gets
            let end = Self.pose(now, theirs, at: mine.length)
            theirs = theirs.filter { $0.t <= mine.length } + [end]
        } else if let first = theirs.first, first.t > mine.length { theirs = [{ var n = first; n.t = 0; return n }()] } else { theirs = theirs.filter { $0.t <= mine.length + 0.001 } }
        // what it keeps of its own movement needs its keyframes too
        let rest = Set(Attribute.allCases.filter(\.moves)).subtracting(some)
        var times = theirs.map(\.t)
        if !rest.isEmpty { for q in mine.keys where !times.contains(where: { abs($0 - q.t) < 0.025 }) { times.append(q.t) } }
        let new = times.sorted().map { t -> PoseKey in
            var n = put(Self.pose(now, theirs, at: t), on: Self.pose(mine.still, mine.keys, at: t))
            if let q = theirs.first(where: { abs($0.t - t) < 0.001 }) { (n.ease, n.dir) = (q.ease, q.dir) } else if let q = mine.keys.first(where: { abs($0.t - t) < 0.001 }) { (n.ease, n.dir) = (q.ease, q.dir) }
            return n
        }
        write(id, put(new[0], on: mine.still), new)
    }

    private mutating func write(_ id: UUID, _ still: PoseKey, _ keys: [PoseKey]) {
        let crops = keys.contains { $0.crop != nil }
        func name(_ n: Int) -> UUID { .made(from: id.uuidString, "worn", String(n), String(keys[n].t)) }
        func crop(_ c: CropRect?) -> CropRect? { c?.isEmpty == true ? nil : c }
        if stackKeys(id, { s, _ in
            (s.look, s.crop) = (still.look, crop(still.crop))
            s.keyframes = keys.enumerated().map { n, k in var q = Keyframe(t: k.t, look: k.look); (q.id, q.ease, q.easeDir, q.crop) = (name(n), k.ease, k.dir, crops ? k.crop ?? CropRect() : nil); return q }
        }) { return }
        if clipAnywhere(id) != nil {
            return editClips([id]) { c in
                let rt = c.retime
                (c.staticLook, c.crop) = (still.look, crop(still.crop))
                c.keyframes = keys.enumerated().map { n, k in var q = Keyframe(t: rt.source(atLocal: k.t), look: k.look); (q.id, q.ease, q.easeDir, q.crop) = (name(n), k.ease, k.dir, crops ? k.crop ?? CropRect() : nil); return q }
            }
        }
        guard let i = overlays.firstIndex(where: { $0.id == id }) else { return }
        (overlays[i].transform, overlays[i].opacity, overlays[i].effects) = (still.look.transform, still.look.opacity, still.look.effects)
        if overlays[i].isMedia { overlays[i].crop = crop(still.crop) }
        overlays[i].keys = keys.enumerated().map { n, k in var q = OverlayKey(t: k.t, transform: k.look.transform, opacity: k.look.opacity); (q.id, q.ease, q.easeDir, q.crop) = (name(n), k.ease, k.dir, crops && overlays[i].isMedia ? k.crop ?? CropRect() : nil); return q }
    }
}
