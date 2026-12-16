import SwiftUI
import UIKit

/// Mac: Find a feature (Shift+Space, Edit > Find a feature..., docs/mac.md block 27). One window with a search
/// field and everything the app can do to what is selected: effects, transitions, filters, text and caption styles,
/// animations, the tool bar's tools, your library. Typing filters it, Return or a click applies it.
/// Nothing here is a second list: it is built from what the workspaces, the asset browser and the tool bar already
/// have, and everything goes through `EditorModel` like a click in a panel.

/// What is selected, as Find a feature sees it (what it offers depends on it).
enum FinderSelection: Equatable {
    case nothing, clip, photo, clips(Int), stack, text, picture, video, adjustment, captions, sound

    /// The short name in the window's corner.
    var title: String {
        switch self {
        case .nothing: return loc("Nothing selected")
        case .clip: return loc("Video clip")
        case .photo: return loc("Photo")
        case .clips(let n): return String(format: loc("Clips: %lld"), n)
        case .stack: return loc("Selected Stack")
        case .text: return loc("Text")
        case .picture: return loc("Picture")
        case .video: return loc("Video")
        case .adjustment: return loc("Adjustment")
        case .captions: return loc("Captions")
        case .sound: return loc("Sound")
        }
    }

    /// Clips of the main track (one or more): they take effects, filters, animations, transitions.
    var isClips: Bool {
        switch self {
        case .clip, .photo, .clips: return true
        default: return false
        }
    }

    var isMany: Bool { if case .clips = self { return true }; return false }

    /// Takes an in / out animation (clips, Stacks and layers).
    var animates: Bool { isClips || [.stack, .text, .picture, .video, .adjustment].contains(self) }
}

/// The groups of the list, in the order they show.
enum FeatureGroup: Int, CaseIterable, Comparable {
    // the tools for the selection first (Split, Speed... are what you use most), then the looks (KRITIK K-1)
    // block 29: what was used last comes first (only while nothing is typed)
    case recent, tools, effects, filters, transitions, text, animation, sound, assets, app

    static func < (a: FeatureGroup, b: FeatureGroup) -> Bool { a.rawValue < b.rawValue }

    /// English name (searched too, whatever the app's language).
    var english: String {
        switch self {
        case .recent: return "Recently used"
        case .effects: return "Effects"
        case .transitions: return "Transitions"
        case .filters: return "Filters"
        case .text: return "Text and captions"
        case .animation: return "Animation"
        case .sound: return "Sound"
        case .tools: return "Tools"
        case .assets: return "Assets"
        case .app: return "App"
        }
    }

    var title: String { loc(english) }

    var icon: String {
        switch self {
        case .recent: return "clock.arrow.circlepath"
        case .effects: return "sparkles"
        case .transitions: return "arrow.left.and.right.square"
        case .filters: return "camera.filters"
        case .text: return "textformat"
        case .animation: return "wand.and.stars"
        case .sound: return "speaker.wave.2"
        case .tools: return "wrench.and.screwdriver"
        case .assets: return "photo.on.rectangle"
        case .app: return "square.grid.2x2"
        }
    }
}

/// One thing the window offers.
struct Feature: Identifiable {
    enum Preview {
        case symbol(String)
        /// "Aa" in a text or caption style.
        case style(CaptionStyle)
        /// The filter on the selected clip (picture loaded by the window), the symbol until then.
        case filter(String)
    }

    var id: String
    /// What it is called, in the app's language.
    let name: String
    /// The English name (searched too).
    var english: String
    var group: FeatureGroup
    var preview: Preview
    /// A word on what it is, under the name (e.g. "Text style"), in the app's language.
    var detail: String? = nil
    /// It is on already (the selection has this effect, filter...): a check, and picking it again takes it off
    /// where that is what a click in its panel does.
    var on = false
    /// Block 29: it doesn't work on the selection, and why ("Select a clip"). Shown grey, only while searching,
    /// so a search for "VHS" with nothing selected says what to do instead of finding nothing.
    var unavailable: String? = nil
    var run: () -> Void

    var symbol: String {
        switch preview {
        case .symbol(let s): return s
        case .style: return "textformat"
        case .filter: return "camera.filters"
        }
    }
}

/// The search: any case, any accents ("prolinacka" finds "Prolínačka"), inside words too, Czech or English.
/// Every word typed has to be somewhere in the name (or the group's name).
enum FeatureSearch {
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// How well a feature fits the words (0 = not at all). Higher: the name starts with it, then a word in it does.
    static func score(_ query: String, _ f: Feature) -> Int {
        let words = fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return 1 }
        let names = [fold(f.name), fold(f.english)] + (f.detail.map { [fold($0)] } ?? [])
        let groups = [fold(f.group.title), fold(f.group.english)]
        var total = 0
        for w in words {
            var best = 0
            for n in names {
                if n.hasPrefix(w) { best = max(best, 30) }
                else if (" " + n).contains(" " + w) || n.contains("(" + w) { best = max(best, 20) }
                else if n.contains(w) { best = max(best, 10) }
            }
            if best == 0, groups.contains(where: { $0.contains(w) }) { best = 3 }
            if best == 0 { return 0 }
            total += best
        }
        return total
    }

    /// What fits, in groups. Without a query: everything in the groups' order. With one: the group with the best
    /// fit first, the best fit first in each group (so Return takes the best one).
    static func results(_ query: String, in features: [Feature]) -> [(group: FeatureGroup, items: [Feature])] {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let scored = features.enumerated().compactMap { k, f -> (Int, Int, Feature)? in
            // nothing typed: only what works, with the recent ones on top; typing: no recent copies, and what
            // doesn't work on the selection after everything that does
            if searching ? f.group == .recent : f.unavailable != nil { return nil }
            let s = score(query, f)
            guard s > 0 else { return nil }
            return (f.unavailable == nil ? s + 1000 : s, k, f)
        }
        var byGroup: [FeatureGroup: [(Int, Int, Feature)]] = [:]
        for e in scored { byGroup[e.2.group, default: []].append(e) }
        let groups = byGroup.map { g, list -> (FeatureGroup, Int, [Feature]) in
            let sorted = list.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
            return (g, sorted.first?.0 ?? 0, sorted.map(\.2))
        }
        return groups.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map { ($0.0, $0.2) }
    }
}

// MARK: What the editor offers

extension EditorModel {
    /// What is selected, for Find a feature.
    var finderSelection: FinderSelection {
        if let i = selectedIndex {
            let n = finderClipIDs.count
            if n > 1 { return .clips(n) }
            return project.clips[i].still ? .photo : .clip
        }
        if selectedStackIndex != nil { return .stack }
        if let oi = selectedOverlayIndex {
            switch project.overlays[oi].kind {
            case .text: return .text
            case .image, .sticker: return .picture
            case .video: return .video
            case .adjustment: return .adjustment
            }
        }
        if selectedAudioIndex != nil { return .sound }
        if captionsSelected && project.captions != nil { return .captions }
        return .nothing
    }

    /// The selected clips (the selected one and the ones added with Cmd or Shift), in timeline order.
    var finderClipIDs: [UUID] {
        guard let main = selectedClipID else { return [] }
        return project.clips.map(\.id).filter { $0 == main || moreClipIDs.contains($0) }
    }

    /// Mac: a click on a clip with Cmd (adds it or takes it out) or Shift (every clip from the selected one to it).
    /// Without a selected clip it is a plain click. Clips of a closed Stack go with their Stack: a plain click.
    func extendSelection(to id: UUID, range: Bool) {
        guard let main = selectedClipID, pick == nil, project.stack(of: id).map({ $0.open }) ?? true,
              let a = project.clips.firstIndex(where: { $0.id == main }),
              let b = project.clips.firstIndex(where: { $0.id == id }) else { tapClip(id); return }
        if range {
            moreClipIDs = Set(project.clips[min(a, b)...max(a, b)].map(\.id)).subtracting([main])
        } else if id == main {
            // the main one out: the next one leads
            guard let next = finderClipIDs.first(where: { $0 != main }) else { return }
            let rest = moreClipIDs.subtracting([next])
            selectedClipID = next
            moreClipIDs = rest
        } else if moreClipIDs.contains(id) {
            moreClipIDs.remove(id)
        } else {
            moreClipIDs.insert(id)
        }
        quickMenuClipID = nil
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Clip indices of the selected clips.
    private var finderClipIndices: [Int] {
        let ids = Set(finderClipIDs)
        return project.clips.indices.filter { ids.contains(project.clips[$0].id) }
    }

    // MARK: Applying (one undo step each, also for more clips)

    fileprivate func finderEffect(_ k: FXKind) {
        pause()
        let idx = finderClipIndices
        guard idx.count > 1 else { putEffect(k); return }
        // 1.5: effects stack, so this one goes on (or off) and the others stay
        let all = idx.allSatisfy { project.clips[$0].fxs.contains { $0.kind == k } }
        mutateLook { p in
            for i in idx {
                if all { p.clips[i].fxs.removeAll { $0.kind == k } }
                else if !p.clips[i].fxs.contains(where: { $0.kind == k }) { p.clips[i].fxs.append(ClipFX.remembered(k)) }
            }
        }
    }

    fileprivate func finderFilter(_ id: String) {
        pause()
        let idx = finderClipIndices
        guard idx.count > 1 else {
            guard filterTarget else { showToast(loc("Select a clip first")); return }
            setFilter(editedFilter?.id == id ? nil : FilterLibrary.pick(id))
            return
        }
        let all = idx.allSatisfy { project.clips[$0].filter?.id == id }
        mutateLook { p in for i in idx { p.clips[i].filter = all ? nil : FilterLibrary.pick(id) } }
    }

    /// An in (or out) animation. Picked again: taken off.
    fileprivate func finderAnimation(_ k: MotionAnim, out: Bool) {
        pause()
        func changed(_ a: AnimPair) -> AnimPair {
            var a = a
            if out { a.outAnim = a.outAnim == k ? .none : k } else { a.inAnim = a.inAnim == k ? .none : k }
            return a
        }
        let idx = finderClipIndices
        if idx.count > 1 {
            let on = idx.allSatisfy { (out ? project.clips[$0].anim.outAnim : project.clips[$0].anim.inAnim) == k }
            mutateLook { p in
                for i in idx {
                    if out { p.clips[i].anim.outAnim = on ? .none : k } else { p.clips[i].anim.inAnim = on ? .none : k }
                }
            }
        } else if let oi = selectedOverlayIndex, selectedIndex == nil {
            let adjustment = project.overlays[oi].isAdjustment
            setOverlay { o in o.anim = adjustment ? changed(o.anim).fadesOnly : changed(o.anim) }
        } else if let k2 = selectedStackIndex {
            setClipAnim(changed(project.stacks[k2].anim))
        } else if let i = selectedIndex {
            setClipAnim(changed(project.clips[i].anim))
        }
    }

    /// The animation the selection has now (in or out), for the check.
    fileprivate func finderAnim(out: Bool) -> MotionAnim? {
        let pair: AnimPair?
        let idx = finderClipIndices
        if idx.count > 1 {
            let list = idx.map { out ? project.clips[$0].anim.outAnim : project.clips[$0].anim.inAnim }
            return Set(list).count == 1 ? list.first : nil
        } else if let i = selectedIndex {
            pair = project.clips[i].anim
        } else if let k = selectedStackIndex {
            pair = project.stacks[k].anim
        } else if let oi = selectedOverlayIndex {
            pair = project.overlays[oi].anim
        } else {
            pair = nil
        }
        return pair.map { out ? $0.outAnim : $0.inAnim }
    }

    /// A transition: on the cut nearest the playhead (like the Transitions workspace), with more clips on the cut
    /// before each of them (the first clip of the film: the cut after it).
    fileprivate func finderTransition(_ apply: @escaping () -> Void) {
        let idx = finderClipIndices
        guard idx.count > 1 else { putTransition(apply); return }
        pause()
        let cuts = Set(idx.map { $0 >= 1 ? $0 : 1 }).filter { $0 < project.clips.count }.sorted()
        guard !cuts.isEmpty else { showToast(loc("A transition needs a cut between two clips")); return }
        let before = transitionCut
        asOneStep {
            for k in cuts {
                transitionCut = k - 1
                apply()
            }
        }
        transitionCut = before
    }

    /// The filter tiles' pictures: the selected clip (or the one under the playhead) with each filter, square.
    func filterTilePictures(_ filters: [LookFilter]) async -> [String: UIImage] {
        guard let cg = await filterSourceFrame() else { return [:] }
        let img = CIImage(cgImage: cg)
        let e = img.extent
        let side = min(e.width, e.height)
        let sq = img.cropped(to: CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side))
        let src = sq.transformed(by: CGAffineTransform(translationX: -sq.extent.minX, y: -sq.extent.minY))
        return await Task.detached(priority: .userInitiated) { FilterThumbs.render(src, filters) }.value
    }
}

/// The editor's own actions the window offers that live in `EditorView` (Export, Settings).
struct FinderActions {
    var export: () -> Void
    var settings: () -> Void
}

@MainActor
enum FeatureCatalog {
    /// Everything that works for what is selected now. `tools`: the tool bar's tools for it (they change with the
    /// selection like the bar, the Clip menu has the same list).
    static func editor(_ m: EditorModel, tools: [ToolItem], actions: FinderActions) -> [Feature] {
        let sel = m.finderSelection
        var out: [Feature] = []

        // Effects: on the selected clip(s), or the selected text, picture or video (1.4.1); otherwise shown grey
        // while searching (block 29)
        do {
            let layer = m.fxOnLayer && m.selectedIndex == nil
            let idx = m.finderClipIDs.compactMap { id in m.project.clips.first { $0.id == id } }
            for k in FXKind.library {
                out.append(Feature(id: "fx:\(k.rawValue)", name: loc(k.title), english: k.title, group: .effects,
                                   preview: .symbol(k.icon), detail: k == .vhs ? loc("Effect: noise, lines and wobble") : nil,
                                   on: layer ? m.hasFX(k)
                                       : sel.isClips && !idx.isEmpty && idx.allSatisfy { $0.fxs.contains { $0.kind == k } },
                                   unavailable: layer ? (m.fxFits(k) ? nil : loc("This effect doesn't go on texts"))
                                       : sel.isClips ? nil : loc("Select a clip or a layer")) { m.finderEffect(k) })
            }
        }

        // Transitions: need a cut (otherwise grey while searching, with the reason)
        do {
            let why: String? = m.project.clips.count < 2 ? loc("Needs two clips")
                : (sel.isClips || sel == .nothing || sel == .stack) ? nil : loc("Select a clip")
            // where it goes (KRITIK K-6)
            let whereTo = sel.isMany ? loc("Before each clip") : loc("On the cut at the playhead")
            for k in MotionAnim.transitions where k != .none {
                out.append(Feature(id: "cut:\(k.rawValue)", name: loc(k.title), english: k.title, group: .transitions,
                                   preview: .symbol(k.icon), detail: whereTo, unavailable: why) {
                    m.finderTransition { m.setCutTransition(k) }
                })
            }
            for k in CutStyleKind.allCases {
                out.append(Feature(id: "cutstyle:\(k.rawValue)", name: loc(k.title), english: k.title, group: .transitions,
                                   preview: .symbol(k.icon), detail: whereTo, unavailable: why) {
                    m.finderTransition { m.setCutStyle(k) }
                })
            }
        }

        // Filters: clips, Stacks, pictures, videos, adjustment layers. The Log filters only for Log footage
        // (block 29: on other clips they only look wrong); everything else grey while searching.
        do {
            let target = sel.isMany || m.filterTarget
            let mine = MyFilterStore.load().map(FilterLibrary.def)
            let luts = LUTLibrary.files().map { FilterDef(id: FilterLibrary.lutID($0), name: LUTLibrary.title($0), colors: .lut($0)) }
            let current = sel.isMany ? nil : m.editedFilter?.id
            let idx = m.finderClipIDs.compactMap { id in m.project.clips.first { $0.id == id } }
            let logIDs = Set(FilterLibrary.appleLog.map(\.id))
            let log = m.finderSelectionIsLog
            for d in mine + luts + FilterLibrary.builtIn + FilterLibrary.appleLog {
                let on = target && (sel.isMany ? idx.allSatisfy { $0.filter?.id == d.id } : current == d.id)
                let why: String? = !target ? loc("Select a clip or a layer")
                    : (logIDs.contains(d.id) && !log && !on) ? loc("Only for Log footage") : nil
                out.append(Feature(id: "filter:\(d.id)", name: loc(d.name), english: d.name, group: .filters,
                                   preview: .filter(d.id), detail: d.id == "vhs" ? loc("Filter: colors and grain only") : nil,
                                   on: on, unavailable: why) { m.finderFilter(d.id) })
            }
        }

        // Text and captions: a new text, your text styles, your caption styles (when there are captions)
        // a text selected: New text goes after its styles and tools, so Return doesn't add a second one (K-5)
        let newText = Feature(id: "text:new", name: loc("New text"), english: "New text", group: .text,
                              preview: .symbol("plus")) { m.pause(); m.addText() }
        if !sel.isMany {
            if sel != .text { out.append(newText) }
            let selectedText: Overlay? = {
                guard let i = m.selectedOverlayIndex, m.project.overlays[i].isText else { return nil }
                return m.project.overlays[i]
            }()
            for p in TextPresetStore.load() {
                let on = selectedText.map { TextPreset.look($0.style) == TextPreset.look(p.style) } ?? false
                out.append(Feature(id: "textstyle:\(p.id)", name: p.name, english: p.name, group: .text,
                                   preview: .style(p.style), detail: loc("Text style"), on: on) {
                    m.pause()
                    if selectedText != nil {
                        m.setOverlay { o in o.style = TextPreset.restyled(o.style, with: p.style) }
                    } else {
                        m.addText(style: p.style)
                    }
                })
            }
            if let c = m.project.captions {
                for t in TemplateStore.load() {
                    out.append(Feature(id: "capstyle:\(t.id)", name: t.name, english: t.name, group: .text,
                                       preview: .style(t.style), detail: loc("Caption style"), on: c.templateID == t.id) {
                        guard let now = m.project.captions else { return }
                        m.setCaptions(now.applying(t))
                    })
                }
            }
        }

        // Animation: in and out, on clips, Stacks and layers (an adjustment layer only fades); grey otherwise
        do {
            let why: String? = sel.animates ? nil : loc("Select a clip or a layer")
            let kinds = sel == .adjustment ? [MotionAnim.fade] : MotionAnim.animations.filter { $0 != .none }
            for exit in [false, true] {
                let now = m.finderAnim(out: exit)
                let side = exit ? "Out" : "In"
                // "Comes in" / "Goes out": in Czech Nástup and Odchod, not Příchod next to Přechod (K-2)
                let word = loc(exit ? "Goes out" : "Comes in")
                for k in kinds {
                    out.append(Feature(id: "anim:\(side):\(k.rawValue)", name: word + ": " + loc(k.title),
                                       english: "Animation \(side.lowercased()): \(k.title)", group: .animation,
                                       preview: .symbol(k.icon), on: why == nil && now == k, unavailable: why) {
                        m.finderAnimation(k, out: exit)
                    })
                }
            }
        }

        // The tool bar's tools (and the entries of the ones that are menus): one clip, a layer, a sound, nothing.
        if !sel.isMany {
            // a tool that only opens what the window lists itself (Effects, Filters) stays out (K-3)
            let listed = Set(out.map(\.group))
            var skip: Set<String> = []
            if listed.contains(.effects) { skip.insert("Effects") }
            if listed.contains(.filters) { skip.insert("Filters") }
            for t in tools where t.enabled && !skip.contains(t.label) {
                if t.children.isEmpty {
                    if let f = tool(t, parent: nil) { out.append(f) }
                } else {
                    for c in t.children where c.enabled { if let f = tool(c, parent: t) { out.append(f) } }
                }
            }
            if sel == .text { out.append(newText) }
        }

        // Your library: pictures and sounds, in at the playhead
        if !sel.isMany {
            for item in AssetLibrary.shared.items(.picture) {
                out.append(Feature(id: "lib:\(item.id)", name: item.name, english: item.name, group: .assets,
                                   preview: .symbol("photo"), detail: loc("Pictures & logos")) {
                    m.pause()
                    Task {
                        guard let copy = try? Media.copyIn(item.url) else { return }
                        await m.addMediaOverlay(url: copy, isVideo: false)
                    }
                })
            }
            for item in AssetLibrary.shared.items(.sound) {
                out.append(Feature(id: "lib:\(item.id)", name: item.name, english: item.name, group: .assets,
                                   preview: .symbol("music.note"), detail: loc("Music & sounds")) {
                    m.pause()
                    Task { await m.addAudioFile(item.url) }
                })
            }
        }

        // The app: import, export, undo, full screen, settings
        out.append(app("Import", "plus.rectangle.on.rectangle", "app:import") { m.requestAddClips() })
        if !m.project.clips.isEmpty {
            out.append(app("Export", "square.and.arrow.up", "app:export") { m.pause(); actions.export() })
            out.append(app("Full screen", "arrow.up.left.and.arrow.down.right", "app:fullscreen") {
                withAnimation(.easeOut(duration: 0.2)) { m.fullscreen = true }
            })
        }
        if m.canUndo { out.append(app("Undo", "arrow.uturn.backward", "app:undo") { m.undo() }) }
        if m.canRedo { out.append(app("Redo", "arrow.uturn.forward", "app:redo") { m.redo() }) }
        out.append(app("Settings", "gearshape", "app:settings") { actions.settings() })
        return FinderRecent.withRecent(out)
    }

    /// The home screen: only the app's own actions.
    static func home(_ keys: HomeKeys) -> [Feature] {
        var out: [Feature] = []
        if keys.canCreate {
            out.append(app("New project", "plus", "home:new") { keys.newProject() })
            out.append(app("Import", "plus.rectangle.on.rectangle", "home:import") { keys.importFiles() })
        }
        out.append(app("Settings", "gearshape", "home:settings") { keys.settings() })
        return out
    }

    private static func tool(_ t: ToolItem, parent: ToolItem?) -> Feature? {
        guard let action = t.action else { return nil }
        let group: FeatureGroup
        switch (parent ?? t).group {
        case .sound: group = .sound
        case .text: group = .text
        default: group = .tools
        }
        let english = parent.map { "\($0.label): \(t.label)" } ?? t.label
        return Feature(id: "tool:\(english)", name: loc(t.label), english: english, group: group,
                       preview: .symbol(t.symbol), detail: parent.map { loc($0.label) },
                       on: t.on, run: action)
    }

    private static func app(_ title: String, _ icon: String, _ id: String, _ run: @escaping () -> Void) -> Feature {
        Feature(id: id, name: loc(title), english: title, group: .app, preview: .symbol(icon), run: run)
    }
}

/// Block 29: the features used last (by id, newest first, on this Mac). They show as the first group while
/// nothing is typed, when they still work on the selection.
enum FinderRecent {
    static let key = "macFinderRecent"
    static let most = 6

    static var ids: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ id: String) {
        var list = ids.filter { $0 != id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(most)), forKey: key)
    }

    /// Every feature remembers itself when run, and the recent ones that work now come first as their own group.
    static func withRecent(_ features: [Feature]) -> [Feature] {
        let all = features.map { f -> Feature in
            var g = f
            let run = f.run, id = f.id
            g.run = { add(id); run() }
            return g
        }
        let recent = ids.compactMap { id in all.first { $0.id == id && $0.unavailable == nil } }.map { f -> Feature in
            var g = f
            g.id = "recent:" + f.id
            g.group = .recent
            return g
        }
        return recent + all
    }
}

extension EditorModel {
    /// The selected clips are Apple Log footage (read from the files once, in the background; until then: no).
    /// A clip that already has a Log filter counts too.
    var finderSelectionIsLog: Bool {
        let clips = finderClipIDs.compactMap { id in project.clips.first { $0.id == id } }
        guard !clips.isEmpty else { return false }
        let logFilters = Set(FilterLibrary.appleLog.map(\.id))
        LogFootage.preload(clips.map(\.mediaFile))
        return clips.allSatisfy { c in
            (c.filter.map { logFilters.contains($0.id) } ?? false) || LogFootage.known[c.mediaFile] == true
        }
    }
}
