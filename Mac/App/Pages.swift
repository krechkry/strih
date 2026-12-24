import SwiftUI
@testable import Bombocut

// The right panel in tabs, in the colors of the groups in the bar. What every clip has is always there, the rest (a key,
// a mask, a zoom, effects) only once it was added: from the bar, a menu, Find or by Claude.

enum Page: String, CaseIterable {
    case text, transform, speed, adjust, sound

    @MainActor var name: String {
        switch self { case .text: loc("Text"); case .transform: Tool.transform.name; case .speed: Tool.speed.name; case .adjust: ToolGroup.look.name; case .sound: ToolGroup.sound.name }
    }
    var icon: String {
        switch self { case .text: Tool.text.icon; case .transform: Tool.transform.icon; case .speed: Tool.speed.icon; case .adjust: ToolGroup.look.icon; case .sound: ToolGroup.sound.icon }
    }
    var tint: Color {
        switch self { case .text: Ink.groupText; case .transform: Ink.groupFrame; case .speed: Ink.text; case .adjust: Ink.groupLook; case .sound: Ink.groupSound }
    }
    /// Where a tool is set. nil: not here.
    static func of(_ t: Tool) -> Page? {
        switch t {
        case .words, .style: .text
        case .transform, .crop, .fill, .zoom, .keyframes, .track: .transform
        case .area: .adjust
        case .speed: .speed
        case .adjust, .filters, .effects, .mask, .key, .steady, .blur, .transition, .moves, .blend: .adjust
        case .speech, .audioFX, .volume, .silence, .fades, .beats: .sound
        default: nil
        }
    }
}

extension Session {
    /// The tabs that have something for what is selected.
    var pages: [Page] {
        switch kind {
        case .stack: return [.transform] + (stackedClips.isEmpty ? [] : [.speed]) + [.adjust] + (stackedClips.contains { !$0.still } ? [.sound] : [])
        case .text: return [.text, .transform, .adjust]
        case .mixed:
            let loud = pickedClips.contains { !$0.still } || pickedLayers.contains(where: \.kind.isVideo) || p.audio.contains { picked.contains($0.id) }
            return [.transform, .adjust] + (loud ? [.sound] : [])
        case .clips, .layers:
            if picksLayer { return [.adjust] }   // (its area and what it goes with are there too)
            if picksDrawn { return [.transform, .adjust] }
            let moves = pickedClips.contains { !$0.still && $0.gifLoop == nil }, loud = moves || pickedLayers.contains { $0.kind.isVideo && $0.clip?.clip.still != true }
            return [.transform] + (moves ? [.speed] : []) + [.adjust] + (loud ? [.sound] : [])
        case .sounds: return [.sound]   // (its speed is there too)
        case .words, .none: return []
        }
    }
    /// The tab that shows: the last one that was picked, if there is one for this thing. (Texts have a memory of their own,
    /// a new one opens where it is written.)
    var shownPage: Page? {
        let all = pages, last = kind == .text ? textPage : page
        return all.contains(last) ? last : all.first
    }
    func turn(to x: Page?) {
        guard let x, pages.contains(x) else { return }
        if kind == .text { textPage = x } else { page = x }
    }
    /// Something on this tab isn't as it came.
    func isChanged(_ x: Page) -> Bool {
        switch x {
        case .text: false
        case .transform: [.transform, .crop, .zoom, .track].contains(where: isOn) || picked.contains { p.hasKeys($0) }
        case .speed: isOn(.speed)
        case .adjust: [.blend, .area, .transition, .filters, .effects, .mask, .key, .steady, .blur, .adjust].contains(where: isOn)
        case .sound: [.volume, .speech, .audioFX, .fades, .beats].contains(where: isOn)
        }
    }

    // MARK: What was added

    /// It has a section on the right: at least one of the selected things has it, or it was added and stands at zero.
    func has(_ t: Tool) -> Bool { isOn(t) || picked.contains { added[$0]?.contains(t) == true } }

    /// A press in the bar: what isn't on the selected things yet goes on them, ready to be set.
    func add(_ t: Tool) {
        let ids = picked, name = t.name
        guard !ids.isEmpty, !has(t) else { return }
        func clips(_ body: @escaping (inout Clip) -> Void) -> Bool { change(name, still: true) { $0.editClips(ids, body) } }
        func looks(_ body: @escaping (inout Looks) -> Void) -> Bool { change(name, still: true) { $0.eachLook(ids, body) } }
        let ok: Bool = switch t {
        case .zoom: looks { $0.autoZoom = .slow(closer: true, 1.12) }
        case .moves: looks { $0.anim.inAnim = .fade }
        case .key: looks { if $0.key == nil { $0.key = ChromaKey() } }
        case .mask:
            // (over the video cutting out is what one wants first, a picture has no background to change)
            change(name, still: true) { q in
                let over = Set(q.overlays.map(\.id)), footage = Set(q.footage.map(\.clip.id))
                q.eachLook(ids) { l in
                    var n = SubjectMask(blur: over.contains(l.id) ? 0 : 0.5)
                    n.kind = .person
                    if over.contains(l.id), footage.contains(l.id) { n.cutOut = true }
                    l.mask = n
                }
            }
        case .blur where kind == .stack: change(name, still: true) { $0.editStacks(ids) { $0.motionBlurOn = true } }
        case .blur: clips { if !$0.still { $0.motionBlurOn = true } }
        case .speech:
            change(name, still: true) { q in
                func clean(_ was: SpeechFX?) -> SpeechFX { var f = was ?? SpeechFX(); if !f.cleans { f.denoise = 1 }; return f }
                q.eachLook(ids) { $0.speech = clean($0.speech) }
                for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].speech = clean(q.audio[k].speech) }
            }
        case .fades:
            change(name, still: true) { q in
                q.editStacks(ids) { ($0.fadeIn, $0.fadeOut) = (0.5, 0.5) }
                q.editClips(ids) { if !$0.still { let d = min(0.5, $0.duration / 4); ($0.fadeIn, $0.fadeOut) = (d, d) } }
                for k in q.audio.indices where ids.contains(q.audio[k].id) { let d = min(0.5, q.audio[k].duration / 4); (q.audio[k].fadeIn, q.audio[k].fadeOut) = (d, d) }
            }
        case .beats: change(name, still: true) { q in for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].beatsOn = true } }
        case .silence, .audioFX: true
        default: false
        }
        if ok { for id in ids { added[id, default: []].insert(t) } }
        if ok, t == .moves, let id = ids.first { playMove(id, out: false) }
    }
    /// The cross of a section.
    func drop(_ t: Tool, _ body: ((inout Project) -> Void)? = nil) {
        let ids = picked
        if isOn(t), let body { change(L("Remove", "Odebrat") + ": " + t.name, still: true, body) }
        for id in ids { added[id]?.remove(t) }
        if t == .key { (matte, inPicture) = (nil, nil) }
    }
    /// The step that added something was taken back: its section goes with it.
    func forgetAdded(_ what: String?) {
        guard let t = Tool.allCases.first(where: { $0.name == what }) else { return }
        for id in Array(added.keys) where added[id]?.contains(t) == true { added[id]?.remove(t) }
    }

    /// Something of the whole video (its background, the mix) opens on the right, where nothing is otherwise.
    func openWhole(_ t: Tool) {
        picked = []
        opened = t
        point(t)
    }
}

extension AutoZoom {
    /// A slow move closer or away.
    static func slow(closer: Bool, _ much: Double, was: AutoZoom? = nil) -> AutoZoom {
        var n = was ?? AutoZoom()
        if was == nil { n.start.zoom = 1 }
        if closer { if n.end.zoom < n.start.zoom { swap(&n.start, &n.end) }; n.end.zoom = much } else { if n.end.zoom >= n.start.zoom { swap(&n.start, &n.end) }; n.start.zoom = much }
        return n
    }
}

/// The tabs under the name of what is selected.
struct PageTabs: View {
    let s: Session
    var body: some View {
        let all = s.pages, now = s.shownPage
        if all.count > 1 {
            HStack(spacing: 3) { ForEach(all, id: \.self) { x in PageTab(page: x, on: x == now, changed: s.isChanged(x)) { s.turn(to: x) } } }
                .padding(.horizontal, 8).padding(.vertical, 6).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        }
    }
}

private struct PageTab: View {
    let page: Page, on: Bool, changed: Bool, go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            VStack(spacing: 3) {
                Image(systemName: page.icon).font(.system(size: 13, weight: .medium)).frame(height: 16).foregroundStyle(on ? page.tint : page.tint.opacity(0.7))
                    .overlay(alignment: .topTrailing) { if changed { Circle().fill(Ink.pick).frame(width: 5.5, height: 5.5).offset(x: 9, y: -1) } }
                Text(page.name).font(.system(size: 11, weight: on ? .semibold : .medium)).lineLimit(1).fixedSize().foregroundStyle(on ? Ink.text : Ink.soft)
            }
            .padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 8).fill(page.tint.opacity(on ? 0.17 : over ? 0.08 : 0)))
            .overlay(alignment: .bottom) { if on { Capsule().fill(page.tint).frame(height: 2).padding(.horizontal, 10) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(changed ? page.name + ": " + L("something is changed here", "něco je tu změněné") : page.name)
        .accessibilityLabel(page.name).accessibilityValue(changed ? L("changed", "změněno") : "").accessibilityAddTraits(on ? .isSelected : [])
    }
}
