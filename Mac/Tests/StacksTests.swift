import XCTest
@testable import Bombocut

/// Several things held together act as one on the timeline: they move, trim, split and copy as a whole.
final class StacksTests: XCTestCase {
    /// a0+10 b10+10 a20+10 on V1, a title at 12+3 on V2, music under all of it.
    private func start() -> (ProjectDoc, [UUID], UUID) {
        let d = EditTests.doc()
        return (d, d.project.clips.map(\.id), d.project.overlays[0].id)
    }
    private func go(_ d: inout ProjectDoc, _ body: @escaping (inout Project) throws -> Void) throws {
        try d.change("x", settled: true) { q in let was = q; try body(&q); q.captionTracks = q.captions(q.captionTracks, since: was); q.hear(since: was) }
        // everything holds together after any edit: neighbours only, nothing in two Stacks, clips as long as they are played
        let p = d.project
        var seen = Set<UUID>()
        for s in p.stacks {
            for id in s.clipIDs + s.layerIDs { XCTAssertTrue(seen.insert(id).inserted, "in one Stack only") }
            if let r = p.stackRange(s) { XCTAssertEqual(p.clips[r].map(\.id), s.clipIDs) }
            XCTAssertFalse(p.members(s).isEmpty)
        }
        let read = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(read.stacks.map(\.clipIDs), p.stacks.map(\.clipIDs))
        XCTAssertEqual(read.duration, p.duration, accuracy: 0.001, "the file plays as long")
    }
    private func shape(_ p: Project) -> String {
        func f(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() ? String(Int(r)) : String(r) }
        return p.picture.lanes.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { l, some in
            "V\(l) " + some.map { q in (q.clip(1).map { String($0.mediaFile.prefix(1)) } ?? "T") + "\(f(q.start))+\(f(q.length))" }.joined(separator: " ")
        }.joined(separator: " | ")
    }
    /// The first two clips and the title as one, with a move by keyframes from its start to its end.
    private func stacked() throws -> (ProjectDoc, [UUID], UUID, UUID) {
        var (d, c, t) = start()
        let id = UUID()
        try go(&d) { q in
            try q.stackUp([c[0], c[1], t], id: id)
            var a = Keyframe(t: 0, look: Look()), b = Keyframe(t: 20, look: Look())
            (a.look.transform.scale, b.look.transform.scale) = (1, 3)
            (a.ease, b.ease) = (.linear, .linear)
            q.stacks[0].keyframes = [a, b]
        }
        return (d, c, t, id)
    }
    private func scale(_ p: Project, _ t: Double) -> Double {
        guard let s = p.stacks.first(where: { s in p.stackTime(s).map { t >= $0.start && t < $0.end } == true }) else { return 1 }
        return s.look(at: t - p.stackTime(s)!.start).transform.scale
    }

    func testMadeOfAnything() throws {
        var (d, c, t) = start()
        let id = UUID()
        // a clip and a title over another one: the clips between come along
        try go(&d) { q in let r = try q.stackUp([c[0], t], id: id); XCTAssertTrue(r.reached) }
        XCTAssertEqual(d.project.stacks.map(\.id), [id])
        XCTAssertEqual(d.project.stacks[0].clipIDs, [c[0], c[1]])
        XCTAssertEqual(d.project.stacks[0].layerIDs, [t])
        XCTAssertEqual(d.project.members(d.project.stacks[0]), [c[0], c[1], t])
        // a click on anything in it means the whole of it, once it is open it doesn't
        XCTAssertEqual(d.project.folded([c[1]]), [id])
        XCTAssertEqual(d.project.folded([t, c[2]]), [id, c[2]])
        XCTAssertEqual(d.project.folded([t, id], open: [id]), [t])
        XCTAssertEqual(d.project.inside([id, c[2]]), [c[0], c[1], c[2], t])
        // another clip comes into it, its look stays
        try go(&d) { $0.stacks[0].opacity = 0.5 }
        try go(&d) { try $0.stackUp([id, c[2]], id: UUID()) }
        XCTAssertEqual(d.project.stacks.map(\.id), [id])
        XCTAssertEqual(d.project.stacks[0].clipIDs, c)
        XCTAssertEqual(d.project.stacks[0].opacity, 0.5)
        // out go only the ends and layers
        XCTAssertNotNil(d.project.whyStays(c[1]))
        try go(&d) { try $0.leaveStack(c[0]) }
        try go(&d) { try $0.leaveStack(t) }
        XCTAssertEqual(d.project.members(d.project.stacks[0]), [c[1], c[2]])
        try go(&d) { try $0.unstack(id) }
        XCTAssertTrue(d.project.stacks.isEmpty)
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 T12+3")
        // one thing is none, two layers alone are one
        XCTAssertThrowsError(try d.change("x", settled: true) { try $0.stackUp([c[0]], id: UUID()) })
        let two = UUID()
        try go(&d) { q in var o = Overlay(kind: .text("druhy"), start: 13, duration: 4); o.id = two; q.bring(o, lane: 3) }
        try go(&d) { try $0.stackUp([t, two], id: id) }
        XCTAssertTrue(d.project.stacks[0].isLayersOnly)
    }

    func testMovesAsOne() throws {
        var (d, c, t, id) = try stacked()
        let was = d.project
        try go(&d) { q in q.carry(all: q.inside([id]), by: 15) }
        // it lies over what was there, its title with it
        XCTAssertEqual(shape(d.project), "V1 b15+10 a25+10 | V2 T27+3".replacingOccurrences(of: "b15+10 a25+10", with: "a15+10 b25+10"))
        XCTAssertEqual(d.project.stacks[0].clipIDs, [c[0], c[1]])
        XCTAssertEqual(d.project.stacks[0].layerIDs, [t])
        XCTAssertEqual(scale(d.project, 25), scale(was, 10), accuracy: 0.001)
        // with gaps closed behind the last clip
        d = ProjectDoc(was)
        try go(&d) { q in q.tuck(q.inside([id]), after: c[2], before: nil, on: 1, up: 0) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 b20+10 | V2 T22+3")
        XCTAssertEqual(d.project.stacks[0].layerIDs, [t])
    }

    func testCopies() throws {
        var (d, c, t, id) = try stacked()
        let was = d.project, stamp = UUID()
        func name(_ id: UUID) -> UUID { .made(from: id.uuidString, "copy", stamp.uuidString) }
        try go(&d) { $0.doubleStack(id, name) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 b30+10 a40+10 | V2 T12+3 T32+3")
        XCTAssertEqual(d.project.stacks.count, 2)
        XCTAssertEqual(d.project.stacks.first { $0.id == name(id) }?.clipIDs, [name(c[0]), name(c[1])])
        XCTAssertEqual(d.project.stacks.first { $0.id == name(id) }?.layerIDs, [name(t)])
        XCTAssertEqual(scale(d.project, 30), scale(was, 10), accuracy: 0.001)
        // keyframes of the copy are its own
        XCTAssertTrue(Set(d.project.stacks[0].keyframes.map(\.id)).isDisjoint(with: d.project.stacks[1].keyframes.map(\.id)))
        // dragged with Option, and from the clipboard into another project
        d = ProjectDoc(was)
        try go(&d) { q in q.carry(all: q.inside([id]), by: 30, copy: stamp) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 a30+10 b40+10 | V2 T12+3 T42+3")
        XCTAssertEqual(d.project.stacks.count, 2)
        let some = was.picture.lanes.flatMap { l, x in x.filter { was.inside([id]).contains($0.id) }.map { (lane: l, piece: $0) } }
        var other = ProjectDoc(Project(name: "jiny"))
        try go(&other) { $0.paste(some, was.stacks, at: 0, insert: false, copy: stamp) }
        XCTAssertEqual(shape(other.project), "V1 a0+10 b10+10 | V2 T12+3")
        XCTAssertEqual(other.project.stacks.first?.id, name(id))
        XCTAssertEqual(scale(other.project, 10), scale(was, 10), accuracy: 0.001)
    }

    /// The copy of a clip alone out of a fast Stack is a clip of its own.
    func testACopyOfOneClip() throws {
        var (d, c, _, id) = try stacked()
        try go(&d) { $0.setStackSpeed(id, 2, close: true) }
        let stamp = UUID()
        try go(&d) { $0.carry([c[0]], by: 30, copy: stamp) }
        let n = d.project.clips.first { $0.id == .made(from: c[0].uuidString, "copy", stamp.uuidString) }
        XCTAssertEqual(n?.duration ?? 0, 5, accuracy: 0.001)
        XCTAssertEqual(d.project.stacks.count, 1)
    }

    func testSplit() throws {
        var (d, c, t, id) = try stacked()
        let was = d.project
        // through the second clip and the title
        try go(&d) { try $0.splitStack(id, at: 13) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+3 b13+7 a20+10 | V2 T12+1 T13+2")
        XCTAssertEqual(d.project.stacks.count, 2)
        XCTAssertEqual(d.project.stacks[0].clipIDs, [c[0], c[1]])
        XCTAssertEqual(d.project.stacks[0].layerIDs, [t])
        XCTAssertEqual(d.project.stacks[1].layerIDs.count, 1)
        for x in [1.0, 9, 12.9, 13.1, 19] { XCTAssertEqual(scale(d.project, x), scale(was, x), accuracy: 0.02, "nothing moves at \(x)") }
        // on a cut inside of it nothing is cut, the two just part
        d = ProjectDoc(was)
        try go(&d) { try $0.splitStack(id, at: 10) }
        XCTAssertEqual(shape(d.project), shape(was))
        XCTAssertEqual(d.project.stacks.map(\.clipIDs), [[c[0]], [c[1]]])
        XCTAssertEqual(d.project.stacks.map(\.layerIDs), [[], [t]])
        XCTAssertThrowsError(try d.change("x", settled: true) { try $0.splitStack(id, at: 25) })
        // the same edit makes the same things
        var (a, b) = (ProjectDoc(was), ProjectDoc(was))
        try go(&a) { try $0.splitStack(id, at: 13) }
        try go(&b) { try $0.splitStack(id, at: 13) }
        XCTAssertEqual(a.project.stacks, b.project.stacks)
    }

    /// The blade: a closed Stack is one thing, also when nothing is selected. An open one is cut like loose clips.
    func testTheBlade() throws {
        let (was, _, _, id) = try stacked()
        var d = was
        try go(&d) { try $0.cut([id], at: 13) }
        XCTAssertEqual(d.project.stacks.count, 2)
        XCTAssertEqual(d.project.audio.count, 1, "only the Stack was selected")
        d = was
        try go(&d) { try $0.cut([], at: 13) }
        XCTAssertEqual(d.project.stacks.count, 2)
        XCTAssertEqual(d.project.stacks.map(\.layerIDs.count), [1, 1])
        XCTAssertEqual(d.project.audio.count, 2)
        // on a cut inside of it: nothing else is there to cut, the Stack parts
        d = was
        try go(&d) { $0.audio = [] }
        try go(&d) { try $0.cut([], at: 10) }
        XCTAssertEqual(d.project.stacks.count, 2)
        d = was
        try go(&d) { try $0.cut([], at: 13, open: [id]) }
        XCTAssertEqual(d.project.stacks.count, 1)
        XCTAssertEqual(d.project.members(d.project.stacks[0]).count, 5, "both halves of the title stay in it")
        // selected but elsewhere: whatever lies under the playhead
        d = was
        try go(&d) { try $0.cut([id], at: 25) }
        XCTAssertEqual(d.project.stacks.count, 1)
        XCTAssertEqual(d.project.clips.count, 4)
    }

    func testTrimGoesThroughClips() throws {
        var (d, c, t, id) = try stacked()
        let was = d.project
        // 12 seconds off its start: the first clip is gone, the second and the title lost their beginning
        try go(&d) { $0.pull(id, leading: true, toLength: 7, close: true) }
        XCTAssertEqual(shape(d.project), "V1 b0+7 a7+10 | V2 T0+2")
        XCTAssertEqual(d.project.stacks[0].clipIDs, [c[1]])
        XCTAssertEqual(d.project.stacks[0].layerIDs, [t])
        XCTAssertEqual(scale(d.project, 1), scale(was, 14), accuracy: 0.001, "keyframes stay with the footage")
        // from the end, an empty place stays
        d = ProjectDoc(was)
        try go(&d) { $0.pull(id, leading: false, toLength: 13, close: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+3 a20+10 | V2 T12+1")
        XCTAssertEqual(scale(d.project, 11), scale(was, 11), accuracy: 0.001)
        // and back as far as there is footage
        try go(&d) { $0.pull(id, leading: false, toLength: 99, close: true) }
        XCTAssertEqual(d.project.stackTime(d.project.stacks[0])!.end, 45, accuracy: 0.001)
        // the first clip of an open one is trimmed: its keyframes stay on the same moments too
        d = ProjectDoc(was)
        try go(&d) { $0.pull(c[0], leading: true, toLength: 6, close: true) }
        XCTAssertEqual(scale(d.project, 3), scale(was, 7), accuracy: 0.001)
        XCTAssertEqual(shape(d.project), "V1 a0+6 b6+10 a16+10 | V2 T8+3")
    }

    /// What lies behind a Stack stays with its clips when the Stack gets longer or shorter.
    func testSpeed() throws {
        var (d, c, t, id) = try stacked()
        let behind = UUID()
        try go(&d) { q in
            var o = Overlay(kind: .text("za"), start: 22, duration: 2); o.id = behind
            q.bring(o, lane: 2)
        }
        let was = d.project, line = was.captionTracks[0].cues.last!
        for close in [true, false] {
            d = ProjectDoc(was)
            try go(&d) { $0.setStackSpeed(id, 2, close: close) }
            let at = close ? 10.0 : 20
            XCTAssertEqual(shape(d.project), "V1 a0+5 b5+5 a\(Int(at))+10 | V2 T6+1.5 T\(Int(at) + 2)+2")
            XCTAssertEqual(d.project.captionTracks[0].cues.last!.start, line.start + at - 20, accuracy: 0.02)
            XCTAssertEqual(d.project.stacks[0].layerIDs, [t])
            XCTAssertEqual(scale(d.project, 5), scale(was, 10), accuracy: 0.001)
            // slower: everything behind makes room (the empty place is used first)
            try go(&d) { $0.setStackSpeed(id, 0.5, close: close) }
            XCTAssertEqual(shape(d.project), "V1 a0+20 b20+20 a40+10 | V2 T24+6 T42+2")
            XCTAssertEqual(d.project.captionTracks[0].cues.last!.start, line.start + 20, accuracy: 0.02)
        }
        try go(&d) { try $0.unstack(id, close: true) }
        XCTAssertEqual(d.project.clips.first { $0.id == c[1] }!.duration, 10, accuracy: 0.001)
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 T12+3 T22+2")
    }

    /// An empty place inside a fast Stack stays as long as it is, whatever is edited after.
    func testAGapInAFastStack() throws {
        var (d, c, _) = start()
        let id = UUID()
        try go(&d) { $0.carry([c[2]], by: 4) }
        try go(&d) { try $0.stackUp([c[1], c[2]], id: id) }
        try go(&d) { $0.setStackSpeed(id, 2, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+5 a17+5 | V2 T12+3")
        for _ in 0..<3 { try go(&d) { $0.carry([c[0]], by: 0, up: 2) }; try go(&d) { $0.carry([c[0]], by: 0, up: -2) } }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+5 a17+5 | V2 T12+3")
    }

    /// Put between the clips of another Stack it stays itself, the other one parts.
    func testBetweenAnotherStack() throws {
        var (d, c, _) = start()
        let new = UUID(), one = UUID(), two = UUID()
        try go(&d) { q in
            var x = Clip(mediaFile: "c.mov", sourceDuration: 40), y = Clip(mediaFile: "c.mov", sourceDuration: 40)
            (x.id, y.id, x.outPoint, y.inPoint, y.outPoint) = (new, UUID(), 2, 2, 4)
            q.bring([x, y], at: 30, lane: 1, insert: false)
        }
        let y = d.project.clips.last { !$0.isGap }!.id
        try go(&d) { try $0.stackUp([c[0], c[1], c[2]], id: one) }
        try go(&d) { try $0.stackUp([new, y], id: two) }
        try go(&d) { $0.tuck([new, y], after: c[0], before: nil, on: 1, up: 0) }
        XCTAssertEqual(d.project.clips.filter { !$0.isGap }.map(\.id), [c[0], new, y, c[1], c[2]])
        XCTAssertEqual(d.project.stack(named: two)?.clipIDs, [new, y])
        XCTAssertEqual(d.project.stack(with: c[0])?.id, nil, "one clip with nothing done to it is no Stack")
        XCTAssertEqual(d.project.stack(with: c[1])?.clipIDs, [c[1], c[2]])
    }

    /// Everything goes out at once, music stays.
    func testOut() throws {
        var (d, _, _, id) = try stacked()
        try go(&d) { q in q.takeOut(q.inside([id]), close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10")
        XCTAssertTrue(d.project.stacks.isEmpty)
        _ = try d.undo()
        XCTAssertEqual(d.project.stacks.map(\.id), [id])
    }
}

extension StacksTests {
    /// Pauses out: the pieces of a clip hold together, those of a clip in a Stack stay in it.
    func testPiecesHoldTogether() throws {
        let was = EditTests.doc(), c = was.project.clips
        var d = was
        func pieces(_ x: Clip) -> [Clip] {
            var a = x, b = x
            a.outPoint = x.inPoint + 4
            (b.id, b.inPoint) = (UUID(), x.inPoint + 6)
            return [a, b]
        }
        let one = pieces(c[0]), last = pieces(c[2])
        try d.change("x", settled: true) { try $0.fall(c[0].id, into: one, stack: true) }
        XCTAssertEqual(d.project.stacks.map(\.clipIDs), [one.map(\.id)])
        XCTAssertEqual(d.project.duration, 28, accuracy: 0.001)
        let id = UUID()
        try d.change("x", settled: true) { try $0.stackUp([c[1].id, c[2].id], id: id) }
        try d.change("x", settled: true) { try $0.fall(c[2].id, into: last, stack: true) }
        XCTAssertEqual(d.project.stacks.count, 2)
        XCTAssertEqual(d.project.stack(named: id)?.clipIDs, [c[1].id] + last.map(\.id))
        // on a higher track they are layers that hold together
        d = was
        try d.change("x", settled: true) { $0.carry([c[0].id], by: 0, up: 2) }
        try d.change("x", settled: true) { try $0.fall(c[0].id, into: one, stack: true) }
        XCTAssertEqual(d.project.stacks.first?.isLayersOnly, true)
        XCTAssertEqual(d.project.stacks.first?.layerIDs.count, 2)
    }
}

extension StacksTests {
    /// What a model writes about Stacks.
    @MainActor
    func testCommandsOfAModel() async throws {
        var d = EditTests.doc()
        func run(_ json: String) async throws {
            let list = try JSONSerialization.jsonObject(with: Data("[\(json)]".utf8)) as! [[String: Any]]
            let i = try await EditInput.read(list, d, why: false)
            try d.perform(i.steps.map(\.command), what: "x")
        }
        try await run(#"{"do":"stack","things":["c1","c2","l1"],"as":"uvod"},{"do":"stack_look","stack":"uvod","opacity":0.5,"speed":2,"filter":"none"}"#)
        XCTAssertEqual(d.project.stacks.count, 1)
        XCTAssertEqual(d.project.stacks[0].opacity, 0.5)
        XCTAssertEqual(d.project.duration, 20, accuracy: 0.001)
        XCTAssertEqual(d.name(d.project.stacks[0].id), "g1")
        XCTAssertTrue(d.stackLines(d.project)[0].contains("in it c1 c2 l1: speed 2.00, opacity 0.50"), d.stackLines(d.project)[0])
        try await run(#"{"do":"unstack","stack":"g1"}"#)
        XCTAssertTrue(d.project.stacks.isEmpty)
        XCTAssertEqual(d.project.duration, 30, accuracy: 0.001)
        do { try await run(#"{"do":"stack","things":["c1","s1"]}"#); XCTFail("a sound doesn't go into it") } catch {}
    }
}

extension StacksTests {
    private func hand(_ d: inout ProjectDoc, open: Set<UUID>?, _ body: @escaping (inout Project) throws -> Void) throws {
        try d.change("x", settled: true) { q in Project.hand?.open = open; try body(&q) }
    }
    private func four() throws -> (ProjectDoc, [UUID], UUID) {
        var d = EditTests.doc()
        let new = UUID(), id = UUID()
        try d.change("x", settled: true) { q in
            q.overlays = []
            var x = Clip(mediaFile: "d.mov", sourceDuration: 40)
            (x.id, x.outPoint) = (new, 10)
            q.bring([x], at: 30, lane: 1, insert: false)
        }
        let c = d.project.clips.filter { !$0.isGap }.map(\.id)
        try d.change("x", settled: true) { try $0.stackUp([c[0], c[1]], id: id) }
        return (d, c, id)
    }

    /// Dragged away from an open Stack a clip leaves it, and nobody between is taken in.
    func testAClipCarriedAway() throws {
        var (d, c, id) = try four()
        try d.change("x", settled: true) { $0.setStackSpeed(id, 2, close: true) }
        try hand(&d, open: [id]) { $0.tuck([c[0]], after: c[3], before: nil, on: 1, up: 0) }
        XCTAssertEqual(d.project.clips.filter { !$0.isGap }.map(\.id), [c[1], c[2], c[3], c[0]])
        XCTAssertEqual(d.project.stack(with: c[1])?.clipIDs, [c[1]])
        XCTAssertNil(d.project.stack(with: c[0])); XCTAssertNil(d.project.stack(with: c[2]))
        XCTAssertEqual(d.project.clips.first { $0.id == c[0] }!.duration, 5, accuracy: 0.001, "as long as it was seen")
        // only changed places with its neighbour: it stays
        (d, c, id) = try four()
        try hand(&d, open: [id]) { $0.tuck([c[0]], after: c[1], before: nil, on: 1, up: 0) }
        XCTAssertEqual(d.project.stacks[0].clipIDs, [c[1], c[0]])
    }

    /// What is put into a closed Stack stays by itself, into an open one it joins.
    func testPutInTheMiddle() throws {
        let (was, c, id) = try four()
        for open in [false, true] {
            var d = was
            try hand(&d, open: open ? [id] : []) { $0.tuck([c[3]], after: c[0], before: nil, on: 1, up: 0) }
            XCTAssertEqual(d.project.clips.filter { !$0.isGap }.map(\.id), [c[0], c[3], c[1], c[2]])
            XCTAssertEqual(d.project.stack(with: c[3])?.id, open ? id : nil)
        }
        // over the middle of one of its clips: both rests of it stay in Stacks
        var d = was
        try hand(&d, open: []) { q in q.stacks[0].opacity = 0.5; q.carry([c[3]], by: -28) }
        XCTAssertNil(d.project.stack(with: c[3]))
        XCTAssertEqual(d.project.stacks.count, 2)
        XCTAssertTrue(d.project.clips.filter { $0.mediaFile != "d.mov" && !$0.isGap && $0.id != c[2] }.allSatisfy { d.project.stack(with: $0.id)?.opacity == 0.5 })
        // the same both times
        var e = was
        try hand(&e, open: []) { q in q.stacks[0].opacity = 0.5; q.carry([c[3]], by: -28) }
        XCTAssertEqual(d.project.stacks, e.project.stacks)
    }

    /// A clip that comes into a fast Stack gets shorter, what lies behind goes along.
    func testIntoAFastStack() throws {
        var (d, c, id) = try four()
        let title = UUID()
        try d.change("x", settled: true) { q in
            q.setStackSpeed(id, 2, close: true)
            var o = Overlay(kind: .text("za"), start: 22, duration: 2); o.id = title
            q.bring(o, lane: 2)
        }
        try d.change("x", settled: true) { try $0.stackUp([id, c[2]], id: UUID()) }
        XCTAssertEqual(d.project.clips.first { $0.id == c[2] }!.duration, 5, accuracy: 0.001)
        XCTAssertEqual(d.project.overlays.first { $0.id == title }!.start, 17, accuracy: 0.001)
        // clips of an open Stack put together with another one: it is the same Stack, nothing it did is lost
        XCTAssertEqual(d.project.stacks.map(\.id), [id])
        XCTAssertThrowsError(try d.change("x", settled: true) { try $0.stackUp([c[0], c[1]], id: UUID()) })
    }

    /// An empty place inside goes and travels with the whole of it.
    func testTheGapInsideTravels() throws {
        var (d, c, id) = try four()
        try hand(&d, open: [id]) { $0.pull(c[0], leading: false, toLength: 6, close: false) }
        var out = d
        try hand(&out, open: []) { q in q.takeOut(q.inside([id]), close: true) }
        XCTAssertEqual(out.project.duration, 20, accuracy: 0.001)
        try hand(&d, open: []) { q in q.tuck(q.inside([id]), after: c[3], before: nil, on: 1, up: 0) }
        XCTAssertEqual(d.project.duration, 40, accuracy: 0.001)
        XCTAssertEqual(d.project.stackLength(id)!, 20, accuracy: 0.001)
    }
}
