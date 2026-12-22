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
    var selectedGap: Clip? { selectedIndex.map { project.clips[$0] }.flatMap { $0.isGap ? $0 : nil } }

    /// A click on a clip: it is selected, the playhead stays where it is, a second click changes nothing.
    func macClick(_ id: UUID) {
        if let st = project.stack(of: id), !st.open {
            if selectedStackID != st.id { selectStack(st.id) }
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
        if selectedGap != nil { rippleDeleteSelection(); return }
        let ids = macClipIDs
        guard !ids.isEmpty else { return }
        pause()
        mutateInPlace { $0.lift(ids) }
        selectedClipID = nil
    }

    /// Forward Delete (or Shift+Backspace): they go and everything after them moves up to close the place.
    func rippleDeleteSelection() {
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
        } else if !macClipIDs.isEmpty, selectedGap == nil {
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

    /// How far a drag of these clips really goes: one of their ends sticks to a nearby edge (N, or Cmd held: not).
    /// Shows the snap line.
    func snapClipMove(_ ids: Set<UUID>, by dt: Double) -> Double {
        let placed = project.placedClips
        let moving = placed.filter { ids.contains($0.clip.id) }
        guard let first = moving.first else { return dt }
        let d = max(dt, -first.start)
        var edges = [currentTime, 0] + beatTimes()
        for p in placed where !ids.contains(p.clip.id) { edges.append(p.start); edges.append(p.end) }
        for o in project.overlays { edges.append(o.start); edges.append(o.end) }
        for a in project.audio { edges.append(a.start); edges.append(a.end) }
        let ends = [first.start, moving.last?.end ?? first.end]
        guard let hit = MacTimeline.snap(ends.map { $0 + d }, to: edges, reach: snapReach) else { setSnap(nil); return d }
        setSnap(hit.edge)
        return d + hit.move
    }

    // MARK: Switching off, transitions

    /// D: the selection off or on again (all selected clips together).
    func macToggleEnabled() {
        let ids = macClipIDs
        guard ids.count > 1 else { if selectedGap == nil { toggleDisabled() }; return }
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
