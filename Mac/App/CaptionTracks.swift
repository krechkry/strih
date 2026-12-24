import SwiftUI
@testable import Bombocut

/// Which captions the panel works with, and the ways to another track: two languages, or two looks in one video.
struct CaptionTracksRow: View {
    let s: Session
    @State private var translates = false
    @State private var fresh = false
    var body: some View {
        let all = s.p.captionTracks, now = min(s.track, max(0, all.count - 1))
        HStack(spacing: 6) {
            Menu {
                ForEach(all.indices, id: \.self) { k in
                    Button { s.pickTrack(k) } label: { if k == now { Label(name(k), systemImage: "checkmark") } else { Text(name(k)) } }
                }
                Divider()
                Button(L("New track from the sound…", "Nová stopa ze zvuku…")) { fresh = true }
                Button(L("New track from an SRT file…", "Nová stopa ze souboru SRT…")) { s.loadSRT(.fresh) }
                if all.count > 1 {
                    Divider()
                    Button(L("Delete the track \(name(now))", "Smazat stopu \(name(now))")) { s.dropTrack(now) }
                }
            } label: { Pull(text: name(now)) }.menuStyle(.button).buttonStyle(Plain()).fixedSize().accessibilityLabel(L("Caption track", "Stopa titulků"))
                .help(L("Which captions you work with, and new ones next to them", "Se kterými titulky pracuješ, a další vedle nich"))
                .popover(isPresented: $fresh, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L("New track from the sound", "Nová stopa ze zvuku")).font(.head)
                        MakeCaptions(s: s, fresh: true) { fresh = false }
                    }.padding(16).frame(width: 320)
                }
            if all.indices.contains(now), all[now].isOff { Text(L("hidden", "vypnuté")).font(.small).foregroundStyle(Ink.faint) }
            Spacer(minLength: 0)
            Button(L("Translate…", "Přeložit…")) { translates = true }.buttonStyle(Plain(on: translates)).disabled(s.translating.runs || all.isEmpty)
                .popover(isPresented: $translates, arrowEdge: .bottom) { TranslateCard(s: s) { translates = false } }
                .onChange(of: s.wantsTranslate) { _, v in if v { translates = true; s.wantsTranslate = false } }
                .onAppear { if s.wantsTranslate { translates = true; s.wantsTranslate = false } }
        }
    }
    private func name(_ k: Int) -> String { s.p.captionName(k) }
}

/// Where the lines of an SRT file go.
struct LoadSRTItems: View {
    let s: Session
    var body: some View {
        Button(L("Instead of these captions…", "Místo těchhle titulků…")) { s.loadSRT(.instead) }
        Button(L("Add to these captions…", "Přidat k těmhle titulkům…")) { s.loadSRT(.more) }
        Button(L("On a track of its own…", "Na vlastní stopu…")) { s.loadSRT(.fresh) }
    }
}

/// Words of a line in a style with big and small ones: a click makes a word big or small.
struct BigWords: View {
    let s: Session, q: CaptionCue
    var body: some View {
        let big = CaptionStyle.bigWords(q.words.map(\.text), marks: q.words.map(\.big))
        VStack(alignment: .leading, spacing: 3) {
            Flow(gap: 4) {
                ForEach(Array(q.words.enumerated()), id: \.offset) { k, w in
                    Button { s.words(L("Big words", "Velká slova")) { $0.toggleBig(cue: q.id, word: k) } } label: {
                        Text(w.text).font(.system(size: 11.5, weight: big[k] ? .bold : .regular)).foregroundStyle(big[k] ? Ink.text : Ink.soft)
                            .padding(.horizontal, 7).frame(height: 21).background(RoundedRectangle(cornerRadius: 5).fill(big[k] ? Ink.raised : Ink.back))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(big[k] ? Ink.pick : Ink.line)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(big[k] ? .isSelected : [])
                }
            }
            Text(L("Click a word to make it big or small.", "Kliknutím slovo zvětšíš nebo zmenšíš.")).font(.small).foregroundStyle(Ink.faint)
        }
    }
}

/// Things in a row that goes on in the next one.
struct Flow: Layout {
    var gap: CGFloat = 6
    private func rows(_ w: CGFloat, _ v: Subviews) -> (places: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, most: CGFloat = 0, out: [CGPoint] = []
        for s in v {
            let z = s.sizeThatFits(.unspecified)
            if x > 0, x + z.width > w { (x, y, high) = (0, y + high + gap, 0) }
            out.append(CGPoint(x: x, y: y))
            x += z.width + gap
            (high, most) = (max(high, z.height), max(most, x - gap))
        }
        return (out, CGSize(width: most, height: y + high))
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews v: Subviews, cache: inout ()) -> CGSize { rows(p.width ?? 400, v).size }
    func placeSubviews(in r: CGRect, proposal p: ProposedViewSize, subviews v: Subviews, cache: inout ()) {
        for (s, at) in zip(v, rows(r.width, v).places) { s.place(at: CGPoint(x: r.minX + at.x, y: r.minY + at.y), proposal: .unspecified) }
    }
}

extension Session {
    func pickTrack(_ k: Int) { (track, picked) = (k, []) }
    func dropTrack(_ k: Int) {
        guard p.captionTracks.indices.contains(k) else { return }
        let name = p.captionName(k)
        guard change(L("Delete a caption track", "Smazat stopu titulků"), still: true, { p in
            guard p.captionTracks.indices.contains(k) else { return }
            p.captionTracks.remove(at: k)
            p.activeCaption = max(0, min(p.activeCaption, p.captionTracks.count - 1))
        }) else { return }
        (track, picked) = (max(0, min(k, p.captionTracks.count - 1)), [])
        Desk.shared.say(L("The track \(name) is deleted. One step back returns it.", "Stopa \(name) je smazaná. Krok zpět ji vrátí."))
    }
    /// What Delete in the menus takes away: only one of more tracks.
    var dropName: String { p.captionTracks.count > 1 ? L("Delete the track \(p.captionName(min(track, p.captionTracks.count - 1)))", "Smazat stopu \(p.captionName(min(track, p.captionTracks.count - 1)))") : L("Delete all captions", "Smazat všechny titulky") }
    /// The card with languages, from a menu or from Find.
    func translate() { tab = .captions; byText = false; wantsTranslate = true }
}
