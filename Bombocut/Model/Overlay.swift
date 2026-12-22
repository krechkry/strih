import Foundation
import CoreGraphics

/// How an overlay mixes with what is under it.
enum BlendMode: String, Codable, CaseIterable {
    case normal, screen, multiply, overlay, softLight, add, lighten, darken, difference

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .screen: return "Screen"
        case .multiply: return "Multiply"
        case .overlay: return "Overlay"
        case .softLight: return "Soft light"
        case .add: return "Add"
        case .lighten: return "Lighten"
        case .darken: return "Darken"
        case .difference: return "Difference"
        }
    }

    /// Core Image filter (inputImage = overlay, inputBackgroundImage = below); nil = plain "over".
    var filter: String? {
        switch self {
        case .normal: return nil
        case .screen: return "CIScreenBlendMode"
        case .multiply: return "CIMultiplyBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .softLight: return "CISoftLightBlendMode"
        case .add: return "CIAdditionCompositing"
        case .lighten: return "CILightenBlendMode"
        case .darken: return "CIDarkenBlendMode"
        case .difference: return "CIDifferenceBlendMode"
        }
    }
}

/// A keyframe of an overlay: where it sits and how visible it is at `t` seconds after the overlay starts.
struct OverlayKey: Codable, Hashable, Identifiable {
    var id = UUID()
    var t: Double
    var transform: ClipTransform
    var opacity: Double
    var ease: Ease = .smooth
    var easeDir: EaseDir?      // nil = both
    /// Adjust at this keyframe, like a clip's keyframe look (nil: the layer's own Adjust).
    var effects: Effects?
    /// The crop at this keyframe (pictures and videos). nil: the layer's fixed crop (keyframes from before 1.4.1).
    var crop: CropRect?
}

/// What an overlay shows.
enum OverlayKind: Codable, Hashable {
    case text(String)
    case image(file: String)
    case video(file: String, sourceDuration: Double, inPoint: Double)
    /// Shows nothing itself: its Adjust and filter change everything drawn under it (the clips and the lower rows)
    /// while it runs. Builds from before it can't open a project that has one (the case doesn't decode there).
    case adjustment
    /// A Bombo sticker (1.5): our own drawing (`Sticker` id), moving, in `color`. Builds from before can't open a
    /// project that has one (the case doesn't decode there), like adjustment layers.
    case sticker(String, color: RGBA)

    var isVideo: Bool { if case .video = self { return true }; return false }
    var isSticker: Bool { if case .sticker = self { return true }; return false }
    var isAdjustment: Bool { if case .adjustment = self { return true }; return false }

    var mediaFile: String? {
        switch self {
        case .text, .adjustment, .sticker: return nil
        case .image(let f): return f
        case .video(let f, _, _): return f
        }
    }
}

/// A layer above the clips: text, a picture or a video. It belongs to the clip it starts on, so it
/// moves with that footage when clips are trimmed, moved or sped up.
struct Overlay: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: OverlayKind
    var start: Double                  // timeline seconds
    var duration: Double               // timeline seconds
    var transform = ClipTransform()    // same meaning as for clips (canvas fractions, + = right / down)
    var opacity = 1.0
    var blend = BlendMode.normal
    var style = Overlay.defaultTextStyle   // text look (font, color, outline, box, size)
    var aspect: Double?                // picture / video width ÷ height, upright
    var behindSubject = false          // drawn behind the masked subject (when the clip has a mask)
    var keys: [OverlayKey] = []        // keyframes for move / scale / rotate / opacity (sorted by time)
    var volume = 1.0                   // video overlays: their sound (0 = muted)
    /// Disabled: keeps its place on the timeline, but isn't drawn and plays no sound.
    var disabled: Bool?
    /// A video whose sound was taken out into a sound row of its own (see `Clip.soundDetached`, block 28).
    var soundDetached: Bool?
    /// Block 33: its own color on the Mac timeline (a `TrackColor` name), over its row's. nil: none.
    var color: String?
    var anim = AnimPair()              // in / out animation
    /// Row in its lane (texts and pictures / videos each have their own rows), 0 = top row.
    /// The rows stack like they look: a higher row is drawn on top, and texts sit above pictures and videos.
    var track: Int?
    var effects = Effects()            // Adjust: color and film effects on the layer itself (before it is placed)
    var speed = 1.0                    // video overlays: playback speed (the timeline length follows)
    var mask: SubjectMask?             // pictures and videos: cut-out (only the subject stays, see-through around it)
    // carried over from a clip copied as an overlay (Copy as overlay); work like on the clip
    var stabilization: Stabilization? // video: camera shake removed
    var tracking: Tracking?            // video copied from a clip: its subject tracking, baked into its own picture
    var crop: CropRect?                // its own picture cropped (soft edge, rounded corners)
    var filter: LookFilter?            // pictures and videos: a look from the Filters gallery, after Adjust
    var key: ChromaKey?                // pictures and videos: chroma key (a green / blue screen made see-through)
    var spinTrigger: SpinTrigger?      // Spin-That-Shit trigger (seconds from its start)
    var desqueeze: Double?             // pictures and videos: anamorphic de-squeeze (`aspect` already includes it)
    var autoZoom: AutoZoom?            // a slow zoom over its whole length
    var asset: String?                 // pictures and videos from Photos: the Photos item (light project files leave it out)
    /// Video: a speed curve (from a clip) instead of `speed`. It covers `curveSpan` source seconds from `curveIn`;
    /// the overlay plays it from its own in point on (a split's second half carries on along the same curve).
    var speedCurve: [SpeedPoint]?
    var curveIn: Double?
    var curveSpan: Double?
    /// Track: stuck to a point of the clip under it (texts, pictures and videos).
    var pin: OverlayPin?
    /// An animated GIF (1.5): seconds of footage per loop (a video layer repeating the GIF, see GifVideo); its
    /// edges snap to the loop ends. nil for everything else.
    var loop: Double?
    /// Adjustment layers (iOS 1.5.2 28): the part of the picture they work on (nil: the whole frame). See AdjustArea.
    var area: AdjustArea?
    /// The GIF loop its edges snap to (a video at a constant speed).
    var gifLoop: Double? { kind.isVideo && !isCurved ? loop.flatMap { $0 > 0.02 ? $0 : nil } : nil }
    /// Timeline moment its footage's first frame would be at (where the loops count from).
    var footageOrigin: Double {
        guard case .video(_, _, let inPoint) = kind else { return start }
        return start - inPoint / max(speed, 0.05)
    }
    /// The layer's video effect (Effects panel, one at most, like on a clip; see ClipFX.swift and `FXKind.fits`).
    /// (the first one; older apps and Android read only this one)
    var fx: ClipFX?
    /// The effects on top of it, in order (iOS 1.5 13: effects stack).
    var moreFX: [ClipFX]?
    /// Every effect on the layer, in order (the first goes on first).
    var fxs: [ClipFX] {
        get { FXStack.joined(fx, moreFX) }
        set { (fx, moreFX) = FXStack.split(newValue) }
    }

    /// Video playing backwards: `kind` holds a reversed copy, this the original it was made from (like a clip's).
    var reversed: ReverseOrigin?
    /// Video: its sound like a clip's: speech cleanup, fades (seconds), pitch kept when sped up (nil: kept).
    var speech: SpeechFX?
    var fadeIn: Double?
    var fadeOut: Double?
    var pitchCorrect: Bool?
    /// The effects as they play: without the ones that don't fit this layer.
    var shownFXs: [ClipFX] { fxs.filter { $0.kind.fits(self) } }

    var end: Double { start + duration }

    /// Pictures and videos (texts and adjustment layers have no mask, crop or speed).
    var isMedia: Bool { !isText && !isAdjustment }

    /// An adjustment layer: no picture of its own, it changes what is under it.
    var isAdjustment: Bool { kind.isAdjustment }

    /// Takes a look from the Filters gallery: pictures, videos and adjustment layers.
    var takesFilter: Bool { !isText }

    /// Source seconds of a video overlay at timeline time `now`.
    func sourceTime(at now: Double) -> Double {
        guard case .video(_, _, let inPoint) = kind else { return 0 }
        if let rt = curveRetime { return rt.source(atLocal: rt.local(atSource: inPoint) + max(0, now - start)) }
        return inPoint + max(0, now - start) * speed
    }

    /// Longest a video overlay can run on the timeline from its in point at its speed.
    var maxDuration: Double? {
        guard case .video(_, let srcDur, let inPoint) = kind else { return nil }
        if let rt = curveRetime { return max(0.2, rt.outDuration - rt.local(atSource: inPoint)) }
        return max(0.2, (srcDur - inPoint) / max(speed, 0.05))
    }

    static var defaultTextStyle: CaptionStyle {
        var s = CaptionStyle()
        s.size = 0.075
        s.anim = .none
        s.shadow = false       // plain white text, no effects until you add them
        s.strokeWidth = 0
        s.strokeOutside = true // an outline, once added, grows around the letters
        s.box = false
        s.lines = 3
        s.punctuation = true
        return s
    }

    var title: String {
        switch kind {
        case .text(let t): return t.isEmpty ? "Text" : t
        case .image: return "Picture"
        case .video: return loop != nil ? "GIF" : "Video"
        case .adjustment: return "Adjustment"
        case .sticker(let id, _): return Sticker(id: id)?.name ?? "GIF"
        }
    }

    var isText: Bool {
        if case .text = kind { return true }
        return false
    }

    var icon: String {
        switch kind {
        case .text: return "textformat"
        case .image: return "photo"
        case .video: return loop != nil ? "repeat" : "film"
        case .adjustment: return "camera.aperture"
        case .sticker: return "face.smiling"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, start, duration, transform, opacity, blend, style, aspect, behindSubject, keys, volume, anim, track
        case effects, speed, mask, stabilization, tracking, crop, autoZoom, speedCurve, curveIn, curveSpan, pin, filter
        case asset, key, spinTrigger, desqueeze, disabled, fx, reversed, speech, fadeIn, fadeOut, pitchCorrect
        case soundDetached, color, moreFX, loop, area
    }

    var isOff: Bool { disabled == true }

    init(kind: OverlayKind, start: Double, duration: Double) {
        self.kind = kind
        self.start = start
        self.duration = duration
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(OverlayKind.self, forKey: .kind)
        disabled = try? c.decodeIfPresent(Bool.self, forKey: .disabled)
        soundDetached = try? c.decodeIfPresent(Bool.self, forKey: .soundDetached)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        start = try c.decodeIfPresent(Double.self, forKey: .start) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 3
        transform = try c.decodeIfPresent(ClipTransform.self, forKey: .transform) ?? ClipTransform()
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        blend = try c.decodeIfPresent(BlendMode.self, forKey: .blend) ?? .normal
        style = try c.decodeIfPresent(CaptionStyle.self, forKey: .style) ?? Overlay.defaultTextStyle
        aspect = try c.decodeIfPresent(Double.self, forKey: .aspect)
        behindSubject = try c.decodeIfPresent(Bool.self, forKey: .behindSubject) ?? false
        keys = try c.decodeIfPresent([OverlayKey].self, forKey: .keys) ?? []
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        track = try c.decodeIfPresent(Int.self, forKey: .track)
        anim = (try? c.decodeIfPresent(AnimPair.self, forKey: .anim)) ?? AnimPair()
        effects = (try? c.decodeIfPresent(Effects.self, forKey: .effects)) ?? Effects()
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        mask = try? c.decodeIfPresent(SubjectMask.self, forKey: .mask)
        stabilization = try? c.decodeIfPresent(Stabilization.self, forKey: .stabilization)
        tracking = try? c.decodeIfPresent(Tracking.self, forKey: .tracking)
        crop = try? c.decodeIfPresent(CropRect.self, forKey: .crop)
        filter = try? c.decodeIfPresent(LookFilter.self, forKey: .filter)
        key = try? c.decodeIfPresent(ChromaKey.self, forKey: .key)
        spinTrigger = try? c.decodeIfPresent(SpinTrigger.self, forKey: .spinTrigger)
        desqueeze = try? c.decodeIfPresent(Double.self, forKey: .desqueeze)
        autoZoom = try? c.decodeIfPresent(AutoZoom.self, forKey: .autoZoom)
        speedCurve = try? c.decodeIfPresent([SpeedPoint].self, forKey: .speedCurve)
        curveIn = try? c.decodeIfPresent(Double.self, forKey: .curveIn)
        curveSpan = try? c.decodeIfPresent(Double.self, forKey: .curveSpan)
        pin = try? c.decodeIfPresent(OverlayPin.self, forKey: .pin)
        asset = try? c.decodeIfPresent(String.self, forKey: .asset)
        fx = try? c.decodeIfPresent(ClipFX.self, forKey: .fx)
        moreFX = FXStack.decodeMore(c, forKey: .moreFX)
        if fx == nil, moreFX != nil { fxs = moreFX ?? [] }
        loop = try? c.decodeIfPresent(Double.self, forKey: .loop)
        area = try? c.decodeIfPresent(AdjustArea.self, forKey: .area)
        reversed = try? c.decodeIfPresent(ReverseOrigin.self, forKey: .reversed)
        speech = try? c.decodeIfPresent(SpeechFX.self, forKey: .speech)
        fadeIn = try? c.decodeIfPresent(Double.self, forKey: .fadeIn)
        fadeOut = try? c.decodeIfPresent(Double.self, forKey: .fadeOut)
        pitchCorrect = try? c.decodeIfPresent(Bool.self, forKey: .pitchCorrect)
    }

    /// The sound fades as they play: never longer than half the layer.
    var fades: (in: Double, out: Double) { Fade.fit(fadeIn ?? 0, fadeOut ?? 0, length: duration) }

    /// Pitch stays when the video is sped up or slowed down (off: it shifts like tape).
    var keepsPitch: Bool { pitchCorrect ?? true }

    /// What speech cleanup works on: the video's file (a reversed copy is already backwards, like a clip's).
    var speechSource: SpeechSource? {
        guard let fx = speech, fx.renders, let file = kind.mediaFile, kind.isVideo else { return nil }
        return SpeechSource(file: file, fx: fx)
    }

    /// Every file it needs: its picture or video, and the original of a reversed video.
    var allMediaFiles: [String] {
        (kind.mediaFile.map { [$0] } ?? []) + (reversed.map { [$0.mediaFile] } ?? [])
    }

    /// The source part a reversed copy has to cover: the whole speed curve (a split keeps playing along it),
    /// or just the part it plays.
    var reverseSpan: (from: Double, to: Double)? {
        guard case .video(_, _, let inPoint) = kind else { return nil }
        if isCurved, let a = curveIn, let l = curveSpan { return (a, a + l) }
        return (inPoint, sourceTime(at: end))
    }

    /// The video playing backwards from `file`, a reversed copy of `reverseSpan` (`length` seconds long). Source
    /// time s of the original is `span.to - s` in the copy, so its last frame now comes first.
    func reversing(to file: String, length: Double) -> Overlay {
        guard case .video(let f, let srcDur, _) = kind, let span = reverseSpan else { return self }
        var m = self
        m.reversed = ReverseOrigin(mediaFile: f, sourceDuration: srcDur, inPoint: span.from, outPoint: span.to)
        m.kind = .video(file: file, sourceDuration: length, inPoint: min(max(0, span.to - sourceTime(at: end)), length))
        if isCurved {
            m.speedCurve = Clip.mirrored(speedCurve)
            m.curveIn = 0
            m.curveSpan = min(length, span.to - span.from)
        }
        // shake and tracking were measured on the forward footage
        m.stabilization = nil
        m.tracking = nil
        return m
    }

    /// Forwards again, from the original file, keeping any trims and splits made while reversed.
    func unreversed() -> Overlay {
        guard let r = reversed, kind.isVideo else { return self }
        var m = self
        m.kind = .video(file: r.mediaFile, sourceDuration: r.sourceDuration,
                        inPoint: min(max(0, r.outPoint - sourceTime(at: end)), r.sourceDuration))
        if isCurved, let a = curveIn, let l = curveSpan {
            m.speedCurve = Clip.mirrored(speedCurve)
            m.curveIn = r.outPoint - (a + l)
            m.curveSpan = l
        }
        m.reversed = nil
        return m
    }

    /// The speed curve as timing (nil at a constant speed).
    var curveRetime: Retime? {
        guard isCurved, let pts = speedCurve, let a = curveIn, let l = curveSpan else { return nil }
        return Retime(inPoint: a, length: l, curve: pts)
    }

    var isCurved: Bool {
        guard kind.isVideo, let pts = speedCurve, pts.count >= 2, curveIn != nil, (curveSpan ?? 0) > 0 else { return false }
        return true
    }

    /// Placement and opacity at timeline time `now` (keyframes, or the fixed values without them).
    func pose(at now: Double) -> (transform: ClipTransform, opacity: Double) {
        guard let first = keys.first else { return (transform, opacity) }
        let s = now - start
        if keys.count == 1 || s <= first.t { return (first.transform, first.opacity) }
        let last = keys[keys.count - 1]
        if s >= last.t { return (last.transform, last.opacity) }
        var i = 0
        while i < keys.count - 2 && s > keys[i + 1].t { i += 1 }
        let a = keys[i], b = keys[i + 1]
        var f = min(max((s - a.t) / max(b.t - a.t, 1e-9), 0), 1)
        f = a.ease.apply(f, a.easeDir ?? .both)
        let l = Look.lerp(Look(transform: a.transform, opacity: a.opacity), Look(transform: b.transform, opacity: b.opacity), f)
        return (l.transform, l.opacity)
    }

    /// Some keyframe carries its own Adjust values (then Adjust changes over time, like on a clip).
    var keysHaveEffects: Bool { keys.contains { $0.effects != nil } }

    /// Adjust at timeline time `now`: between keyframes that carry it, eased like the placement; the fixed
    /// values otherwise.
    func effects(at now: Double) -> Effects {
        guard keysHaveEffects, let first = keys.first else { return effects }
        func e(_ k: OverlayKey) -> Effects { k.effects ?? effects }
        let s = now - start
        if keys.count == 1 || s <= first.t { return e(first) }
        let last = keys[keys.count - 1]
        if s >= last.t { return e(last) }
        var i = 0
        while i < keys.count - 2 && s > keys[i + 1].t { i += 1 }
        let a = keys[i], b = keys[i + 1]
        var f = min(max((s - a.t) / max(b.t - a.t, 1e-9), 0), 1)
        f = a.ease.apply(f, a.easeDir ?? .both)
        return Effects.lerp(e(a), e(b), f)
    }

    /// A keyframe `t` seconds into the layer holding what it shows at timeline time `now` (placement, opacity,
    /// and Adjust and the crop when its keyframes carry them), so adding it changes nothing on screen.
    func keyHere(at now: Double, t: Double) -> OverlayKey { cutKey(at: now, t: t) }

    /// Changes Adjust at `now`: the fixed values without keyframes, else the keyframe there (or a new one there).
    mutating func changeEffects(at now: Double, _ change: (inout Effects) -> Void) {
        if keys.isEmpty {
            change(&effects)
            return
        }
        var e = effects(at: now)
        change(&e)
        if let k = key(at: now) {
            keys[k].effects = e
        } else {
            var k = keyHere(at: now, t: min(max(now - start, 0), duration))
            k.effects = e
            keys.append(k)
            keys.sort { $0.t < $1.t }
        }
    }

    /// The crop at timeline time `now`: the fixed one, or, once a keyframe has its own crop, the keyframes' crops
    /// (a keyframe without one uses the fixed crop) blended with the same easing as the placement (iOS 1.4.1).
    func crop(at now: Double) -> CropRect? {
        guard keys.contains(where: { $0.crop != nil }) else { return crop }
        func value(_ k: OverlayKey) -> CropRect { k.crop ?? crop ?? CropRect() }
        let s = now - start
        let first = keys[0], last = keys[keys.count - 1]
        let out: CropRect
        if keys.count == 1 || s <= first.t {
            out = value(first)
        } else if s >= last.t {
            out = value(last)
        } else {
            var i = 0
            while i < keys.count - 2 && s > keys[i + 1].t { i += 1 }
            let a = keys[i], b = keys[i + 1]
            var f = min(max((s - a.t) / max(b.t - a.t, 1e-9), 0), 1)
            f = a.ease.apply(f, a.easeDir ?? .both)
            out = CropRect.lerp(value(a), value(b), f)
        }
        return out.isEmpty ? nil : out
    }

    /// A crop change at timeline time `now`: the fixed crop, or with keyframes the keyframe there (a new one if none).
    mutating func editCrop(at now: Double, _ change: (inout CropRect) -> Void) {
        guard !keys.isEmpty else {
            var r = crop ?? CropRect()
            change(&r)
            crop = r
            return
        }
        let shown = crop(at: now)
        if let k = key(at: now) {
            var r = keys[k].crop ?? shown ?? CropRect()
            change(&r)
            keys[k].crop = r
        } else {
            var k = cutKey(at: now)
            var r = shown ?? CropRect()
            change(&r)
            k.crop = r
            keys.append(k)
            keys.sort { $0.t < $1.t }
        }
    }

    /// A new keyframe at timeline time `now` holding what shows there: placement, opacity and (once the crop has
    /// keyframes) the crop, so adding it changes nothing.
    func cutKey(at now: Double, t: Double? = nil) -> OverlayKey {
        let p = pose(at: now)
        var k = OverlayKey(t: t ?? min(max(now - start, 0), duration), transform: p.transform, opacity: p.opacity)
        if keysHaveEffects { k.effects = effects(at: now) }
        if keys.contains(where: { $0.crop != nil }) { k.crop = crop(at: now) }
        return k
    }

    /// Index of the keyframe at timeline time `now` (within about a frame).
    func key(at now: Double) -> Int? {
        keys.firstIndex { abs($0.t - (now - start)) < 0.025 }
    }

    /// Changes placement / opacity at `now`: the fixed values, the keyframe there, or a new keyframe.
    mutating func changePose(at now: Double, _ change: (inout ClipTransform, inout Double) -> Void) {
        if keys.isEmpty {
            var t = transform, o = opacity
            change(&t, &o)
            transform = t
            opacity = o
            return
        }
        if let k = key(at: now) {
            var kk = keys[k]
            change(&kk.transform, &kk.opacity)
            keys[k] = kk
        } else {
            var k = cutKey(at: now)
            change(&k.transform, &k.opacity)
            keys.append(k)
            keys.sort { $0.t < $1.t }
        }
    }

    /// Size on the canvas before its transform (fraction of canvas width / height) for pictures and videos:
    /// fitted inside 70 % of the canvas.
    func baseFraction(canvasAspect A: Double) -> CGSize {
        let a = max(aspect ?? 1, 0.0001)
        let r = a / max(A, 0.0001)
        let fit = CGSize(width: min(1, r), height: min(1, 1 / r))
        return CGSize(width: fit.width * 0.7, height: fit.height * 0.7)
    }
}

extension Captions {
    /// Same remapping for overlays: each one follows the footage it starts on.
    static func remapOverlays(_ list: [Overlay], from old: Project, to new: Project) -> [Overlay] {
        list.compactMap { o in
            guard let a = old.locate(min(o.start + 0.001, max(old.duration - 0.001, 0))),
                  let n = new.timeline(id: a.id, media: a.media, src: a.src, oldIndex: a.index) else {
                // its footage is gone: keep it where it was, if the timeline still reaches there
                return o.start < new.duration - 0.05 ? o : nil
            }
            var m = o
            m.start = max(0, n.time - 0.001)
            return m
        }
    }
}

// MARK: Overlay rows (tracks)

extension Project {
    /// The layer rows, top to bottom (the top row is drawn on top). Texts, pictures and videos share them, so a
    /// text can go under a picture and the other way round.
    /// The cut in the main track nearest to time `t` (0: before the first clip, the number of clips: after the last),
    /// where a video going down into the main track is put in.
    func mainCut(near t: Double) -> Int {
        let cuts = clipStarts + [duration]
        return cuts.indices.min { abs(cuts[$0] - t) < abs(cuts[$1] - t) } ?? clips.count
    }

    func overlayRows() -> [[Overlay]] {
        guard !overlays.isEmpty else { return [] }
        let n = (overlays.compactMap(\.track).max() ?? 0) + 1
        var rows = [[Overlay]](repeating: [], count: n)
        for o in overlays { rows[min(max(o.track ?? 0, 0), n - 1)].append(o) }
        return rows.filter { !$0.isEmpty }.map { $0.sorted { $0.start < $1.start } }
    }

    /// Projects from before texts and pictures shared rows: each kind had its own rows and texts were always on
    /// top, so the picture rows go below the text rows (nothing changes on screen).
    mutating func mergeOverlayLanes() {
        func overlaps(_ a: Overlay, _ b: Overlay) -> Bool { a.start < b.end - 0.001 && b.start < a.end - 0.001 }
        var textRows = 0
        for texts in [true, false] {
            let idx = overlays.indices.filter { overlays[$0].isText == texts }
            guard !idx.isEmpty else { continue }
            if idx.allSatisfy({ overlays[$0].track == nil }) {
                // the oldest projects: rows packed by list order, later ones lower down and drawn on top
                var rows: [[Int]] = []
                for i in idx {
                    if let r = rows.firstIndex(where: { $0.allSatisfy { !overlaps(overlays[$0], overlays[i]) } }) {
                        rows[r].append(i)
                    } else {
                        rows.append([i])
                    }
                }
                for (r, row) in rows.enumerated() { for i in row { overlays[i].track = rows.count - 1 - r } }
            }
            let used = Set(idx.compactMap { overlays[$0].track }).sorted()
            for i in idx { overlays[i].track = (used.firstIndex(of: overlays[i].track ?? 0) ?? 0) + (texts ? 0 : textRows) }
            if texts { textRows = used.count }
        }
    }

    /// Every overlay gets a row, rows never hold two overlapping blocks, empty rows close up, and the list is
    /// put in drawing order (bottom row first) so what renders on top is what sits higher in the timeline.
    mutating func normalizeOverlays() {
        func overlaps(_ a: Overlay, _ b: Overlay) -> Bool { a.start < b.end - 0.001 && b.start < a.end - 0.001 }
        guard !overlays.isEmpty else { return }
        // a block added without a row goes on top
        var rank: [UUID: Double] = [:]
        for o in overlays { rank[o.id] = o.track.map(Double.init) ?? -0.5 }
        // a block that now overlaps another in its row moves to a new row just above (so it stays visible)
        var bump = 0.0
        for t in Set(rank.values).sorted() {
            var kept: [Overlay] = []
            for o in overlays.filter({ rank[$0.id] == t }).sorted(by: { $0.start < $1.start }) {
                if kept.contains(where: { overlaps($0, o) }) {
                    bump += 0.001
                    rank[o.id] = t - 0.5 + bump
                } else {
                    kept.append(o)
                }
            }
        }
        let order = Set(rank.values).sorted()
        for i in overlays.indices { overlays[i].track = order.firstIndex(of: rank[overlays[i].id] ?? 0) ?? 0 }
        overlays = overlays.enumerated().sorted { a, b in
            let ka = -(a.element.track ?? 0), kb = -(b.element.track ?? 0)
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map(\.element)
    }

    /// A new overlay goes on top of whatever it covers: the nearest free row above, or a new top row.
    mutating func placeNewOverlay(_ o: inout Overlay) {
        normalizeOverlays()
        let rows = overlayRows()
        let (s0, e0) = (o.start, o.end)
        func free(_ r: Int) -> Bool { rows[r].allSatisfy { $0.end <= s0 + 0.001 || $0.start >= e0 - 0.001 } }
        let covering = rows.indices.filter { !free($0) }
        if let top = covering.min() {
            if let r = (0..<top).reversed().first(where: free) { o.track = r } else { o.track = -1 }
        } else {
            o.track = 0
        }
        if o.track == -1 {
            for i in overlays.indices { overlays[i].track = (overlays[i].track ?? 0) + 1 }
            o.track = 0
        }
    }

    /// Dragged up or down to row `target` (-1: a new row on top, past the last: a new row at the bottom).
    /// A row that's free there takes it; a busy row gets a new row next to it, on the side it came from,
    /// so the block passes the one it was dragged over.
    mutating func moveOverlay(_ id: UUID, toRow target: Int) {
        normalizeOverlays()
        guard let i = overlays.firstIndex(where: { $0.id == id }) else { return }
        let o = overlays[i]
        let rows = overlayRows()
        let from = o.track ?? 0
        guard target != from else { return }
        var rank: Double
        if target < 0 {
            rank = -0.5
        } else if target >= rows.count {
            rank = Double(rows.count)
        } else if rows[target].allSatisfy({ $0.id == id || $0.end <= o.start + 0.001 || $0.start >= o.end - 0.001 }) {
            rank = Double(target)
        } else {
            rank = Double(target) + (target > from ? 0.5 : -0.5)
        }
        // re-rank with the moved block in its new place, then close up
        var ranks: [UUID: Double] = [:]
        for x in overlays { ranks[x.id] = Double(x.track ?? 0) }
        ranks[id] = rank
        let order = Set(ranks.values).sorted()
        for k in overlays.indices { overlays[k].track = order.firstIndex(of: ranks[overlays[k].id] ?? 0) ?? 0 }
        normalizeOverlays()
    }
}

// MARK: Cutting a layer's ends

extension Overlay {
    /// The layer with `head` seconds cut off its start and `tail` off its end (timeline seconds), the way a split
    /// cuts it: a video starts later in its file, keyframes keep the picture where it was (one is added at a cut
    /// end so nothing jumps). nil when less than a few frames would be left.
    func trimmed(head: Double, tail: Double) -> Overlay? {
        let h = max(0, head), t = max(0, tail)
        guard duration - h - t >= 0.05 else { return nil }
        var m = self
        if h > 0.0005 {
            let cut = start + h
            if case .video(let file, let srcDur, let inPoint) = kind {
                m.kind = .video(file: file, sourceDuration: srcDur, inPoint: isCurved ? sourceTime(at: cut) : inPoint + h * speed)
            }
            if !keys.isEmpty {
                m.keys = [cutKey(at: cut, t: 0)]
                    + keys.filter { $0.t > h + 0.001 }.map { var k = $0; k.t -= h; return k }
            }
            m.start = cut
            m.duration -= h
        }
        if t > 0.0005 {
            let local = m.duration - t
            if !m.keys.isEmpty {
                // as the uncut layer shows it there
                m.keys = m.keys.filter { $0.t < local - 0.001 } + [cutKey(at: m.start + local, t: local)]
            }
            m.duration = local
        }
        return m
    }
}
