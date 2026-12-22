import GameController
import SwiftUI

/// Editing on the Mac timeline the way desktop editors do it (docs/mac.md "Audit 1.5.2"): what the keys and the mouse
/// do to clips, layers and sounds. The iPhone and iPad keep their own ways (they never call these).
enum MacTool: String, CaseIterable, Identifiable {
    /// Click selects, a drag moves, an edge trims and leaves the rest where it is.
    case select
    /// An edge trims and the rest of the timeline follows (ripple), a drag inside a clip slips its footage.
    case trim
    /// A click cuts.
    case blade
    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Selection tool"
        case .trim: return "Trim tool"
        case .blade: return "Blade tool"
        }
    }
    var icon: String {
        switch self {
        case .select: return "cursorarrow"
        case .trim: return "arrow.left.and.right.square"
        case .blade: return "scissors"
        }
    }
    var key: Character {
        switch self {
        case .select: return "a"
        case .trim: return "t"
        case .blade: return "b"
        }
    }
}

/// What Cmd+C took from the timeline: the items with their places, and the project as it was (Paste attributes reads
/// the look from there).
struct MacClipboard {
    var clips: [Project.Placed] = []
    var overlays: [Overlay] = []
    var audio: [AudioItem] = []
    var project: Project
    var time: Double
    /// Where the earliest of them started.
    var start: Double {
        min(clips.map(\.start).min() ?? .infinity, overlays.map(\.start).min() ?? .infinity, audio.map(\.start).min() ?? .infinity)
    }
    var isEmpty: Bool { clips.isEmpty && overlays.isEmpty && audio.isEmpty }

    @MainActor static var current: MacClipboard?
}

extension EditorModel {
    // MARK: Selection

    /// The selected clips of the main track (the main one and those added with Cmd, Shift or a box).
    var macClipIDs: Set<UUID> {
        guard let main = selectedClipID else { return [] }
        return moreClipIDs.union([main])
    }

    /// The selected gap, when that is what's selected.
    var selectedGap: Clip? { selectedGapID.flatMap { id in project.clips.first { $0.id == id } } }

    /// A click on the timeline selects, the playhead stays where it is.
    func selectInPlace(_ select: () -> Void) {
        keepPlayhead = Device.mac
        select()
        keepPlayhead = false
    }

    /// A click on a clip: it is selected, the playhead stays where it is, a second click changes nothing.
    func macClick(_ id: UUID) {
        if project.clips.contains(where: { $0.id == id && $0.isGap }) {
            deselectAll()
            selectedGapID = id
            return
        }
        if let st = project.stack(of: id), !st.open {
            if selectedStackID != st.id { selectInPlace { selectStack(st.id) } }
            return
        }
        if selectedClipID == id && moreClipIDs.isEmpty { return }
        moreClipIDs = []
        selectedClipID = id
    }

    /// Cmd+A: every clip of the main track.
    func selectAllClips() {
        select(clips: project.clips.filter { !$0.isGap }.map(\.id))
    }

    func select(clips ids: [UUID]) {
        guard let first = ids.first else { deselectAll(); return }
        selectedClipID = first
        moreClipIDs = Set(ids.dropFirst())
    }

    func deselectAll() {
        selectedClipID = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedStackID = nil
        selectedGapID = nil
        captionsSelected = false
    }

    /// Shift+V: the clip under the playhead (the one nearest to it when there is an empty place).
    func selectClipAtPlayhead() {
        let placed = project.placedClips, t = currentTime
        guard let p = placed.first(where: { t >= $0.start && t < $0.end })
            ?? placed.min(by: { min(abs($0.start - t), abs($0.end - t)) < min(abs($1.start - t), abs($1.end - t)) }) else { return }
        macClick(p.clip.id)
    }

    /// Y: everything on the main track from the playhead (or the selected clip) on; Cmd+Y: back from it.
    func selectFromHere(forward: Bool) {
        let placed = project.placedClips
        let t = selectedIndex.map { project.clipStarts[$0] + project.clips[$0].duration / 2 } ?? currentTime
        select(clips: placed.filter { forward ? $0.end > t : $0.start <= t }.map(\.clip.id))
    }

    // MARK: Deleting

    /// Backspace on clips: they go and leave their place empty, nothing else moves. A gap (selected by itself) closes.
    func liftSelection() {
        if closeSelectedGap() { return }
        let ids = macClipIDs
        guard !ids.isEmpty else { return }
        pause()
        mutateInPlace { $0.lift(ids) }
        selectedClipID = nil
    }

    /// Forward Delete (or Shift+Backspace): they go and everything after them moves up to close the place.
    func rippleDeleteSelection() {
        if closeSelectedGap() { return }
        let ids = macClipIDs
        guard !ids.isEmpty else { return }
        pause()
        let first = project.clips.firstIndex { ids.contains($0.id) }.map { project.clipStarts[$0] } ?? currentTime
        mutate { p in
            p.clips.removeAll { ids.contains($0.id) }
            p.tidyGaps()
        }
        selectedClipID = nil
        // the playhead stays, unless what it stood on is gone
        if currentTime > first { scrub(to: min(max(first, 0), duration)) }
    }

    /// The selected empty place closes: everything after it moves up. false: no gap is selected.
    @discardableResult
    func closeSelectedGap() -> Bool {
        guard let g = selectedGap, let i = project.clips.firstIndex(where: { $0.id == g.id }) else { return false }
        let start = project.clipStarts[i]
        pause()
        mutate { $0.clips.remove(at: i) }
        selectedGapID = nil
        if currentTime > start { scrub(to: max(start, currentTime - g.duration)) }
        return true
    }

    /// Every empty place on the main track closes.
    func closeAllGaps() {
        guard project.hasGaps else { return }
        pause()
        mutate { $0.clips.removeAll(where: \.isGap) }
    }

    // MARK: Trimming with the keyboard

    /// The selected clip's start (or end) comes to the playhead: Shift+[ and Shift+] leave the rest in place, with
    /// Cmd the rest follows. Nothing selected: the clip under the playhead.
    func trimToPlayhead(leading: Bool, ripple: Bool) {
        let t = currentTime
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            guard t > o.start + 0.05, t < o.end - 0.05 else { return }
            overlayTiming(o.id, start: leading ? t : o.start, duration: leading ? o.end - t : t - o.start, done: true)
            return
        }
        if let ai = selectedAudioIndex {
            let a = project.audio[ai]
            guard t > a.start + 0.05, t < a.end - 0.05 else { return }
            audioTiming(a.id, start: leading ? t : a.start, duration: leading ? a.end - t : t - a.start,
                        inPoint: leading ? a.inPoint + (t - a.start) * max(a.speed, 0.01) : nil, done: true)
            return
        }
        let placed = project.placedClips
        guard let p = placed.first(where: { selectedClipID == $0.clip.id && t > $0.start && t < $0.end })
            ?? placed.first(where: { t > $0.start && t < $0.end }) else { return }
        pause()
        if ripple {
            let c = p.clip.trimmed(toLength: leading ? p.end - t : t - p.start, leading: leading)
            guard let i = project.clips.firstIndex(where: { $0.id == p.clip.id }) else { return }
            mutate { $0.clips[i] = c }
            // the frame that was under the playhead stays under it
            scrub(to: leading ? p.start : min(t, duration))
        } else {
            mutateInPlace { $0.setEdge(p.clip.id, leading: leading, to: t) }
        }
    }

    /// Comma and period: the selection moves by frames (over what is next to it).
    func nudgeSelection(_ frames: Int) {
        let dt = Double(frames) / Self.fps
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            overlayTiming(o.id, start: max(0, o.start + dt), duration: o.duration, done: true)
        } else if let ai = selectedAudioIndex {
            let a = project.audio[ai]
            audioTiming(a.id, start: max(0, a.start + dt), duration: a.duration, done: true)
        } else if !macClipIDs.isEmpty {
            moveClipsFree(macClipIDs, by: dt)
        }
    }

    // MARK: Moving

    /// The clips `by` seconds along the main track: over what is there, their old places stay empty.
    func moveClipsFree(_ ids: Set<UUID>, by dt: Double) {
        guard !ids.isEmpty, abs(dt) > 1e-6 else { return }
        pause()
        mutateInPlace { $0.moveOver(ids, by: dt) }
    }

    /// The edge (of a clip, a layer, a sound, the playhead, a beat, a line of captions) nearest to any of `ends`,
    /// if one is within reach (N: snapping off). `base`: the timeline the drag began on, `except`: what is dragged.
    func snapFree(_ ends: [Double], in base: Project, except: Set<UUID>) -> (edge: Double, move: Double)? {
        var edges = [currentTime, 0] + beatTimes()
        for p in base.placedClips where !except.contains(p.clip.id) { edges.append(p.start); edges.append(p.end) }
        for o in base.overlays { edges.append(o.start); edges.append(o.end) }
        for a in base.audio { edges.append(a.start); edges.append(a.end) }
        for t in base.captionTracks { for c in t.cues { edges.append(c.start); edges.append(c.end) } }
        return MacTimeline.snap(ends, to: edges, reach: clipSnapReach)
    }

    /// The mouse takes hold of clips (the whole selection when the one under it is part of it).
    func clipMoveBegan(_ id: UUID) {
        guard clipMove == nil, project.clips.contains(where: { $0.id == id && !$0.isGap }) else { return }
        pause()
        if !macClipIDs.contains(id) { macClick(id) }
        var ids = macClipIDs.contains(id) ? macClipIDs : [id]
        // a closed Stack moves as one
        if let st = project.stack(of: id), !st.open { ids = Set(st.clipIDs) }
        clipMove = (project, ids)
    }

    /// Dragged `dt` seconds from where they were: shown right away, over what is there.
    func clipMoveChanged(by dt: Double) {
        guard let m = clipMove else { return }
        let moving = m.base.placedClips.filter { m.ids.contains($0.clip.id) }
        guard let first = moving.first, let last = moving.last else { return }
        var d = max(dt, -first.start)
        let hit = snapFree([first.start + d, last.end + d], in: m.base, except: m.ids)
        if let hit { d += hit.move } else { d = (d * Self.fps).rounded() / Self.fps }
        setSnap(hit?.edge)
        var p = m.base
        p.moveOver(m.ids, by: d)
        // a closed Stack's layers ride along
        for st in m.base.stacks where !st.open && st.clipIDs.contains(where: m.ids.contains) {
            for k in p.overlays.indices where st.layerIDs.contains(p.overlays[k].id) { p.overlays[k].start += d }
        }
        if p != project { project = p }
    }

    /// Let go (`keep`), or the drag turned into something else: everything back.
    func clipMoveEnded(keep: Bool = true) {
        guard let m = clipMove else { return }
        clipMove = nil
        setSnap(nil)
        if keep { finishInPlace(from: m.base) } else { project = m.base }
    }

    /// Blade: a cut at `t` on the main track.
    func bladeClip(at t: Double) {
        guard let p = project.placedClips.first(where: { t > $0.start && t < $0.end }) else { return }
        let at = frameTime(t)
        pause()
        mutateInPlace { q in
            guard let i = q.clips.firstIndex(where: { $0.id == p.clip.id }),
                  let head = p.clip.part(from: 0, to: at - p.start), var tail = p.clip.part(from: at - p.start, to: p.clip.duration),
                  head.duration < p.clip.duration - Project.gapMin else { return }
            tail.id = UUID()
            for k in q.stacks.indices {
                if let j = q.stacks[k].clipIDs.firstIndex(of: head.id) { q.stacks[k].clipIDs.insert(tail.id, at: j + 1) }
            }
            q.clips.replaceSubrange(i...i, with: [head, tail])
        }
    }

    // MARK: Switching off, transitions

    /// D: the selection off or on again (all selected clips together).
    func macToggleEnabled() {
        let ids = macClipIDs
        guard ids.count > 1 else { toggleDisabled(); return }
        let off = project.clips.filter { ids.contains($0.id) && !$0.isGap }.allSatisfy(\.isOff)
        mutateInPlace { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) && !p.clips[i].isGap { p.clips[i].disabled = off ? nil : true }
        }
    }

    /// Cmd+T: a crossfade on the cut nearest to the playhead (picked again on the same cut: gone).
    func macAddTransition() {
        let k = nearestCut(to: currentTime)
        guard k >= 1, k < project.clips.count, !project.clips[k].isGap, !project.clips[k - 1].isGap else {
            showToast(loc("A transition needs a cut between two clips"))
            return
        }
        let on = project.clips[k].cut != nil
        putTransition { setCutTransition(on ? .none : .fade) }
    }

    // MARK: In and Out

    /// X: In and Out around the clip under the playhead (or the selected one). Shift+A: around the selection.
    func markClip(selection: Bool) {
        let placed = project.placedClips, ids = macClipIDs
        var from: Double?, to: Double?
        if selection || !ids.isEmpty {
            let some = placed.filter { ids.contains($0.clip.id) }
            from = some.map(\.start).min()
            to = some.map(\.end).max()
            if let oi = selectedOverlayIndex { from = project.overlays[oi].start; to = project.overlays[oi].end }
            if let ai = selectedAudioIndex { from = project.audio[ai].start; to = project.audio[ai].end }
        } else if let p = placed.first(where: { currentTime >= $0.start && currentTime < $0.end }) {
            from = p.start
            to = p.end
        }
        guard let from, let to, let r = ExportRange(start: from, end: to).clamped(to: duration) else { return }
        setExportRange(r)
    }

    /// Opt+I, Opt+O: one of the two goes back to the start or the end of the video.
    func clearMark(leading: Bool) {
        guard var r = exportPart else { return }
        if leading { r.start = 0 } else { r.end = duration }
        setExportRange(r.start < 1e-6 && r.end > duration - 1e-6 ? nil : r)
    }

    // MARK: Copy and paste

    func macCopy() -> Bool {
        var c = MacClipboard(project: project, time: currentTime)
        let ids = macClipIDs
        c.clips = project.placedClips.filter { ids.contains($0.clip.id) }
        if let st = selectedStack { c.clips = project.placedClips.filter { st.clipIDs.contains($0.clip.id) } }
        if let oi = selectedOverlayIndex { c.overlays = [project.overlays[oi]] }
        if let ai = selectedAudioIndex { c.audio = [project.audio[ai]] }
        guard !c.isEmpty else { return false }
        MacClipboard.current = c
        return true
    }

    func macCut() {
        guard macCopy() else { return }
        if selectedOverlayIndex != nil { deleteOverlay() }
        else if selectedAudioIndex != nil { deleteAudio() }
        else if selectedStackIndex != nil { deleteSelectedStack() }
        else { liftSelection() }
    }

    /// Cmd+V at the playhead: clips go over what is there, with `insert` (Shift+Cmd+V) the rest moves on. Layers and
    /// sounds come as they were. What came in is selected and the playhead goes to its end, ready for the next one.
    func macPaste(insert: Bool) {
        guard let c = MacClipboard.current, !c.isEmpty else { return }
        pause()
        let at = currentTime, shift = at - c.start
        var clips: [Clip] = []
        var last: Double?
        for p in c.clips.sorted(by: { $0.start < $1.start }) {
            // an empty place between the copied clips stays one
            if let e = last, p.start - e > Project.gapMin { clips.append(.gap(p.start - e)) }
            var n = p.clip
            n.id = UUID()
            for k in n.keyframes.indices { n.keyframes[k].id = UUID() }
            clips.append(n)
            last = p.end
        }
        let overlays = c.overlays.map { o -> Overlay in
            var n = o
            n.id = UUID()
            for k in n.keys.indices { n.keys[k].id = UUID() }
            n.start += shift
            return n
        }
        let audio = c.audio.map { a -> AudioItem in var n = a; n.id = UUID(); n.start += shift; return n }
        let edit: (inout Project) -> Void = { p in
            if !clips.isEmpty {
                let real = p.duration
                if insert { p.insert(clips, at: min(at, real)) } else { p.overwrite(clips, at: at) }
                p.tidyGaps()
            }
            p.overlays += overlays
            p.audio += audio
        }
        // an insert moves footage: captions and layers after it go along
        if insert { mutate(edit) } else { mutateInPlace(edit) }
        if let first = clips.first(where: { !$0.isGap }) {
            selectedClipID = first.id
            moreClipIDs = Set(clips.dropFirst().filter { !$0.isGap }.map(\.id))
        } else if let o = overlays.first {
            selectedOverlayID = o.id
        } else if let a = audio.first {
            selectedAudioID = a.id
        }
        let length = max(clips.reduce(0) { $0 + $1.duration }, overlays.map(\.duration).max() ?? 0, audio.map(\.duration).max() ?? 0)
        scrub(to: frameTime(min(at + length, duration)))
    }

    /// Opt+V: the look of what was copied (effects, adjust, filter, crop, position, animation, motion blur) on
    /// everything selected, as one undo step.
    func macPasteAttributes() {
        guard let c = MacClipboard.current, let from = c.clips.first?.clip.id ?? c.overlays.first?.id,
              let source = CrossCopy.ref(from, in: c.project) else { return }
        var targets = Set(macClipIDs.filter { id in project.clips.contains { $0.id == id && !$0.isGap } })
        if let oi = selectedOverlayIndex { targets.insert(project.overlays[oi].id) }
        if let st = selectedStack { targets.insert(st.id) }
        guard !targets.isEmpty else { showToast(loc("Select what to paste it on first")); return }
        pause()
        mutateInPlace { p in
            for prop in [CopyProp.fx, .adjust, .filter, .crop, .transform, .anim, .motionBlur] {
                guard let x = CrossCopy.take(prop, from: source, in: c.project, at: c.time) else { continue }
                for id in targets {
                    guard let ref = CrossCopy.ref(id, in: p), CrossCopy.canTake(x, ref, in: p) else { continue }
                    _ = CrossCopy.give(x, to: ref, in: &p)
                }
            }
        }
    }

    // MARK: Playing

    /// J and L with K held: one frame (the key repeats while held, so it creeps), like the jog of a tape machine.
    var kHeld: Bool {
        GCKeyboard.coalesced?.keyboardInput?.button(forKeyCode: .keyK)?.isPressed ?? false
    }

    /// "/": plays from two seconds before the playhead to two after it.
    func playAround() {
        let back = currentTime
        playPart(from: max(0, back - 2), to: min(duration, back + 2), then: back)
    }

    /// Opt+/: plays from In to Out.
    func playInToOut() {
        guard let r = exportPart else { return }
        playPart(from: r.start, to: r.end, then: r.start)
    }
}

/// Timeline arithmetic for the mouse, without a view (tested).
enum MacTimeline {
    /// What is under the pointer on the main track.
    enum Zone: Equatable {
        /// The middle of a clip, its first or last points, the cut between clip `k - 1` and clip `k`, an empty place.
        case clip(Int), head(Int), tail(Int), cut(Int), gap(Int), none
    }

    /// How many points from its edge a clip can be trimmed, and how many from a cut roll it.
    static let edge: CGFloat = 11, roll: CGFloat = 4

    /// `xs`: where each clip starts and where the last one ends. An edge next to an empty place can be grabbed from
    /// both sides of it; a narrow clip keeps its middle free to be moved.
    static func zone(_ x: CGFloat, xs: [CGFloat], gaps: [Bool]) -> Zone {
        let n = gaps.count
        guard n > 0, xs.count == n + 1, x >= xs[0] else { return .none }
        guard let k = (0..<n).first(where: { x < xs[$0 + 1] }) else { return x < xs[n] + edge && !gaps[n - 1] ? .tail(n - 1) : .none }
        let w = xs[k + 1] - xs[k], e = min(edge, w / 4), r = min(roll, w / 8)
        let left = x - xs[k], right = xs[k + 1] - x
        if gaps[k] {
            if left < e, k > 0 { return .tail(k - 1) }
            if right < e, k + 1 < n { return .head(k + 1) }
            return .gap(k)
        }
        if left < e { return left < r && k > 0 && !gaps[k - 1] ? .cut(k) : .head(k) }
        if right < e { return right < r && k + 1 < n && !gaps[k + 1] ? .cut(k + 1) : .tail(k) }
        return .clip(k)
    }

    /// The nearest of `edges` to any of `ends` within `reach`: which edge, and how far to move to be on it.
    static func snap(_ ends: [Double], to edges: [Double], reach: Double) -> (edge: Double, move: Double)? {
        guard reach > 0 else { return nil }
        var best: (edge: Double, move: Double)?
        for e in ends {
            for t in edges where abs(t - e) <= reach && abs(t - e) < abs(best?.move ?? .infinity) { best = (t, t - e) }
        }
        return best
    }
}
