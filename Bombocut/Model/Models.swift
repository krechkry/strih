import Foundation
import CoreGraphics

/// Move / scale / rotate applied to a clip on the canvas (after fit or fill), and since 1.3.1 also stretch,
/// the anchor point (the pivot for scale and turns) and the 3D turn of the whole picture as a card.
/// Every value is keyframable (`lerp`). Old projects decode with the new values at their defaults.
struct ClipTransform: Codable, Hashable {
    var extra = Extra()
    var x: Double = 0          // offset as a fraction of canvas width, + = right
    var y: Double = 0          // offset as a fraction of canvas height, + = down
    var scale: Double = 1
    var rotation: Double = 0   // radians, + = clockwise
    var stretchX: Double = 1   // extra squeeze / stretch across (on top of scale)
    var stretchY: Double = 1   // extra squeeze / stretch up and down
    var anchorX: Double = 0    // pivot as a fraction of the picture's width from its middle, + = right
    var anchorY: Double = 0    // pivot as a fraction of the picture's height from its middle, + = down
    var tiltX: Double = 0      // 3D: radians around the horizontal axis, + = the top goes away
    var tiltY: Double = 0      // 3D: radians around the vertical axis, + = the right side goes away
    var roll: Double = 0       // 3D: radians around the view axis, + = clockwise
    var perspective: Double = 0.5 // 3D: 0 = almost flat, 1 = a wide lens close up
    var depth: Double = 0      // 3D: towards the viewer (+) or away (-), as a fraction of the canvas' long side
    var hideBack = false       // 3D: the back of the card is not drawn (default: the mirrored picture shows)

    init(x: Double = 0, y: Double = 0, scale: Double = 1, rotation: Double = 0) {
        self.x = x
        self.y = y
        self.scale = scale
        self.rotation = rotation
    }

    var isIdentity: Bool {
        abs(x) < 1e-4 && abs(y) < 1e-4 && abs(scale - 1) < 1e-4 && abs(rotation) < 1e-4 && !hasExtras
    }

    /// Stretch, anchor or a 3D turn are set (the 1.3.1 values).
    var hasExtras: Bool { stretched || anchored || has3D }
    var stretched: Bool { abs(stretchX - 1) > 1e-4 || abs(stretchY - 1) > 1e-4 }
    var anchored: Bool { abs(anchorX) > 1e-4 || abs(anchorY) > 1e-4 }
    /// The picture is turned in 3D or moved in depth (a perspective alone changes nothing).
    var has3D: Bool { abs(tiltX) > 1e-4 || abs(tiltY) > 1e-4 || abs(roll) > 1e-4 || abs(depth) > 1e-4 }

    /// Only the flat placement (the 3D values back at their defaults).
    var flat: ClipTransform {
        var t = self
        t.tiltX = 0; t.tiltY = 0; t.roll = 0; t.depth = 0
        return t
    }

    /// The anchor on screen, from the picture's middle, for a picture `bw` x `bh` points before scale (y down).
    func anchorPoint(_ bw: CGFloat, _ bh: CGFloat) -> CGPoint {
        CGPoint(x: CGFloat(anchorX) * bw, y: CGFloat(anchorY) * bh)
    }

    /// Stretch, scale and rotation around the anchor, for a picture `bw` x `bh` that is centered on 0, 0
    /// (fitted, before scale). `yUp`: Core Image coordinates (a clockwise turn is a negative angle there).
    func picture(_ bw: CGFloat, _ bh: CGFloat, yUp: Bool) -> CGAffineTransform {
        let a = anchorPoint(bw, bh)
        let ay: CGFloat = yUp ? -a.y : a.y
        let angle: CGFloat = CGFloat(yUp ? -rotation : rotation)
        let sx = CGFloat(scale * stretchX), sy = CGFloat(scale * stretchY)
        return CGAffineTransform(translationX: -a.x, y: -ay)
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(translationX: a.x, y: ay))
    }

    /// The whole flat placement in screen points (y down): a picture `bw` x `bh` centered on 0, 0
    /// to the canvas (stretch, scale, turn around the anchor, then moved by x / y from the canvas middle).
    func onCanvas(_ bw: CGFloat, _ bh: CGFloat, canvas: CGSize) -> CGAffineTransform {
        picture(bw, bh, yUp: false)
            .concatenating(CGAffineTransform(translationX: canvas.width / 2 + CGFloat(x) * canvas.width,
                                             y: canvas.height / 2 + CGFloat(y) * canvas.height))
    }

    /// Where the anchor sits on the canvas (screen points, y down) for a picture `bw` x `bh` before scale.
    func anchorOnCanvas(_ bw: CGFloat, _ bh: CGFloat, canvas: CGSize) -> CGPoint {
        let a = anchorPoint(bw, bh)
        return CGPoint(x: canvas.width / 2 + CGFloat(x) * canvas.width + a.x,
                       y: canvas.height / 2 + CGFloat(y) * canvas.height + a.y)
    }

    /// Fingers moved the picture by `g` (screen points): the new placement. The anchor's point on screen
    /// follows `g`, scale and angle take its scale and angle (stretch and the 3D values stay).
    func moved(by g: CGAffineTransform, _ bw: CGFloat, _ bh: CGFloat, canvas: CGSize) -> ClipTransform {
        let w = canvas.width, h = canvas.height
        let a = anchorPoint(bw, bh)
        let p0 = anchorOnCanvas(bw, bh, canvas: canvas)
        let p1 = p0.applying(g)
        var t = self
        t.x = Double((p1.x - a.x - w / 2) / max(w, 1))
        t.y = Double((p1.y - a.y - h / 2) / max(h, 1))
        t.scale = min(max(scale * Double(hypot(g.a, g.b)), 0.05), 20)
        t.rotation = rotation + Double(atan2(g.b, g.a))
        return t
    }

    static func lerp(_ a: ClipTransform, _ b: ClipTransform, _ f: Double) -> ClipTransform {
        func m(_ p: Double, _ q: Double) -> Double { p + (q - p) * f }
        // zoom and stretch feel even when interpolated in log space
        func lg(_ p: Double, _ q: Double) -> Double {
            let p0 = max(p, 0.001), q0 = max(q, 0.001)
            return exp(log(p0) + (log(q0) - log(p0)) * f)
        }
        var t = ClipTransform()
        t.x = m(a.x, b.x)
        t.y = m(a.y, b.y)
        t.rotation = m(a.rotation, b.rotation)
        t.scale = lg(a.scale, b.scale)
        t.stretchX = lg(a.stretchX, b.stretchX)
        t.stretchY = lg(a.stretchY, b.stretchY)
        t.anchorX = m(a.anchorX, b.anchorX)
        t.anchorY = m(a.anchorY, b.anchorY)
        t.tiltX = m(a.tiltX, b.tiltX)
        t.tiltY = m(a.tiltY, b.tiltY)
        t.roll = m(a.roll, b.roll)
        t.perspective = m(a.perspective, b.perspective)
        t.depth = m(a.depth, b.depth)
        t.hideBack = f < 0.5 ? a.hideBack : b.hideBack
        t.extra = f < 0.5 ? a.extra : b.extra
        return t
    }

    enum CodingKeys: String, CodingKey {
        case extra, x, y, scale, rotation, stretchX, stretchY, anchorX, anchorY, tiltX, tiltY, roll, perspective, depth, hideBack
    }
}

extension ClipTransform {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys, _ def: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: k)) ?? def }
        self.init(x: v(.x, 0), y: v(.y, 0), scale: v(.scale, 1), rotation: v(.rotation, 0))
        stretchX = v(.stretchX, 1)
        stretchY = v(.stretchY, 1)
        anchorX = v(.anchorX, 0)
        anchorY = v(.anchorY, 0)
        tiltX = v(.tiltX, 0)
        tiltY = v(.tiltY, 0)
        roll = v(.roll, 0)
        perspective = v(.perspective, 0.5)
        depth = v(.depth, 0)
        hideBack = (try? c.decodeIfPresent(Bool.self, forKey: .hideBack)) ?? false
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// Old projects stay small: the 1.3.1 values are written only when they are set.
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(scale, forKey: .scale)
        try c.encode(rotation, forKey: .rotation)
        if stretchX != 1 { try c.encode(stretchX, forKey: .stretchX) }
        if stretchY != 1 { try c.encode(stretchY, forKey: .stretchY) }
        if anchorX != 0 { try c.encode(anchorX, forKey: .anchorX) }
        if anchorY != 0 { try c.encode(anchorY, forKey: .anchorY) }
        if tiltX != 0 { try c.encode(tiltX, forKey: .tiltX) }
        if tiltY != 0 { try c.encode(tiltY, forKey: .tiltY) }
        if roll != 0 { try c.encode(roll, forKey: .roll) }
        if perspective != 0.5 { try c.encode(perspective, forKey: .perspective) }
        if depth != 0 { try c.encode(depth, forKey: .depth) }
        if hideBack { try c.encode(hideBack, forKey: .hideBack) }
    }
}

/// One point of a custom speed curve.
struct SpeedPoint: Codable, Hashable {
    var extra = Extra()
    var t: Double   // 0...1 along the clip's source range
    var v: Double   // speed multiplier
}

enum SpeedCurve {
    static let minV = 0.05
    static let maxV = 15.0

    static func flat(_ v: Double = 1) -> [SpeedPoint] {
        let c = min(max(v, minV), maxV)
        return [0, 0.25, 0.5, 0.75, 1].map { SpeedPoint(t: $0, v: c) }
    }

    /// Smooth curve through the points without overshoot (monotone cubic in log2 space).
    static func value(_ pts: [SpeedPoint], at u: Double) -> Double {
        guard let first = pts.first else { return 1 }
        let n = pts.count
        if n == 1 || u <= first.t { return first.v }
        if u >= pts[n - 1].t { return pts[n - 1].v }
        let xs = pts.map(\.t)
        let ys = pts.map { log2(max($0.v, 0.01)) }

        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let h = xs[i + 1] - xs[i]
            d[i] = h > 1e-9 ? (ys[i + 1] - ys[i]) / h : 0
        }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]
        m[n - 1] = d[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
        }
        for i in 0..<(n - 1) {
            if abs(d[i]) < 1e-12 {
                m[i] = 0
                m[i + 1] = 0
            } else {
                let a = m[i] / d[i], b = m[i + 1] / d[i]
                let s = a * a + b * b
                if s > 9 {
                    let tau = 3 / s.squareRoot()
                    m[i] = tau * a * d[i]
                    m[i + 1] = tau * b * d[i]
                }
            }
        }

        var k = 0
        while k < n - 2 && u > xs[k + 1] { k += 1 }
        let h = xs[k + 1] - xs[k]
        guard h > 1e-9 else { return pts[k + 1].v }
        let s = (u - xs[k]) / h
        let s2 = s * s, s3 = s2 * s
        let y = (2 * s3 - 3 * s2 + 1) * ys[k] + (s3 - 2 * s2 + s) * h * m[k]
            + (-2 * s3 + 3 * s2) * ys[k + 1] + (s3 - s2) * h * m[k + 1]
        return min(max(pow(2, y), minV), maxV)
    }
}

/// Maps timeline time inside a clip to source time, for constant speed or a curve.
/// The composition is built from exactly these segments, so durations always match.
struct Retime: Hashable {
    struct Seg: Hashable {
        var src0: Double
        var srcLen: Double
        var out0: Double
        var outLen: Double
    }

    let segs: [Seg]
    let outDuration: Double

    init(_ c: Clip) {
        self.init(inPoint: c.inPoint, length: c.outPoint - c.inPoint, curve: c.speedCurve, speed: c.speed, factor: c.outerSpeed)
    }

    /// `length` source seconds from `inPoint`, at `speed` or along `curve` (0...1 over that source range).
    /// `factor`: a speed on top of it all (the clip's Stack).
    init(inPoint: Double, length: Double, curve: [SpeedPoint]?, speed: Double = 1, factor: Double = 1) {
        let factor = max(factor, 0.01)
        let len = max(0, length)
        if let pts = curve, pts.count >= 2, len > 0 {
            let n = min(240, max(8, Int((len * 12).rounded(.up))))
            let step = len / Double(n)
            var out = 0.0
            var arr: [Seg] = []
            arr.reserveCapacity(n)
            for i in 0..<n {
                let v = SpeedCurve.value(pts, at: (Double(i) + 0.5) / Double(n)) * factor
                let ol = step / v
                arr.append(Seg(src0: inPoint + Double(i) * step, srcLen: step, out0: out, outLen: ol))
                out += ol
            }
            segs = Self.joined(arr)
            outDuration = out
        } else {
            let v = max(speed * factor, 0.01)
            segs = [Seg(src0: inPoint, srcLen: len, out0: 0, outLen: len / v)]
            outDuration = len / v
        }
    }

    /// Shortest piece the composition gets (output seconds). Where a curve speeds up, the even source steps
    /// played as edits of a frame or less each, and the player stuttered right there (each edit is a new
    /// time-scaled piece for the decoder and the sound's pitch keeper). Neighbours are joined until a piece
    /// lasts this long, and pieces of (nearly) the same speed always become one. Lengths are summed, so the
    /// clip's duration stays exactly what it was.
    static let minPiece = 1.0 / 12

    static func joined(_ fine: [Seg]) -> [Seg] {
        guard var run = fine.first else { return fine }
        var out: [Seg] = []
        out.reserveCapacity(fine.count)
        for s in fine.dropFirst() {
            let runV = run.srcLen / max(run.outLen, 1e-12)
            let v = s.srcLen / max(s.outLen, 1e-12)
            if run.outLen < minPiece || abs(v / runV - 1) < 0.02 {
                run.srcLen += s.srcLen
                run.outLen += s.outLen
            } else {
                out.append(run)
                run = Seg(src0: s.src0, srcLen: s.srcLen, out0: run.out0 + run.outLen, outLen: s.outLen)
            }
        }
        // a short last piece goes into the one before
        if run.outLen < minPiece / 2, var last = out.popLast() {
            last.srcLen += run.srcLen
            last.outLen += run.outLen
            run = last
        }
        out.append(run)
        return out
    }

    private func segIndex(local t: Double) -> Int {
        var lo = 0, hi = segs.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if segs[mid].out0 <= t { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Source seconds shown at local time t (seconds from the clip's start on the timeline).
    func source(atLocal t: Double) -> Double {
        guard !segs.isEmpty else { return 0 }
        let t = min(max(0, t), outDuration)
        let s = segs[segIndex(local: t)]
        let f = s.outLen > 0 ? (t - s.out0) / s.outLen : 0
        return s.src0 + min(max(f, 0), 1) * s.srcLen
    }

    /// Local timeline time at which source time x is shown.
    func local(atSource x: Double) -> Double {
        guard !segs.isEmpty else { return 0 }
        var lo = 0, hi = segs.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if segs[mid].src0 <= x { lo = mid } else { hi = mid - 1 }
        }
        let s = segs[lo]
        let f = s.srcLen > 0 ? (x - s.src0) / s.srcLen : 0
        return s.out0 + min(max(f, 0), 1) * s.outLen
    }

    /// Playback speed at local time t.
    func speed(atLocal t: Double) -> Double {
        guard !segs.isEmpty else { return 1 }
        let s = segs[segIndex(local: min(max(0, t), outDuration))]
        return s.outLen > 0 ? s.srcLen / s.outLen : 1
    }
}

/// One piece of source media placed on the timeline.
/// Decoding is tolerant (decodeIfPresent with defaults) so older projects keep opening.
struct Clip: Identifiable, Codable, Hashable {
    var extra = Extra()
    var id = UUID()
    var mediaFile: String          // file name inside Documents/Media
    var sourceDuration: Double     // full length of the source video track
    var inPoint: Double            // seconds in source
    var outPoint: Double           // seconds in source
    var volume: Double = 1         // 0...1
    /// Disabled: keeps its place on the timeline, but shows nothing (the background) and plays no sound.
    var disabled: Bool?
    var fill: Bool = false         // false = fit inside canvas, true = fill (crop)
    var speed: Double = 1          // constant speed, used when there is no curve
    var speedCurve: [SpeedPoint]?  // custom curve, overrides constant speed
    var pitchCorrect: Bool = true  // keep pitch when sped up / slowed down
    /// Speed curve points stay on their frames when the clip is trimmed: a longer clip gets 1x in the new part
    /// (nil: Settings > Defaults). Off: the curve stretches with the clip.
    var curveSticks: Bool?
    var transform = ClipTransform()
    var opacity = 1.0
    var effects = Effects()
    var keyframes: [Keyframe] = [] // sorted by source time; each is about one thing (Keyframes.swift)
    var aspect: Double?            // source width / height, upright
    var smoothSlowMo = false       // invent in-between frames when slowed down
    var mask: SubjectMask?         // subject cut-out for background effects / overlays behind the subject
    var motionBlur = 0.5           // 0...1 amount, smear along the movement (Apple Video Toolbox)
    var motionBlurOn = false       // the switch: the amount stays when it is off
    /// What the renderer uses.
    var blurAmount: Double { max(motionBlurOn ? motionBlur : 0, stackBlur) }
    /// Its Stack's motion blur (the footage smears at least this much), kept in step like `outerSpeed`, not saved.
    var stackBlur = 0.0
    var blurDirection = BlurDirection.both
    var anim = AnimPair()          // in / out animation of the clip
    var cut: CutTransition?        // how this clip comes in over the one before it (the two overlap)
    var speech: SpeechFX?          // noise removal, voice enhancer, Apple Audio Mix
    var still = false              // a photo or a freeze frame (a held picture, see StillVideo)
    /// An animated GIF (1.5): seconds of footage per loop. The footage repeats the GIF (see GifVideo); the clip's
    /// edges snap to the loop ends. nil for everything else.
    var loop: Double?
    /// The GIF loop its edges snap to (not for a reversed copy, a Stack or a speed curve).
    var gifLoop: Double? { reversed == nil && stack == nil && !hasCurve ? loop.flatMap { $0 > 0.02 ? $0 : nil } : nil }
    var reversed: ReverseOrigin?   // playing backwards: a reversed copy stands in for the original part
    var asset: String?             // the Photos item it came from (marks it as used in the gallery)
    var autoZoom: AutoZoom?        // a slow zoom from the first frame to the last
    var crop: CropRect?            // crop of its own picture (soft edge, rounded corners)
    var stack: [Clip]?             // a Stack: the clips it was made of (rendered into `mediaFile`), back on Unstack
    var filter: LookFilter?        // a look from the Filters gallery, after Adjust
    var log: LogCurve?             // the log its footage was shot in: Adjust counts in the light of the scene
    var key: ChromaKey?            // chroma key: a green / blue screen made see-through
    var spinTrigger: SpinTrigger?  // Spin-That-Shit trigger: spins where the phrase is said (source seconds)
    var desqueeze: Double?         // anamorphic de-squeeze (1.33, 1.5, 2...): `aspect` already includes it
    var fx: ClipFX?                // the clip's first video effect (older apps and Android read only this one)
    var moreFX: [ClipFX]?          // the effects on top of it, in order (iOS 1.5 13: effects stack)
    var audioFX: [AudioFXItem]?    // effects on its sound, in order (Audio FX, 1.6; Autotune is in `speech`, before them)
    /// Every effect on the clip, in order (the first goes on first). See ClipFX.swift.
    var fxs: [ClipFX] {
        get { FXStack.joined(fx, moreFX) }
        set { (fx, moreFX) = FXStack.split(newValue) }
    }
    var fadeIn = 0.0               // seconds its sound rises from silence at the start
    var fadeOut = 0.0              // seconds its sound sinks to silence at the end
    /// The sound fades as they play (each at most half the clip).
    var fades: (in: Double, out: Double) { Fade.fit(fadeIn, fadeOut, length: duration) }
    /// Its Stack's speed, on top of its own (kept in step by `Project.syncStackSpeeds`, not saved).
    var outerSpeed = 1.0
    /// The constant speed it really plays at (its own and its Stack's).
    var rate: Double { max(speed * outerSpeed, 0.01) }

    /// Look used when the clip has no keyframes.
    var staticLook: Look {
        get { Look(transform: transform, opacity: opacity, effects: effects) }
        set { transform = newValue.transform; opacity = newValue.opacity; effects = newValue.effects }
    }
    var stabilization: Stabilization?
    var tracking: Tracking?

    /// Look at a source time (keyframes / static only; cheap, for the UI).
    func look(atSource s: Double) -> Look {
        LookState(fill: fill, look: staticLook, keyframes: keyframes).look(atSource: s)
    }

    /// Crop at a source time (the fixed one, or the keyframes' crops).
    func crop(atSource s: Double) -> CropRect? {
        LookState(fill: fill, look: staticLook, keyframes: keyframes, crop: crop).crop(atSource: s)
    }

    /// A crop change at source time s: the fixed crop, or with crop keyframes the one there (a new one if none).
    mutating func editCrop(atSource s: Double, _ change: (inout CropRect) -> Void) {
        editCrop(at: s, change)
    }

    var lookState: LookState {
        LookState(fill: fill, look: staticLook, keyframes: keyframes,
                  stab: stabilization?.curve(aspect: aspect ?? 16.0 / 9), even: stabilization?.even, track: tracking?.curve(), mask: mask,
                  motionBlur: blurAmount, blurDirection: blurDirection, anim: anim, autoZoom: autoZoom, crop: crop,
                  filter: filter, log: log, key: key,
                  spin: spinPlan, desqueeze: CGFloat(desqueeze ?? 1), fxs: fxs)
    }

    /// The Spin-That-Shit spins in seconds from the clip's start (they are kept in source seconds).
    var spinPlan: SpinPlan? {
        guard let trig = spinTrigger else { return nil }
        let rt = retime
        return SpinPlan(trigger: trig, local: { s in rt.local(atSource: s) })
    }

    /// Files this clip needs: its own, the original of a reversed clip, and everything inside a Stack.
    var allMediaFiles: [String] {
        (isGap ? [] : [mediaFile]) + (reversed.map { [$0.mediaFile] } ?? []) + (stack ?? []).flatMap(\.allMediaFiles)
    }

    var retime: Retime { Retime(self) }

    /// Footage left before the in point / after the out point, in timeline seconds (a transition can play over
    /// it). None for speed curves and held pictures.
    var headHandle: Double {
        guard !hasCurve, !still, reversed == nil, stack == nil else { return 0 }
        return max(0, inPoint / rate)
    }
    var tailHandle: Double {
        guard !hasCurve, !still, reversed == nil, stack == nil else { return 0 }
        return max(0, (sourceDuration - outPoint) / rate)
    }

    /// The clip with `head` / `tail` timeline seconds of its handles added (constant speed only).
    func withHandles(head: Double, tail: Double) -> Clip {
        guard head > 0 || tail > 0, !hasCurve else { return self }
        var c = self
        let v = rate
        c.inPoint = max(0, inPoint - head * v)
        c.outPoint = min(sourceDuration, outPoint + tail * v)
        return c
    }
    /// Length on the timeline.
    var duration: Double { retime.outDuration }
    var hasCurve: Bool { (speedCurve?.count ?? 0) >= 2 }

    init(mediaFile: String, sourceDuration: Double) {
        self.mediaFile = mediaFile
        self.sourceDuration = sourceDuration
        self.inPoint = 0
        self.outPoint = sourceDuration
        self.pitchCorrect = Defaults.keepPitch
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case extra, id, mediaFile, sourceDuration, inPoint, outPoint, volume, fill, speed
        case curveSticks
        case speedCurve, pitchCorrect, transform, aspect, opacity, effects, keyframes, groupKeys, stabilization, tracking, smoothSlowMo, mask
        case motionBlur, motionBlurOn, blurDirection, anim, cut, speech, still, reversed, asset, autoZoom, stack, crop
        case fadeIn, fadeOut, filter, log, key, spinTrigger, desqueeze, disabled, fx, moreFX, loop, audioFX
    }

    var isOff: Bool { disabled == true }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        disabled = try? c.decodeIfPresent(Bool.self, forKey: .disabled)
        mediaFile = try c.decode(String.self, forKey: .mediaFile)
        sourceDuration = try c.decode(Double.self, forKey: .sourceDuration)
        inPoint = try c.decodeIfPresent(Double.self, forKey: .inPoint) ?? 0
        outPoint = try c.decodeIfPresent(Double.self, forKey: .outPoint) ?? sourceDuration
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        fill = try c.decodeIfPresent(Bool.self, forKey: .fill) ?? false
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        speedCurve = try c.decodeIfPresent([SpeedPoint].self, forKey: .speedCurve)
        pitchCorrect = try c.decodeIfPresent(Bool.self, forKey: .pitchCorrect) ?? true
        curveSticks = try? c.decodeIfPresent(Bool.self, forKey: .curveSticks)
        transform = try c.decodeIfPresent(ClipTransform.self, forKey: .transform) ?? ClipTransform()
        aspect = try c.decodeIfPresent(Double.self, forKey: .aspect)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        effects = try c.decodeIfPresent(Effects.self, forKey: .effects) ?? Effects()
        var shared = try c.decodeIfPresent([SharedKeyframe].self, forKey: .keyframes) ?? []
        stabilization = try c.decodeIfPresent(Stabilization.self, forKey: .stabilization)
        tracking = try c.decodeIfPresent(Tracking.self, forKey: .tracking)
        smoothSlowMo = try c.decodeIfPresent(Bool.self, forKey: .smoothSlowMo) ?? false
        mask = try c.decodeIfPresent(SubjectMask.self, forKey: .mask)
        motionBlur = try c.decodeIfPresent(Double.self, forKey: .motionBlur) ?? 0
        let savedOn = try c.decodeIfPresent(Bool.self, forKey: .motionBlurOn)
        blurDirection = try c.decodeIfPresent(BlurDirection.self, forKey: .blurDirection) ?? .both
        anim = (try? c.decodeIfPresent(AnimPair.self, forKey: .anim)) ?? AnimPair()
        cut = try? c.decodeIfPresent(CutTransition.self, forKey: .cut)
        speech = try? c.decodeIfPresent(SpeechFX.self, forKey: .speech)
        still = try c.decodeIfPresent(Bool.self, forKey: .still) ?? false
        reversed = try? c.decodeIfPresent(ReverseOrigin.self, forKey: .reversed)
        asset = try? c.decodeIfPresent(String.self, forKey: .asset)
        autoZoom = try? c.decodeIfPresent(AutoZoom.self, forKey: .autoZoom)
        stack = try? c.decodeIfPresent([Clip].self, forKey: .stack)
        crop = try? c.decodeIfPresent(CropRect.self, forKey: .crop)
        filter = try? c.decodeIfPresent(LookFilter.self, forKey: .filter)
        log = try? c.decodeIfPresent(LogCurve.self, forKey: .log)
        key = try? c.decodeIfPresent(ChromaKey.self, forKey: .key)
        spinTrigger = try? c.decodeIfPresent(SpinTrigger.self, forKey: .spinTrigger)
        desqueeze = try? c.decodeIfPresent(Double.self, forKey: .desqueeze)
        fx = try? c.decodeIfPresent(ClipFX.self, forKey: .fx)
        moreFX = FXStack.decodeMore(c, forKey: .moreFX)
        if fx == nil, moreFX != nil { fxs = moreFX ?? [] }
        loop = try? c.decodeIfPresent(Double.self, forKey: .loop)
        audioFX = try? c.decodeIfPresent([AudioFXItem].self, forKey: .audioFX)
        fadeIn = (try? c.decodeIfPresent(Double.self, forKey: .fadeIn)) ?? 0
        fadeOut = (try? c.decodeIfPresent(Double.self, forKey: .fadeOut)) ?? 0
        // older projects kept motion blur among the Adjust effects
        if motionBlur == 0 {
            motionBlur = max(effects.motionBlur, shared.map(\.look.effects.motionBlur).max() ?? 0)
        }
        effects.motionBlur = 0
        for i in shared.indices { shared[i].look.effects.motionBlur = 0 }
        Effects.settle(&effects, &shared)
        // projects from before the switch: on when an amount was set
        motionBlurOn = savedOn ?? (motionBlur > 0.001)
        if motionBlur < 0.001 { motionBlur = 0.5 }
        extra = try c.decode(Extra.self, forKey: .extra)
        takeKeyframes(shared: shared, own: (try? ProjectCoder.items(Keyframe.self, c, .groupKeys, ReadLog.of(d))) ?? nil)
        settleLook()
    }

    /// Like the built-in encoding, but with the keyframes in their two lists (Keyframes.swift). Every key has its line
    /// here, the compiler asks for a new one.
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        let shared = sharedKeyframes
        for k in CodingKeys.allCases {
            switch k {
            case .extra: try c.encode(extra, forKey: k)
            case .id: try c.encode(id, forKey: k)
            case .mediaFile: try c.encode(mediaFile, forKey: k)
            case .sourceDuration: try c.encode(sourceDuration, forKey: k)
            case .inPoint: try c.encode(inPoint, forKey: k)
            case .outPoint: try c.encode(outPoint, forKey: k)
            case .volume: try c.encode(volume, forKey: k)
            case .fill: try c.encode(fill, forKey: k)
            case .speed: try c.encode(speed, forKey: k)
            case .curveSticks: try c.encodeIfPresent(curveSticks, forKey: k)
            case .speedCurve: try c.encodeIfPresent(speedCurve, forKey: k)
            case .pitchCorrect: try c.encode(pitchCorrect, forKey: k)
            case .transform: try c.encode(transform, forKey: k)
            case .aspect: try c.encodeIfPresent(aspect, forKey: k)
            case .opacity: try c.encode(opacity, forKey: k)
            case .effects: try c.encode(effects, forKey: k)
            case .keyframes: try c.encode(shared, forKey: k)
            case .groupKeys: try c.encodeIfPresent(ownKeyframes(shared), forKey: k)
            case .stabilization: try c.encodeIfPresent(stabilization, forKey: k)
            case .tracking: try c.encodeIfPresent(tracking, forKey: k)
            case .smoothSlowMo: try c.encode(smoothSlowMo, forKey: k)
            case .mask: try c.encodeIfPresent(mask, forKey: k)
            case .motionBlur: try c.encode(motionBlur, forKey: k)
            case .motionBlurOn: try c.encode(motionBlurOn, forKey: k)
            case .blurDirection: try c.encode(blurDirection, forKey: k)
            case .anim: try c.encode(anim, forKey: k)
            case .cut: try c.encodeIfPresent(cut, forKey: k)
            case .speech: try c.encodeIfPresent(speech, forKey: k)
            case .still: try c.encode(still, forKey: k)
            case .reversed: try c.encodeIfPresent(reversed, forKey: k)
            case .asset: try c.encodeIfPresent(asset, forKey: k)
            case .autoZoom: try c.encodeIfPresent(autoZoom, forKey: k)
            case .stack: try c.encodeIfPresent(stack, forKey: k)
            case .crop: try c.encodeIfPresent(crop, forKey: k)
            case .fadeIn: try c.encode(fadeIn, forKey: k)
            case .fadeOut: try c.encode(fadeOut, forKey: k)
            case .filter: try c.encodeIfPresent(filter, forKey: k)
            case .log: try c.encodeIfPresent(log, forKey: k)
            case .key: try c.encodeIfPresent(key, forKey: k)
            case .spinTrigger: try c.encodeIfPresent(spinTrigger, forKey: k)
            case .desqueeze: try c.encodeIfPresent(desqueeze, forKey: k)
            case .disabled: try c.encodeIfPresent(disabled, forKey: k)
            case .fx: try c.encodeIfPresent(fx, forKey: k)
            case .moreFX: try c.encodeIfPresent(moreFX, forKey: k)
            case .loop: try c.encodeIfPresent(loop, forKey: k)
            case .audioFX: try c.encodeIfPresent(audioFX, forKey: k)
            }
        }
    }

    /// Needs the neighbouring source frames while rendering (motion blur or smooth slow motion).
    var needsNeighbours: Bool {
        // (Slow Shutter's long exposure is a motion blur from the frames at the shutter's opening and closing)
        let blur = blurAmount > 0.001 || fxs.steps?.open ?? 0 > 0.0001
        let slow = smoothSlowMo && retime.segs.contains { $0.outLen > $0.srcLen * 1.05 }
        return blur || slow
    }

    var sticksCurve: Bool { curveSticks ?? Defaults.stickSpeedCurve }

    /// `o`'s curve on this clip's source range with every point kept on its frame (trims, rolls, slips with
    /// Stick to frames): a part that's new runs at 1x (the old edge keeps its point), a part cut off is cut
    /// from the curve (the new edge gets the speed it had there).
    func stuckCurve(from o: Clip) -> [SpeedPoint]? {
        guard let pts = o.speedCurve, pts.count >= 2 else { return speedCurve }
        let a0 = o.inPoint, len0 = o.outPoint - o.inPoint
        let a1 = inPoint, len1 = outPoint - inPoint
        guard len0 > 1e-6, len1 > 1e-6 else { return o.speedCurve }
        let eps = 1e-4
        func u(_ src: Double) -> Double { (src - a1) / len1 }
        func old(_ src: Double) -> Double { SpeedCurve.value(pts, at: min(max((src - a0) / len0, 0), 1)) }
        let headAdded = u(a0) > eps
        let tailAdded = u(a0 + len0) < 1 - eps
        var out = [SpeedPoint(t: 0, v: headAdded ? 1 : old(a1))]
        for p in pts {
            let t = u(a0 + p.t * len0)
            if t > eps, t < 1 - eps, t - out[out.count - 1].t > 0.002 { out.append(SpeedPoint(t: t, v: p.v)) }
        }
        out.append(SpeedPoint(t: 1, v: tailAdded ? 1 : old(a1 + len1)))
        return out
    }

    /// This clip with one edge moved to `edge` (source seconds), the way a ripple trim does it.
    func withEdge(_ edge: Double, leading: Bool) -> Clip {
        var c = self
        if leading { c.inPoint = edge } else { c.outPoint = edge }
        if hasCurve && sticksCurve { c.speedCurve = c.stuckCurve(from: self) }
        return c
    }

    /// Where a trimmed edge can go (source seconds): from the shortest clip (a tenth of a second of footage) to
    /// all the footage on that side.
    func trimEdgeRange(leading: Bool) -> ClosedRange<Double> {
        if leading { return 0...max(0, outPoint - 0.1) }
        return min(inPoint + 0.1, sourceDuration)...max(sourceDuration, inPoint + 0.1)
    }

    /// Shortest and longest the clip can get by trimming one edge (timeline seconds).
    func trimLengthRange(leading: Bool) -> ClosedRange<Double> {
        let r = trimEdgeRange(leading: leading)
        let a = withEdge(r.lowerBound, leading: leading).duration
        let b = withEdge(r.upperBound, leading: leading).duration
        return min(a, b)...max(a, b)
    }

    /// Ripple-trimmed on one edge so it lasts `length` timeline seconds (as close as its footage allows).
    /// Searches the edge, so speed curves, Stick to frames and a Stack's speed all count.
    func trimmed(toLength length: Double, leading: Bool) -> Clip {
        let r = trimEdgeRange(leading: leading)
        // head: a later edge is a shorter clip; tail: a later edge is a longer one
        var lo = r.lowerBound, hi = r.upperBound
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            let d = withEdge(mid, leading: leading).duration
            let tooLong = d > length
            if leading == tooLong { lo = mid } else { hi = mid }
            if hi - lo < 1e-7 { break }
        }
        return withEdge((lo + hi) / 2, leading: leading)
    }

    /// Part of the curve between normalized positions u0 and u1, renormalized to 0...1 (used by split).
    func subCurve(_ u0: Double, _ u1: Double) -> [SpeedPoint]? {
        guard let pts = speedCurve, pts.count >= 2, u1 - u0 > 1e-6 else { return speedCurve }
        var out = [SpeedPoint(t: 0, v: SpeedCurve.value(pts, at: u0))]
        for p in pts where p.t > u0 + 1e-6 && p.t < u1 - 1e-6 {
            out.append(SpeedPoint(t: (p.t - u0) / (u1 - u0), v: p.v))
        }
        out.append(SpeedPoint(t: 1, v: SpeedCurve.value(pts, at: u1)))
        return out
    }

    /// Size of the clip on the canvas before its transform, as a fraction of canvas width and height.
    static func baseFraction(aspect a: Double, fill: Bool, canvasAspect A: Double) -> CGSize {
        let r = max(a, 0.0001) / max(A, 0.0001)
        if fill { return CGSize(width: max(1, r), height: max(1, 1 / r)) }
        return CGSize(width: min(1, r), height: min(1, 1 / r))
    }

    func baseFraction(canvasAspect A: Double) -> CGSize {
        Clip.baseFraction(aspect: aspect ?? A, fill: fill, canvasAspect: A)
    }

    var speedLabel: String? {
        if hasCurve { return "curve" }
        if abs(speed - 1) < 0.001 { return nil }
        return Fmt.speed(speed)
    }
}

extension Clip: Keyframed {
    static var keysEffects: Bool { true }

    func isHere(_ s: Double) -> (Double) -> Bool {
        let rt = retime
        let here = rt.local(atSource: s)
        return { abs(rt.local(atSource: $0) - here) < 0.025 }
    }
}

/// Where a reversed clip came from: the original file and the part of it that was reversed.
struct ReverseOrigin: Codable, Hashable {
    var extra = Extra()
    var mediaFile: String
    var sourceDuration: Double
    var inPoint: Double
    var outPoint: Double
}

extension Clip {
    /// Speed curve played the other way round.
    static func mirrored(_ pts: [SpeedPoint]?) -> [SpeedPoint]? {
        pts.map { $0.reversed().map { SpeedPoint(t: 1 - $0.t, v: $0.v) } }
    }

    /// Keyframes on the other time axis (source time s becomes `pivot - s`); easing stays with its stretch.
    static func mirrored(_ keys: [Keyframe], pivot: Double) -> [Keyframe] {
        // each function's keyframes have stretches of their own
        var all = KeyGroup.allCases.flatMap { mirroredGroup(keys.of($0), pivot: pivot) }
        all.sortByTime()
        return all
    }

    private static func mirroredGroup(_ keys: [Keyframe], pivot: Double) -> [Keyframe] {
        let flipped = keys.map { k -> Keyframe in var n = k; n.t = pivot - k.t; return n }.sorted { $0.t < $1.t }
        var out = flipped
        for i in out.indices {
            // the stretch after this one (going forward now) used the ease of the keyframe that started it before
            if let j = keys.firstIndex(where: { $0.id == flipped[i].id }), j > 0 { out[i].ease = keys[j - 1].ease }
            // (a newer version's own curve was for the stretch the other way)
            out[i].extra.drop("curve")
        }
        return out
    }

    /// Swap to the reversed copy at `file` (covering inPoint...outPoint of the current file, `length` long). `made`:
    /// what the copy covers when the clip was trimmed or split while it was being made: it used to play other
    /// footage then (audit 1.5.2).
    func reversing(to file: String, length: Double, made: ClosedRange<Double>? = nil) -> Clip {
        var c = self
        let from = made?.lowerBound ?? inPoint, to = made?.upperBound ?? outPoint
        c.reversed = ReverseOrigin(mediaFile: mediaFile, sourceDuration: sourceDuration, inPoint: from, outPoint: to)
        c.mediaFile = file
        c.sourceDuration = length
        c.inPoint = max(0, to - outPoint)
        c.outPoint = min(length, to - inPoint)
        c.speedCurve = Clip.mirrored(speedCurve)
        c.keyframes = Clip.mirrored(keyframes, pivot: to)
        // shake and tracking were measured on the forward footage
        c.stabilization = nil
        c.tracking = nil
        return c
    }

    /// Back to the original file, keeping any trims made while reversed.
    func unreversed() -> Clip {
        guard let o = reversed else { return self }
        var c = self
        c.mediaFile = o.mediaFile
        c.sourceDuration = o.sourceDuration
        c.inPoint = max(0, o.outPoint - outPoint)
        c.outPoint = min(o.sourceDuration, o.outPoint - inPoint)
        c.speedCurve = Clip.mirrored(speedCurve)
        c.keyframes = Clip.mirrored(keyframes, pivot: o.outPoint)
        c.reversed = nil
        return c
    }
}

/// Output frame shape. Stored as a ratio, real pixel size is picked at export.
struct Canvas: Codable, Hashable {
    var extra = Extra()
    var ratioW: Double = 9
    var ratioH: Double = 16

    var aspect: Double { ratioW / max(ratioH, 0.0001) }

    /// Pixel size with the given short side, both sides rounded to even numbers.
    func size(shortSide: Int) -> CGSize {
        let s = Double(shortSide)
        let w: Double, h: Double
        if aspect >= 1 { h = s; w = s * aspect } else { w = s; h = s / aspect }
        return CGSize(width: Canvas.even(w), height: Canvas.even(h))
    }

    static func even(_ v: Double) -> Int { max(2, Int((v / 2).rounded()) * 2) }

    var label: String {
        let presets: [(Double, Double, String)] = [(9, 16, "9:16"), (16, 9, "16:9"), (1, 1, "1:1"),
                                                   (4, 5, "4:5"), (4, 3, "4:3"), (3, 4, "3:4"),
                                                   (2.39, 1, "2.39:1"), (21, 9, "21:9")]
        for (w, h, l) in presets where abs(w / h - aspect) < 0.005 { return l }
        return String(format: "%g:%g", ratioW, ratioH)
    }
}

struct Project: Identifiable, Codable, Hashable {
    var extra = Extra()
    /// Set when this version can't edit the project (made in a newer one): what the file said (see ProjectFormat).
    var sealed: Sealed?
    var id = UUID()
    var name: String
    var created = Date()
    var modified = Date()
    var canvas = Canvas()
    var clips: [Clip] = []
    /// Caption tracks (a second language, a second style…), drawn first to last. Most edits work on the
    /// active one through `captions`.
    var captionTracks: [Captions] = []
    var activeCaption = 0
    var overlays: [Overlay] = []
    var audio: [AudioItem] = []
    var stacks: [ClipStack] = []   // groups of neighbouring clips treated as one (see ClipStack)
    /// Color of the empty space around and behind the clips (red, green, blue 0...1); nil is black.
    var background: [Double]?
    /// Something else there than one color: the clip's blurred picture, or its glow (iOS 1.6 19).
    var backdrop = Backdrop()
    /// Videos that should come from iCloud Photos but weren't there yet on this device (a project from another
    /// device): tried again later, and passed on when this device backs the project up. nil when none.
    var cloudPhotos: [ProjectFile.PhotosRef]?
    /// Auto Mix's result (categories, ducking, the platform for the master stage at export); nil until it ran.
    var autoMix: AutoMixState?
    /// The project's own tempo (typed-in BPM, first beat, beats in a bar); nil until someone sets one.
    var tempo: ProjectTempo?
    /// Export part of the timeline: In and Out (iOS 1.5); nil exports the whole video.
    var exportRange: ExportRange?
    /// The other timelines of the project (Mac 2.0, see Timelines); nil when it has only one.
    var timelines: Timelines?

    /// The caption track being edited (setting nil removes it).
    var captions: Captions? {
        get { captionTracks.indices.contains(activeCaption) ? captionTracks[activeCaption] : captionTracks.first }
        set {
            if let v = newValue {
                if captionTracks.indices.contains(activeCaption) {
                    captionTracks[activeCaption] = v
                } else {
                    captionTracks.append(v)
                    activeCaption = captionTracks.count - 1
                }
            } else if captionTracks.indices.contains(activeCaption) {
                captionTracks.remove(at: activeCaption)
                activeCaption = max(0, min(activeCaption, captionTracks.count - 1))
            }
        }
    }

    /// Length of the whole video: clips one after another, minus the overlaps of crossfades.
    var duration: Double {
        let d = clips.map(\.duration)
        guard !d.isEmpty else { return 0 }
        let starts = Self.starts(clips, d)
        return starts[starts.count - 1] + d[d.count - 1]
    }

    /// Seconds clip k overlaps the clip before it (the part of its transition the handles can't cover:
    /// the video gets that much shorter).
    func overlap(_ k: Int) -> Double { cutShape(k).shrink }

    /// The transition into clip k: `shrink` seconds the two clips overlap on the timeline, `tail` seconds the
    /// clip before plays on past its end (its handle), `head` seconds clip k starts before its start.
    /// The transition runs from clip k's start − head for head + shrink + tail seconds.
    func cutShape(_ k: Int) -> (shrink: Double, tail: Double, head: Double) {
        guard k > 0, k < clips.count else { return (0, 0, 0) }
        return Self.cutShape(clips[k].cut, clips[k - 1], clips[k])
    }

    /// Centered on the cut and over the handles where there are any; what they can't cover overlaps the clips.
    /// The transition never takes more than 45 % of either clip, so a clip with transitions at both ends
    /// always keeps a moment of its own.
    static func cutShape(_ cut: CutTransition?, _ a: Clip, _ b: Clip) -> (shrink: Double, tail: Double, head: Double) {
        guard let c = cut, c.kind != .none else { return (0, 0, 0) }
        let capA = a.duration * 0.45, capB = b.duration * 0.45
        let d = max(0, c.duration)
        guard c.handles == true else { return (max(0, min(d, capA, capB)), 0, 0) }
        let (hA, hB) = (a.tailHandle, b.headHandle)
        var tail = min(hA, d / 2), head = min(hB, d / 2)
        tail = min(hA, d - head)
        head = min(hB, d - tail)
        // the clip before shows over clip k's own part for shrink + tail (and the other way round)
        tail = min(tail, capB)
        head = min(head, capA)
        let shrink = max(0, min(d - tail - head, capB - tail, capA - head))
        return (shrink, tail, head)
    }

    private static func starts(_ clips: [Clip], _ d: [Double]) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(clips.count)
        for k in clips.indices {
            if k == 0 { out.append(0); continue }
            out.append(out[k - 1] + d[k - 1] - cutShape(clips[k].cut, clips[k - 1], clips[k]).shrink)
        }
        return out
    }

    init(name: String) { self.name = name }

    enum CodingKeys: String, CodingKey {
        case extra, id, name, created, modified, canvas, clips, captions, captionTracks, activeCaption, overlays, audio
        case layerRows, stacks, background, backdrop, cloudPhotos, autoMix, tempo, exportRange, timelines
        case format, needs
    }

    func encode(to e: Encoder) throws {
        if case .object(let all)? = sealed?.raw {
            // not ours to rewrite: back into the file as it was, only what every version understands follows
            var c = e.container(keyedBy: AnyKey.self)
            for (k, v) in all { try c.encode(v, forKey: AnyKey(k)) }
            try c.encode(id, forKey: AnyKey("id"))
            try c.encode(name, forKey: AnyKey("name"))
            try c.encode(created, forKey: AnyKey("created"))
            try c.encode(modified, forKey: AnyKey("modified"))
            return
        }
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        // (the plain encoder leaves out "format 1, needs nothing", which is what a file without them means)
        let need = ProjectFormat.needed(by: self)
        if e.userInfo[ProjectCoder.wholeFile] != nil || need.format > 1 || !need.needs.isEmpty {
            try c.encode(need.format, forKey: .format)
            try c.encode(need.needs, forKey: .needs)
        }
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(created, forKey: .created)
        try c.encode(modified, forKey: .modified)
        try c.encode(canvas, forKey: .canvas)
        try c.encode(clips, forKey: .clips)
        try c.encode(captionTracks, forKey: .captionTracks)
        try c.encode(activeCaption, forKey: .activeCaption)
        try c.encode(overlays, forKey: .overlays)
        try c.encode(audio, forKey: .audio)
        try c.encode(true, forKey: .layerRows)
        if !stacks.isEmpty { try c.encode(stacks, forKey: .stacks) }
        if let background { try c.encode(background, forKey: .background) }
        if backdrop != Backdrop() { try c.encode(backdrop, forKey: .backdrop) }
        if let cloudPhotos, !cloudPhotos.isEmpty { try c.encode(cloudPhotos, forKey: .cloudPhotos) }
        if let autoMix { try c.encode(autoMix, forKey: .autoMix) }
        if let tempo { try c.encode(tempo, forKey: .tempo) }
        if let exportRange { try c.encode(exportRange, forKey: .exportRange) }
        if let timelines { try c.encode(timelines, forKey: .timelines) }
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        // read through ProjectCoder: a part this version can't read is left out and noted (the project is sealed then)
        let log = ReadLog.of(d), missedBefore = log?.missed ?? 0
        func soft<T>(_ read: () throws -> T?) throws -> T? {
            do { return try read() } catch {
                guard let log else { throw error }
                log.miss()
                return nil
            }
        }
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try soft { try c.decodeIfPresent(String.self, forKey: .name) } ?? "Project"
        created = try soft { try c.decodeIfPresent(Date.self, forKey: .created) } ?? Date()
        modified = try soft { try c.decodeIfPresent(Date.self, forKey: .modified) } ?? Date()
        canvas = try soft { try c.decodeIfPresent(Canvas.self, forKey: .canvas) } ?? Canvas()
        clips = try ProjectCoder.items(Clip.self, c, .clips, log) ?? []
        if let tracks = try ProjectCoder.items(Captions.self, c, .captionTracks, log) {
            captionTracks = tracks
        } else if let one = try soft({ try c.decodeIfPresent(Captions.self, forKey: .captions) }) {
            captionTracks = [one]   // projects from before caption tracks
        }
        activeCaption = min(max(0, try soft { try c.decodeIfPresent(Int.self, forKey: .activeCaption) } ?? 0), max(0, captionTracks.count - 1))
        overlays = try ProjectCoder.items(Overlay.self, c, .overlays, log) ?? []
        audio = (try? ProjectCoder.items(AudioItem.self, c, .audio, log)) ?? []
        migrateCutTransitions()
        // texts and pictures share layer rows now
        if (try? c.decodeIfPresent(Bool.self, forKey: .layerRows)) != true { mergeOverlayLanes() }
        stacks = (try? ProjectCoder.items(ClipStack.self, c, .stacks, log)) ?? []
        syncStackSpeeds()
        if let b = try? c.decodeIfPresent([Double].self, forKey: .background), b.count == 3 { background = b }
        backdrop = try soft { try c.decodeIfPresent(Backdrop.self, forKey: .backdrop) } ?? Backdrop()
        cloudPhotos = try? c.decodeIfPresent([ProjectFile.PhotosRef].self, forKey: .cloudPhotos)
        autoMix = try? c.decodeIfPresent(AutoMixState.self, forKey: .autoMix)
        tempo = try? c.decodeIfPresent(ProjectTempo.self, forKey: .tempo)
        exportRange = try? c.decodeIfPresent(ExportRange.self, forKey: .exportRange)
        timelines = try? c.decodeIfPresent(Timelines.self, forKey: .timelines)
        extra = try c.decode(Extra.self, forKey: .extra)
        // something this version can't do: only to look at, and saved back exactly as it was
        let format = c.contains(.format) ? ((try? c.decode(Int.self, forKey: .format)) ?? ProjectFormat.current + 1) : 1
        let needs = c.contains(.needs) ? ((try? c.decode([String].self, forKey: .needs)) ?? ["?"]) : []
        if log?.seals != false, !ProjectFormat.fits(format: format, needs: needs) || (log?.missed ?? 0) > missedBefore {
            sealed = Sealed(raw: try d.singleValueContainer().decode(JSONValue.self), format: format, needs: needs)
        }
    }

    /// Earlier versions made a transition by fading the clip before out and the clip after in (through
    /// black). Those become real transitions where the two clips overlap.
    mutating func migrateCutTransitions() {
        guard clips.count > 1 else { return }
        for k in 1..<clips.count where clips[k].cut == nil {
            let a = clips[k - 1].anim, b = clips[k].anim
            guard a.outAnim != .none, a.outAnim == b.inAnim else { continue }
            clips[k].cut = CutTransition(kind: b.inAnim, duration: max(a.outDur, b.inDur))
            clips[k - 1].anim.outAnim = .none
            clips[k].anim.inAnim = .none
        }
    }

    /// Every imported file the project needs (clips and overlays), on any of its timelines.
    var mediaFiles: Set<String> { videos.reduce(into: []) { $0.formUnion($1.ownFiles) } }
    /// Those of the timeline it holds.
    var ownFiles: Set<String> {
        Set(clips.flatMap(\.allMediaFiles))
            .union(overlays.compactMap(\.kind.mediaFile)).union(audio.flatMap { [$0.file] + ($0.reverse.map { [$0.file] } ?? []) })
    }

    /// How many of the project's files aren't on this device (they play as a stand-in, see MissingClip).
    var missingFiles: Int {
        mediaFiles.filter { !FileManager.default.fileExists(atPath: Paths.mediaURL($0).path) }.count
    }

    /// Timeline start time of each clip.
    var clipStarts: [Double] { Self.starts(clips, clips.map(\.duration)) }

    /// Index of the clip under timeline time t, and that clip's start. Inside a crossfade the earlier
    /// clip counts until the middle of the overlap, the later one after it.
    func clipIndex(at t: Double) -> (index: Int, start: Double)? {
        let d = clips.map(\.duration)
        guard !d.isEmpty else { return nil }
        let starts = Self.starts(clips, d)
        for i in clips.indices {
            let s = i == 0 ? 0 : starts[i] + (starts[i - 1] + d[i - 1] - starts[i]) / 2
            let e = i + 1 < clips.count ? starts[i + 1] + (starts[i] + d[i] - starts[i + 1]) / 2 : starts[i] + d[i]
            if t >= s && t < e { return (i, starts[i]) }
        }
        let last = clips.count - 1
        if t >= starts[last] + d[last] - 0.0001 { return (last, starts[last]) }
        return nil
    }
}

struct ExportSettings: Codable, Equatable {
    var width: Int = 1080
    var height: Int = 1920
    var fps: Double = 30
    var bitrateMbps: Double = 12
    var hevc: Bool = false
}
