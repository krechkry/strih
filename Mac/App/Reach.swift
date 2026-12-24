import SwiftUI
@testable import Bombocut

// What a tool works on, in the window: the rule itself is `Scope` (Mac/Edit), shared with Claude. Here is what the
// person sees of it. A tool that will only work in the marked stretch always says so before it is pressed.

extension Project {
    /// Where the clips are, for finding the marked stretch that belonged to it.
    var spanKey: [Double] { timingKey + [duration] }
}

extension Session {
    /// The marked stretch, as far as the video goes.
    var part: ClosedRange<Double>? { p.marked(range) }
    /// What a tool works on now: `some` of the picked things it can use, then the marked stretch, then everything.
    func scope(_ some: Set<UUID>) -> Scope { .rule(picked: some, marked: range, in: p) }

    /// An edit that takes time out of the marked stretch: it stays around what is left of it, and a step back returns it.
    @discardableResult
    func shortening(to new: ClosedRange<Double>?, _ edit: () -> Bool) -> Bool {
        let was = range, key = p.spanKey
        guard edit() else { return false }
        spans.updateValue(was, forKey: key)
        spans.updateValue(new, forKey: p.spanKey)
        range = new
        return true
    }

    /// An edit that moves footage in the marked stretch (transitions without spare footage): the stretch goes with it.
    func following(_ edit: () -> Bool) {
        guard let r = part else { _ = edit(); return }
        let was = p, key = p.spanKey
        guard edit(), p.spanKey != key else { return }
        let new = was.hull(r, in: p) ?? r
        spans.updateValue(range, forKey: key)
        spans.updateValue(new, forKey: p.spanKey)
        range = new
    }

    // MARK: Looks

    /// Picked clips and pictures a look can be put on.
    private var dressable: Set<UUID> {
        Set(p.clips.filter { picked.contains($0.id) && !$0.isGap }.map(\.id) + p.overlays.filter { picked.contains($0.id) && $0.takesFilter }.map(\.id) + pickedStacks.map(\.id))
    }
    /// The picked ones, otherwise the clip that is seen under the playhead.
    var atHand: Set<UUID> {
        let some = dressable
        return (some.isEmpty ? p.folded(Set([p.clip(seenAt: stage.time)?.clip.id].compactMap { $0 }), open: openStacks) : some).subtracting(p.locked)
    }
    /// Clips on any track that lie in the marked stretch.
    func pictures(in r: ClosedRange<Double>) -> [Clip] {
        let some = p.things(in: r).subtracting(p.locked)
        return p.footage.map(\.clip).filter { some.contains($0.id) }
    }
    /// What a tool for whole clips takes: the picked ones, those that lie in the marked stretch, or the one under the
    /// playhead.
    var aimed: Set<UUID> { coat.map { Set(pictures(in: $0).map(\.id)) } ?? atHand }
    /// The marked stretch, when nothing is picked that a look could go on. A look goes over it as an adjustment layer.
    var coat: ClosedRange<Double>? { scope(dressable).part }
    /// The layer that is over it now.
    var coatLayer: Overlay? { coat.flatMap { p.layer(over: $0, but: p.locked) } }
    /// What wears a look now: that is what the galleries show as chosen.
    var worn: [Looks] { coat == nil ? p.looks(aimed) : coatLayer.map { p.looks([$0.id]) } ?? [] }

    /// Changes the look of the marked stretch: of the layer over it, or of a new one.
    func dress(_ r: ClosedRange<Double>, _ what: String, _ body: @escaping (inout Looks) -> Void) {
        let new = UUID(), shut = p.locked, had = p.layer(over: r, but: shut) != nil
        guard change(what, still: true, { q in let id = q.coat(r, new: new, but: shut); q.eachLook([id], body) }), let o = p.layer(over: r, but: shut) else { return }
        picked = [o.id]
        come(into: r)
        guard !had else { return }
        Desk.shared.say(L("Only over the marked part, \(r.long.length). It is an adjustment layer, no clip was cut.", "Jen přes označený úsek, \(r.long.length). Je to vrstva úprav, žádný klip se nerozstříhal.")
            + (p.looks(in: r, but: o.id).isEmpty ? "" : L(" Another adjustment layer is there too, the two add up.", " Kousek úseku už jednu vrstvu úprav má, sčítají se.")))
    }
    /// The same, only to look at.
    func tryDress(_ r: ClosedRange<Double>, _ body: @escaping (inout Looks) -> Void) {
        let new = UUID(), shut = p.locked
        // (right after Out is marked the playhead stands on it, that is on the first frame behind the part)
        let edge = abs(stage.time - r.upperBound) < stage.frame * 1.5 ? stage.frame * 2 : 0
        preview(still: true) { q in
            let id = q.coat(r, new: new, but: shut)
            q.eachLook([id], body)
            if edge > 0, let k = q.overlays.firstIndex(where: { $0.id == id }) { q.overlays[k].duration += edge }
        }
    }
    /// A layer made for the marked stretch goes when nothing is left on it.
    func undress(_ ids: Set<UUID>, _ what: String, _ body: @escaping (inout Looks) -> Void) {
        let r = part, shut = p.locked
        change(what, still: true) { q in
            q.eachLook(ids, body)
            if let r, let o = q.layer(over: r, but: shut), ids.contains(o.id), o.filter == nil, o.fxs.isEmpty, o.effects == Effects(), o.opacity > 0.999 { q.overlays.removeAll { $0.id == o.id } }
        }
    }

    /// Cuts inside the marked stretch, for a transition when neither a cut nor a clip is picked. nil: it is for one cut.
    var cutsInPart: [Project.Joint]? {
        guard pickedCut == nil, let r = scope(Set(pickedClips.map(\.id) + pickedStacks.map(\.id))).part else { return nil }
        return cuts(in: r)
    }
    /// Cuts that are seen: those inside a closed Stack aren't.
    var openJoints: [Project.Joint] {
        let shut = p.stacks.filter { !openStacks.contains($0.id) }
        return shut.isEmpty ? p.joints : p.joints.filter { j in !shut.contains { $0.clipIDs.contains(j.id) && $0.clipIDs.contains(j.before.id) } }
    }
    func cuts(in r: ClosedRange<Double>) -> [Project.Joint] {
        openJoints.filter { $0.time > r.lowerBound + 0.02 && $0.time < r.upperBound - 0.02 && !p.lockedLane($0.lane) }
    }

    /// After something that belongs to whole clips was done for the marked stretch: so nobody wonders why it goes on past
    /// its edges.
    func sayWhole(_ ids: Set<UUID>, _ r: ClosedRange<Double>?) {
        guard let r, !ids.isEmpty else { return }
        let over = p.footage.contains { ids.contains($0.clip.id) && ($0.start < r.lowerBound - 0.05 || $0.end > r.upperBound + 0.05) }
        let n = Tongue.count(ids.count, ("clip", "clips"), ("klip", "klipy", "klipů"))
        Desk.shared.say(L("Done in the marked part: \(n).", "Hotovo v označeném úseku: \(n).") + (over ? L(" It always holds for the whole clip, also past the edges of the part.", " Platí to vždycky pro celý klip, i za okrajem úseku.") : ""))
    }

    /// The playhead comes where the new thing is seen.
    func come(into r: ClosedRange<Double>) {
        if stage.time < r.lowerBound + 0.05 || stage.time > r.upperBound - 0.05 { stage.seek(stage.grid(min(r.lowerBound + 0.5, (r.lowerBound + r.upperBound) / 2))) }
    }
    func sayOver(_ r: ClosedRange<Double>, _ what: String) {
        Desk.shared.say(L("\(what) is there for the whole marked part, \(r.long.length).", "\(what) je přes celý označený úsek, \(r.long.length)."))
    }

    // MARK: The talk

    /// What cutting by the text works on: the picked clips, the marked stretch, or everything.
    var talkScope: Scope { scope(speakers) }

    // MARK: Captions

    /// Picked clips and sounds somebody can speak in, on any track.
    var speakers: Set<UUID> {
        guard !picked.isEmpty else { return [] }
        let picked = p.inside(picked)
        let clips = p.footage.map(\.clip).filter { picked.contains($0.id) && !$0.still && $0.gifLoop == nil }.map(\.id)
        return Set(clips + p.audio.filter { picked.contains($0.id) && !$0.isRobo && $0.said != .music }.map(\.id))
    }

    enum Reach: CaseIterable { case all, part, picked }

    /// What the captions would be made of, and why they can't be (nil: they can).
    func captionScope(_ r: Reach) -> (scope: Scope, why: String?) {
        switch r {
        case .all:
            if p.duration <= 0 { return (.all, L("Put a shot on the timeline first.", "Nejdřív dej na timeline záběr.")) }
            return (.all, p.sounds(in: 0...p.duration) ? nil : L("There is no sound in the video.", "Ve videu není žádný zvuk."))
        case .part:
            guard let r = part else { return (.all, L("Mark it with \(Act.markIn.keyName) and \(Act.markOut.keyName) on the timeline.", "Označ ho na timeline klávesami \(Act.markIn.keyName) a \(Act.markOut.keyName).")) }
            return (.part(r), p.sounds(in: r) ? nil : L("There is no sound in it.", "Není v něm žádný zvuk."))
        case .picked:
            let ids = speakers
            guard !ids.isEmpty else {
                let some = !picked.isDisjoint(with: p.things) && kind != .words
                if p.audio.contains(where: { picked.contains($0.id) }) { return (.all, L("Nobody speaks in music.", "V hudbě nikdo nemluví.")) }
                return (.all, some ? L("What is selected has no sound.", "Co je vybrané, nemá zvuk.") : L("Select them on the timeline.", "Vyber je na timeline."))
            }
            let q = p.hearing(only: ids), loud = q.places(of: ids).contains { q.sounds(in: $0) }
            return (.picked(ids), loud ? nil : L("What is selected is muted.", "Co je vybrané, je ztlumené."))
        }
    }
    /// The one the rule says.
    var captionReach: Reach {
        switch scope(speakers) { case .all: .all; case .part: .part; case .picked: .picked }
    }
}

extension Scope {
    /// What it is only for, in words. nil: for everything.
    @MainActor var told: String? {
        switch self {
        case .all: nil
        case .part(let r): L("Only the marked part, ", "Jen označený úsek, ") + r.long.length
        case .picked(let ids): L("Only what is selected, ", "Jen to, co je vybrané, ") + Tongue.count(ids.count, ("clip", "clips"), ("klip", "klipy", "klipů"))
        }
    }
}

extension Scope {
    /// " in the marked part", for the end of the name of a button. Empty: everywhere.
    @MainActor var ending: String {
        switch self {
        case .all: ""
        case .part: L(" in the marked part", " v označeném úseku")
        case .picked(let ids): ids.count == 1 ? L(" in the selected clip", " ve vybraném klipu") : L(" in the selected clips", " ve vybraných klipech")
        }
    }
}

extension Double {
    /// A length: 4.4 s, 2:05 min
    var length: String { self < 59.95 ? secs : clock + " min" }
}

/// What the new captions are made of: everything, the marked part or the selected clips. The one the rule says is
/// chosen, another choice holds until something else is picked or marked.
struct ReachRows: View {
    let s: Session
    @Binding var own: Own?
    struct Own: Equatable { var reach: Session.Reach, picked: Set<UUID>, range: ClosedRange<Double>? }

    static func now(_ s: Session, _ own: Own?) -> Session.Reach {
        guard let own, own.picked == s.picked, own.range == s.range, s.captionScope(own.reach).why == nil else { return s.captionReach }
        return own.reach
    }

    var body: some View {
        let now = Self.now(s, own)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Session.Reach.allCases, id: \.self) { r in row(r, on: r == now) }
        }
        .padding(4).background(RoundedRectangle(cornerRadius: 9).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Ink.line))
        .accessibilityElement(children: .contain).accessibilityLabel(L("What to listen to", "Co poslechnout"))
    }

    private func name(_ r: Session.Reach) -> String {
        switch r { case .all: L("Whole video", "Celé video"); case .part: L("Marked part", "Označený úsek"); case .picked: L("Selected clips", "Vybrané klipy") }
    }
    private func size(_ r: Session.Reach) -> String {
        switch r {
        case .all: s.p.duration.length
        case .part: s.part?.long.length ?? ""
        case .picked: { n in n == 0 ? "" : Tongue.count(n, ("clip", "clips"), ("klip", "klipy", "klipů")) }(s.speakers.count)
        }
    }

    private func row(_ r: Session.Reach, on: Bool) -> some View {
        let why = s.captionScope(r).why
        return Button { own = Own(reach: r, picked: s.picked, range: s.range) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().strokeBorder(on ? Ink.pick : Ink.faint, lineWidth: on ? 4.5 : 1.5).frame(width: 14, height: 14).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(name(r)).font(.system(size: 13, weight: on ? .medium : .regular)).foregroundStyle(why == nil ? Ink.text : Ink.faint)
                        Spacer(minLength: 6)
                        Text(size(r)).font(.system(size: 12).monospacedDigit()).foregroundStyle(why == nil ? Ink.soft : Ink.faint)
                    }
                    if let why { Text(why).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Ink.raised : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(why != nil).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Everything about making captions: what of, in which language, and the button that says it.
struct MakeCaptions: View {
    let s: Session
    /// There are captions already.
    var again = false
    /// They come on another track, the captions that are there stay.
    var fresh = false
    var done: () -> Void = {}
    @State private var own: ReachRows.Own?

    var body: some View {
        let reach = ReachRows.now(s, own), it = s.captionScope(reach)
        VStack(alignment: .leading, spacing: 12) {
            ReachRows(s: s, own: $own)
            LanguageRow(s: s)
            if again { Text(loss(it.scope)).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            if fresh { Text(L("On a track of their own with their own style. The captions you have stay as they are.", "Na vlastní stopě a s vlastním stylem. Titulky, které máš, zůstanou, jak jsou.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            Button(name(reach)) { done(); s.words.begin(s, it.scope, fresh: fresh) }.buttonStyle(Main(big: !again, wide: true)).disabled(it.why != nil)
        }
    }

    private func name(_ r: Session.Reach) -> String {
        switch r {
        case .all: again ? L("Regenerate all captions", "Vytvořit znovu všechny titulky") : L("Make captions", "Udělat titulky")
        case .part: again ? L("Regenerate in the marked part", "Vytvořit znovu v označeném úseku") : L("Caption the marked part", "Titulky v označeném úseku")
        case .picked: again ? L("Regenerate for selected clips", "Vytvořit znovu pro vybrané klipy") : L("Caption the selected clips", "Titulky pro vybrané klipy")
        }
    }
    private func loss(_ x: Scope) -> String {
        guard x != .all else { return L("Your corrections will be replaced. One step back returns them.", "Tvoje opravy se přepíšou. Krok zpět je vrátí.") }
        let places = s.p.stretches(s.whole(x)), n = s.captions?.cues.filter { q in places.contains { Project.lies(q.start, q.end, in: $0) } }.count ?? 0
        if n == 0 { return L("There are no captions in it yet. The others stay as they are.", "Zatím v něm žádné titulky nejsou. Ostatní zůstanou, jak jsou.") }
        let verb = (2...4).contains(n) ? "Přepíšou" : "Přepíše"
        return L("Only \(Tongue.count(n, ("line", "lines"), ("", "", ""))) there will be replaced, also with your corrections. The others stay as they are.", "\(verb) se tam jen \(Tongue.count(n, ("", ""), ("titulek", "titulky", "titulků"))), i s tvými opravami. Ostatní zůstanou, jak jsou.")
    }
}
