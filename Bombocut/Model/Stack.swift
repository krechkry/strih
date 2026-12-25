import Foundation

/// A Stack: neighbouring clips held together and treated as one, like an adjustment layer. Nothing is rendered:
/// the clips play as they are (with all their own settings) and the Stack's own layer always goes on top of their
/// finished picture (after their transitions too): placement and Adjust with keyframes, crop, AutoZoom, in / out
/// animation, subject mask, tracking, stabilization, motion blur, filter, volume, sound fades. Its speed goes on
/// top of each clip's own speed. Closed it acts as one clip; open, the clips inside can be edited one by one while
/// the Stack still holds them (and keeps its layer).
/// Keyframes, tracking and stabilization run on Stack time: seconds from the Stack's start on the timeline.
struct ClipStack: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var clipIDs: [UUID]            // in timeline order, always neighbours
    /// Texts, pictures, videos and adjustment layers that belong to the Stack (each overlaps its clips by at least
    /// a frame): they move, duplicate and delete with it and sit under its layer (its placement with keyframes,
    /// Adjust, filter, opacity and animation go over them too, like a compound clip). Captions never join.
    var layerIDs: [UUID] = []
    var open = false
    var transform = ClipTransform()
    var opacity = 1.0
    var effects = Effects()
    var keyframes: [Keyframe] = [] // sorted by Stack time; when present they drive the look
    var crop: CropRect?
    var autoZoom: AutoZoom?
    var volume = 1.0
    var filter: LookFilter?        // a look from the Filters gallery, after its Adjust
    var anim = AnimPair()          // in / out animation of the whole Stack
    var speed = 1.0                // on top of each clip's own speed
    var mask: SubjectMask?         // subject cut-out found on the Stack's picture
    var motionBlur = 0.5
    var motionBlurOn = false
    var blurDirection = BlurDirection.both
    var stabilization: Stabilization?   // camera path of the Stack's picture (Stack time)
    var tracking: Tracking?             // subject followed through the Stack's picture (Stack time)
    var fadeIn = 0.0               // seconds its sound rises from silence at its start
    var fadeOut = 0.0              // seconds its sound sinks to silence at its end
    var key: ChromaKey?            // chroma key on the Stack's whole picture
    var spinTrigger: SpinTrigger?  // Spin-That-Shit trigger (Stack seconds)
    /// Effects on the Stack's composed picture (iOS 1.5 24), saved like on a clip: the first in `fx`, the rest in
    /// `moreFX`. Only the kinds that fit a Stack play (`FXKind.fitsStack`).
    var fx: ClipFX?
    var moreFX: [ClipFX]?
    /// Every effect on the Stack, in order (the first goes on first).
    var fxs: [ClipFX] {
        get { FXStack.joined(fx, moreFX) }
        set { (fx, moreFX) = FXStack.split(newValue) }
    }
    /// The effects as they play: without the ones a Stack doesn't take.
    var shownFXs: [ClipFX] { fxs.filter { $0.kind.fitsStack } }

    init(clipIDs: [UUID]) { self.clipIDs = clipIDs }

    /// Look used when the Stack has no keyframes.
    var look: Look {
        get { Look(transform: transform, opacity: opacity, effects: effects) }
        set { transform = newValue.transform; opacity = newValue.opacity; effects = newValue.effects }
    }

    /// The look at Stack time `local` (keyframes or the fixed look).
    func look(at local: Double) -> Look {
        LookState(fill: false, look: look, keyframes: keyframes).look(atSource: local)
    }

    /// The crop at Stack time `local` (the fixed one, or the keyframes' crops).
    func crop(at local: Double) -> CropRect? {
        LookState(fill: false, look: look, keyframes: keyframes, crop: crop).crop(atSource: local)
    }

    /// A crop change at Stack time `local`: the fixed crop, or with keyframes the keyframe there (a new one if none).
    mutating func editCrop(at local: Double, _ change: (inout CropRect) -> Void) {
        guard !keyframes.isEmpty else {
            var r = crop ?? CropRect()
            change(&r)
            crop = r
            return
        }
        CropRect.edit(&keyframes, now: crop(at: local), at: local, look: look(at: local),
                      isHere: { abs($0.t - local) < 0.025 }, change)
    }

    var blurAmount: Double { motionBlurOn ? motionBlur : 0 }
    /// Its clips last or sound different because of it: one coming in or going out means building the video again.
    var changesSound: Bool { abs(speed - 1) > 1e-6 || abs(volume - 1) > 0.001 || fadeIn > 0 || fadeOut > 0 }

    /// A Stack made of texts, pictures, videos and adjustment layers only, no clips (iOS 1.5 24, Krystof
    /// 2026-12-15: "Chci moct udělat Stack jen z overlays / texts"). It sits in the layer lanes, its time is the
    /// span of its layers, its layer goes on their picture (on a see-through canvas) like on a Stack's clips.
    /// Older apps drop it on opening (an empty Stack goes); the layers stay as they are.
    var isLayersOnly: Bool { clipIDs.isEmpty && !layerIDs.isEmpty }

    /// Anything of its own on top of the clips (or just a group).
    var hasLayer: Bool {
        !transform.isIdentity || opacity < 0.999 || effects.hasColor || effects.hasCanvasFX
            || !(crop?.isEmpty ?? true) || autoZoom != nil || filter != nil || !keyframes.isEmpty || !anim.isNone
            || mask != nil || key != nil || spinTrigger != nil || blurAmount > 0.001 || stabilization != nil || (tracking.map { $0.mode != .off } ?? false)
            || !shownFXs.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case extra, id, clipIDs, layerIDs, open, transform, opacity, effects, keyframes, crop, autoZoom, volume, filter, anim, speed, mask
        case motionBlur, motionBlurOn, blurDirection, stabilization, tracking, fadeIn, fadeOut, key, spinTrigger
        case fx, moreFX
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        clipIDs = try c.decodeIfPresent([UUID].self, forKey: .clipIDs) ?? []
        layerIDs = (try? c.decodeIfPresent([UUID].self, forKey: .layerIDs)) ?? []
        open = try c.decodeIfPresent(Bool.self, forKey: .open) ?? false
        transform = try c.decodeIfPresent(ClipTransform.self, forKey: .transform) ?? ClipTransform()
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        effects = (try? c.decodeIfPresent(Effects.self, forKey: .effects)) ?? Effects()
        keyframes = (try? c.decodeIfPresent([Keyframe].self, forKey: .keyframes)) ?? []
        crop = try? c.decodeIfPresent(CropRect.self, forKey: .crop)
        autoZoom = try? c.decodeIfPresent(AutoZoom.self, forKey: .autoZoom)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        filter = try? c.decodeIfPresent(LookFilter.self, forKey: .filter)
        key = try? c.decodeIfPresent(ChromaKey.self, forKey: .key)
        spinTrigger = try? c.decodeIfPresent(SpinTrigger.self, forKey: .spinTrigger)
        anim = (try? c.decodeIfPresent(AnimPair.self, forKey: .anim)) ?? AnimPair()
        speed = min(max((try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? 1, 0.05), 15)
        mask = try? c.decodeIfPresent(SubjectMask.self, forKey: .mask)
        motionBlur = (try? c.decodeIfPresent(Double.self, forKey: .motionBlur)) ?? 0.5
        motionBlurOn = (try? c.decodeIfPresent(Bool.self, forKey: .motionBlurOn)) ?? false
        blurDirection = (try? c.decodeIfPresent(BlurDirection.self, forKey: .blurDirection)) ?? .both
        stabilization = try? c.decodeIfPresent(Stabilization.self, forKey: .stabilization)
        tracking = try? c.decodeIfPresent(Tracking.self, forKey: .tracking)
        fadeIn = (try? c.decodeIfPresent(Double.self, forKey: .fadeIn)) ?? 0
        fadeOut = (try? c.decodeIfPresent(Double.self, forKey: .fadeOut)) ?? 0
        fx = try? c.decodeIfPresent(ClipFX.self, forKey: .fx)
        moreFX = FXStack.decodeMore(c, forKey: .moreFX)
        if fx == nil, moreFX != nil { fxs = moreFX ?? [] }
        extra = try c.decode(Extra.self, forKey: .extra)
        Effects.settle(&effects, &keyframes)
    }

    /// Like the built-in encoding, but `layerIDs` only when there are some (older files and Android stay as they were).
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        try c.encode(id, forKey: .id)
        try c.encode(clipIDs, forKey: .clipIDs)
        if !layerIDs.isEmpty { try c.encode(layerIDs, forKey: .layerIDs) }
        try c.encode(open, forKey: .open)
        try c.encode(transform, forKey: .transform)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(effects, forKey: .effects)
        try c.encode(keyframes, forKey: .keyframes)
        try c.encodeIfPresent(crop, forKey: .crop)
        try c.encodeIfPresent(autoZoom, forKey: .autoZoom)
        try c.encode(volume, forKey: .volume)
        try c.encodeIfPresent(filter, forKey: .filter)
        try c.encode(anim, forKey: .anim)
        try c.encode(speed, forKey: .speed)
        try c.encodeIfPresent(mask, forKey: .mask)
        try c.encode(motionBlur, forKey: .motionBlur)
        try c.encode(motionBlurOn, forKey: .motionBlurOn)
        try c.encode(blurDirection, forKey: .blurDirection)
        try c.encodeIfPresent(stabilization, forKey: .stabilization)
        try c.encodeIfPresent(tracking, forKey: .tracking)
        try c.encode(fadeIn, forKey: .fadeIn)
        try c.encode(fadeOut, forKey: .fadeOut)
        try c.encodeIfPresent(key, forKey: .key)
        try c.encodeIfPresent(spinTrigger, forKey: .spinTrigger)
        // only when there are some: a Stack without effects is saved exactly as before
        try c.encodeIfPresent(fx, forKey: .fx)
        if let m = moreFX, !m.isEmpty { try c.encode(m, forKey: .moreFX) }
    }

    /// Changes the look at Stack time `local`: the fixed look, the keyframe there, or a new keyframe.
    static func applyLook(_ s: inout ClipStack, at local: Double, _ change: (inout Look) -> Void) {
        if s.keyframes.isEmpty {
            var l = s.look
            change(&l)
            s.look = l
            return
        }
        if let k = s.keyframes.firstIndex(where: { abs($0.t - local) < 0.025 }) {
            change(&s.keyframes[k].look)
        } else {
            var l = s.look(at: local)
            change(&l)
            var kf = Keyframe(t: local, look: l)
            // a keyframe added for the look keeps the crop showing there (no jump when crops have keys)
            if s.keyframes.contains(where: { $0.crop != nil }) { kf.crop = s.crop(at: local) }
            s.keyframes.append(kf)
            s.keyframes.sort { $0.t < $1.t }
        }
    }

    /// Everything that runs on Stack time moved by `dt` seconds (a head trim keeps it on the same moments).
    mutating func shiftTime(_ dt: Double) {
        guard abs(dt) > 1e-9 else { return }
        for k in keyframes.indices { keyframes[k].t += dt }
        if var st = stabilization {
            st.path = st.path.map { var p = $0; p.t += dt; return p }
            stabilization = st
        }
        if var tr = tracking {
            tr.samples = tr.samples.map { var p = $0; p.t += dt; return p }
            tr.anchor = tr.anchor.map { $0 + dt }
            tr.retain = tr.retain.map { $0 + dt }
            if let cuts = tr.hold?.cuts { tr.hold?.cuts = cuts.map { $0 + dt } }
            tracking = tr
        }
    }

    /// `dt` seconds put in at Stack time `local` (a freeze frame): what comes after moves on with its footage.
    mutating func insertTime(at local: Double, _ dt: Double) {
        guard dt > 1e-6 else { return }
        for k in keyframes.indices where keyframes[k].t > local + 1e-4 { keyframes[k].t += dt }
    }

    /// Everything on Stack time stretched by `k` (its speed changed: the same moments of the footage).
    mutating func scaleTime(_ k: Double) {
        guard abs(k - 1) > 1e-9 else { return }
        for i in keyframes.indices { keyframes[i].t *= k }
        if var st = stabilization {
            st.path = st.path.map { var p = $0; p.t *= k; return p }
            stabilization = st
        }
        if var tr = tracking {
            tr.samples = tr.samples.map { var p = $0; p.t *= k; return p }
            tr.anchor = tr.anchor.map { $0 * k }
            tr.retain = tr.retain.map { $0 * k }
            if let cuts = tr.hold?.cuts { tr.hold?.cuts = cuts.map { $0 * k } }
            tracking = tr
        }
    }

    /// The Stack cut at Stack time `local` (its clips split there): each half keeps its part of the layer
    /// (keyframes shared out with one at the cut so nothing jumps, AutoZoom carrying on, the way in on the first
    /// and the way out on the second, the sound fades at the outer ends).
    func halves(at local: Double, length: Double, firstIDs: [UUID], secondIDs: [UUID]) -> (ClipStack, ClipStack) {
        var a = self, b = self
        b.id = UUID()
        a.clipIDs = firstIDs
        b.clipIDs = secondIDs
        if !keyframes.isEmpty {
            var cut = Keyframe(t: local, look: look(at: local))
            if keyframes.contains(where: { $0.crop != nil }) { cut.crop = crop(at: local) }
            a.keyframes = keyframes.filter { $0.t < local - 0.001 } + [cut]
            // (still on this Stack's time: shiftTime below moves the second half's to its own start)
            cut.id = UUID()
            b.keyframes = [cut] + keyframes.filter { $0.t > local + 0.001 }
        }
        if let z = autoZoom, length > 0.01 {
            let f = min(max(local / length, 0), 1)
            let (za, zb) = z.halves(at: f)
            a.autoZoom = za
            b.autoZoom = zb
        }
        a.anim.outAnim = .none
        b.anim.inAnim = .none
        a.fadeOut = 0
        b.fadeIn = 0
        b.shiftTime(-local)
        return (a, b)
    }
}

extension Project {
    /// The Stack holding a clip, if any.
    func stack(of clipID: UUID) -> ClipStack? { stacks.first { $0.clipIDs.contains(clipID) } }

    /// Indices of a Stack's clips on the timeline (first...last), nil when its clips are gone.
    func stackRange(_ s: ClipStack) -> ClosedRange<Int>? {
        let ix = s.clipIDs.compactMap { id in clips.firstIndex { $0.id == id } }
        guard let a = ix.min(), let b = ix.max() else { return nil }
        return a...b
    }

    /// Where a Stack sits on the timeline. A Stack of layers only (iOS 1.5 24): from its first layer's start to its
    /// last layer's end.
    func stackTime(_ s: ClipStack) -> (start: Double, end: Double)? {
        if s.isLayersOnly {
            let mine = overlays.filter { s.layerIDs.contains($0.id) }
            guard let a = mine.map(\.start).min(), let b = mine.map(\.end).max() else { return nil }
            return (a, b)
        }
        guard let r = stackRange(s) else { return nil }
        let starts = clipStarts
        return (starts[r.lowerBound], starts[r.upperBound] + clips[r.upperBound].duration)
    }

    /// Stacks hold neighbours only, no clip is in two Stacks, and empty Stacks go. Anything that lands between a
    /// Stack's clips (a split, a freeze frame, a clip dropped in) becomes part of it.
    mutating func cleanStacks() {
        defer { syncStackSpeeds() }
        guard !stacks.isEmpty else { return }
        var index: [UUID: Int] = [:]
        for (k, c) in clips.enumerated() { index[c.id] = k }
        var taken = Set<Int>()
        let layerIDs = Set(overlays.map(\.id))
        stacks = stacks.compactMap { s in
            // a Stack of layers only (iOS 1.5 24): stays while it has a layer
            if s.isLayersOnly {
                var n = s
                n.layerIDs = s.layerIDs.filter { layerIDs.contains($0) }
                return n.layerIDs.isEmpty ? nil : n
            }
            let ix = s.clipIDs.compactMap { index[$0] }
            guard let a = ix.min(), let b = ix.max() else { return nil }
            let run = (a...b).filter { !taken.contains($0) }
            guard !run.isEmpty else { return nil }
            taken.formUnion(run)
            var n = s
            n.clipIDs = run.map { clips[$0].id }
            return n
        }
        pruneStackLayers()
    }

    /// Puts `st` in (iOS 1.5 24, Krystof 2026-12-15: "Když mám klipy ve stacku a přidám jeden z klipů z něj do
    /// jiného stacku, co se stane?"). Its clips move over from any Stack that held them: no clip in two Stacks.
    /// What stays of an old Stack keeps its settings; when the moved clips came out of its middle, it splits in two
    /// like Split (each half keeps the same look, keyframes on their own times); a Stack left with no clips goes.
    /// The layers follow their clips (a layer no longer over its old Stack leaves it).
    mutating func putStack(_ st: ClipStack) {
        let members = Set(st.clipIDs)
        let layers = Set(st.layerIDs)
        var index: [UUID: Int] = [:]
        for (k, c) in clips.enumerated() { index[c.id] = k }
        let starts = clipStarts
        var out: [ClipStack] = []
        var touched = Set<UUID>()
        for var s in stacks where s.id != st.id {
            let hadLayers = s.layerIDs.count
            s.layerIDs.removeAll { layers.contains($0) }
            if s.layerIDs.count != hadLayers { touched.insert(s.id) }
            guard s.clipIDs.contains(where: { members.contains($0) }) else { out.append(s); continue }
            touched.insert(s.id)
            // what stays, in runs of neighbours
            let rest = s.clipIDs.filter { !members.contains($0) }.compactMap { id in index[id].map { (id, $0) } }
                .sorted { $0.1 < $1.1 }
            var runs: [[UUID]] = []
            var last: Int?
            for (id, k) in rest {
                if let l = last, k == l + 1 { runs[runs.count - 1].append(id) } else { runs.append([id]) }
                last = k
            }
            guard let first = runs.first else { continue }   // nothing left: the old Stack goes
            if runs.count == 1 {
                s.clipIDs = first
                out.append(s)
                continue
            }
            // the moved clips were in its middle: two Stacks, cut where the second part starts
            guard let t = stackTime(s), let k0 = index[runs[1][0]] else { s.clipIDs = first; out.append(s); continue }
            let local = starts[k0] - t.start
            var (a, b) = s.halves(at: local, length: t.end - t.start, firstIDs: first, secondIDs: runs[1])
            b.layerIDs = []
            a.layerIDs = s.layerIDs
            touched.insert(b.id)
            out.append(a)
            out.append(b)
        }
        // an old Stack left holding one thing and no look of its own dissolves (Krystof 2026-12-16);
        // one with a look stays, so nothing it did to the picture is lost
        out.removeAll { s in
            touched.contains(s.id) && s.clipIDs.count + s.layerIDs.count <= 1 && !s.hasLayer
        }
        out.append(st)
        stacks = out
        // (layers let go only at the end of the edit, when they have followed their footage)
        settleStacks()
    }

    /// Which clips are in which Stack, and so how fast they play, before anything follows the footage: a clip put into
    /// a fast Stack plays fast, and everything after it sits elsewhere. `cleanStacks` does the same once more at the
    /// end of the edit, when the layers have their new places.
    mutating func settleStacks() {
        guard !stacks.isEmpty else { return }
        var n = self
        n.cleanStacks()
        let now = Dictionary(n.stacks.map { ($0.id, $0.clipIDs) }, uniquingKeysWith: { a, _ in a })
        stacks.removeAll { !$0.isLayersOnly && now[$0.id] == nil }
        for k in stacks.indices where !stacks[k].isLayersOnly { stacks[k].clipIDs = now[stacks[k].id] ?? [] }
        syncStackSpeeds()
    }

    /// Where the start of a Stack was on the Stack's time before its clips changed (`old` is the project before):
    /// what runs on its time moves by this much to stay on the same moments of the footage.
    func stackStartMoved(_ id: UUID, from old: Project) -> Double {
        guard let a = old.stacks.first(where: { $0.id == id }), let b = stacks.first(where: { $0.id == id }),
              let ta = old.stackTime(a), let tb = stackTime(b) else { return 0 }
        // measured on a clip that was in it and still is: the speed of the Stack changes where the others sit
        guard let c = a.clipIDs.first(where: { b.clipIDs.contains($0) }), let i = old.clips.firstIndex(where: { $0.id == c }),
              let j = clips.firstIndex(where: { $0.id == c }) else { return ta.start - tb.start }
        return (clipStarts[j] - tb.start) - (old.clipStarts[i] - ta.start)
    }

    /// One frame: a layer joins a Stack only when it overlaps the Stack's clips at least this long.
    static let stackJoinOverlap = 1.0 / 30

    /// The layer overlaps the Stack's clips by at least a frame.
    func layerFits(_ o: Overlay, in s: ClipStack) -> Bool {
        guard let t = stackTime(s) else { return false }
        return min(o.end, t.end) - max(o.start, t.start) >= Self.stackJoinOverlap - 1e-6
    }

    /// Clips and layers there are to put together: Stack is offered from two, whatever they are (Krystof 2026-12-24:
    /// "mělo by stačit 2 jakékoliv media"). Sounds don't go into a Stack.
    var stackableCount: Int { footage.count + overlays.count }

    /// The new Stack the picked clips and layers make, nil when they can't: the clips and every clip between them, or
    /// two layers or more on their own. A picked layer that sits elsewhere than over the picked clips takes the clips
    /// between in as well (`reached`), so any two things make a Stack; `dropped`: layers over no clip at all.
    func stackOf(_ ids: Set<UUID>) -> (stack: ClipStack, reached: Bool, dropped: Int)? {
        let picked = overlays.filter { ids.contains($0.id) }
        let idx = clips.indices.filter { ids.contains(clips[$0].id) && !clips[$0].isGap }
        guard var a = idx.min(), var b = idx.max() else {
            guard picked.count >= 2 else { return nil }
            var st = ClipStack(clipIDs: [])
            st.layerIDs = picked.map(\.id)
            return (st, false, 0)
        }
        let starts = clipStarts
        let a0 = a, b0 = b
        var fits: [UUID] = []
        for o in picked {
            func under(_ i: Int) -> Bool {
                min(o.end, starts[i] + clips[i].duration) - max(o.start, starts[i]) >= Self.stackJoinOverlap - 1e-6
            }
            let span = min(o.end, starts[b0] + clips[b0].duration) - max(o.start, starts[a0])
            if span >= Self.stackJoinOverlap - 1e-6 { fits.append(o.id); continue }
            // the nearest clip it does sit over
            if let i = clips.indices.filter(under).min(by: { max(a0 - $0, $0 - b0) < max(a0 - $1, $1 - b0) }) {
                a = min(a, i)
                b = max(b, i)
                fits.append(o.id)
            }
        }
        // one clip makes a Stack only with a layer
        guard b > a || !fits.isEmpty else { return nil }
        var st = ClipStack(clipIDs: clips[a...b].map(\.id))
        st.layerIDs = fits
        return (st, a < a0 || b > b0, picked.count - fits.count)
    }

    /// The Stack a text, picture, video or adjustment layer belongs to, if any.
    func stack(ofLayer id: UUID) -> ClipStack? { stacks.first { $0.layerIDs.contains(id) } }

    /// Layers stay in a Stack only while they exist, overlap its clips by a frame and aren't in another Stack.
    mutating func pruneStackLayers() {
        guard stacks.contains(where: { !$0.layerIDs.isEmpty }) else { return }
        var byID: [UUID: Overlay] = [:]
        for o in overlays { byID[o.id] = o }
        var taken = Set<UUID>()
        // (a Stack of layers only is made of them: they always fit; taken by it, they leave other Stacks)
        for k in stacks.indices where stacks[k].isLayersOnly { taken.formUnion(stacks[k].layerIDs) }
        for k in stacks.indices where !stacks[k].layerIDs.isEmpty && !stacks[k].isLayersOnly {
            let s = stacks[k]
            let kept = s.layerIDs.filter { id in
                guard !taken.contains(id), let o = byID[id], layerFits(o, in: s) else { return false }
                taken.insert(id)
                return true
            }
            if kept != s.layerIDs { stacks[k].layerIDs = kept }
        }
    }

    /// The layers of a Stack keep their place against it when the Stack only moved (dragged elsewhere, or the
    /// clips before it got longer or shorter): call after the usual footage remap, with the project before the edit.
    /// When the Stack itself got longer or shorter they follow their footage like any layer.
    mutating func followStacks(from old: Project) {
        guard stacks.contains(where: { !$0.layerIDs.isEmpty }) else { return }
        var oldStart: [UUID: Double] = [:]
        for o in old.overlays { oldStart[o.id] = o.start }
        for s in stacks where !s.layerIDs.isEmpty && !s.isLayersOnly {
            // (other clips in it that happen to be as long: it didn't move, its layers follow the footage)
            guard let before = old.stacks.first(where: { $0.id == s.id }), before.clipIDs == s.clipIDs, let a = old.stackTime(before),
                  let b = stackTime(s), abs((a.end - a.start) - (b.end - b.start)) < 1e-3 else { continue }
            let dt = b.start - a.start
            for id in s.layerIDs {
                guard let was = oldStart[id], let k = overlays.firstIndex(where: { $0.id == id }) else { continue }
                overlays[k].start = max(0, was + dt)
            }
        }
    }

    /// A trim (or roll) that made a Stack longer or shorter: its layers stay on the frames they sit over, like the
    /// parts of a compound clip. A layer over footage that was trimmed away is cut with it (a video layer starts
    /// later in its file, keyframes stay where they were on the picture), one that sat only over cut footage goes.
    /// Krystof (inbox 2026-11-29): the texts moved with the trimmed edge instead of staying on their frames.
    /// `old` is the project before the trim; returns how many layers went.
    @discardableResult
    mutating func pinStackLayers(from old: Project) -> Int {
        guard stacks.contains(where: { !$0.layerIDs.isEmpty }) else { return 0 }
        var was: [UUID: Overlay] = [:]
        for o in old.overlays { was[o.id] = o }
        var gone = Set<UUID>()
        for s in stacks where !s.layerIDs.isEmpty && !s.isLayersOnly {
            guard let before = old.stacks.first(where: { $0.id == s.id }), let a = old.stackTime(before),
                  let b = stackTime(s), abs((a.end - a.start) - (b.end - b.start)) >= 1e-3 else { continue }
            for id in s.layerIDs {
                guard let o = was[id], let k = overlays.firstIndex(where: { $0.id == id }) else { continue }
                // the part of the layer whose footage is still there (a trim cuts one stretch off an edge)
                let n = min(2400, max(2, Int((o.duration * 60).rounded(.up))))
                var first: (off: Double, at: Double)?
                var last: Double?
                for j in 0...n {
                    let off = o.duration * Double(j) / Double(n)
                    let t = min(max(o.start + off, o.start + 0.001), o.end - 0.001)
                    guard let loc = old.locate(t),
                          let m = timeline(id: loc.id, media: loc.media, src: loc.src, oldIndex: loc.index) else { continue }
                    if first == nil { first = (off, m.time - (t - o.start - off)) }
                    last = off
                }
                guard let f = first, let l = last, var m = o.trimmed(head: f.off, tail: o.duration - l) else {
                    gone.insert(id)
                    continue
                }
                m.start = max(0, f.at)
                overlays[k] = m
            }
        }
        if !gone.isEmpty { overlays.removeAll { gone.contains($0.id) } }
        return gone.count
    }

    /// A new clip made from one in a Stack (split, duplicate, freeze frame) belongs to the same Stack.
    mutating func joinStack(_ new: UUID, with old: UUID) {
        guard let k = stacks.firstIndex(where: { $0.clipIDs.contains(old) }), !stacks[k].clipIDs.contains(new) else { return }
        stacks[k].clipIDs.append(new)
        syncStackSpeeds()
    }

    /// A clip moved by hand: it leaves its Stack unless it still sits next to the Stack's other clips.
    mutating func leaveStackIfMovedAway(_ id: UUID) {
        guard let k = stacks.firstIndex(where: { $0.clipIDs.contains(id) }), let at = clips.firstIndex(where: { $0.id == id }) else { return }
        let others = stacks[k].clipIDs.filter { $0 != id }.compactMap { o in clips.firstIndex { $0.id == o } }
        guard let a = others.min(), let b = others.max() else { return }
        if at < a - 1 || at > b + 1 { stacks[k].clipIDs.removeAll { $0 == id } }
        syncStackSpeeds()
    }

    /// Each clip carries its Stack's speed (on top of its own, so its length on the timeline includes it) and its
    /// Stack's motion blur (the footage smears at least that much).
    mutating func syncStackSpeeds() {
        var outer: [UUID: Double] = [:], blur: [UUID: Double] = [:]
        for s in stacks {
            if abs(s.speed - 1) > 1e-6 { for id in s.clipIDs { outer[id] = s.speed } }
            if s.blurAmount > 0.001 { for id in s.clipIDs { blur[id] = s.blurAmount } }
        }
        for i in clips.indices {
            let v = outer[clips[i].id] ?? 1
            if clips[i].outerSpeed != v { clips[i].outerSpeed = v }
            let b = blur[clips[i].id] ?? 0
            if clips[i].stackBlur != b { clips[i].stackBlur = b }
        }
    }

    /// Where Stack time `local` of a Stack is on the timeline, and back.
    func stackLocal(_ s: ClipStack, at t: Double) -> Double? {
        stackTime(s).map { t - $0.start }
    }
}
