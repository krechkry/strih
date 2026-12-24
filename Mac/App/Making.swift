import AVFoundation
import SwiftUI
@testable import Bombocut

/// Something that takes a while (a clip turned backwards). It shows how far it is and can be stopped, the rest of the
/// window works meanwhile.
@MainActor @Observable
final class Work {
    let name: String
    var part = 0.0
    @ObservationIgnored var task: Task<Void, Never>?
    init(_ name: String) { self.name = name }
}

struct WorkLine: View {
    let s: Session, w: Work
    var body: some View {
        HStack(spacing: 12) {
            Text(w.name).font(.body13).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
            Bar(part: w.part).frame(width: 130)
            Text("\(Int(w.part * 100)) %").font(.system(size: 12).monospacedDigit()).foregroundStyle(Ink.soft).frame(width: 40, alignment: .trailing)
            Button(L("Stop", "Zrušit")) { w.task?.cancel(); s.work = nil }.buttonStyle(Plain())
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Ink.line)).onTop("work")
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6).frame(maxWidth: 560)
    }
}

extension Session {
    func work(_ name: String, _ go: @escaping (Work) async throws -> Void) {
        guard work == nil else { return Desk.shared.say(L("One thing at a time: \(work!.name) isn't done yet.", "Jedno po druhém: \(work!.name) ještě není hotové."), bad: true) }
        let w = Work(name)
        work = w
        w.task = job {
            do { try await go(w) } catch is CancellationError {} catch { Desk.shared.say(inWords(error), bad: true) }
            if work === w { work = nil }
        }
    }

    // MARK: Duplicate

    /// The selected things once more, right after themselves on the same track, the rest of it makes room.
    func duplicate() {
        guard let ids = free(picked), !ids.isEmpty else { return }
        let stamp = UUID()
        func new(_ id: UUID) -> UUID { .made(from: id.uuidString, "copy", stamp.uuidString) }
        let ok = arrange(Tool.duplicate.name) { q in
            // (whole Stacks from the last one, so none pushes another that is still to come)
            for x in q.stacks.filter({ ids.contains($0.id) }).sorted(by: { (q.stackTime($0)?.start ?? 0) > (q.stackTime($1)?.start ?? 0) }) { q.doubleStack(x.id, new) }
            let some = q.clips.filter { ids.contains($0.id) && !$0.isGap }
            if let last = q.clips.lastIndex(where: { c in some.contains { $0.id == c.id } }) {
                let end = last + 1 < q.clips.count ? q.clipStarts[last + 1] : q.clipStarts[last] + q.clips[last].duration
                let copies = some.map { c -> Clip in
                    var n = c
                    n.id = new(c.id)
                    n.cut = nil
                    for k in n.keyframes.indices { n.keyframes[k].id = .made(from: n.id.uuidString, "key", String(k)) }
                    return n
                }
                let empty = q.emptyBehind(last)
                q.rippling(at: [end]) { q in
                    q.clips.insert(contentsOf: copies, at: last + 1)
                    for c in some { q.joinStack(new(c.id), with: c.id) }
                    // an empty place behind it is used first
                    let next = last + 1 + copies.count
                    if next < q.clips.count, q.clips[next].isGap { q.use(min(empty, copies.reduce(0) { $0 + $1.duration }), ofGap: next) }
                }
            }
            let up = q.picture.lanes.flatMap { l, some in some.filter { if case .layer = $0 { ids.contains($0.id) } else { false } }.map { (lane: l, piece: $0) } }
            if let end = up.map(\.piece.end).max() { q.paste(up, at: end, insert: true, fill: true, copy: stamp) }
            q.double(ids.intersection(q.audio.map(\.id)), new)
        }
        if ok { picked = Set(ids.map(new)).intersection(p.things) }
    }

    // MARK: Freeze

    /// The picture under the playhead held for two seconds, between the two halves of its clip.
    func freeze() {
        let now = stage.time, mine = p.inside(picked), under = p.footage.first { mine.contains($0.clip.id) && now >= $0.start && now < $0.end } ?? p.clip(seenAt: now)
        guard let c = under?.clip, let start = under?.start, !c.still else { return Desk.shared.say(L("Put the playhead on the moment of a clip you want to hold.", "Posuň playhead na okamžik klipu, který chceš zastavit."), bad: true) }
        guard free([c.id]) != nil else { return }
        let src = min(max(c.retime.source(atLocal: stage.time - start), c.inPoint), c.outPoint - 0.001)
        stage.pause()
        work(Tool.freeze.name) { [self] w in
            let frame = try await StillVideo.frame(of: Paths.mediaURL(c.mediaFile), at: src)
            try Task.checkCancellation()
            w.part = 0.4
            let film = try await StillVideo.make(from: frame)
            try Task.checkCancellation()
            Files.rename(film.lastPathComponent, Files.name(c.mediaFile) + L(", held", ", zastaveno"), made: true)
            var still = StillVideo.clip(film, size: CGSize(width: frame.width, height: frame.height), duration: StillVideo.defaultDuration)
            // it looks like the frame it came from
            still.staticLook = c.look(atSource: src)
            (still.filter, still.fill, still.mask, still.key, still.crop, still.volume) = (c.filter, c.fill, c.mask, c.key, c.crop(atSource: src), 0)
            let made = still, id = still.id
            let ok = arrange(Tool.freeze.name) { q in
                guard let x = q.footage.first(where: { $0.clip.id == c.id }) else { throw EditError(L("The clip is gone.", "Klip už tu není.")) }
                let at = x.start + min(max(0, x.clip.retime.local(atSource: src)), x.clip.duration)
                if q.index(c.id) != nil { try q.rippling(at: [at]) { try $0.hold(made, in: c.id, at: src) } } else { q.bring([made], at: at, lane: q.overlayLanes[c.id] ?? 2, insert: true) }
            }
            guard ok, !isAway else { return }
            picked = [id]
            if let at = p.footage.first(where: { $0.clip.id == id })?.start { stage.seek(at) }
        }
    }

    // MARK: Backwards

    /// The selected clips play backwards, or forwards again.
    func reverse() {
        let some = p.footage.map(\.clip).filter { picked.contains($0.id) && $0.canTurn }
        guard !some.isEmpty else { return }
        let back = some.filter { $0.reversed != nil }, on = some.filter { $0.reversed == nil }
        guard !on.isEmpty else {
            let ids = Set(back.map(\.id))
            change(Tool.reverse.name) { q in q.editClips(ids) { $0 = $0.unreversed() } }
            return
        }
        stage.pause()
        let all = on.reduce(0) { $0 + $1.outPoint - $1.inPoint }
        work(on.count == 1 ? L("Turning \(Files.name(on[0].mediaFile)) backwards", "Otáčím \(Files.name(on[0].mediaFile)) pozpátku") : L("Turning clips backwards", "Otáčím klipy pozpátku")) { [self] w in
            var turned: [UUID: (was: Clip, file: String, length: Double)] = [:], before = 0.0
            for c in on {
                let done = before, own = c.outPoint - c.inPoint
                let out = try await Reverser.reverse(Paths.mediaURL(c.mediaFile), from: c.inPoint, to: c.outPoint) { f in Task { @MainActor in w.part = (done + f * own) / all } }
                try Task.checkCancellation()
                turned[c.id] = (c, out.lastPathComponent, (try? await Media.probe(out).duration) ?? own)
                Files.rename(out.lastPathComponent, Files.name(c.mediaFile) + L(", backwards", ", pozpátku"), made: true)
                before += own
            }
            change(Tool.reverse.name) { q in
                try q.editClips(Set(turned.keys)) { c in
                    guard let t = turned[c.id] else { return }
                    // (cut to another part or already turned while this was being made)
                    guard c.mediaFile == t.was.mediaFile, abs(c.inPoint - t.was.inPoint) + abs(c.outPoint - t.was.outPoint) < 0.001 else {
                        throw EditError(L("The clip changed meanwhile. Try it once more.", "Klip se mezitím změnil. Zkus to ještě jednou."))
                    }
                    c = c.reversing(to: t.file, length: t.length)
                }
            }
        }
    }
}

extension Clip {
    /// It can play backwards: a real video.
    var canTurn: Bool { !isGap && !still && gifLoop == nil }
}
