import XCTest
@testable import Bombocut

/// The parts of the video: they stay with their clips through every edit.
final class VideoPartsTests: XCTestCase {
    private func clip(_ f: String, _ a: Double, _ b: Double) -> Clip { var c = Clip(mediaFile: f, sourceDuration: 100); (c.inPoint, c.outPoint) = (a, b); return c }
    /// Six clips of ten seconds, the parts begin at 0, 20 and 40.
    private func video() -> Project {
        var p = Project(name: "x")
        p.clips = ["a", "b", "c", "d", "e", "f"].map { clip($0, 10, 20) }
        p.parts = [VideoPart(name: "Úvod", color: 0, start: 0), VideoPart(name: "Rozhovor", color: 1, start: 20), VideoPart(name: "Závěr", color: 2, start: 40)]
        return p
    }
    private func said(_ p: Project) -> String { p.partSpans.map { "\($0.part.name) " + String(format: "%g-%g", ($0.part.start * 1000).rounded() / 1000, ($0.end * 1000).rounded() / 1000) }.joined(separator: ", ") }

    func testTheyHoldToTheirClips() throws {
        let was = video(), c = was.clips.map(\.id)
        func after(_ e: EditCommand..., want: String, line: UInt = #line) throws {
            var p = was
            for x in e { try p.apply(x) }
            XCTAssertEqual(said(p), want, line: line)
        }
        try after(.trim(clip: c[0], side: .end, to: 15), want: "Úvod 0-15, Rozhovor 15-35, Závěr 35-55")
        // the start of the clip a part begins with is still where it begins, longer or shorter
        try after(.trim(clip: c[2], side: .start, to: 13), want: "Úvod 0-20, Rozhovor 20-37, Závěr 37-57")
        try after(.trim(clip: c[2], side: .start, to: 5), want: "Úvod 0-20, Rozhovor 20-45, Závěr 45-65")
        try after(.delete(clip: c[2]), want: "Úvod 0-20, Rozhovor 20-30, Závěr 30-50")
        try after(.delete(clip: c[2]), .delete(clip: c[3]), want: "Úvod 0-20, Závěr 20-40")
        try after(.delete(clip: c[0]), .delete(clip: c[1]), want: "Rozhovor 0-20, Závěr 20-40")
        try after(.speed(clip: c[1], to: 2), want: "Úvod 0-15, Rozhovor 15-35, Závěr 35-55")
        // one clip goes elsewhere, its part stays with the others
        try after(.move(clip: c[2], after: c[5]), want: "Úvod 0-20, Rozhovor 20-30, Závěr 30-60")
        try after(.move(clip: c[5], after: nil), want: "Úvod 0-30, Rozhovor 30-50, Závěr 50-60")
        // the new one belongs to what is before it
        try after(.insert(media: "g", from: 0, to: 5, length: 9, after: c[1], new: UUID(), like: nil), want: "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
        try after(.insert(media: "g", from: 0, to: 5, length: 9, after: nil, new: UUID(), like: nil), want: "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
        try after(.split(clip: c[2], at: 14, new: UUID()), .trim(clip: c[2], side: .end, to: 12), want: "Úvod 0-20, Rozhovor 20-38, Závěr 38-58")
        try after(.volume(clip: c[2], to: 0), want: "Úvod 0-20, Rozhovor 20-40, Závěr 40-60")
    }

    func testAPartOfOneClipGoesWithIt() throws {
        var p = video()
        p.parts![2].start = 30      // Rozhovor is only the third clip
        try p.apply(.move(clip: p.clips[2].id, after: p.clips[5].id))
        XCTAssertEqual(said(p), "Úvod 0-20, Závěr 20-50, Rozhovor 50-60")
    }

    func testInsideAClip() throws {
        var p = video()
        p.parts![1].start = 24      // the footage c at 14
        var q = p
        try q.apply(.trim(clip: p.clips[2].id, side: .start, to: 12))
        XCTAssertEqual(said(q), "Úvod 0-22, Rozhovor 22-38, Závěr 38-58")
        q = p
        try q.apply(.cut(media: "c", from: 13, to: 16))
        XCTAssertEqual(said(q), "Úvod 0-23, Rozhovor 23-37, Závěr 37-57")
        q = p
        try q.apply(.speed(clip: p.clips[2].id, to: 2))
        XCTAssertEqual(said(q), "Úvod 0-22, Rozhovor 22-35, Závěr 35-55")
        q = p
        try q.apply(.trim(clip: p.clips[2].id, side: .end, to: 13))
        XCTAssertEqual(said(q), "Úvod 0-23, Rozhovor 23-33, Závěr 33-53")
        // the part is only the end of that clip, and it is cut off
        p.parts![2].start = 30
        q = p
        try q.apply(.trim(clip: p.clips[2].id, side: .end, to: 13))
        XCTAssertEqual(said(q), "Úvod 0-23, Závěr 23-53")
    }

    /// Edits of the hand, what lies only on higher tracks, and the way back.
    func testTheHandAndTheWayBack() throws {
        let was = video()
        var d = ProjectDoc(was)
        try d.change("x", settled: true) { $0.clips.remove(at: 1) }
        XCTAssertEqual(said(d.project), "Úvod 0-10, Rozhovor 10-30, Závěr 30-50")
        try d.undo()
        XCTAssertEqual(d.project.parts, was.parts)
        _ = try d.redo()
        XCTAssertEqual(said(d.project), "Úvod 0-10, Rozhovor 10-30, Závěr 30-50")
        // the hand changes the parts themselves
        try d.change("x", settled: true) { $0.movePart(was.parts![1].id, to: 12) }
        XCTAssertEqual(said(d.project), "Úvod 0-12, Rozhovor 12-30, Závěr 30-50")
        // from the phone, which knows nothing of them
        var phone = d.project
        phone.clips.remove(at: 0)
        d.takeChanges(from: phone)
        XCTAssertEqual(said(d.project), "Úvod 0-2, Rozhovor 2-20, Závěr 20-40")
        // nothing on V1
        var up = Project(name: "x")
        up.overlays = [0, 1, 2].map { TidyTests.shot(2, Double($0) * 10, 10) }
        up.normalizeOverlays()
        up.holdEnd(30)
        up.parts = [VideoPart(name: "A", start: 0), VideoPart(name: "B", start: 10), VideoPart(name: "C", start: 20)]
        let id = up.overlays[2].id
        try up.edit(settled: true) { p in for k in p.overlays.indices where p.overlays[k].id == id { p.overlays[k].start = 24 }; p.holdEnd(34) }
        XCTAssertEqual(said(up), "A 0-10, B 10-24, C 24-34")
    }

    func testMakingAndChangingThem() {
        var p = video()
        p.parts = nil
        let id = p.addPart(at: 20) { "Část \($0)" }!
        XCTAssertEqual(said(p), "Část 1 0-20, Část 2 20-60")
        XCTAssertNil(p.addPart(at: 20.05) { "\($0)" }, "one begins there")
        XCTAssertNil(p.addPart(at: 60) { "\($0)" })
        p.addPart(at: 40) { "Část \($0)" }
        XCTAssertEqual(Set(p.parts!.map(\.color)).count, 3)
        p.movePart(id, to: 100)
        XCTAssertEqual(said(p), "Část 1 0-39.8, Část 2 39.8-40, Část 3 40-60")
        p.movePart(id, to: 25)
        p.editPart(id) { $0.name = "Rozhovor"; $0.color = 5; $0.start = 3 }
        XCTAssertEqual(said(p), "Část 1 0-25, Rozhovor 25-40, Část 3 40-60")
        p.removePart(p.parts![0].id)
        XCTAssertEqual(said(p), "Rozhovor 0-40, Část 3 40-60")
        p.removePart(p.parts![1].id)
        p.removePart(p.parts![0].id)
        XCTAssertNil(p.parts)
    }

    func testSavedAndReadAgain() throws {
        let p = video()
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: try ProjectCoder.encode(p)).parts, p.parts)
        // a project nobody made parts in says nothing about them
        var q = p
        q.parts = nil
        XCTAssertFalse(String(decoding: try ProjectCoder.encode(q), as: UTF8.self).contains("\"parts\""))
    }

    /// Whatever happens: in order, inside the video, none without a name, and the way back exact.
    func testRandomEdits() throws {
        for n in 0..<200 {
            var g = Dice(700 + n)
            var p = Project(name: "x")
            p.clips = (0..<Int(g.within(3...9))).map { k in g.chance(0.15) ? Clip.gap(g.within(1...4)) : clip("m\(k % 4)", g.within(0...20), g.within(24...50)) }
            for _ in 0..<5 { p.addPart(at: g.within(0...p.duration)) { "P\($0)" } }
            var d = ProjectDoc(p)
            for _ in 0..<12 {
                let was = d.project
                guard let c = was.clips.filter({ !$0.isGap }).randomElement(using: &g) else { break }
                let e: EditCommand = switch Int(g.within(0...5.99)) {
                case 0: .delete(clip: c.id)
                case 1: .move(clip: c.id, after: was.clips.filter { $0.id != c.id }.randomElement(using: &g)?.id)
                case 2: .trim(clip: c.id, side: g.chance(0.5) ? .start : .end, to: g.within(c.inPoint...c.outPoint))
                case 3: .speed(clip: c.id, to: g.within(0.5...3))
                case 4: .split(clip: c.id, at: g.within(c.inPoint...c.outPoint), new: UUID())
                default: .cut(media: c.mediaFile, from: c.inPoint + 1, to: c.inPoint + 3)
                }
                guard (try? d.perform([e], what: "x")) != nil else { continue }
                let all = d.project.parts ?? [], long = d.project.duration
                XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.start < $1.start }, "\(n) \(e)")
                XCTAssertTrue(all.allSatisfy { $0.start >= 0 && $0.start < long }, "\(n) \(e) \(all.map(\.start)) of \(long)")
                XCTAssertTrue(Set(all.map(\.id)).isSubset(of: (was.parts ?? []).map(\.id)), "\(n)")
                XCTAssertEqual(all.count, d.project.partSpans.count, "\(n)")
                if case .volume = e { XCTAssertEqual(all, was.parts) }
                try d.undo()
                XCTAssertEqual(d.project.parts, was.parts, "\(n) back from \(e)")
                _ = try d.redo()
            }
        }
    }
}
