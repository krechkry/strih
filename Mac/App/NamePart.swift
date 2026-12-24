import SwiftUI
@testable import Bombocut

/// The words and the look of a name on the picture. All names in a video look the same, so what is set here is set on all.
struct NameRows: View {
    let s: Session, o: Overlay
    @State private var name = ""
    @State private var title = ""
    @State private var wait: Task<Void, Never>?
    @State private var sent: [String] = []
    @FocusState private var typing: Int?

    private var there: [String] {
        guard let at = s.p.name(of: o.id) else { return ["", ""] }
        return [s.p.overlays[at.name].words, at.title.map { s.p.overlays[$0].words } ?? ""]
    }
    private static func plain(_ t: String) -> String { t.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func write() {
        wait?.cancel()
        let (n, t, id) = (name, title, o.id)
        guard let at = s.doc.project.name(of: id) else { return }
        let was = [s.doc.project.overlays[at.name].words, at.title.map { s.doc.project.overlays[$0].words } ?? ""]
        guard was != [n, t], !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return s.dropPreview() }
        // (a title that goes away hands over to its name, so this panel stays)
        if o.tag?.title == true, t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.picked = [s.doc.project.overlays[at.name].id] }
        s.change(L("Name", "Jmenovka"), still: true) { $0.retell(id, name: n, title: t) }
    }

    var body: some View {
        let look = s.p.nameLook, side = o.tag?.side ?? .left, many = s.p.names.count
        VStack(alignment: .leading, spacing: 10) {
            field(L("Name", "Jméno"), $name, 0)
            field(L("Who it is (can stay empty)", "Kdo to je (nemusí být)"), $title, 1)
            PickRow(title: L("Side", "Strana"), value: side, all: [(.left, L("Left", "Vlevo")), (.center, L("In the middle", "Uprostřed")), (.right, L("Right", "Vpravo"))]) { v in
                let id = o.id
                s.change(L("Side of the name", "Strana jmenovky"), still: true) { $0.turnName(id, to: v) }
            }
            if let d = s.p.nameDress {
                Dial(title: L("Up and down", "Nahoru a dolů"), value: d.bottom, range: 0.1...1, times: 100, unit: "%", live: { v in s.preview(still: true) { q in if var d = q.nameDress { d.bottom = v; q.dressNames(d) } } }, done: { s.keepPreview(L("Place of the names", "Místo jmenovek"), still: true) })
            }
            VStack(alignment: .leading, spacing: 6) {
                Choice(pick: Binding { look?.look } set: { v in if let v { dress(v, v == .plain ? nil : look?.look == v ? look?.color : nil) } }, all: [(.plain, L("Plain", "Čistá")), (.box, L("In a box", "S podkladem")), (.color, L("In color", "Barevná"))], wide: true)
                ColorRow(title: L("Color", "Barva"), color: look?.color ?? (look?.look == .box ? .white : look?.look == .plain ? .white : .lime), live: { c in s.preview(still: true) { $0.dressNames(look?.look ?? .plain, c) } }, done: { s.keepPreview(L("Look of the names", "Vzhled jmenovek"), still: true) })
                Text(many > 1 ? L("All \(many) names in the video look the same.", "Všechny jmenovky ve videu (\(many)) vypadají stejně.") : L("The next names will look like this one.", "Další jmenovky budou vypadat stejně.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            (name, title) = (there[0], there[1])
            guard s.newText == o.id else { return }
            s.newText = nil
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                typing = 0
                try? await Task.sleep(for: .milliseconds(60))
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
        }
        .onChange(of: typing) { _, on in if on != nil { Keys.writing = .init(id: o.id, leaves: false) { write() } } else { write(); Keys.wrote(o.id); if Self.plain(name).isEmpty { name = there[0] } } }
        .onChange(of: s.aim) { _, a in if a?.tool == .words { typing = 0 } }
        .onDisappear { wait?.cancel(); Keys.wrote(o.id) }
        // (a step back or Claude: the boxes say what the picture says)
        .onChange(of: there) { _, t in if t != [name, title].map(Self.plain), typing == nil || t != sent.map(Self.plain) { wait?.cancel(); (sent, name, title) = ([], t[0], t[1]) } }
    }
    private func field(_ t: String, _ v: Binding<String>, _ n: Int) -> some View {
        TextField(t, text: v).textFieldStyle(.plain).font(.system(size: 14, weight: n == 0 ? .semibold : .regular)).focused($typing, equals: n)
            .padding(.horizontal, 9).frame(height: 32).background(RoundedRectangle(cornerRadius: 8).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 8).stroke(typing == n ? Ink.pick : Ink.line))
            .accessibilityLabel(t).onSubmit { if n == 0 { typing = 1 } else { typing = nil } }.onExitCommand { typing = nil }
            .onChange(of: v.wrappedValue) {
                guard typing == n, there != [name, title] else { return }
                sent = [name, title]
                let (a, b, id) = (name, title, o.id)
                if !a.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.preview(still: true) { $0.retell(id, name: a, title: b, keep: true) } }
                wait?.cancel()
                wait = Task { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { write() } }
            }
    }
    private func dress(_ l: LowerThird.Look, _ c: RGBA?) { s.change(L("Look of the names", "Vzhled jmenovek"), still: true) { $0.dressNames(l, c) } }
}

extension Session {
    /// Somebody's name at the playhead, dressed like the names that are there, ready to be written. It lies where no
    /// captions and no face are.
    func addName() {
        let r = part, t = r?.lowerBound ?? stage.grid(min(stage.time, max(0, p.duration - 1)))
        guard let k = p.clips.indices.last(where: { p.clipStarts[$0] <= t + 0.001 }), p.duration > 0.6 else { return Desk.shared.say(L("Put a shot into the video first.", "Nejdřív dej do videa nějaký záběr."), bad: true) }
        // it stays while the same footage goes on, and is gone before somebody else comes
        var last = k
        while last + 1 < p.clips.count, p.clips[last + 1].mediaFile == p.clips[k].mediaFile { last += 1 }
        let room = p.clipStarts[last] + p.clips[last].duration - t, long = r?.long ?? (room > 1.5 ? min(4.5, room) : min(4.5, max(1, p.duration - t)))
        let there = p.names.map { p.overlays[$0.name] }.filter { $0.start < t + long - 0.05 && $0.end > t + 0.05 }
        let side: NameTag.Side = there.contains { $0.tag?.side == .left } ? .right : .left
        guard !there.contains(where: { $0.tag?.side == side || $0.tag?.side == .center }) else { return Desk.shared.say(L("There are names on both sides already.", "Na obou stranách už jmenovka je."), bad: true) }
        let c = p.clips[k], id = UUID(), spoken = doc.spoken
        let dress = p.nameDress ?? LowerThird.dress(.plain, for: p.canvas), free = p.names.isEmpty || p.namesAreFree(dress)
        let new = LowerThird(new: id, name: L("First and last name", "Jméno Příjmení"), title: L("Who it is", "Kdo to je"), clip: c.id, at: min(max(c.retime.source(atLocal: max(0, t - p.clipStarts[k])), c.inPoint), c.outPoint - 0.001), length: long, side: side, dress: dress)
        let ok = change(L("Add a name", "Přidat jmenovku"), still: true) { q in
            try q.apply(.lowerThird(new))
            guard free, var d = q.nameDress else { return }
            let best = q.bestSpot(d) { o in q.faces(during: o) { m in spoken.first { $0.media == m }.flatMap(Footage.known) } }
            if abs(best - d.bottom) > 0.001 { d.bottom = best; q.dressNames(d) }
        }
        guard ok else { return }
        (newText, picked, textPage) = (id, [id], .text)
        stage.pause()
        if stage.time < t + 0.7 || stage.time > t + long { stage.seek(min(t + 0.8, t + long / 2)) }
        if let r { sayOver(r, L("The name", "Jmenovka")) }
    }
}
