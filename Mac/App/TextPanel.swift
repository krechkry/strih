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
        Head(title: loc("Text"), note: L("Drag it in the picture to where you want it.", "V obraze ho chytni a dej, kam chceš."), s: s, ids: [o.id])
        PageTabs(s: s)
        Rows {
            Group {
                if page == .transform { place } else if page == .adjust {
                    let all = s.p.looks([o.id], at: s.keyTime)
                    CompositePart(s: s, all: all, live: live, set: set)
                    EffectsPart(s: s, all: all, live: live, set: set)
                } else {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(L("Your text", "Tvůj text"), text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...6).focused($typing)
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
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                        ForEach(TextLook.all) { l in
                            let on = l.fits(o.style)
                            Button { dress(l) } label: {
                                Text(l.name).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Ink.control))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Ink.pick : Ink.line, lineWidth: on ? 1.5 : 1)).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }.padding(14).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }.place(.style, round: 0)
                StyleEditor(style: o.style, text: true, live: { n in s.show([o.id]); s.preview(still: true) { q in edit(&q) { $0.style = n } } }, done: { s.keepPreview(L("Style of the text", "Vzhled textu"), still: true) })
                Fold(title: L("In and out", "Příchod a odchod")) {
                    PickRow(title: L("Comes in", "Přijde"), value: o.anim.inAnim, all: MotionAnim.texts) { v in s.change(L("Movement of the text", "Pohyb textu"), still: true) { q in edit(&q) { $0.anim.inAnim = v } } }
                    PickRow(title: L("Goes out", "Odejde"), value: o.anim.outAnim, all: MotionAnim.texts) { v in s.change(L("Movement of the text", "Pohyb textu"), still: true) { q in edit(&q) { $0.anim.outAnim = v } } }
                }
                }
            }
        }.id(page)
        .onChange(of: page) { write() }
        .onAppear { if case .text(let t) = o.kind { text = t }; if s.newText == o.id { s.newText = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(30))
                    typing = true
                    try? await Task.sleep(for: .milliseconds(60))
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            } }
        .onChange(of: s.aim) { _, a in if a?.tool == .words { typing = true } }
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
        s.change(L("Style of the text", "Vzhled textu"), still: true) { q in edit(&q) { o in var n = l.style; n.size = o.style.size; o.style = n } }
    }
}

/// Ready looks of a text, the same letters as the caption styles.
struct TextLook: Identifiable {
    let name: String, style: CaptionStyle
    var id: String { name }
    /// The text wears it now (its size is its own).
    func fits(_ s: CaptionStyle) -> Bool { var n = style; n.size = s.size; return n == s }
    @MainActor static var all: [TextLook] {
        func made(_ name: String, _ from: String?, _ change: (inout CaptionStyle) -> Void = { _ in }) -> TextLook {
            var st = Overlay.defaultTextStyle
            if let from, let t = Styles.shared.all.first(where: { $0.name == from }) {
                let c = t.style
                (st.fontName, st.fontWeight, st.caps, st.text) = (c.fontName, c.fontWeight, c.caps, c.text)
                (st.strokeWidth, st.stroke, st.shadow, st.shadowOpacity, st.shadowBlur, st.shadowDistance, st.shadowColor) = (c.strokeWidth, c.stroke, c.shadow, c.shadowOpacity, c.shadowBlur, c.shadowDistance, c.shadowColor)
                (st.box, st.boxColor, st.boxOpacity, st.boxRadius, st.boxTight, st.tracking) = (c.box, c.boxColor, c.boxOpacity, c.boxRadius, c.boxTight, c.tracking)
            }
            change(&st)
            return TextLook(name: name, style: st)
        }
        return [made(L("Plain", "Čistý"), nil), made(L("With shadow", "Se stínem"), nil) { $0.shadow = true }, made(L("In a box", "V rámečku"), nil) { $0.box = true; $0.boxTight = true; $0.boxColor = .black; $0.boxOpacity = 0.75 }]
            + ["Hype", "Comic", "Serif"].compactMap { n in Styles.shared.all.contains { $0.name == n } ? made(n, n) : nil }
    }
}
extension MotionAnim {
    static var texts: [(MotionAnim, String)] {
        [(.none, L("At once", "Hned")), (.fade, L("Fade", "Prolnutí")), (.pop, L("Pop", "Vyskočí")), (.slideUp, L("From below", "Zespodu")), (.slideDown, L("From above", "Shora")), (.slideLeft, L("From the right", "Zprava")), (.slideRight, L("From the left", "Zleva")), (.zoomIn, L("Zoom", "Zoom"))]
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
