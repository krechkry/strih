import SwiftUI
@testable import Bombocut

// How things come and go: texts, clips, photos, GIFs and layers, and the start and the end of the video in black.

extension MotionAnim {
    /// The iPhone's ways, by what one sees.
    static var ways: [(MotionAnim, String)] {
        [(.none, L("At once", "Hned")), (.fade, L("Fade", "Prolnutí")), (.pop, L("Pop", "Vyskočí")), (.slideUp, L("Upwards", "Nahoru")), (.slideDown, L("Downwards", "Dolů")), (.slideLeft, L("To the left", "Doleva")), (.slideRight, L("To the right", "Doprava")),
         (.zoomIn, L("Zoom in", "Přiblížením")), (.zoomOut, L("Zoom out", "Oddálením"))]
    }
}

/// Two rows, each with its length.
struct MoveRows: View {
    typealias Edit = (inout AnimPair) -> Void
    let anim: AnimPair, long: Double
    /// An adjustment layer has no picture that could move.
    var fades = false
    let set: (@escaping Edit) -> Void, live: (@escaping Edit) -> Void, keep: () -> Void
    /// Shows it in the video, the way out or the way in.
    let play: (Bool) -> Void
    var body: some View {
        row(L("Comes in", "Přijde"), \.inAnim, \.inDur, false)
        row(L("Goes out", "Odejde"), \.outAnim, \.outDur, true)
    }
    @ViewBuilder private func row(_ title: String, _ kind: WritableKeyPath<AnimPair, MotionAnim>, _ length: WritableKeyPath<AnimPair, Double>, _ out: Bool) -> some View {
        let most = max(0.2, min(2, long / 2)), all = fades ? Array(MotionAnim.ways.prefix(2)) : MotionAnim.ways
        PickRow(title: title, value: fades && anim[keyPath: kind] != .none ? .fade : anim[keyPath: kind], all: all) { v in set { $0[keyPath: kind] = v }; play(out) }
        if anim[keyPath: kind] != .none {
            Dial(title: L("How long", "Jak dlouho"), value: min(anim[keyPath: length], most), range: 0.1...most, zero: 0.4, times: 1, unit: "s", digits: 1, live: { v in live { $0[keyPath: length] = v } }, done: { keep(); play(out) })
        }
    }
}

/// The same for clips, photos, GIFs and layers.
struct MovesPart: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    var body: some View {
        let some = all.filter { !$0.anim.isNone }, one = some.first ?? all[0], name = Tool.moves.name
        Fold(tool: .moves, remove: { s.drop(.moves) { [ids = Set(all.map(\.id))] in $0.eachLook(ids) { $0.anim = AnimPair() } } }, some: onSome(some.count, of: all.count)) {
            MoveRows(anim: one.anim, long: s.length(of: one.id), fades: s.picksLayer, set: { body in set(name) { body(&$0.anim) } }, live: { body in live { body(&$0.anim) } }, keep: { s.keepPreview(name, still: true) }) { s.playMove(one.id, out: $0) }
        }
    }
}

extension Session {
    /// Where a thing on any track begins and how long it lasts.
    private func span(_ id: UUID) -> (start: Double, long: Double)? {
        if let s = p.stacks.first(where: { $0.id == id }) { return p.stackTime(s).map { ($0.start, $0.end - $0.start) } }
        return p.footage.first { $0.clip.id == id }.map { ($0.start, $0.clip.duration) } ?? p.overlays.first { $0.id == id }.map { ($0.start, $0.duration) }
    }
    func length(of id: UUID) -> Double { span(id)?.long ?? 1 }

    /// The movement that was just picked, once.
    func playMove(_ id: UUID, out: Bool) {
        guard let (start, long) = span(id), let a = p.looks([id]).first?.anim, (out ? a.outAnim : a.inAnim) != .none else { return }
        let end = start + long, mid = start + long / 2
        if out { playOnce(max(start, end - a.outDur - 0.4), end, back: mid) } else { playOnce(start, min(end, start + a.inDur + 0.4), back: mid) }
    }

    /// This stretch once, then the playhead stands at `back`: to see what was just picked.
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

    /// The first clip of the video and the last one.
    var ends: (first: Clip, last: Clip)? {
        let some = p.clips.filter { !$0.isGap }
        return some.first.flatMap { a in some.last.map { (a, $0) } }
    }
    func isBlack(atEnd: Bool) -> Bool { ends.map { (atEnd ? $0.last.anim.outAnim : $0.first.anim.inAnim) == .fade } ?? false }
    /// The first clip comes out of black, or the last one goes into it. Once more: it doesn't.
    func black(atEnd: Bool) {
        guard let e = ends else { return }
        let id = atEnd ? e.last.id : e.first.id, on = isBlack(atEnd: atEnd), name = Self.blackName(atEnd)
        let ok = change(name, still: true) { q in
            q.editClips([id]) { c in if atEnd { (c.anim.outAnim, c.anim.outDur) = (on ? .none : .fade, 0.8) } else { (c.anim.inAnim, c.anim.inDur) = (on ? .none : .fade, 0.8) } }
        }
        guard ok else { return }
        if on { Desk.shared.say(name + L(": off.", ": vypnuto.")) } else { playMove(id, out: atEnd) }
    }
    static func blackName(_ atEnd: Bool) -> String { atEnd ? L("End in black", "Konec do černé") : L("Start from black", "Začátek z černé") }
}
