import Foundation

// Stacks as the timeline works with them: several clips and layers held together that act as one thing. The model and how
// it plays are the iPhone's (Bombocut/Model/Stack.swift), here is what the hand and a model do with a whole one: move,
// trim, cut, copy, take apart. Plain arithmetic, no window (see StacksTests).
//
// A Stack is named by its own id among the selected things. `inside` turns it into what it holds, `folded` the other way
// round, so everything that knows only clips and layers works on a whole Stack too.

extension Project {
    /// The Stack a clip or a layer belongs to.
    func stack(with id: UUID) -> ClipStack? { stacks.isEmpty ? nil : stacks.first { $0.clipIDs.contains(id) || $0.layerIDs.contains(id) } }
    func stack(named id: UUID) -> ClipStack? { stacks.isEmpty ? nil : stacks.first { $0.id == id } }

    /// Clips and layers of a Stack, without the empty places between them.
    func members(_ s: ClipStack) -> Set<UUID> {
        let own = Set(s.clipIDs), layers = Set(s.layerIDs)
        return Set(clips.filter { own.contains($0.id) && !$0.isGap }.map(\.id) + overlays.filter { layers.contains($0.id) }.map(\.id))
    }
    /// Stacks named by their id replaced with what they hold.
    func inside(_ ids: Set<UUID>) -> Set<UUID> {
        guard !stacks.isEmpty else { return ids }
        var out = ids
        for s in stacks where ids.contains(s.id) { out.remove(s.id); out.formUnion(members(s)) }
        return out
    }
    /// What belongs to a closed Stack stands for the whole of it. `open`: Stacks whose clips are edited one by one.
    func folded(_ ids: Set<UUID>, open: Set<UUID> = []) -> Set<UUID> {
        guard !stacks.isEmpty, !ids.isEmpty else { return ids }
        var out = ids
        for s in stacks {
            if open.contains(s.id) { out.remove(s.id); continue }
            let mine = members(s)
            if !mine.isDisjoint(with: ids) { out.subtract(mine); out.insert(s.id) }
        }
        return out
    }
    /// Stacks with everything they hold among these.
    func wholeStacks(_ ids: Set<UUID>) -> [ClipStack] {
        stacks.filter { s in let m = members(s); return !m.isEmpty && m.isSubset(of: ids) }
    }

    func stackLength(_ id: UUID) -> Double? { stack(named: id).flatMap(stackTime).map { $0.end - $0.start } }

    /// The hand's cut: what `who` names at `t`, nothing named there: everything on every track. A closed Stack is one thing
    /// and becomes two.
    mutating func cut(_ who: Set<UUID>, at t: Double, open: Set<UUID> = []) throws {
        func under(_ s: ClipStack) -> Bool { stackTime(s).map { t > $0.start + 0.05 && t < $0.end - 0.05 } ?? false }
        let named = stacks.filter { who.contains($0.id) && under($0) }.map(\.id), rest = who.subtracting(stacks.map(\.id))
        let there = Set(picture.all.filter { t > $0.start + 0.05 && t < $0.end - 0.05 }.map(\.id) + audio.filter { t > $0.start + 0.05 && t < $0.end - 0.05 }.map(\.id))
        if !named.isEmpty || !rest.isDisjoint(with: there) {
            if !rest.isDisjoint(with: there) { try split(rest, at: t) }
            for id in named { try splitStack(id, at: t) }
            return
        }
        let shut = locked, all = stacks.filter { !open.contains($0.id) && !shut.contains($0.id) && under($0) }.map(\.id)
        do { try split([], at: t) } catch { if all.isEmpty { throw error } }
        for id in all { try splitStack(id, at: t) }
    }

    // MARK: Together and apart

    // (the iPhone's `Project.stackOf` from 1.6, under another name until the shared code here has it too)
    /// The new Stack the picked clips and layers make, nil when they can't: the clips and every clip between them, or
    /// two layers or more on their own. A picked layer that sits elsewhere than over the picked clips takes the clips
    /// between in as well (`reached`), so any two things make a Stack; `dropped`: layers over no clip at all.
    func gathered(_ ids: Set<UUID>) -> (stack: ClipStack, reached: Bool, dropped: Int)? {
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

    /// Anything picked becomes a Stack: clips with all that is between them, layers over them, or layers alone. With one
    /// Stack among them the others come into it and its look stays. `reached`: clips between came along, `dropped`: layers
    /// that lie over none of the clips.
    @discardableResult
    mutating func stackUp(_ ids: Set<UUID>, id: UUID) throws -> (id: UUID, reached: Bool, dropped: Int) {
        guard !isRigged else { throw EditError(L("The cameras of a podcast hold together already.", "Kamery podcastu už drží pohromadě samy.")) }
        // (one of its clips stands for the whole Stack also while it is open)
        let ids = folded(ids), some = inside(ids), old = stacks.filter { ids.contains($0.id) }
        if old.count == 1, some == members(old[0]) { throw EditError(L("Select something to add to the Stack too.", "Vyber k tomu i to, co má do skupiny přijít.")) }
        guard let new = gathered(some) else {
            throw EditError(some.count < 2 ? L("Select at least two things: clips, texts or pictures.", "Vyber aspoň dvě věci: klipy, texty nebo obrázky.") : L("The text or picture has to lie over the clip.", "Text nebo obrázek musí ležet nad klipem."))
        }
        var st = new.stack
        if old.count == 1 {
            let (clips, layers) = (st.clipIDs, st.layerIDs)
            st = old[0]
            (st.clipIDs, st.layerIDs) = (clips, layers)
        } else { st.id = id }
        let id = st.id
        // a clip that comes into a fast Stack gets shorter: what lies behind goes along
        var after = self
        after.putStack(st)
        let long = Dictionary(after.clips.map { ($0.id, $0.duration) }, uniquingKeysWith: { a, _ in a }), starts = clipStarts
        let places = clips.indices.filter { abs((long[clips[$0].id] ?? clips[$0].duration) - clips[$0].duration) > 1e-6 }.map { k in k + 1 < clips.count ? starts[k + 1] : starts[k] + clips[k].duration }
        if places.isEmpty { putStack(st) } else { rippling(at: places) { $0.putStack(st) } }
        return (id, new.reached, new.dropped)
    }

    /// Apart again: the clips and layers stay where they are, what the Stack did to all of them goes.
    mutating func unstack(_ id: UUID, close: Bool = false) throws {
        guard let s = stack(named: id) else { throw EditError(L("The Stack isn't there any more.", "Skupina už tu není.")) }
        // (at their own speed the clips are as long as they were)
        if abs(s.speed - 1) > 1e-6 { setStackSpeed(id, 1, close: close) }
        stacks.removeAll { $0.id == id }
        syncStackSpeeds()
    }

    /// Why this clip or layer can't leave its Stack. nil: it can.
    func whyStays(_ id: UUID) -> String? {
        guard let s = stack(with: id) else { return L("It is in no Stack.", "V žádné skupině není.") }
        let mine = clips.filter { s.clipIDs.contains($0.id) && !$0.isGap }.map(\.id)
        if members(s).count < 2 { return L("It is the only thing in the Stack.", "Nic jiného ve skupině není.") }
        if let k = mine.firstIndex(of: id), k > 0, k < mine.count - 1 { return L("Only the first or the last clip can leave the Stack.", "Ze skupiny jde vyndat jen první nebo poslední klip.") }
        return nil
    }
    /// A clip at an end of its Stack or a layer stands by itself again, where it is.
    mutating func leaveStack(_ id: UUID) throws {
        if let why = whyStays(id) { throw EditError(why) }
        guard let k = stacks.firstIndex(where: { $0.clipIDs.contains(id) || $0.layerIDs.contains(id) }) else { return }
        let was = clips.first { $0.id == id }?.duration
        stacks[k].clipIDs.removeAll { $0 == id }
        stacks[k].layerIDs.removeAll { $0 == id }
        // (of the clips only layers are left: they would be a Stack of layers, and the empty places in it aren't clips)
        if !clips.contains(where: { stacks[k].clipIDs.contains($0.id) && !$0.isGap }) { stacks[k].clipIDs = [] }
        // out of a fast Stack it keeps the speed it was seen with
        if let i = clips.firstIndex(where: { $0.id == id }), was != nil {
            guard case .clip(let c, _) = Piece.clip(clips[i], at: 0).alone else { return }
            clips[i] = c
        }
        syncStackSpeeds()
    }

    // MARK: One thing in the hand

    /// How long a Stack can be, pulled by one edge: shorter through its clips, longer as far as the footage of the clip at
    /// that end goes.
    func stackLengths(_ id: UUID, leading: Bool) -> ClosedRange<Double> {
        guard let s = stack(named: id), let t = stackTime(s) else { return 0.1...0.1 }
        let long = t.end - t.start, own = Set(s.clipIDs), mine = placedClips.filter { own.contains($0.clip.id) }
        guard let e = leading ? mine.first : mine.last else {
            let over = overlays.filter { s.layerIDs.contains($0.id) && abs((leading ? $0.start : $0.end) - (leading ? t.start : t.end)) < Self.gapMin }
            let more = over.map { Piece.layer($0).lengths(leading: leading, canvas.aspect).upperBound - $0.duration }.max() ?? 0
            return 0.1...(long + max(0, more))
        }
        return 0.1...(long + max(0, e.clip.trimLengthRange(leading: leading).upperBound - e.clip.duration))
    }

    /// An edge of a whole Stack. Its layers are cut with the footage under them, what runs on its time stays on the same
    /// moments (see `keepStackTime`).
    mutating func pullStack(_ id: UUID, leading: Bool, toLength length: Double, close: Bool) {
        guard let s = stack(named: id), let t = stackTime(s) else { return }
        let was = self, now = t.end - t.start, d = stackLengths(id, leading: leading).clamp(length) - now
        guard abs(d) > 1e-6 else { return }
        let own = Set(s.clipIDs), mine = placedClips.filter { own.contains($0.clip.id) }
        guard let first = mine.first, let last = mine.last else { return pullLayers(s, t, leading: leading, by: d) }
        if d > 0 {
            let e = leading ? first : last
            pullClip(e.clip.id, leading: leading, toLength: e.clip.duration + d, close: close)
        } else {
            let edge = leading ? t.start - d : t.end + d
            let gone = mine.filter { leading ? $0.end <= edge + Self.gapMin : $0.start >= edge - Self.gapMin }
            if let x = mine.first(where: { $0.start < edge - Self.gapMin && $0.end > edge + Self.gapMin }) {
                pullClip(x.clip.id, leading: leading, toLength: leading ? x.end - edge : edge - x.start, close: close)
            }
            if !gone.isEmpty { takeOut(Set(gone.map(\.clip.id)), close: close) }
        }
        pinLayers(since: was)
    }
    /// The same with layers alone.
    private mutating func pullLayers(_ s: ClipStack, _ t: (start: Double, end: Double), leading: Bool, by d: Double) {
        let A = canvas.aspect, own = Set(s.layerIDs), a = leading ? t.start - d : t.start, b = leading ? t.end : t.end + d
        overlays = overlays.compactMap { o in
            guard own.contains(o.id) else { return o }
            if d < 0 {
                guard case .layer(let n)? = Piece.layer(o).part(from: a - o.start, to: b - o.start, A) else { return nil }
                return n
            }
            guard abs((leading ? o.start : o.end) - (leading ? t.start : t.end)) < Self.gapMin else { return o }
            return Piece.layer(o).sized(o.duration + d, leading: leading, A).layer(A)
        }
    }

    /// Layers of a Stack that got longer or shorter by a trim stay on the frames they lie over. The part of a layer over
    /// footage that was trimmed away goes with it.
    mutating func pinLayers(since was: Project) {
        guard stacks.contains(where: { !$0.layerIDs.isEmpty && !$0.isLayersOnly }) else { return }
        let old = Dictionary(was.overlays.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), A = canvas.aspect
        let new = Dictionary(placedClips.map { ($0.clip.id, $0) }, uniquingKeysWith: { a, _ in a })
        var gone = Set<UUID>()
        for s in stacks where !s.layerIDs.isEmpty && !s.isLayersOnly {
            guard let before = was.stack(named: s.id), let a = was.stackTime(before), let b = stackTime(s), abs((a.end - a.start) - (b.end - b.start)) > 1e-6 else { continue }
            let own = Set(before.clipIDs), under = was.placedClips.filter { own.contains($0.clip.id) }
            for id in s.layerIDs {
                guard let o = old[id], let k = overlays.firstIndex(where: { $0.id == id }) else { continue }
                var over = false, first: (was: Double, now: Double)?, last = o.start
                for x in under where x.start < o.end - Self.gapMin && x.end > o.start + Self.gapMin {
                    over = true
                    guard let y = new[x.clip.id] else { continue }
                    // what of its footage is still there, as it lay under the layer
                    let from = max(x.clip.inPoint, y.clip.inPoint), to = min(x.clip.outPoint, y.clip.outPoint), rt = x.clip.retime
                    guard to > from else { continue }
                    let start = max(o.start, x.start + rt.local(atSource: from)), end = min(o.end, x.start + rt.local(atSource: to))
                    guard end > start + Self.gapMin else { continue }
                    if first == nil { first = (start, y.start + y.clip.retime.local(atSource: rt.source(atLocal: start - x.start))) }
                    last = end
                }
                guard over else { continue }
                // (what sticks out of the Stack stays, unless the footage next to it went)
                if o.end > a.end, last > a.end - Self.gapMin { last = o.end }
                guard var f = first else { gone.insert(id); continue }
                if o.start < a.start, f.was < a.start + Self.gapMin { f = (o.start, f.now - (f.was - o.start)) }
                guard case .layer(var n)? = Piece.layer(o).part(from: f.was - o.start, to: last - o.start, A) else { gone.insert(id); continue }
                n.start = max(0, f.now)
                (n.track, n.lane) = (overlays[k].track, overlays[k].lane)
                overlays[k] = n
            }
        }
        overlays.removeAll { gone.contains($0.id) }
    }

    /// A Stack cut in two at `t` with everything that plays there. Both halves look as the whole did.
    @discardableResult
    mutating func splitStack(_ id: UUID, at t: Double) throws -> UUID {
        guard let s = stack(named: id), let span = stackTime(s) else { throw EditError(L("The Stack isn't there any more.", "Skupina už tu není.")) }
        let why = EditError(L("Put the playhead inside the Stack.", "Posuň playhead dovnitř skupiny."))
        guard t > span.start + 0.05, t < span.end - 0.05 else { throw why }
        let mine = members(s), had = Set(overlays.map(\.id))
        let under = Set(picture.all.filter { mine.contains($0.id) && t > $0.start + 0.05 && t < $0.end - 0.05 }.map(\.id))
        if !under.isEmpty { try split(under, at: t) }
        guard let k = stacks.firstIndex(where: { $0.id == id }) else { throw why }
        let now = stacks[k], starts = clipStarts, run = stackRange(now).map(Array.init) ?? []
        let first = run.filter { starts[$0] + clips[$0].duration / 2 < t }.map { clips[$0].id }, second = run.filter { starts[$0] + clips[$0].duration / 2 >= t }.map { clips[$0].id }
        guard run.isEmpty || !first.isEmpty && !second.isEmpty else { throw why }
        // (second halves of the layers that were just cut)
        let layers = overlays.filter { now.layerIDs.contains($0.id) || !had.contains($0.id) }
        var (a, b) = now.halves(at: t - span.start, length: span.end - span.start, firstIDs: first, secondIDs: second)
        b.id = .made(from: id.uuidString, "split", String(t))
        a.layerIDs = layers.filter { $0.start + $0.duration / 2 < t }.map(\.id)
        b.layerIDs = layers.filter { $0.start + $0.duration / 2 >= t }.map(\.id)
        guard !run.isEmpty || !a.layerIDs.isEmpty && !b.layerIDs.isEmpty else { throw why }
        // (between the keyframes around the cut it goes on as it went)
        if let before = now.keyframes.last(where: { $0.t < t - span.start - 0.001 }), !b.keyframes.isEmpty { (b.keyframes[0].ease, b.keyframes[0].easeDir) = (before.ease, before.easeDir) }
        // (an edit runs twice and has to make the same both times)
        let known = Set(now.keyframes.map(\.id))
        for n in a.keyframes.indices where !known.contains(a.keyframes[n].id) { a.keyframes[n].id = .made(from: id.uuidString, "cut", String(t)) }
        for n in b.keyframes.indices { b.keyframes[n].id = .made(from: b.id.uuidString, "key", String(n)) }
        stacks[k] = a
        stacks.insert(b, at: k + 1)
        syncStackSpeeds()
        return b.id
    }

    /// The whole Stack plays faster or slower, on top of the speed of each clip. Slower: an empty place behind it is used
    /// first, then what comes after makes room. Faster: an empty place stays, or everything moves up (`close`). Its layers
    /// stay over the same moments; texts and pictures get longer or shorter with it.
    mutating func setStackSpeed(_ id: UUID, _ v: Double, close: Bool) {
        guard let k = stacks.firstIndex(where: { $0.id == id }), let r = stackRange(stacks[k]), let was = stackTime(stacks[k]) else { return }
        let v = min(max(v, 0.05), 15), old = stacks[k].speed, layerIDs = stacks[k].layerIDs, own = Set(layerIDs), last = r.upperBound
        guard abs(old - v) > 1e-6 else { return }
        let next = last + 1 < clips.count ? last + 1 : nil, empty = emptyBehind(last), t = next.map { min(clipStarts[$0], was.end) } ?? was.end
        // (they wait aside, so what moves up behind the Stack doesn't meet them)
        let lanes = overlayLanes, layers = overlays.filter { own.contains($0.id) }.sorted { lanes[$0.id] ?? 2 < lanes[$1.id] ?? 2 }
        overlays.removeAll { own.contains($0.id) }
        rippling(at: [t]) { q in
            q.stacks[k].speed = v
            q.stacks[k].scaleTime(old / v)
            q.syncStackSpeeds()
            guard let now = q.stackTime(q.stacks[k]), let next else { return }
            let d = (now.end - now.start) - (was.end - was.start)
            if q.clips[next].isGap {
                if d > 0 { q.use(min(d, empty), ofGap: next) } else if !close { q.clips[next].outPoint -= d }
            } else if d < -Self.gapMin, !close {
                var g = Clip.gap(-d)
                g.id = .made(from: "gap", id.uuidString, String(d))
                q.clips[next].cut = nil
                q.clips.insert(g, at: next)
            }
        }
        guard !layers.isEmpty, let k = stacks.firstIndex(where: { $0.id == id }) else { return }
        stacks[k].layerIDs = layerIDs
        guard let now = stackTime(stacks[k]) else { return }
        let f = old / v
        for o in layers {
            var m = o
            m.start = now.start + (o.start - was.start) * f
            if !o.kind.isVideo {
                m.duration = max(0.05, o.duration * f)
                for q in m.keys.indices { m.keys[q].t *= f }
            } else if o.end <= was.end + 0.02, m.end > now.end + Self.gapMin, let cut = m.trimmed(head: 0, tail: m.end - now.end) { m = cut }
            bring(m, lane: lanes[o.id] ?? 2)
        }
    }

    /// Everything in a Stack fills the frame, or is seen whole.
    mutating func fitStack(_ id: UUID, fill: Bool) {
        guard let s = stack(named: id) else { return }
        let own = Set(s.clipIDs), A = canvas.aspect
        for k in clips.indices where own.contains(clips[k].id) && !clips[k].isGap {
            let a = clips[k].aspect ?? A, whole = Clip.baseFraction(aspect: a, fill: false, canvasAspect: A), full = Clip.baseFraction(aspect: a, fill: true, canvasAspect: A)
            let t = ClipTransform(x: 0, y: 0, scale: fill ? full.width / max(whole.width, 1e-6) : 1, rotation: 0)
            (clips[k].fill, clips[k].transform) = (false, t)
            for n in clips[k].keyframes.indices { clips[k].keyframes[n].look.transform = t }
        }
    }

    // MARK: Copies

    /// The Stack once more for copies of what it holds.
    static func copy(_ s: ClipStack, _ name: (UUID) -> UUID) -> ClipStack {
        var n = s
        n.id = name(s.id)
        n.open = false
        n.clipIDs = s.clipIDs.map(name)
        n.layerIDs = s.layerIDs.map(name)
        for k in n.keyframes.indices { n.keyframes[k].id = .made(from: n.id.uuidString, "key", String(k)) }
        return n
    }
    /// After copies of all that is in these Stacks were put down: the copies are Stacks too.
    mutating func stackCopies(of some: [ClipStack], _ name: (UUID) -> UUID) {
        let there = Set(clips.map(\.id) + overlays.map(\.id))
        for s in some {
            let n = Self.copy(s, name)
            guard !there.isDisjoint(with: n.clipIDs + n.layerIDs), stack(named: n.id) == nil else { continue }
            stacks.append(n)
        }
        syncStackSpeeds()
    }

    /// The whole Stack once more right after itself, the rest makes room.
    mutating func doubleStack(_ id: UUID, _ name: (UUID) -> UUID) {
        guard let s = stack(named: id), let t = stackTime(s) else { return }
        let long = t.end - t.start, own = Set(s.clipIDs), layers = Set(s.layerIDs), was = picture
        let mine = placedClips.filter { own.contains($0.clip.id) }
        let over = was.lanes.sorted { $0.key < $1.key }.flatMap { l, some in some.compactMap { p -> (lane: Int, layer: Overlay)? in if case .layer(let o) = p, layers.contains(o.id) { (l, o) } else { nil } } }
        if !mine.isEmpty {
            var pic = room(at: t.end, long, on: [1], fill: true)
            for (n, x) in mine.enumerated() {
                guard case .clip(var c, _) = Piece.clip(x.clip, at: 0).copy(name(x.clip.id)) else { continue }
                if n == 0 { c.cut = nil }
                pic.lanes[1, default: []].append(.clip(c, at: x.start + long))
            }
            lay(pic)
        }
        for (l, o) in over {
            guard case .layer(var n) = Piece.layer(o).copy(name(o.id)) else { continue }
            n.start += long
            bring(n, lane: l)
        }
        stackCopies(of: [s], name)
    }

    // MARK: Staying together

    /// What runs on the time of a Stack (its keyframes, tracking, stabilization) stays on the same moments of the footage
    /// after its start moved against them: a clip came before the first one or went, or the first one was trimmed.
    mutating func keepStackTime(since was: Project) {
        guard !stacks.isEmpty, !was.stacks.isEmpty else { return }
        for k in stacks.indices where !stacks[k].keyframes.isEmpty || stacks[k].stabilization != nil || stacks[k].tracking != nil {
            guard let old = was.stack(named: stacks[k].id), !old.isLayersOnly, !stacks[k].isLayersOnly, let a = was.stackTime(old), let b = stackTime(stacks[k]) else { continue }
            let there = Set(stacks[k].clipIDs)
            guard let c = old.clipIDs.first(where: { id in there.contains(id) && was.clips.contains { $0.id == id && !$0.isGap } }), let i = was.index(c), let j = index(c) else { continue }
            let x = was.clips[i], y = clips[j]
            var moved = (clipStarts[j] - b.start) - (was.clipStarts[i] - a.start)
            // (just as long with other footage in it: that was a slip, it trims nothing)
            if abs(x.duration - y.duration) > 1e-6, abs(x.outerSpeed - y.outerSpeed) < 1e-9, abs(x.speed - y.speed) < 1e-9, x.speedCurve == nil, abs(y.inPoint - x.inPoint) > 1e-6 {
                moved -= y.inPoint > x.inPoint ? x.retime.local(atSource: y.inPoint) : -y.retime.local(atSource: x.inPoint)
            }
            if abs(moved) > 1e-6 { stacks[k].shiftTime(moved) }
        }
    }

    /// Who belongs to a Stack after the hand moved things around it. A clip carried away from the others leaves it and is as
    /// long as it was. What comes between the clips of an open Stack joins it; a closed one is a single thing, so it parts
    /// there and the newcomer stays by itself.
    mutating func keepStacks(since was: Project, moved: Set<UUID>, open: Set<UUID>?) {
        guard !stacks.isEmpty else { return }
        let before = Dictionary(was.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in stacks.map(\.id) {
            guard let k = stacks.firstIndex(where: { $0.id == id }), was.stack(named: id) != nil, !stacks[k].isLayersOnly else { continue }
            var own = Set(clips.filter { stacks[k].clipIDs.contains($0.id) && !$0.isGap }.map(\.id))
            // second halves of its clips that something was put over
            for c in clips where before[c.id] == nil && !c.isGap && !moved.contains(c.id) {
                if own.contains(where: { o in before[o].map { $0.mediaFile == c.mediaFile && c.inPoint >= $0.inPoint - 0.001 && c.outPoint <= $0.outPoint + 0.001 } ?? false }), stack(of: c.id) == nil, isPiece(c, of: stacks[k], was) { own.insert(c.id) }
            }
            stacks[k].clipIDs = clips.filter { own.contains($0.id) }.map(\.id)
            // carried away from the others
            let row = clips.filter { !$0.isGap }.map(\.id), stay = own.subtracting(moved)
            if !stay.isEmpty, stay.count < own.count {
                var at = row.indices.filter { stay.contains(row[$0]) }
                for n in row.indices.filter({ own.contains(row[$0]) && !stay.contains(row[$0]) }) where n > at.min()! && n < at.max()! { at.append(n) }
                var grew = true
                while grew {
                    grew = false
                    for n in [at.min()! - 1, at.max()! + 1] where row.indices.contains(n) && own.contains(row[n]) && !at.contains(n) { at.append(n); grew = true }
                }
                let kept = Set(at.map { row[$0] })
                for c in own.subtracting(kept) { if let i = index(c), case .clip(let n, _) = Piece.clip(clips[i], at: 0).alone { clips[i] = n } }
                own.formIntersection(kept)
                stacks[k].clipIDs.removeAll { !own.contains($0) }
            }
            guard let r = stackRange(stacks[k]), let open, !open.contains(id) else { continue }
            let strange = clips[r].filter { !$0.isGap && !own.contains($0.id) && stack(of: $0.id) == nil }.map(\.id)
            guard !strange.isEmpty else { continue }
            // (the Stack around a guest: it parts as it does for another Stack, then the guest is let go)
            let guest = ClipStack(clipIDs: strange)
            stacks[k].clipIDs = clips[r].map(\.id)
            putStack(guest)
            stacks.removeAll { $0.id == guest.id }
            nameParts(of: id, since: was)
            syncStackSpeeds()
            Self.aside.parted = true
        }
        keepStacksApart()
        for s in was.stacks { nameParts(of: s.id, since: was) }
    }
    /// It lies next to the rest of a clip of this Stack, as before.
    private func isPiece(_ c: Clip, of s: ClipStack, _ was: Project) -> Bool {
        guard let at = clipStartOf(c.id) else { return false }
        return was.placedClips.contains { x in s.clipIDs.contains(x.clip.id) && x.clip.mediaFile == c.mediaFile && abs(x.start + x.clip.retime.local(atSource: c.inPoint) - at) < 0.02 }
    }
    private func clipStartOf(_ id: UUID) -> Double? { index(id).map { clipStarts[$0] } }
    /// Parts a Stack fell into get the same names every time the edit runs.
    private mutating func nameParts(of id: UUID, since was: Project) {
        let known = Set(was.stacks.map(\.id))
        for k in stacks.indices where !known.contains(stacks[k].id) && !stacks[k].keyframes.isEmpty {
            for n in stacks[k].keyframes.indices where was.stack(named: id)?.keyframes.contains(where: { $0.id == stacks[k].keyframes[n].id }) == true || n == 0 { stacks[k].keyframes[n].id = .made(from: stacks[k].clipIDs.first?.uuidString ?? "", "key", String(n)) }
        }
        for k in stacks.indices where !known.contains(stacks[k].id) && stacks[k].clipIDs.contains(where: { was.stack(named: id)?.clipIDs.contains($0) == true }) && was.stack(with: stacks[k].clipIDs[0])?.id == id {
            stacks[k].id = .made(from: id.uuidString, "part", stacks[k].clipIDs[0].uuidString)
        }
    }

    /// A Stack put down between the clips of another one doesn't become a part of it: the other one is cut there.
    mutating func keepStacksApart() {
        guard stacks.count > 1 else { return }
        for id in stacks.map(\.id) {
            guard let a = stack(named: id), let r = stackRange(a) else { continue }
            guard let n = stacks.firstIndex(where: { b in b.id != id && stackRange(b).map { $0.lowerBound < r.lowerBound && $0.upperBound > r.upperBound } == true }), let whole = stackRange(stacks[n]) else { continue }
            // (what belongs to neither came between them before, it stays with the outer one)
            stacks[n].clipIDs = clips[whole].map(\.id)
            putStack(a)
        }
    }
}

extension Piece {
    /// The same thing under another name, with keyframes of its own (a copy is a copy, never a link).
    func copy(_ id: UUID) -> Piece {
        func keys(_ k: UUID) -> UUID { .made(from: id.uuidString, "key", k.uuidString) }
        switch named(id) {
        case .clip(var c, let t):
            for k in c.keyframes.indices { c.keyframes[k].id = keys(c.keyframes[k].id) }
            return .clip(c, at: t)
        case .layer(var o):
            for k in o.keys.indices { o.keys[k].id = keys(o.keys[k].id) }
            if var x = o.clip {
                x.clip.id = id
                for k in x.clip.keyframes.indices { x.clip.keyframes[k].id = keys(x.clip.keyframes[k].id) }
                o.clip = x
            }
            return .layer(o)
        }
    }
}
