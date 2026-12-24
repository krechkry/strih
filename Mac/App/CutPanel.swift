import SwiftUI
@testable import Bombocut

// MARK: A cut

/// A cut that was clicked on: its transition, or that there can be one.
struct CutPart: View {
    let s: Session, j: Project.Joint
    var body: some View {
        Head(title: j.cut?.name ?? L("Cut", "Střih"), note: L("Between \(Files.name(j.before.mediaFile)) and \(Files.name(j.after.mediaFile)).", "Mezi \(Files.name(j.before.mediaFile)) a \(Files.name(j.after.mediaFile))."))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let cut = j.cut { TransitionRows(s: s, ids: [j.id], cut: cut) } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Drag it to move it, the video stays as long as it is.", "Tažením ho posuneš, video zůstane stejně dlouhé.")).font(.small).foregroundStyle(Ink.soft)
                        Button(L("Add a transition", "Přidat přechod")) { s.use(.transition) }.buttonStyle(Plain())
                    }.padding(14)
                }
            }
        }
    }
}
/// `ids`: the cuts it is set on, `cut`: what the first of them has.
struct TransitionRows: View {
    let s: Session, ids: [UUID], cut: CutTransition
    var some: String?
    var body: some View {
        // (as long as the footage allows, the same as pulling its edge on the timeline)
        let pulls = s.doc.project.joints.filter { ids.contains($0.id) }.compactMap { JoinPull($0) }, one = pulls.first
        let least = pulls.map(\.least).max() ?? 0.1, most = max(least + 0.05, pulls.map(\.most).max() ?? 2.5), now = one?.seen(cut.duration) ?? cut.duration
        Fold(tool: .transition, remove: { off() }, some: some) {
            HStack { Button(cut.name) { s.use(.transition) }.buttonStyle(Plain()).help(L("Pick another one", "Vybrat jiný")); if ids.count == 1, s.pickedCut == nil { Text(L("at its start", "na začátku klipu")).font(.small).foregroundStyle(Ink.soft) } }
            Dial(title: L("Length", "Délka"), value: now, range: least...most, zero: 0.5, times: 1, unit: "s", digits: 1,
                 live: { v in s.peek { q in for x in pulls { var n = x.cut; n.duration = min(max(v, x.least), x.most); try q.setCut(x.joint.id, n) } } },
                 done: { s.keepPreview(L("Length of the transition", "Délka přechodu"), settled: true) })
            if let st = cut.style { CutStyleRows(s: s, ids: ids, style: st) }
            if let one, ids.count == 1, now > one.most - 0.02, let why = one.whyNoLonger { Text(why + ".").font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func off() {
        if ids.count == 1 { return s.transition(nil, at: ids[0]) }
        s.arrange(L("Transitions off", "Přechody pryč")) { [ids] q in let there = Set(q.joints.map(\.id)); for id in ids where there.contains(id) { try q.setCut(id, nil) } }
    }
}
