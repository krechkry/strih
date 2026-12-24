import Foundation

/// The clip a video layer is (Mac 2.0: clips are the same on every track). The file keeps two kinds of things, clips
/// on the first track and layers above it, and a layer can't say everything a clip can: how it fills the frame, its
/// cleaned voice and sound fades, motion blur, smooth slow motion, effects in its keyframes. So the whole clip lies in
/// the layer. With it the layer is drawn and sounds like a clip on the first track, only with nothing behind it.
///
/// The layer's own fields stay filled in for apps that don't know this one: they show it as an ordinary layer and keep
/// the clip. What such an app changes on the layer counts (see `Overlay.asClip`), the rest is read from here.
struct LayerClip: Codable, Hashable {
    var extra = Extra()
    var clip: Clip
    /// The canvas shape (width / height) the layer's own size was worked out for.
    var canvas: Double
}

extension Effects {
    /// The same sliders. How they are counted (`math`) belongs to the clip with all its keyframes, a layer shows only the
    /// first of them.
    func isSame(as o: Effects) -> Bool {
        var e = self
        e.math = o.math
        return e == o
    }
}

extension Overlay {
    /// How much bigger a layer's scale is than the clip's for the same size on screen (a layer starts at 70 % of the
    /// canvas, a clip fits or fills it).
    private static func scaleFactor(_ c: Clip, _ A: Double) -> Double {
        var o = Overlay(kind: .image(file: ""), start: 0, duration: 1)
        o.aspect = c.aspect ?? A
        return Double(c.baseFraction(canvasAspect: A).width / max(o.baseFraction(canvasAspect: A).width, 1e-6))
    }

    /// The layer an app that only knows layers shows for this clip: the same size, look and movement.
    static func shown(_ c: Clip, at start: Double, canvas A: Double) -> Overlay {
        let len = c.duration
        var o = Overlay(kind: .video(file: c.mediaFile, sourceDuration: c.sourceDuration, inPoint: c.inPoint), start: start, duration: len)
        o.id = c.id
        o.aspect = c.aspect ?? A
        o.desqueeze = c.desqueeze
        o.loop = c.reversed == nil ? c.loop : nil
        o.speed = min(max((c.outPoint - c.inPoint) / max(len, 1e-6), 0.05), 100)
        if c.hasCurve { (o.speedCurve, o.curveIn, o.curveSpan) = (c.speedCurve, c.inPoint, c.outPoint - c.inPoint) }
        let k = scaleFactor(c, A)
        func placed(_ t: ClipTransform) -> ClipTransform { var n = t; n.scale = t.scale * k; return n }
        let first = c.keyframes.first?.look ?? c.staticLook
        o.transform = placed(first.transform)
        o.opacity = first.opacity
        o.effects = first.effects
        o.fxs = c.fxs
        let rt = c.retime
        o.keys = c.keyframes.map { q in
            var key = OverlayKey(t: min(max(rt.local(atSource: q.t), 0), len), transform: placed(q.look.transform), opacity: q.look.opacity,
                                 ease: q.ease, easeDir: q.easeDir, crop: q.crop)
            key.id = q.id
            return key
        }
        o.volume = c.volume
        o.disabled = c.disabled
        o.anim = c.anim
        o.asset = c.asset
        o.key = c.key
        (o.log, o.audioFX) = (c.log, c.audioFX)
        o.speech = SpeechFX.tuneCopy(c.speech, onto: nil)   // (of the voice a layer only has Autotune)
        if c.mask?.cutOut == true { o.mask = c.mask }   // a layer's mask always cuts out
        // (a clip's spins are kept in seconds of its footage, a layer's from its start)
        o.spinTrigger = c.spinTrigger.map { $0.moved { rt.local(atSource: $0) } }
        (o.stabilization, o.tracking, o.crop, o.filter, o.autoZoom) = (c.stabilization, c.tracking, c.crop, c.filter, c.autoZoom)
        return o
    }

    /// A clip on a higher track. `was`: the layer it was before, its own things stay (its row, what it is
    /// pinned to).
    static func of(_ c: Clip, at start: Double, canvas A: Double, was: Overlay? = nil) -> Overlay {
        var c = c
        // out of a Stack that played it at another speed: that speed is its own now
        if abs(c.outerSpeed - 1) > 1e-9 {
            if c.hasCurve { c.speedCurve = c.speedCurve?.map { SpeedPoint(t: $0.t, v: $0.v * c.outerSpeed) } } else { c.speed = c.rate }
            c.outerSpeed = 1
        }
        c.stackBlur = 0
        // (how it mixes with what is under it is the layer's own thing, apps that only know layers show it too)
        let mode = c.blend ?? .normal
        c.blend = nil
        var o = shown(c, at: start, canvas: A)
        o.clip = LayerClip(clip: c, canvas: A)
        o.blend = mode
        if let w = was {
            o.id = w.id
            (o.behindSubject, o.pin, o.style, o.track, o.lane, o.extra) = (w.behindSubject, w.pin, w.style, w.track, w.lane, w.extra)
            o.clip?.extra = w.clip?.extra ?? Extra()
        }
        return o
    }

    /// The clip this layer is. A layer from an app that only knows layers is one too when a clip can look exactly the
    /// same, nil when it can't (its glow works on its own small picture, it is cut out).
    func asClip(canvas A: Double) -> Clip? {
        guard case .video(let file, _, _) = kind else { return nil }
        let mode = blend == .normal ? nil : blend
        guard let own = clip else {
            guard looksLikeClip, var c = made(canvas: A) else { return nil }
            c.blend = mode
            return c
        }
        var c = own.clip
        (c.id, c.blend) = (id, mode)
        let was = Self.shown(c, at: start, canvas: own.canvas)
        // what another app changed on the layer since
        if kind != was.kind || abs(duration - was.duration) > 1e-6 || speed != was.speed || speedCurve != was.speedCurve
            || curveIn != was.curveIn || curveSpan != was.curveSpan {
            if file != c.mediaFile { (c.reversed, c.stack, c.still) = (nil, nil, false) }
            time(&c)
        }
        if aspect != was.aspect { c.aspect = aspect }
        if desqueeze != was.desqueeze { c.desqueeze = desqueeze }
        if !effects.isSame(as: was.effects) {
            c.effects = effects
            for k in c.keyframes.indices { c.keyframes[k].look.effects = effects }
        }
        if keys != was.keys || (keys.isEmpty && (transform != was.transform || opacity != was.opacity)) { place(&c, canvas: own.canvas) }
        if fxs != was.fxs { c.fxs = fxs }
        if volume != was.volume { c.volume = volume }
        if isOff != was.isOff { c.disabled = disabled }
        if anim != was.anim { c.anim = anim }
        if asset != was.asset { c.asset = asset }
        if key != was.key { c.key = key }
        if loop != was.loop { c.loop = loop }
        if crop != was.crop { c.crop = crop }
        if filter != was.filter { c.filter = filter }
        if autoZoom != was.autoZoom { c.autoZoom = autoZoom }
        if stabilization != was.stabilization { c.stabilization = stabilization }
        if tracking != was.tracking { c.tracking = tracking }
        if spinTrigger != was.spinTrigger { let rt = c.retime; c.spinTrigger = spinTrigger?.moved { rt.source(atLocal: $0) } }
        if mask != was.mask { c.mask = mask }
        if log != was.log { c.log = log }
        if audioFX != was.audioFX { c.audioFX = audioFX }
        if speech != was.speech { c.speech = SpeechFX.tuneCopy(speech, onto: c.speech) }
        return c
    }

    /// A plain video layer: placed, turned, colored, sped up. Nothing a clip would draw another way.
    private var looksLikeClip: Bool {
        !behindSubject && pin == nil && mask == nil && stabilization == nil && tracking == nil && spinTrigger == nil
            && autoZoom == nil && anim.isNone && fxs.isEmpty && !FilterRenderer.effects(effects, filter).hasCanvasFX && extra.isEmpty
    }

    private func made(canvas A: Double) -> Clip? {
        guard case .video(let file, let long, _) = kind else { return nil }
        var c = Clip(mediaFile: file, sourceDuration: long)
        c.id = id
        c.pitchCorrect = true
        c.motionBlurOn = false
        c.aspect = aspect
        (c.desqueeze, c.loop, c.asset, c.volume, c.disabled) = (desqueeze, loop, asset, volume, disabled)
        (c.effects, c.crop, c.filter, c.key) = (effects, crop, filter, key)
        (c.log, c.audioFX, c.speech) = (log, audioFX, speech)
        time(&c)
        guard c.outPoint - c.inPoint > 0.01, abs(c.duration - duration) < 0.05 else { return nil }
        // covering the whole frame is what a clip calls filling it
        let r = (aspect ?? A) / max(A, 1e-4), cover = max(r, 1 / max(r, 1e-6))
        c.fill = keys.isEmpty && cover > 1.001 && abs(transform.scale * 0.7 - cover) < 0.002 * cover
        place(&c, canvas: A)
        return c
    }

    /// The part of the footage and its speed, from the layer to the clip.
    private func time(_ c: inout Clip) {
        guard case .video(let file, let long, let inPoint) = kind else { return }
        c.mediaFile = file
        c.sourceDuration = long
        if let rt = curveRetime, let a = curveIn, let span = curveSpan {
            var whole = c
            (whole.inPoint, whole.outPoint, whole.speedCurve) = (a, a + span, speedCurve)
            let end = rt.source(atLocal: min(rt.local(atSource: inPoint) + duration, rt.outDuration))
            c.speedCurve = whole.subCurve((inPoint - a) / span, (end - a) / span)
            (c.inPoint, c.outPoint) = (inPoint, end)
        } else {
            c.speedCurve = nil
            c.speed = min(max(speed, 0.05), 100)
            (c.inPoint, c.outPoint) = (inPoint, min(long, inPoint + duration * c.speed))
        }
    }

    /// Where the picture is, its keyframes with it, from the layer to the clip.
    private func place(_ c: inout Clip, canvas A: Double) {
        let k = Self.scaleFactor(c, A)
        func back(_ t: ClipTransform) -> ClipTransform { var n = t; n.scale = t.scale / k; return n }
        guard !keys.isEmpty else {
            (c.transform, c.opacity, c.keyframes) = (back(transform), opacity, [])
            return
        }
        let rt = c.retime, old = c
        c.keyframes = keys.map { q in
            let s = rt.source(atLocal: q.t)
            let look = Look(transform: back(q.transform), opacity: q.opacity,
                            effects: old.keyframes.first { $0.id == q.id }?.look.effects ?? old.look(atSource: s).effects)
            var f = Keyframe(t: s, look: look, ease: q.ease, easeDir: q.easeDir, crop: q.crop)
            f.id = q.id
            return f
        }
    }
}

extension SpinTrigger {
    /// The same spins with their times counted another way.
    func moved(_ time: (Double) -> Double) -> SpinTrigger { var n = self; n.times = times.map(time); return n }
}
