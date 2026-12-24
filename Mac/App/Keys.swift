import SwiftUI
@testable import Bombocut

extension Session {
    /// The one thing whose keyframes are at hand.
    var keyed: UUID? {
        guard picked.count == 1, let id = picked.first, !(p.clips.first { $0.id == id }?.isGap ?? false) else { return nil }
        return p.clips.contains { $0.id == id } || p.overlays.contains { $0.id == id && !$0.isAdjustment } || p.stack(named: id) != nil ? id : nil
    }
    /// The moment that changes of the picture belong to: the playhead, once something selected moves by keyframes.
    var keyTime: Double? { picked.contains { p.hasKeys($0) } ? stage.time : nil }

    /// None of them is in the picture now.
    func isAway(_ ids: Set<UUID>) -> Bool {
        let t = stage.time, all = spans(ids)
        return !all.isEmpty && !all.contains { t > $0.from - 0.001 && t < $0.to - 0.001 }
    }
    /// What is being changed comes to the playhead: elsewhere the change couldn't be seen.
    func show(_ ids: Set<UUID>) {
        guard !stage.playing, isAway(ids), let first = spans(ids).min(by: { $0.from < $1.from }) else { return }
        stage.seek(stage.grid(first.from + min(first.cut, first.to - first.from) / 2))
    }
    /// From when to when they are seen, `cut`: how long they come in.
    private func spans(_ ids: Set<UUID>) -> [(from: Double, to: Double, cut: Double)] {
        ids.compactMap { id in
            guard let a = p.clipStart(id), let d = p.clipAnywhere(id)?.duration ?? p.overlays.first(where: { $0.id == id })?.duration ?? p.stackLength(id) else { return nil }
            // (past the transition or the coming in, where it isn't seen yet)
            let comes = p.overlays.first { $0.id == id }.map { o in
                if case .sticker(let name, _) = o.kind, let x = Sticker(id: name) { return 2 * x.stillMoment }
                return o.anim.inAnim == .none ? 0 : 2 * o.anim.inDur + 0.04
            }
            return (a, a + d, comes ?? p.clipAnywhere(id)?.cut?.duration ?? 0)
        }
    }

    func toggleKey() {
        guard let id = keyed ?? atHand.first(where: { id in !p.overlays.contains { $0.id == id && $0.isAdjustment } }), let start = p.clipStart(id), let long = p.clipAnywhere(id)?.duration ?? p.overlays.first(where: { $0.id == id })?.duration ?? p.stackLength(id) else {
            return Desk.shared.say(L("Click a clip first.", "Nejdřív klikni na klip."), bad: true)
        }
        stage.pause()
        if picked != [id] { picked = [id] }
        if stage.time < start - 0.001 || stage.time > start + long - 0.001 { stage.seek(stage.grid(start)) }
        let t = stage.time, new = UUID()
        if let k = p.keyMarks(id).first(where: { abs($0.at - t) < 0.025 }) {
            change(L("Remove a keyframe", "Smazat keyframe"), still: true) { $0.removeKey(id, k.id) }
        } else {
            let first = !p.hasKeys(id)
            guard change(L("Add a keyframe", "Přidat keyframe"), still: true, { $0.addKey(id, at: t, key: new) }) else { return }
            if first { Desk.shared.say(L("Now move the playhead and change the clip there. It will move from one to the other.", "Teď posuň playhead a změň klip tam. Mezi keyframy se plynule přesune.")) }
        }
    }
    func stepKey(_ d: Int) {
        guard let id = keyed else { return }
        let all = p.keyMarks(id).map(\.at).sorted()
        if let t = d > 0 ? all.first(where: { $0 > stage.time + 0.025 }) : all.last(where: { $0 < stage.time - 0.025 }) { stage.pause(); stage.seek(stage.grid(t)) }
    }
}

/// The diamond next to Play, where the iPhone has it, and the way to the keyframes around.
struct KeyButtons: View {
    let s: Session
    var body: some View {
        if let id = s.keyed {
            let all = s.p.keyMarks(id), t = s.stage.playing && !all.isEmpty ? -1 : s.stage.time, here = all.contains { abs($0.at - t) < 0.025 }
            HStack(spacing: 0) {
                Button { s.toggleKey() } label: { Image(systemName: here ? "diamond.fill" : "diamond").font(.system(size: 13)).foregroundStyle(here ? Ink.pick : all.isEmpty ? Ink.soft : Ink.text) }.buttonStyle(Plain(bare: true))
                    .help(Act.keyframe.hint(here ? L("Remove this keyframe", "Smazat tenhle keyframe") : L("Keyframe: keep how it looks here and change it somewhere else", "Keyframe: zapamatuje si, jak to vypadá tady, a jinde to změníš")))
                    .accessibilityLabel(here ? L("Remove a keyframe", "Smazat keyframe") : L("Add a keyframe", "Přidat keyframe"))
                if !all.isEmpty {
                    step("chevron.left", -1, all.contains { $0.at < t - 0.025 }, L("Previous keyframe", "Předchozí keyframe"))
                    step("chevron.right", 1, all.contains { $0.at > t + 0.025 }, L("Next keyframe", "Další keyframe"))
                }
            }
        }
    }
    private func step(_ icon: String, _ d: Int, _ on: Bool, _ name: String) -> some View {
        Button { s.stepKey(d) } label: { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }.buttonStyle(Plain(bare: true)).disabled(!on && !s.stage.playing).help(name).accessibilityLabel(name)
    }
}

/// What the keyframes of the selected thing do. There from the first one on.
struct KeysPart: View {
    let s: Session, id: UUID
    var body: some View {
        let all = s.p.keyMarks(id).sorted { $0.at < $1.at }, t = s.stage.time
        if s.p.hasKeys(id) {
            // from which one the playhead is on its way
            let k = all.last { $0.at < t + 0.025 } ?? all.first
            Fold(tool: .keyframes, remove: { s.change(L("Without keyframes", "Bez keyframů"), still: true) { [t = s.stage.time] in $0.removeKeys(id, at: t) } }) {
                if all.count < 2 {
                    Text(L("Move the playhead and change size, place, colors or crop. The next keyframe comes by itself.", "Posuň playhead a změň velikost, místo, barvy nebo ořez. Další keyframe přibude sám."))
                        .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                } else if let k, k.id != all.last?.id {
                    let n = all.firstIndex(of: k)! + 1
                    Text(L("From keyframe \(n) to \(n + 1)", "Od keyframu \(n) ke keyframu \(n + 1)")).font(.small).foregroundStyle(Ink.soft)
                    PickRow(title: L("Movement", "Pohyb"), value: k.ease, all: [(.linear, L("Even", "Rovnoměrný")), (.smooth, L("Smooth", "Plynulý")), (.quad, L("Stronger", "Výraznější")), (.bezier, L("Strongest", "Nejvýraznější"))]) { v in ease(k, v, k.dir) }
                    if k.ease != .linear {
                        PickRow(title: L("Slows down", "Zpomalí"), value: k.dir ?? .both, all: [(.both, L("At both ends", "Na začátku i na konci")), (.in, L("At the start", "Na začátku")), (.out, L("At the end", "Na konci"))]) { v in ease(k, k.ease, v) }
                    }
                } else {
                    Text(L("After the last keyframe nothing moves any more.", "Za posledním keyframem už se nic nehýbe.")).font(.small).foregroundStyle(Ink.soft)
                }
            }
        }
    }
    private func ease(_ k: KeyMark, _ e: Ease, _ d: EaseDir?) { s.change(L("Movement between keyframes", "Pohyb mezi keyframy"), still: true) { $0.easeKey(id, k.id, e, d) } }
}
