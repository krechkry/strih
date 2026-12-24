import SwiftUI
@testable import Bombocut

/// The right side: what is selected and what can be done with it, in tabs. With captions open it is their style. Nothing
/// selected: empty, unless something of the whole video was opened or a part is marked.
struct Inspector: View {
    let s: Session
    var body: some View {
        let p = s.p, ids = s.picked
        let several = s.kind == .mixed, looks = p.looks(ids, at: s.keyTime).filter { l in several || !(p.overlays.first { $0.id == l.id }?.isText ?? false) }
        VStack(spacing: 0) {
            if let x = s.pasting, let a = Session.worn { PastePart(s: s, a: a, x: x) }
            else if s.tab == .captions, !ids.isEmpty, ids == s.brought { StylesPanel(s: s).lit([.style]) }
            else if !several, let o = p.overlays.first(where: { ids.contains($0.id) && $0.isText }) {
                // (its colors and effects are set as on any picture)
                if s.shownPage == .adjust { LooksPart(s: s, all: p.looks([o.id], at: s.keyTime)) } else { TextPart(s: s, o: o).id(o.id) }
            }
            else if !looks.isEmpty { LooksPart(s: s, all: looks) }
            else if p.audio.contains(where: { ids.contains($0.id) }) { SoundPart(s: s, all: p.audio.filter { ids.contains($0.id) }) }
            else if let id = s.pickedCut, let j = p.joints.first(where: { $0.id == id }) { CutPart(s: s, j: j) }
            else if let t = s.opened { WholePart(s: s, tool: t) }
            else if s.tab == .captions || s.kind == .words { StylesPanel(s: s).lit([.style]) }
            else if let r = s.part { MarkedHead(s: s, r: r) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).environment(\.aim, s.aim)
    }
}

struct Head: View {
    let title: String
    var note: String?
    /// The things it is about: when they aren't in the picture now, it says so.
    var s: Session?, ids: Set<UUID> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.head).lineLimit(1)
            if let s { Away(s: s, ids: ids, note: note) } else if let note { Text(note).font(.small).foregroundStyle(Ink.soft).lineLimit(2) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// What is selected lies somewhere else than the playhead: a way to it. (A view of its own, it looks at the time.)
struct Away: View {
    let s: Session, ids: Set<UUID>, note: String?
    var body: some View {
        if !s.stage.playing, s.isAway(ids) {
            Button { s.show(ids) } label: {
                HStack(spacing: 4) { Text(L("Not in the picture now.", "Teď není v obraze.")).foregroundStyle(Ink.soft); Text(L("Show", "Ukázat")).foregroundStyle(Ink.pick).underline() }.font(.small)
            }.buttonStyle(.plain).help(L("The playhead goes to it", "Playhead na něj skočí"))
        } else if let note { Text(note).font(.small).foregroundStyle(Ink.soft).lineLimit(2) }
    }
}


/// Size, place and rotation, the same for a clip and for a text.
struct PlaceDials: View {
    let t: ClipTransform
    /// Of everything that is selected.
    var all: [ClipTransform] = []
    var whole = 1.0, usual = 1.0
    let live: (@escaping (inout Looks) -> Void) -> Void, keep: (String) -> () -> Void
    private func mix(_ get: (ClipTransform) -> Double) -> Bool { all.contains { abs(get($0) - get(t)) > 0.004 } }
    var body: some View {
        Dial(title: L("Size", "Velikost"), value: t.scale, range: 0.1...4 * whole, zero: usual, times: 100 / whole, unit: "%", mixed: mix(\.scale), live: { v in live { $0.transform.scale = v } }, done: keep(L("Size", "Velikost")))
        Dial(title: L("Sideways", "Do strany"), value: t.x, range: -1...1, zero: 0, unit: "%", mixed: mix(\.x), live: { v in live { $0.transform.x = v } }, done: keep(L("Move", "Posunout")))
        Dial(title: L("Up and down", "Nahoru a dolů"), value: t.y, range: -1...1, zero: 0, unit: "%", mixed: mix(\.y), live: { v in live { $0.transform.y = v } }, done: keep(L("Move", "Posunout")))
        Dial(title: L("Rotate", "Natočení"), value: t.rotation, range: -Double.pi...Double.pi, zero: 0, times: 180 / .pi, unit: "°", mixed: mix(\.rotation), live: { v in live { $0.transform.rotation = v } }, done: keep(L("Rotate", "Natočit")))
    }
}

/// A part of the video is marked and nothing is selected: tools work only there, and it says so.
struct MarkedHead: View {
    let s: Session, r: ClosedRange<Double>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(Ink.pick).frame(width: 4, height: 16)
                Text(L("Marked part", "Označený úsek")).font(.head)
                Spacer(minLength: 0)
                Text(r.long.length).font(.system(size: 13).monospacedDigit()).foregroundStyle(Ink.soft)
            }
            Text(L("With nothing selected, tools work only between In and Out. For the whole video, clear the marks.", "Když není nic vybrané, nástroje pracují jen mezi In a Out. Pro celé video označení zruš.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            Button(Act.markNone.title) { s.range = nil }.buttonStyle(Plain()).help(Act.markNone.hint())
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}
