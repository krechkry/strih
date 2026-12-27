import AVFoundation
import CoreImage
import UIKit

/// Overlays of the open project, read by the compositor for each frame (moves, blend and opacity
/// changes show instantly; adding / timing changes rebuild the video).
final class OverlayStore: @unchecked Sendable {
    static let shared = OverlayStore()
    private let lock = NSLock()
    private var list: [Overlay] = []
    private var canvasAspect = 9.0 / 16
    private var outline: UUID?
    /// Stabilization and subject tracking curves of video overlays copied from clips (worked out once per change).
    private var motion: [UUID: (stab: StabCurve?, track: TrackCurve?, even: EvenSource?)] = [:]

    /// The overlay whose cut-out gets a lime outline in the preview (its Mask panel is open). Never in exports.
    var outlineOverlay: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return outline }
        set { lock.lock(); outline = newValue; lock.unlock() }
    }

    /// Pinned overlays (Track on an overlay): their point's path on the canvas, and what it was worked out from.
    private var pins: [UUID: (key: Int, path: PinPath?, missing: PinMissing?)] = [:]
    /// The overlay whose point is being picked: hidden in the preview so the footage under it shows.
    private var hiddenID: UUID?

    var hidden: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return hiddenID }
        set { lock.lock(); hiddenID = newValue; lock.unlock() }
    }

    /// Layers of a Stack that has a layer of its own: while the Stack plays they are drawn on its clips' picture,
    /// under the Stack's layer, not on top with the others (see `OverlayRenderer.draw`).
    struct Member { var stack: UUID; var start: Double; var end: Double }
    private var members: [UUID: Member] = [:]

    /// Stacks of layers only that have a layer of their own (iOS 1.5 24), by Stack id: drawn as one group.
    private var groups: [UUID: StackStore.Layer] = [:]

    func layerStack(_ id: UUID) -> StackStore.Layer? {
        lock.lock(); defer { lock.unlock() }
        return groups[id]
    }

    /// The Stack whose layer `id` sits under at timeline time t (nil: drawn on top like any layer).
    func memberStack(_ id: UUID, at t: Double) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        guard let m = members[id], TimelineSnap.covers(t, start: m.start, end: m.end) else { return nil }
        return m.stack
    }

    /// Everything the overlays need from the project (call after `LookStore.update`: pins read the clips' looks).
    func update(_ project: Project) {
        update(project.overlays, canvasAspect: project.canvas.aspect)
        // adjustment layers (iOS 1.5.2 28): held frames and faces found before may show what changed
        FrameHold.shared.reset()
        LiveCensor.shared.reset()
        var mem: [UUID: Member] = [:]
        var grp: [UUID: StackStore.Layer] = [:]
        for s in project.stacks where !s.layerIDs.isEmpty && s.hasLayer {
            guard let t = project.stackTime(s) else { continue }
            for id in s.layerIDs { mem[id] = Member(stack: s.id, start: t.start, end: t.end) }
            if s.isLayersOnly {
                grp[s.id] = StackStore.Layer(id: s.id, start: t.start, duration: max(t.end - t.start, 0.01), stack: s,
                                             stab: nil, track: nil)
            }
        }
        lock.lock()
        members = mem
        groups = grp
        lock.unlock()
        let A = project.canvas.aspect
        lock.lock()
        let oldPins = pins
        lock.unlock()
        var next: [UUID: (key: Int, path: PinPath?, missing: PinMissing?)] = [:]
        let starts = project.clipStarts
        for o in project.overlays {
            guard let pin = o.pin, let media = project.pinMedia(pin) else { continue }
            // worked out again only when the pin, the overlay's timing or a clip showing its footage changed
            var h = Hasher()
            h.combine(pin)
            h.combine(media)
            h.combine(o.start)
            h.combine(o.duration)
            h.combine(A)
            for (i, c) in project.clips.enumerated() where c.mediaFile == media {
                h.combine(c)
                h.combine(starts[i])
            }
            // (footage on a higher track counts too)
            for u in project.overlays where u.id != o.id && u.clip != nil && u.kind.mediaFile == media { h.combine(u) }
            h.combine(project.clips.count)
            let key = h.finalize()
            if let kept = oldPins[o.id], kept.key == key {
                next[o.id] = kept
            } else {
                let made = PinPath.make(o, in: project, canvasAspect: A) { c in LookStore.shared.state(c.id) ?? c.lookState }
                next[o.id] = (key, made.path, made.missing)
            }
        }
        lock.lock()
        pins = next
        lock.unlock()
    }

    /// Pinned overlays shown over footage that was never tracked (see `PinPath.make`).
    var missingPins: [UUID: PinMissing] {
        lock.lock(); defer { lock.unlock() }
        var out: [UUID: PinMissing] = [:]
        for (id, p) in pins { if let m = p.missing { out[id] = m } }
        return out
    }

    func pinPath(_ id: UUID) -> PinPath? {
        lock.lock(); defer { lock.unlock() }
        return pins[id]?.path
    }

    /// Where the overlay is on screen at timeline time t: its own placement, moved with its point when pinned.
    func shown(_ o: Overlay, at t: Double) -> ClipTransform {
        let tr = o.pose(at: t).transform
        guard o.pin != nil, let p = pinPath(o.id) else { return tr }
        return p.apply(tr, at: t, aspect: current.canvasAspect)
    }

    /// The overlay's own placement that shows as `shown` at t (dragging a pinned overlay on the preview).
    func base(_ shown: ClipTransform, _ o: Overlay, at t: Double) -> ClipTransform {
        guard o.pin != nil, let p = pinPath(o.id) else { return shown }
        return p.remove(from: shown, at: t, aspect: current.canvasAspect)
    }

    func update(_ overlays: [Overlay], canvasAspect: Double) {
        lock.lock()
        let old = list, oldMotion = motion
        lock.unlock()
        var m: [UUID: (stab: StabCurve?, track: TrackCurve?, even: EvenSource?)] = [:]
        // A clip's subject tracking and stabilization copied into the layers are baked into the layer's own picture
        // (see `reframe`): they reframe what is inside the layer, never where the layer is on the canvas, so they
        // don't fight its pin or placement. Crop and mask then go on that reframed picture.
        for o in overlays where o.stabilization != nil || o.tracking != nil {
            if let prev = old.first(where: { $0.id == o.id }), prev.stabilization == o.stabilization, prev.tracking == o.tracking,
               let kept = oldMotion[o.id] {
                m[o.id] = kept
            } else {
                m[o.id] = (o.stabilization?.curve(aspect: o.aspect ?? 16.0 / 9), o.tracking?.curve(), o.stabilization?.even)
            }
        }
        lock.lock()
        list = overlays
        motion = m
        self.canvasAspect = canvasAspect
        lock.unlock()
    }

    func motion(_ id: UUID) -> (stab: StabCurve?, track: TrackCurve?, even: EvenSource?)? {
        lock.lock(); defer { lock.unlock() }
        return motion[id]
    }

    /// A video layer's stabilization and subject tracking at timeline time t, baked into its own picture: the
    /// picture (`source` pixels, Core Image y up) reframed inside a frame of the same size, as the clip's would be
    /// on a canvas of its own shape. nil: nothing to reframe. Crop, mask and the layer's placement come after it.
    func reframe(_ o: Overlay, at t: Double, source: CGSize) -> Reframe? {
        guard o.kind.isVideo, let mo = motion(o.id) else { return nil }
        let s = o.sourceTime(at: t)
        let stab = mo.stab?.pose(at: s)
        let follow = mo.track.map { $0.follow(at: s) }
        guard stab != nil || (follow.map { $0.mode != .off } ?? false) else { return nil }
        let p = FrameCompositor.placement(source: source, fill: false, transform: ClipTransform(), stab: stab,
                                          follow: follow, in: source)
        return Reframe(stab: p.stab, place: p.place, size: source, pose: stab)
    }

    /// The same, as a map of the layer's picture in 0...1 across and down (y down): raw footage -> reframed picture
    /// (custom mask strokes are kept on the raw footage, like on a clip).
    func reframeUnit(_ o: Overlay, at t: Double) -> CGAffineTransform {
        let a = CGFloat(max(o.aspect ?? 16.0 / 9, 0.01))
        let src = CGSize(width: 1000 * a, height: 1000)
        guard let r = reframe(o, at: t, source: src) else { return .identity }
        let toPx = CGAffineTransform(a: src.width, b: 0, c: 0, d: -src.height, tx: 0, ty: src.height)
        return toPx.concatenating(r.map).concatenating(toPx.inverted())
    }

    var current: (overlays: [Overlay], canvasAspect: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (list, canvasAspect)
    }
}

/// A layer's own picture reframed by its stabilization and subject tracking (see `OverlayStore.reframe`).
struct Reframe {
    var stab: CGAffineTransform
    var place: CGAffineTransform
    var size: CGSize
    /// The stabilization itself (nil: none).
    var pose: StabPose?
    /// Raw picture pixels -> reframed picture pixels (the closest plain transform with the new stabilizer).
    var map: CGAffineTransform { stab.concatenating(place) }

    /// The picture (or a matte of it) reframed, inside the picture's own frame (see-through where nothing is left).
    func apply(_ img: CIImage) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        var out = img
        // like the clip: the stabilization's zoom hides the moving edges
        if let pose { out = FrameCompositor.steadied(out, pose, size) }
        return out.transformed(by: place).cropped(to: frame)
    }
}

/// Where an overlay video track sits in the composition.
struct OverlayTrack {
    var trackID: CMPersistentTrackID
    var prefTransform: CGAffineTransform
    /// Timeline seconds the layer shows (a part of the timeline only waits for the layers on it).
    var start = 0.0
    var end = Double.infinity
    /// The file's own pixel shape (anamorphic footage that says so itself), before turning upright.
    var pixelAspect: CGFloat = 1
    /// Footage with an alpha channel.
    var seeThrough = false
    /// How big its frames are in the file that is read.
    var pixels = CGSize.zero

    /// `shown`: the composition track with the layer's picture already in it. Its time is where that picture really is,
    /// not the layer's own length: a layer may last past the last clip, or its file may end sooner. The end card
    /// asked for the frames of such a layer, which are never there.
    /// `from`: where this layer was put in (layers that never meet share a track; it is the last one on it so far).
    init(trackID: CMPersistentTrackID, prefTransform: CGAffineTransform, shown track: AVCompositionTrack, from: CMTime = .zero,
         pixelAspect: CGFloat = 1, seeThrough: Bool = false, pixels: CGSize = .zero) {
        self.seeThrough = seeThrough
        self.pixels = pixels
        self.trackID = trackID
        self.prefTransform = prefTransform
        self.pixelAspect = pixelAspect
        let there = track.segments.filter { !$0.isEmpty }.map(\.timeMapping.target).filter { $0.start >= from }
        start = there.first?.start.seconds ?? 0
        end = there.last?.end.seconds ?? 0
    }

    /// Is what the track shows at `t` this layer's picture? Another layer can be on the same track, always further away
    /// than this (a layer dragged somewhere else shows nothing until the preview is built again, never the other one).
    func shows(_ t: Double) -> Bool { t > start - 0.1 && t < end + 0.1 }
}

/// Turns overlays into placed Core Image layers and blends them onto the frame.
final class OverlayRenderer: @unchecked Sendable {
    static let shared = OverlayRenderer()
    private let lock = NSLock()
    private var images: [String: CIImage] = [:]       // pictures by file
    private var texts: [String: CIImage] = [:]        // rendered text by content + size
    private var plans: [PlanKey: TextPlan] = [:]
    private var looks: [String: CIImage] = [:]        // pictures with their cut-out and effects, rendered once
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    /// Draws a Stack of layers only (its layer is the same as a Stack's on its clips).
    static let groupCompositor = FrameCompositor()

    /// Draws the overlays active at time t onto `base`.
    /// `video` gives the current frame of a video overlay (nil when not available).
    /// `under`: the picture is a Stack's clips before its layer goes on: only that Stack's own layers are drawn
    /// (nil: every layer except the ones a playing Stack draws under its layer). `alsoUnder`: draws that Stack's
    /// layers as well as the usual ones (a clip's own subject cut-out inside the Stack).
    func draw(on base: CIImage, at t: Double, size: CGSize, behindOnly: Bool? = nil, preview: Bool = false,
              under: UUID? = nil, alsoUnder: UUID? = nil, skipAdjustments: Bool = false, hdr: Bool = false,
              video: (UUID) -> (CIImage, CGAffineTransform)?) -> CIImage {
        let (list, A) = OverlayStore.shared.current
        guard !list.isEmpty else { return base }
        let frame = CGRect(origin: .zero, size: size)
        var out = base
        let hide = preview ? OverlayStore.shared.hidden : nil
        var drawnGroups = Set<UUID>()
        // in the composition's ticks, like the clips: a layer starting on a clip's start shows on its first frame
        // however the seconds were added up (iOS 1.5.2 36)
        for o in list where TimelineSnap.covers(t, start: o.start, end: o.end) {
            if let b = behindOnly, o.behindSubject != b { continue }
            if o.isOff { continue }
            let owner = OverlayStore.shared.memberStack(o.id, at: t)
            if let u = under {
                if owner != u { continue }
            } else if let owner, owner != alsoUnder, let g = OverlayStore.shared.layerStack(owner) {
                // a Stack of layers only (iOS 1.5 24): all its layers on a see-through canvas, its layer on them,
                // at the place of its lowest layer
                if drawnGroups.insert(owner).inserted {
                    // its texts, pictures and videos (an adjustment layer in it still changes everything under it,
                    // below: on a see-through canvas it would have nothing to change)
                    let clear = CIImage(color: .clear).cropped(to: frame)
                    let mine = draw(on: clear, at: t, size: size, behindOnly: behindOnly, preview: preview, under: owner,
                                    skipAdjustments: true, hdr: hdr, video: video)
                    var masked = false
                    let placed = Self.groupCompositor.stackLayer(mine, g, t: t, size: size, preview: preview,
                                                                 hasOverlays: false, video: { _ in nil }, masked: &masked,
                                                                 transparent: true)
                    out = placed.composited(over: out).cropped(to: frame)
                    for a in list where a.isAdjustment && !a.isOff && TimelineSnap.covers(t, start: a.start, end: a.end) && g.stack.layerIDs.contains(a.id) {
                        out = adjusted(out, a, at: t, size: size, preview: preview, hdr: hdr)
                    }
                }
                continue
            } else if let owner, owner != alsoUnder {
                continue
            }
            if o.id == hide { continue }
            if o.isAdjustment {
                if skipAdjustments { continue }
                // no picture of its own: it changes everything drawn so far (the clips and the rows under it)
                out = adjusted(out, o, at: t, size: size, preview: preview, hdr: hdr)
                continue
            }
            guard var img = layer(o, at: t, size: size, canvasAspect: A, preview: preview, video: video) else { continue }
            // Stop Motion / Slow Shutter: the fades and opacity keyframes step with the held frames too
            let th = Self.held(o, at: t, preview: preview)
            let a = o.anim.pose(local: th - o.start, length: o.duration)
            let opacity = o.pose(at: th).opacity * a.opacity
            if opacity < 0.999 {
                img = img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, opacity))])
            }
            if let name = o.blend.filter {
                out = img.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: out]).cropped(to: frame)
            } else {
                out = img.composited(over: out).cropped(to: frame)
            }
        }
        return out
    }

    /// An adjustment layer on what is under it: Adjust color, then its filter, then the canvas effects (vignette,
    /// grain, glow...) on the whole frame, mixed with the untouched frame by its opacity and its fades.
    /// iOS 1.5.2 28: Stop Motion / Slow Shutter hold the frame under it first, Censor covers what is in it, and the
    /// change shows only in its area (a drawn rectangle or ellipse, people, the main subject) when it has one.
    func adjusted(_ under: CIImage, _ o: Overlay, at t: Double, size: CGSize, preview: Bool = false,
                  hdr: Bool = false) -> CIImage {
        if preview && LookStore.shared.bypassEffects { return under }
        let frame = CGRect(origin: .zero, size: size)
        let a = o.anim.fadesOnly.pose(local: t - o.start, length: o.duration)
        let k = min(max(o.pose(at: t).opacity * a.opacity, 0), 1)
        guard k > 0.001 else { return under }
        let fx = FilterRenderer.effects(o.effects, o.filter)
        // its effects (iOS 1.5 24): the ones that work on a whole frame, on everything under it
        let fxs = Self.effects(o, preview: preview)
        guard fx.hasColor || fx.hasCanvasFX || o.filter != nil || !fxs.isEmpty else { return under }
        let local = t - o.start
        let memo = "\(o.id)|\(preview)"
        var base = under
        // Stop Motion / Slow Shutter (iOS 1.5.2 28): the whole finished frame under it held
        var seen = local
        if let steps = fxs.steps {
            base = FrameHold.shared.held(under, key: memo, local: local, steps: steps, size: size, hdr: hdr)
            seen = steps.start(steps.index(local))
        }
        // Censor (iOS 1.5.2 28): on what is in that frame, found there
        for c in fxs.compactMap(\.censorRendered) {
            base = LiveCensor.shared.apply(base, c, key: memo, at: seen, size: size, preview: preview).cropped(to: frame)
        }
        // (always like on ordinary footage: it works on the finished picture under it)
        var img = FilterRenderer.apply(EffectsRenderer.color(base, o.effects), o.filter)
        img = EffectsRenderer.canvas(img, fx, size: size, frame: Int((t * 30).rounded())).cropped(to: frame)
        if !fxs.isEmpty { img = FXRenderer.wholeFrame(img, fxs, at: local, size: size, preview: preview,
                                                              memo: "adjust \(o.id)", t: t) }
        // its area (iOS 1.5.2 28): the change only there, the frame under it as it was everywhere else
        if let mask = areaMask(o, under: under, at: t, size: size, preview: preview) {
            img = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: under,
                                                                    kCIInputMaskImageKey: mask]).cropped(to: frame)
        }
        guard k < 0.999 else { return img }
        return under.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: img, kCIInputTimeKey: k])
            .cropped(to: frame)
    }

    /// The layer's effects as they play, in order (none while comparing; one that doesn't fit the layer is left out).
    static func effects(_ o: Overlay, preview: Bool) -> [ClipFX] {
        preview && LookStore.shared.bypassEffects ? [] : o.shownFXs
    }

    /// The moment the layer's moves are read at: `t`, or the start of its held frame (Stop Motion, Slow Shutter:
    /// the middle of the open shutter), counted from the layer's own start.
    static func held(_ o: Overlay, at t: Double, preview: Bool) -> Double {
        guard let steps = effects(o, preview: preview).steps else { return t }
        return o.start + steps.held(t - o.start)
    }

    /// The overlay as an image placed on the canvas (Core Image, y-up), before blending.
    func layer(_ o: Overlay, at t: Double, size: CGSize, canvasAspect A: Double, preview: Bool = false,
               video: (UUID) -> (CIImage, CGAffineTransform)?) -> CIImage? {
        var o = o
        if preview && LookStore.shared.bypassEffects { o.effects = Effects(); o.filter = nil }
        // a keyframed crop: the one at this moment (iOS 1.4.1)
        if o.keyframes.has(.crop) { o.crop = o.crop(at: t) }
        var img: CIImage
        var box: CGRect?      // a text that moves reaches past its box
        var natural = false   // text keeps its rendered pixel size; pictures fit the canvas
        switch o.kind {
        case .text(let s):
            guard let ti = text(s, of: o, at: Self.held(o, at: t, preview: preview), size: size) else { return nil }
            img = ti.picture
            box = ti.box
            natural = true
        case .image(let file):
            guard let pi = picture(file) else { return nil }
            img = pi
        case .video:
            guard let (frame, pref) = video(o.id) else { return nil }
            img = frame.oriented(FrameCompositor.orientation(for: pref))
        case .adjustment:
            return nil   // drawn by `adjusted`, never as a placed picture
        case .sticker(Sticker.solid.id, let color):
            // a color layer: just a color, as big as the canvas at any size, no picture in memory
            img = CIImage(color: CIColor(red: color.r, green: color.g, blue: color.b, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                ?? CIColor(red: color.r, green: color.g, blue: color.b)).cropped(to: CGRect(origin: .zero, size: size))
        case .sticker(let id, let color):
            // drawn at its own moment (seconds since the layer starts), sharp enough for the canvas
            guard let st = Sticker(id: id),
                  let si = StickerRenderer.ciImage(st, color: color, t: max(0, t - o.start),
                                                   side: min(1080, Int(max(size.width, size.height) * 0.75))) else { return nil }
            img = si
        }
        let e = box ?? img.extent
        img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        let w = e.width, h = e.height
        guard w > 0, h > 0 else { return nil }
        let src = CGSize(width: w, height: h)
        // Censor Blur (iOS 1.5 09): on the layer's own upright picture, before it is reframed, cropped or placed,
        // so its areas stay on the footage (a layer that tracks moves its picture; the censor stays on the face)
        // what was done to the picture before its look: part of the kept look's key (`finished`)
        var keyTag = ""
        for c in Self.effects(o, preview: preview).compactMap(\.censorRendered) {
            img = FrameCompositor.censorUpright(img, c, at: o.sourceTime(at: t), file: o.kind.mediaFile,
                                                preview: preview).cropped(to: CGRect(origin: .zero, size: src))
            // a picture with a filter kept its look from before the censor, faces and all (audit 1.5.2)
            keyTag += "censor \(c.hashValue)|\(preview)|"
        }
        // chroma key first, on the untouched picture (the eyedropper picking a key color turns it off)
        if o.isMedia, let k = LookStore.shared.key(o.key, preview: preview) {
            let showMatte = preview && LookStore.shared.keyMatte == o.id
            img = KeyRenderer.apply(img, k, showMatte: showMatte)
            keyTag += "\(k.hashValue)|\(showMatte)"
        }
        // a video copied from a clip: its stabilization and subject tracking baked into its picture first,
        // so the crop and the mask go on the reframed picture (and the layer itself stays where it is placed / pinned)
        let reframe = OverlayStore.shared.reframe(o, at: t, source: src)
        var rawMatte: CIImage?
        if let r = reframe {
            // the cut-out is found on the raw footage (custom mask strokes are kept there), then reframed with it
            if o.isMedia, let m = o.mask {
                let frame = CGRect(origin: .zero, size: src)
                let black = CIImage(color: .black).cropped(to: frame)
                if let raw = SubjectMasker.shared.mask(for: img, frame: frame, subject: m, at: o.sourceTime(at: t), detail: 512) {
                    rawMatte = r.apply(raw.composited(over: black)).composited(over: black)
                }
            }
            img = r.apply(img)
        }
        // the crop (the Crop panel open on it: the whole picture stays faintly visible around the crop)
        let editingCrop = preview && o.isMedia && LookStore.shared.cropEditClip == o.id
        if o.isMedia, let c = o.crop ?? (editingCrop ? CropRect() : nil), !c.keepsAll || editingCrop {
            let kept = FrameCompositor.cropped(img, c, src)
            // the rest of the picture faint and see-through, so the video and layers under it show to line it up
            img = editingCrop
                ? kept.composited(over: img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.6, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 0.6, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0.6, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.3)]))
                : kept
        }
        // (its look is worked out from the picture's own corner; a moving text's corner is not its box's)
        let corner = box == nil ? .zero : img.extent.origin
        if corner != .zero { img = img.transformed(by: CGAffineTransform(translationX: -corner.x, y: -corner.y)) }
        img = finished(o, img, at: t, outline: preview && OverlayStore.shared.outlineOverlay == o.id, keyTag: keyTag,
                       matte: reframe == nil ? nil : .some(rawMatte))
        if corner != .zero { img = img.transformed(by: CGAffineTransform(translationX: corner.x, y: corner.y)) }
        // an anamorphic picture is drawn `desqueeze` times wider than its pixels (its aspect already says so)
        let d: CGFloat = natural || o.kind.isSolid ? 1 : CGFloat(max(o.desqueeze ?? 1, 0.01))
        let s: CGFloat
        if natural {
            s = 1
        } else {
            let base = o.baseFraction(canvasAspect: A)
            s = min(base.width * size.width / (w * d), base.height * size.height / h)
        }
        let flip = o.crop.flipScale   // only pictures and videos have a crop
        let bw: CGFloat = w * s * d, bh: CGFloat = h * s
        // the AutoZoom panel shows the layer as placed while paused, with the two framings drawn over it
        let framing = preview && LookStore.shared.framingClip == o.id
        /// Where the layer sits at timeline time `u`: its keyframes (or pin), AutoZoom, in / out animation, spin.
        func pose(_ u: Double) -> ClipTransform {
            var tr = OverlayStore.shared.shown(o, at: u)
            if let z = o.autoZoom, o.duration > 0.01, !framing { tr = z.apply(tr, at: (u - o.start) / o.duration) }
            let a = o.anim.pose(local: u - o.start, length: o.duration)
            tr.x += a.dx
            tr.y += a.dy
            tr.scale *= a.scale
            if let trig = o.spinTrigger { tr = SpinPlan(trigger: trig).apply(tr, at: u - o.start) }
            return tr
        }
        /// From the layer's own pixels onto the canvas.
        func placement(_ tr: ClipTransform) -> CGAffineTransform {
            CGAffineTransform(scaleX: s * d, y: s)
                .concatenating(CGAffineTransform(translationX: -bw / 2, y: -bh / 2))
                .concatenating(CGAffineTransform(scaleX: flip.x, y: flip.y))   // mirror around the picture's middle
                .concatenating(tr.picture(bw, bh, yUp: true))                  // stretch, scale, turn around the anchor
                .concatenating(CGAffineTransform(translationX: size.width / 2 + tr.x * size.width,
                                                 y: size.height / 2 - tr.y * size.height))
        }
        // Lens distortion and Fisheye (iOS 1.6 12): the layer's own picture through that lens, before its looks. Around the
        // circle there is nothing, what is under the layer shows.
        let lenses = editingCrop ? [] : LensRenderer.lenses(Self.effects(o, preview: preview))
        if !lenses.isEmpty {
            var job = LensRenderer.Job(fxs: lenses, canvas: size, box: (o.crop ?? CropRect()).box(src))
            job.seeThrough = o.bendsAsShape
            job.black = false
            img = LensRenderer.bent(img, onto: placement(pose(Self.held(o, at: t, preview: preview))), job)
        }
        // the layer's effect (iOS 1.4.1): the tape / camcorder looks and the blurs on its own picture, before it is
        // placed. On its colors and its shape apart (iOS 1.5.2, `LayerAlpha`): the see-through parts stay
        // see-through, the edge blurs and moves with the look and gets no dark rim.
        let fxs = Self.effects(o, preview: preview)
        let local = t - o.start
        // the canvas's short side in the layer's own pixels: how big the layer is placed (and zoomed right now, or
        // `zoomed` this much)
        func canvasShortInLayer(zoomed: Double? = nil) -> CGFloat {
            let placed: CGFloat
            if natural {
                placed = 1
            } else {
                let base = o.baseFraction(canvasAspect: A)
                placed = min(base.width * size.width / w, base.height * size.height / h)
            }
            let zoom = CGFloat(max(zoomed ?? Double(abs(o.pose(at: t).transform.scale)), 0.01))
            return min(size.width, size.height) / max(placed * zoom, 0.0001)
        }
        for (i, fx) in fxs.enumerated() where fx.kind == .vhs || fx.kind == .dadcam || fx.kind == .lowQuality || fx.kind == .gaussianBlur
            || fx.kind == .invertColor || fx.kind == .wiggle || fx.kind == .paper || fx.bokeh != nil {
            let r = img.extent
            guard r.width.isFinite, r.height.isFinite, r.width > 8, r.height > 8 else { continue }
            let own = img.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
            let box = CGSize(width: r.width, height: r.height)
            let short = min(box.width, box.height)
            let looked: CIImage
            if fx.kind == .lowQuality {
                // Low Quality (iOS 1.5 17): its blocks measured on the canvas, so a text over a clip with the
                // same Pixelation gets blocks of the same size. The edges go blocky and soft too.
                let canvasShort = canvasShortInLayer()
                let q = fx.lowQualitySettings
                var edge = q
                edge.colorLoss = 0
                edge.sharpen = 0
                edge.noise = 0
                // a block and the softening past the edge
                let s = LowQualityLook.workScale(pixelation: q.pixelation, short: Double(canvasShort))
                let pad = 2 / CGFloat(max(s, 0.001)) + 3 * CGFloat(LowQualityLook.blurRadius(q.blur, short: Double(canvasShort))) + 4
                looked = LayerAlpha.apply(own, box: box, pad: min(pad, short * 0.25),
                    color: { LowQualityRenderer.render($0, q, at: local, size: $1, short: canvasShort) },
                    shape: { LowQualityRenderer.render($0, edge, at: local, size: $1, short: canvasShort) })
            } else if fx.kind == .vhs {
                let v = fx.vhsSettings
                // the tape's clock: when the picture or video was shot, running with the layer
                var into = local
                if case .video(_, _, let inPoint) = o.kind { into += inPoint }
                let clock = RecordedDate.of(o.kind.mediaFile)?.addingTimeInterval(into)
                looked = LayerAlpha.apply(own, box: box, pad: box.width * 0.05 + 4,
                    color: { FXRenderer.vhs($0, v, at: local, size: $1, whole: false, clock: clock) },
                    shape: { FXRenderer.vhs($0, v, at: local, size: $1, shapeOnly: true, whole: false) })
            } else if fx.kind == .dadcam {
                let d = fx.dadcamSettings
                looked = LayerAlpha.apply(own, box: box, pad: short * 0.03 + 4,
                    color: { DadcamRenderer.render($0, d, at: local, size: $1) },
                    shape: { DadcamRenderer.render($0, d, at: local, size: $1, shapeOnly: true) })
            } else if fx.kind == .gaussianBlur {
                // a part of the layer's own short side, like the lens blurs; it reaches 3 sigma past the edge
                let sigma = min(fx.gaussianSettings.sigma(short: Double(short)), 300)
                guard sigma > 0.3 else { continue }
                looked = LayerAlpha.apply(own, box: box, pad: CGFloat(sigma * 3) + 2,
                    color: { colors, _ in colors.clampedToExtent().applyingGaussianBlur(sigma: sigma) },
                    shape: { gray, _ in gray.clampedToExtent().applyingGaussianBlur(sigma: sigma) })
            } else if fx.kind == .invertColor {
                // only the colors: the shape stays as it is (see `FXRenderer.invert`)
                looked = FXRenderer.invert(own, fx.invertSettings)
            } else if fx.kind == .wiggle {
                // Wiggle (iOS 1.5.2 37): colors and alpha moved together, the edge wobbles out into the see-through
                // part. Measured on the canvas (like Low Quality), so a small sticker wiggles like the clip under it.
                looked = WiggleRenderer.layer(own, fx.wiggleSettings, at: local, box: box,
                                              short: Double(canvasShortInLayer()), key: "layer \(o.id)", steps: fxs.steps)
            } else if fx.kind == .paper {
                // Paper Texture (iOS 1.5.2 45): only the colors, so it is just where the layer is. As big as on the
                // clip under it where the layer is the biggest; with the layer's keyframes it grows and shrinks (the
                // layer is what is drawn on the paper). A sheet that stays goes by the layer's own size instead: the
                // two halves of a cut layer have other keyframes, but still that same size.
                let canvas = PaperSheet.side(size) / Double(max(min(size.width, size.height), 1))
                var zoomed: Double?
                if o.keyframes.has(.move) {
                    zoomed = fx.paperSettings.isStill ? max(Double(abs(o.transform.scale)), 0.25)
                        : o.keyframes.compactMap(\.transform).map { Double(abs($0.scale)) }.max()
                }
                looked = PaperRenderer.layer(own, fx.paperSettings, at: local, box: box,
                                             side: canvas * Double(canvasShortInLayer(zoomed: zoomed)), key: "layer \(o.id)",
                                             steps: fxs.steps)
            } else if let b = fx.bokeh {
                // the discs reach their radius (plus the fringe and Helios's stretch) past the edge; the radius is a
                // part of the short side, so it is given for the bigger room the same in pixels
                let reach = b.radius * Double(short) * (1 + b.fringe) * (1 + max(b.stretch, 0)) * 1.25 + 4
                let pad = CGFloat(min(reach, Double(short)))
                var p = b
                p.radius = b.radius * Double(short) / Double(short + 2 * pad.rounded(.up))
                looked = LayerAlpha.apply(own, box: box, pad: pad) { colors, gray, room in
                    BokehRenderer.renderWithShape(colors, matte: gray, p, size: room, preview: preview,
                                                  saving: PowerSaver.on, memo: "layer \(o.id) \(i)", at: t)
                }
            } else {
                continue
            }
            img = looked.transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
        }
        func place(_ tr: ClipTransform) -> CIImage {
            let m = placement(tr)
            // the 3D turn last (not while its crop is being edited: the crop is drawn flat then)
            if tr.has3D && !editingCrop {
                return FrameCompositor.turned(img, place: m, tr, anchor: FrameCompositor.anchorInSource(src, tr, flip: flip), in: size)
            }
            return img.transformed(by: m)
        }
        let now = pose(Self.held(o, at: t, preview: preview))
        var placed: CIImage
        if let sh = fxs.shake, sh.intensity > 0.001 {
            // Camera Shake: the layer shakes where it is (no zoom: its edges show anyway), with its own motion blur
            func shaken(_ u: Double) -> ClipTransform {
                let k = ShakeMotion.offset(sh, at: u)
                var tr = now
                tr.x += k.x
                tr.y += k.y
                tr.rotation += k.rotation
                return tr
            }
            if sh.shutter > 1 {
                let times = FXRenderer.shutterTimes(local, shutter: sh.shutter, preview: preview) { a, b in
                    let p = ShakeMotion.offset(sh, at: a), q = ShakeMotion.offset(sh, at: b)
                    return FXRenderer.pixels(dx: q.x - p.x, dy: q.y - p.y, turn: q.rotation - p.rotation, size: size)
                }
                placed = FXRenderer.average(times.map { place(shaken($0)) })
            } else {
                placed = place(shaken(local))
            }
        } else if let steps = fxs.steps, steps.open > 0.0001, !editingCrop {
            // Slow Shutter: the layer's own moves smeared across the long exposure (only when something moves)
            let times = steps.shutterTimes(local, count: FrameSteps.samples(preview: preview, saving: PowerSaver.on))
            let moves = times.map { pose(o.start + $0) }
            placed = moves.allSatisfy({ $0 == moves[0] }) ? place(moves[0]) : FXRenderer.average(moves.map(place))
        } else {
            placed = place(now)
        }
        // Drop Shadow: under the placed layer, so it follows its outline (sized to the layer, not the canvas)
        // Contact Shadow: the placed layer standing on its own bottom edge (a cut-out, a sticker, a GIF: its shape).
        // Both in their order.
        for fx in fxs {
            if fx.kind == .dropShadow {
                let side = Double(min(bw, bh) / max(min(size.width, size.height), 1))
                placed = FXRenderer.dropShadow(placed, fx.shadowSettings, scale: now.scale * side, size: size)
            } else if fx.kind == .contactShadow {
                placed = FXRenderer.contactShadow(placed, fx.contactSettings, size: size)
            }
        }
        return placed
    }

    /// The layer's own look, before it is placed: its cut-out (pictures and videos) and its Adjust effects.
    /// Glow, halation and the lens effects may spill past the layer's edges (the result can be bigger than `img`,
    /// with the picture still at 0, 0). A picture's result doesn't change from frame to frame, so it is rendered once and kept.
    /// `matte`: the cut-out already worked out (a reframed video layer: found on the raw footage, see `layer`);
    /// `.some(nil)` means there is nothing to keep yet.
    private func finished(_ o: Overlay, _ img: CIImage, at t: Double, outline: Bool, keyTag: String = "",
                          matte given: CIImage?? = nil) -> CIImage {
        let filter = o.isMedia ? o.filter : nil
        let fx = FilterRenderer.effects(o.effects, filter)
        let mask = o.isMedia ? o.mask : nil
        guard fx.hasColor || fx.hasCanvasFX || mask != nil || filter != nil else { return img }
        guard case .image(let file) = o.kind, fx.grain == 0 else { return look(o, img, at: t, outline: outline, matte: given) }
        let key = "\(file)|\(fx.hashValue)|\(mask?.hashValue ?? 0)|\(outline)|\(o.crop?.hashValue ?? 0)|\(LookStore.shared.cropEditClip == o.id)|\(filter?.hashValue ?? 0)|\(keyTag)"
        lock.lock()
        if let c = looks[key] { lock.unlock(); return c }
        lock.unlock()
        let out = look(o, img, at: t, outline: outline)
        let r = out.extent
        guard r.width.isFinite, r.height.isFinite,
              let cg = ctx.createCGImage(out, from: r, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return out }
        let done = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
        lock.lock()
        if looks.count > 16 { looks.removeAll() }
        looks[key] = done
        lock.unlock()
        return done
    }

    private func look(_ o: Overlay, _ img: CIImage, at t: Double, outline: Bool, matte given: CIImage?? = nil) -> CIImage {
        let r = img.extent
        let frameNo = Int((t * 30).rounded())
        let clear = CIImage(color: .clear)
        var out = img
        // cut-out first (found on the untouched picture): only the subject stays, the effects then work on it,
        // so its glow spills around the subject
        var matte: CIImage?
        if o.isMedia, let m = o.mask {
            let s = o.kind.isVideo ? o.sourceTime(at: t) : 0
            let found: CIImage? = given ?? SubjectMasker.shared.mask(for: img, frame: r, subject: m, at: s,
                                                                    detail: o.kind.isVideo ? 512 : 1024, accurate: !o.kind.isVideo)
            if let raw = found {
                let mt = SubjectMasker.refine(raw, m, frame: r)
                matte = mt
                out = out.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear.cropped(to: r),
                                                                       kCIInputMaskImageKey: mt]).cropped(to: r)
            }
        }
        let filter = o.isMedia ? o.filter : nil
        out = LogGrade.apply(out, o.effects, filter, log: o.log)
        var fx = FilterRenderer.effects(o.effects, filter)
        let grain = fx.grain
        fx.grain = 0
        if fx.hasCanvasFX || grain > 0 {
            // room around the layer for what spills out (glow, halation, chroma), see-through until something lands there
            let spill = fx.bloom > 0 || fx.halation > 0 || fx.aberration > 0
            let pad = spill ? (min(r.width, r.height) * 0.15).rounded() : 0
            let room = CGRect(x: 0, y: 0, width: r.width + 2 * pad, height: r.height + 2 * pad)
            var work = out.transformed(by: CGAffineTransform(translationX: pad, y: pad))
                .composited(over: clear.cropped(to: room))
            if fx.hasCanvasFX { work = EffectsRenderer.canvas(work, fx, size: room.size, frame: frameNo) }
            if grain > 0 {
                // grain only where the layer is, so the see-through parts don't turn grainy: on its colors (opaque,
                // bled past the edge), cut to its shape as it is (iOS 1.5.2: the grain made the picture opaque and
                // the edge's alpha was taken twice, `LayerAlpha`)
                var g = Effects()
                g.grain = grain
                g.grainSize = fx.grainSize
                let shape = LayerAlpha.matte(work, room: room)
                work = EffectsRenderer.canvas(LayerAlpha.bled(work, room: room, reach: 4), g, size: room.size, frame: frameNo)
                    .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear.cropped(to: room),
                                                                   kCIInputMaskImageKey: shape])
                    .cropped(to: room)
            }
            out = work.transformed(by: CGAffineTransform(translationX: -pad, y: -pad))
        }
        if outline, let matte {
            out = SubjectMasker.outline(matte, on: clear.cropped(to: r), frame: r).composited(over: out)
        }
        return out
    }

    /// Size of the overlay on the canvas before move / scale / rotate, in canvas points (for the selection box).
    /// `at`: the timeline time, for a text that shows a few words at a time.
    func baseSize(_ o: Overlay, canvas: CGSize, canvasAspect A: Double, at t: Double? = nil) -> CGSize {
        switch o.kind {
        case .text(let s):
            // text is rendered for the output size; the preview canvas is smaller
            let out = CGSize(width: 1080, height: 1080 / max(A, 0.01))
            guard let box = text(s, of: o, at: min(max(t ?? o.start, o.start), o.end), size: out)?.box else { return .zero }
            let k = canvas.width / out.width
            return CGSize(width: box.width * k, height: box.height * k)
        case .adjustment:
            return canvas   // the whole frame (it is never grabbed on the preview)
        default:
            let b = o.baseFraction(canvasAspect: A)
            return CGSize(width: b.width * canvas.width, height: b.height * canvas.height)
        }
    }

    private func picture(_ file: String) -> CIImage? {
        lock.lock()
        if let c = images[file] { lock.unlock(); return c }
        lock.unlock()
        guard let img = CIImage(contentsOf: Paths.mediaURL(file), options: [.applyOrientationProperty: true]) else { return nil }
        // keep big photos manageable
        let e = img.extent
        let k = min(1, 2400 / max(e.width, e.height))
        let small = k < 1 ? img.transformed(by: CGAffineTransform(scaleX: k, y: k)) : img
        lock.lock()
        images[file] = small
        lock.unlock()
        return small
    }

    /// A text layer at timeline time `t`, and where the text itself sits in that picture.
    private func text(_ s: String, of o: Overlay, at t: Double, size: CGSize) -> (picture: CIImage, box: CGRect)? {
        if let m = o.style.motion {
            let style = o.style.asText
            let plan = plan(s, style: style, of: o)
            if !plan.still || m.lines != nil || m.chars != nil || style.stacked == true {
                return CaptionRenderer.shared.text(plan, style: style, at: plan.offset + t - o.start, clock: t, canvas: size)
            }
        }
        return text(s, style: o.style, size: size).map { ($0, $0.extent) }
    }

    /// When its words come, worked out once and not for every frame.
    private func plan(_ s: String, style: CaptionStyle, of o: Overlay) -> TextPlan {
        let key = PlanKey(text: s, style: style, words: o.textWords, duration: o.duration)
        lock.lock()
        let known = plans[key]
        lock.unlock()
        if let known { return known }
        let new = TextPlan(s, style: style, words: o.textWords, duration: o.duration)
        lock.lock()
        if plans.count > 60 { plans.removeAll() }
        plans[key] = new
        lock.unlock()
        return new
    }

    private struct PlanKey: Hashable {
        let text: String
        let style: CaptionStyle
        let words: TextWords?
        let duration: Double
    }

    private func text(_ s: String, style: CaptionStyle, size: CGSize) -> CIImage? {
        let key = "\(s)|\(style.hashValue)|\(Int(size.width))x\(Int(size.height))"
        lock.lock()
        if let c = texts[key] { lock.unlock(); return c }
        lock.unlock()
        guard let img = CaptionRenderer.shared.textImage(s, style: style, canvas: size) else { return nil }
        lock.lock()
        if texts.count > 200 { texts.removeAll() }
        texts[key] = img
        lock.unlock()
        return img
    }
}
