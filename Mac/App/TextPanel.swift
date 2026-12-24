import AppKit
import SwiftUI
@testable import Bombocut

// MARK: A text over the video

struct TextPart: View {
    let s: Session, o: Overlay
    @State private var text = ""
    @State private var wait: Task<Void, Never>?
    /// The last words that went from the box to the video.
    @State private var sent: String?
    @FocusState private var typing: Bool

    private func edit(_ q: inout Project, _ body: (inout Overlay) -> Void) { if let k = q.overlays.firstIndex(where: { $0.id == o.id }) { body(&q.overlays[k]) } }
    private func write() {
        wait?.cancel()
        let t = text
        guard case .text(let was) = s.doc.project.overlays.first(where: { $0.id == o.id })?.kind, was != t else { return }
        s.change(L("Text", "Text"), still: true) { q in edit(&q) { $0.kind = .text(t) } }
    }
    private func live(_ body: @escaping (inout Looks) -> Void) { let i: Set = [o.id]; s.show(i); let t = s.keyTime; s.preview(still: true) { $0.eachLook(i, at: t, body) } }
    private func set(_ what: String, _ body: @escaping (inout Looks) -> Void) { let i: Set = [o.id]; s.show(i); let t = s.keyTime; s.change(what, still: true) { $0.eachLook(i, at: t, body) } }

    var body: some View {
        let page = s.shownPage
        Head(title: o.tag == nil ? loc("Text") : Tool.nameTag.name, note: L("Drag it in the picture to where you want it.", "V obraze ho chytni a dej, kam chceš."), s: s, ids: [o.id])
        PageTabs(s: s)
        Rows {
            Group {
                if page == .transform { place } else if page == .adjust {
                    let all = s.p.looks([o.id], at: s.keyTime)
                    CompositePart(s: s, all: all, live: live, set: set)
                    EffectsPart(s: s, all: all, live: live, set: set)
                } else {
                VStack(alignment: .leading, spacing: 8) {
                    if o.tag == nil { TextField(L("Your text", "Tvůj text"), text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...6).focused($typing)
                        .padding(9).background(RoundedRectangle(cornerRadius: 8).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 8).stroke(typing ? Ink.pick : Ink.line))
                        .accessibilityLabel(L("Your text", "Tvůj text")).onExitCommand { typing = false }
                        .onChange(of: text) { _, t in
                            guard typing, t != inVideo else { return }
                            sent = t
                            s.preview(still: true) { q in edit(&q) { $0.kind = .text(t) } }
                            wait?.cancel()
                            wait = Task { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { write() } }
                        }
                        .onChange(of: typing) { _, on in
                            if on { Keys.writing = .init(id: o.id, leaves: false) { write() } } else { write(); Keys.wrote(o.id) }
                            if on, s.newText != o.id { s.show([o.id]) }
                        }
                    }
                    if o.tag == nil { TextLooks(s: s, o: o) { dress($0) } } else { NameRows(s: s, o: o) }
                }.padding(14).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }.place(.style, round: 0)
                StyleEditor(style: o.style, text: true, live: { n in s.show([o.id]); s.preview(still: true) { q in if o.tag != nil { q.restyleNames(o.id, n) } else { edit(&q) { $0.style = n } } } }, done: { s.keepPreview(L("Style of the text", "Vzhled textu"), still: true) })
                TextMoves(s: s, o: o)
                }
            }
        }.id(page)
        .onChange(of: page) { write() }
        .onAppear { if case .text(let t) = o.kind { text = t }; if o.tag == nil, s.newText == o.id { s.newText = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(30))
                    typing = true
                    try? await Task.sleep(for: .milliseconds(60))
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            } }
        .onChange(of: s.aim) { _, a in if a?.tool == .words, o.tag == nil { typing = true } }
        .onDisappear { wait?.cancel(); Keys.wrote(o.id) }
        // (a step back, or Claude: the box says what the picture says. What comes from the box itself is left alone.)
        .onChange(of: o.kind) { if let t = inVideo, t != text, !typing || t != sent { wait?.cancel(); (sent, text) = (nil, t) } }
    }
    private var inVideo: String? { if case .text(let t) = s.p.overlays.first(where: { $0.id == o.id })?.kind { t } else { nil } }
    @ViewBuilder private var place: some View {
        let t = s.p.looks([o.id], at: s.keyTime).first?.transform ?? o.transform, what = L("Reset the picture", "Vrátit obraz")
        Fold(tool: .transform, changed: t != ClipTransform(), reset: { set(what) { $0.transform = ClipTransform() } }) {
            PlaceDials(t: t, live: live) { name in { s.keepPreview(name, still: true) } }
        }
        TransformMore(s: s, all: s.p.looks([o.id], at: s.keyTime), live: live, set: set)
        FollowPart(s: s, id: o.id)
        KeysPart(s: s, id: o.id)
    }
    private func dress(_ l: TextLook) {
        s.show([o.id])
        s.change(L("Style of the text", "Vzhled textu"), still: true) { q in edit(&q) { $0.style = l.worn(by: $0.style) } }
    }
}

/// Ready looks of a text, the same letters as the caption styles, and the person's own, shared with the iPhone.
struct TextLook: Identifiable {
    let name: String, style: CaptionStyle
    /// One of the person's own.
    var own: UUID?
    var id: String { own?.uuidString ?? name }
    /// The text wears it now. The ready ones leave its size alone, the own ones have one.
    func fits(_ s: CaptionStyle) -> Bool { TextPreset.look(worn(by: s)) == TextPreset.look(s) }
    /// Where the text is stays its own.
    func worn(by s: CaptionStyle) -> CaptionStyle {
        var n = style
        if own == nil { n.size = s.size }
        (n.x, n.y, n.rotation, n.behindSubject) = (s.x, s.y, s.rotation, s.behindSubject)
        return n
    }
    @MainActor static var all: [TextLook] {
        func made(_ name: String, _ from: String?, _ change: (inout CaptionStyle) -> Void = { _ in }) -> TextLook {
            var st = Overlay.defaultTextStyle
            if let from, let t = MoreStyles.starters.first(where: { $0.name == from }) {
                let c = t.style
                (st.fontName, st.fontWeight, st.caps, st.text) = (c.fontName, c.fontWeight, c.caps, c.text)
                (st.strokeWidth, st.stroke, st.shadow, st.shadowOpacity, st.shadowBlur, st.shadowDistance, st.shadowColor) = (c.strokeWidth, c.stroke, c.shadow, c.shadowOpacity, c.shadowBlur, c.shadowDistance, c.shadowColor)
                (st.box, st.boxColor, st.boxOpacity, st.boxRadius, st.boxTight, st.tracking) = (c.box, c.boxColor, c.boxOpacity, c.boxRadius, c.boxTight, c.tracking)
            }
            change(&st)
            return TextLook(name: name, style: st)
        }
        return [made(L("Plain", "Čistý"), nil), made(L("With shadow", "Se stínem"), nil) { $0.shadow = true }, made(L("In a box", "V rámečku"), nil) { $0.box = true; $0.boxTight = true; $0.boxColor = .black; $0.boxOpacity = 0.75 }]
            + ["Hype", "Comic", "Serif italic", "Neon", "Headline", "White label"].map { made($0, $0) }
    }
}

/// The person's own looks of texts (`TextPresetStore`, the same list as on the iPhone).
@MainActor @Observable
final class OwnLooks {
    static let shared = OwnLooks()
    private(set) var all = TextPresetStore.load()
    var looks: [TextLook] { all.map { TextLook(name: $0.name, style: $0.style, own: $0.id) } }
    func add(_ name: String, _ s: CaptionStyle) { write { $0.append(TextPreset(name: free(name), style: s)) } }
    func update(_ id: UUID, _ change: (inout TextPreset) -> Void) { write { l in if let k = l.firstIndex(where: { $0.id == id }) { change(&l[k]) } } }
    func remove(_ id: UUID) { TextPresetStore.delete(id); all = TextPresetStore.load() }
    func free(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), base = n.isEmpty ? L("My look", "Můj vzhled") : n, have = Set(all.map(\.name))
        return have.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !have.contains($0) }! : base
    }
    private func write(_ body: (inout [TextPreset]) -> Void) {
        var l = TextPresetStore.load()
        body(&l)
        TextPresetStore.save(l)
        all = l
    }
}

/// Looks to choose from, each drawn as it will be, and the person's own with a way to save another.
private struct TextLooks: View {
    let s: Session, o: Overlay
    let use: (TextLook) -> Void
    private let own = OwnLooks.shared
    @State private var naming = false
    @State private var renames: UUID?
    @State private var name = ""
    var body: some View {
        let texts = s.p.overlays.filter { $0.isText && $0.tag == nil && $0.id != o.id }
        VStack(alignment: .leading, spacing: 8) {
            if !own.all.isEmpty { Text(L("My looks", "Moje vzhledy")).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint); grid(own.looks) }
            if !own.all.isEmpty { Text(L("Ready ones", "Hotové")).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint) }
            grid(TextLook.all)
            HStack(spacing: 6) {
                Button(L("Save this look…", "Uložit vzhled…")) { name = own.free(""); naming = true }.buttonStyle(Plain())
                    .popover(isPresented: $naming, arrowEdge: .bottom) { ask(L("Name of the look", "Jméno vzhledu")) { naming = false; own.add(name, o.style); Desk.shared.say(L("It is in My looks, in every project.", "Je v Moje vzhledy, v každém projektu.")) } }
                if !texts.isEmpty { Button(L("On all texts", "Na všechny texty")) { everywhere() }.buttonStyle(Plain()).help(L("All other texts look like this one, their size and place stay", "Ostatní texty budou vypadat jako tenhle, velikost a místo jim zůstane")) }
            }
        }
    }
    private func grid(_ some: [TextLook]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(some) { l in
                Button { use(l) } label: { StyleTile(template: CaptionTemplate(name: l.name, style: still(l.style)), words: ["Aa"], picked: l.fits(o.style), height: 44, letters: 0.46) }.buttonStyle(.plain)
                    .contextMenu {
                        if let id = l.own {
                            Button(L("Update to match this text", "Přepsat podle tohohle textu")) { own.update(id) { $0.style = o.style } }
                            Button(L("Rename…", "Přejmenovat…")) { name = l.name; renames = id }
                            Button(L("Delete the look", "Smazat vzhled")) { own.remove(id) }
                        }
                    }
                    .popover(isPresented: Binding { l.own != nil && renames == l.own } set: { if !$0 { renames = nil } }, arrowEdge: .bottom) {
                        ask(L("Name of the look", "Jméno vzhledu")) { if let id = l.own { own.update(id) { let n = name.trimmingCharacters(in: .whitespacesAndNewlines); if !n.isEmpty { $0.name = n } } }; renames = nil }
                    }
            }
        }
    }
    private func still(_ s: CaptionStyle) -> CaptionStyle { var n = s; n.anim = .none; return n }
    private func ask(_ title: String, _ save: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.head)
            TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 220).onSubmit(save)
            HStack { Spacer(); Button(L("Save", "Uložit"), action: save).buttonStyle(Main()) }
        }.padding(16)
    }
    private func everywhere() {
        let look = o.style, id = o.id
        let n = s.p.overlays.filter { $0.isText && $0.tag == nil && $0.id != id }.count
        guard s.change(L("Look of all texts", "Vzhled všech textů"), still: true, { q in
            for k in q.overlays.indices where q.overlays[k].isText && q.overlays[k].tag == nil && q.overlays[k].id != id {
                let was = q.overlays[k].style
                var st = look
                (st.size, st.x, st.y, st.rotation, st.behindSubject) = (was.size, was.x, was.y, was.rotation, was.behindSubject)
                q.overlays[k].style = st
            }
        }) else { return }
        Desk.shared.say(L("\(Tongue.count(n, ("text looks", "texts look"), ("", "", ""))) like this one now.", "Stejný vzhled teď \(n == 1 ? "má" : (2...4).contains(n) ? "mají" : "má") ještě \(Tongue.count(n, ("", ""), ("text", "texty", "textů"))).")) 
    }
}

/// How a text comes and goes, and how long it takes. The video shows it once when it is picked.
struct TextMoves: View {
    let s: Session, o: Overlay
    private func edit(_ q: inout Project, _ body: (inout AnimPair) -> Void) {
        // (a name and the title under it move together)
        let group = o.tag?.group
        for k in q.overlays.indices where q.overlays[k].id == o.id || group != nil && q.overlays[k].tag?.group == group { body(&q.overlays[k].anim) }
    }
    var body: some View {
        let a = o.anim, name = L("Movement of the text", "Pohyb textu"), most = max(0.2, min(2, o.duration / 2))
        Fold(title: L("In and out", "Příchod a odchod"), changed: !a.isNone) {
            PickRow(title: L("Comes in", "Přijde"), value: a.inAnim, all: MotionAnim.texts) { v in s.change(name, still: true) { q in edit(&q) { $0.inAnim = v } }; play(out: false) }
            if a.inAnim != .none { Dial(title: L("How long", "Jak dlouho"), value: min(a.inDur, most), range: 0.1...most, zero: 0.4, times: 1, unit: "s", digits: 1, live: { v in s.preview(still: true) { q in edit(&q) { $0.inDur = v } } }, done: { s.keepPreview(name, still: true); play(out: false) }) }
            PickRow(title: L("Goes out", "Odejde"), value: a.outAnim, all: MotionAnim.texts) { v in s.change(name, still: true) { q in edit(&q) { $0.outAnim = v } }; play(out: true) }
            if a.outAnim != .none { Dial(title: L("How long", "Jak dlouho"), value: min(a.outDur, most), range: 0.1...most, zero: 0.4, times: 1, unit: "s", digits: 1, live: { v in s.preview(still: true) { q in edit(&q) { $0.outDur = v } } }, done: { s.keepPreview(name, still: true); play(out: true) }) }
        }
    }
    private func play(out: Bool) {
        guard let o = s.p.overlays.first(where: { $0.id == o.id }), (out ? o.anim.outAnim : o.anim.inAnim) != .none else { return }
        let mid = (o.start + o.end) / 2
        if out { s.playOnce(max(o.start, o.end - o.anim.outDur - 0.4), o.end, back: mid) } else { s.playOnce(o.start, min(o.end, o.start + o.anim.inDur + 0.4), back: mid) }
    }
}
extension Session {
    /// This stretch once, then the playhead stands at `back`: to see a movement that was just picked.
    func playOnce(_ a: Double, _ b: Double, back: Double) {
        stage.pause()
        Task {
            await stage.settled()
            stage.play(from: max(0, a), to: b)
            while stage.playing { try? await Task.sleep(for: .milliseconds(30)) }
            // (somebody stopped it or went elsewhere: the playhead stays with them)
            if abs(stage.time - min(b, p.duration)) < 0.12 { stage.seek(back) }
        }
    }
}
extension MotionAnim {
    static var texts: [(MotionAnim, String)] {
        [(.none, L("At once", "Hned")), (.fade, L("Fade", "Prolnutí")), (.pop, L("Pop", "Vyskočí")), (.slideUp, L("From below", "Zespodu")), (.slideDown, L("From above", "Shora")), (.slideLeft, L("From the right", "Zprava")), (.slideRight, L("From the left", "Zleva")), (.zoomIn, L("Zoom in", "Přiblížením")), (.zoomOut, L("Zoom out", "Oddálením"))]
    }
}

extension Session {
    /// A text over the video, at the playhead or for the whole marked part, ready to be written.
    func addText(_ words: String? = nil, look: TextLook? = nil) {
        let r = part, t = r?.lowerBound ?? stage.grid(min(stage.time, max(0, p.duration - 0.5))), long = r?.long ?? (p.duration > 0.6 ? min(3, max(0.5, p.duration - t)) : 3), id = UUID()
        let ok = change(L("Add a text", "Přidat text"), still: true) { q in
            var o = Overlay(kind: .text(words ?? L("Your text", "Tvůj text")), start: t, duration: long)
            o.id = id
            o.style = look?.style ?? { var st = Overlay.defaultTextStyle; st.shadow = true; return st }()
            if q.captions?.cues.isEmpty == false { o.transform.y = -0.22 }   // out of the way of the captions
            (o.anim.inAnim, o.anim.inDur) = (.fade, 0.25)
            q.placeNewOverlay(&o)
            q.overlays.append(o)
            q.sortIn([id])
        }
        guard ok else { return }
        (newText, picked) = (id, [id])
        stage.pause()
        if stage.time < t + 0.3 || stage.time > t + long { stage.seek(min(t + 0.3, t + long / 2)) }
        if let r { sayOver(r, L("The text", "Text")) }
    }
}
