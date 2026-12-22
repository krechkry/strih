import XCTest
@testable import Bombocut

/// Free editing on the main track (Mac): empty places, lifting, overwriting, inserting, trimming without a ripple.
final class GapTests: XCTestCase {
    /// Clips one after another, each `lengths[k]` long, from the middle of 20 s of footage.
    private func project(_ lengths: [Double]) -> Project {
        var p = Project(name: "T")
        p.clips = lengths.enumerated().map { k, l in
            var c = Clip(mediaFile: "f\(k).mov", sourceDuration: 20)
            c.inPoint = 5; c.outPoint = 5 + l
            return c
        }
        return p
    }

    /// "0 2.0, - 1.0, 2 3.0": the file's number (or - for a gap) and the length.
    private func row(_ p: Project) -> String {
        p.clips.map { ($0.isGap ? "-" : String($0.mediaFile.dropFirst().dropLast(4))) + String(format: " %.1f", $0.duration) }
            .joined(separator: ", ")
    }

    func testLiftLeavesTheRestInPlace() {
        var p = project([2, 1, 3])
        let start = p.clipStarts[2]
        p.lift([p.clips[1].id])
        XCTAssertEqual(row(p), "0 2.0, - 1.0, 2 3.0")
        XCTAssertEqual(p.clipStarts[2], start, accuracy: 1e-6)
        // the one before it too: one gap, not two
        p.lift([p.clips[0].id])
        XCTAssertEqual(row(p), "- 3.0, 2 3.0")
        // the last one: nothing plays there any more, the video gets shorter
        p.lift([p.clips[1].id])
        XCTAssertEqual(row(p), "")
    }

    func testLiftUnderATitleKeepsTheVideoThatLong() {
        var p = project([2, 3])
        let o = Overlay(kind: .adjustment, start: 1, duration: 3)
        p.overlays = [o]
        p.lift([p.clips[1].id])
        XCTAssertEqual(row(p), "0 2.0, - 2.0")
        XCTAssertEqual(p.duration, 4, accuracy: 1e-6)
    }

    func testLiftWithTransitionsKeepsTimes() {
        var p = project([4, 4, 4])
        p.clips[1].cut = CutTransition(kind: .fade, duration: 1, handles: false)
        p.clips[2].cut = CutTransition(kind: .fade, duration: 1, handles: false)
        let s = p.clipStarts
        XCTAssertEqual(s[1], 3, accuracy: 1e-6)
        p.lift([p.clips[1].id])
        XCTAssertEqual(row(p), "0 4.0, - 2.0, 2 4.0")
        XCTAssertEqual(p.clipStarts[2], s[2], accuracy: 1e-6)
        XCTAssertNil(p.clips[2].cut)
    }

    func testMoveOverwritesAndLeavesAGap() {
        var p = project([2, 2, 2])
        let id = p.clips[0].id
        XCTAssertEqual(p.moveOver([id], by: 3), 3, accuracy: 1e-6)
        // 0 now runs 3 to 5: over the second half of 1 and the first half of 2
        XCTAssertEqual(row(p), "- 2.0, 1 1.0, 0 2.0, 2 1.0")
        XCTAssertEqual(p.clips[3].inPoint, 6, accuracy: 1e-6)
        // never before 0
        XCTAssertEqual(p.moveOver([id], by: -10), -3, accuracy: 1e-6)
        XCTAssertEqual(row(p), "0 2.0, 1 1.0, - 2.0, 2 1.0")
    }

    func testMoveInsideALongClipCutsItInTwo() {
        var p = project([10, 1])
        let id = p.clips[1].id, long = p.clips[0].id
        p.moveOver([id], by: -7)   // 10...11 to 3...4
        XCTAssertEqual(row(p), "0 3.0, 1 1.0, 0 6.0")
        XCTAssertEqual(p.clips[0].id, long)
        XCTAssertNotEqual(p.clips[2].id, long)
        XCTAssertEqual(p.clips[2].inPoint, 9, accuracy: 1e-6)
    }

    func testMoveTwoTogetherKeepsTheirTransition() {
        var p = project([2, 4, 4, 2])
        p.clips[2].cut = CutTransition(kind: .fade, duration: 1, handles: false)
        let ids = Set([p.clips[1].id, p.clips[2].id])
        p.moveOver(ids, by: 6)
        XCTAssertEqual(row(p), "0 2.0, - 6.0, 1 4.0, 2 4.0")
        XCTAssertNotNil(p.clips[3].cut)
        XCTAssertEqual(p.clipStarts[3], 11, accuracy: 1e-6)
    }

    func testInsertMovesTheRestOn() {
        var p = project([4, 2])
        var new = Clip(mediaFile: "f9.mov", sourceDuration: 10)
        new.outPoint = 1
        XCTAssertEqual(p.insert([new], at: 1), 1, accuracy: 1e-6)
        XCTAssertEqual(row(p), "0 1.0, 9 1.0, 0 3.0, 1 2.0")
        XCTAssertEqual(Set(p.clips.map(\.id)).count, 4)
        // on a cut: nothing is cut in two
        var q = project([4, 2])
        q.insert([new], at: 4)
        XCTAssertEqual(row(q), "0 4.0, 9 1.0, 1 2.0")
    }

    func testOverwriteKeepsTheLength() {
        var p = project([4, 2])
        var new = Clip(mediaFile: "f9.mov", sourceDuration: 10)
        new.outPoint = 2
        p.overwrite([new], at: 3)
        XCTAssertEqual(row(p), "0 3.0, 9 2.0, 1 1.0")
        XCTAssertEqual(p.duration, 6, accuracy: 1e-6)
        // past the end: an empty place up to it
        p.overwrite([new], at: 7)
        XCTAssertEqual(row(p), "0 3.0, 9 2.0, 1 1.0, - 1.0, 9 2.0")
    }

    func testEdgeLeavesAGapAndGoesOverTheNeighbour() {
        var p = project([4, 4])
        let a = p.clips[0].id, b = p.clips[1].id
        XCTAssertTrue(p.setEdge(a, leading: false, to: 3))
        XCTAssertEqual(row(p), "0 3.0, - 1.0, 1 4.0")
        XCTAssertTrue(p.setEdge(b, leading: true, to: 5))
        XCTAssertEqual(row(p), "0 3.0, - 2.0, 1 3.0")
        XCTAssertEqual(p.clips[2].inPoint, 6, accuracy: 1e-4)
        XCTAssertTrue(p.setEdge(a, leading: false, to: 6))
        XCTAssertEqual(row(p), "0 6.0, 1 2.0")
        XCTAssertEqual(p.duration, 8, accuracy: 1e-4)
        // all the way over the neighbour: it goes
        XCTAssertTrue(p.setEdge(b, leading: true, to: 0))
        XCTAssertEqual(row(p), "1 8.0")
        // never further than its footage (5 s before its start)
        var q = project([8, 4])
        XCTAssertTrue(q.setEdge(q.clips[1].id, leading: true, to: 0))
        XCTAssertEqual(row(q), "0 3.0, 1 9.0")
        XCTAssertEqual(q.clips[1].inPoint, 0, accuracy: 1e-3)
    }

    func testPartKeepsASpeedCurve() {
        var c = Clip(mediaFile: "f.mov", sourceDuration: 10)
        c.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.5, v: 3), SpeedPoint(t: 1, v: 1)]
        let d = c.duration
        let a = c.part(from: 0, to: d / 3)!, b = c.part(from: d / 3, to: d)!
        XCTAssertEqual(a.duration + b.duration, d, accuracy: 0.02)
        XCTAssertEqual(a.outPoint, b.inPoint, accuracy: 1e-6)
    }

    func testAGapNeedsNoFileAndSavesWithTheProject() throws {
        var p = project([2, 1, 3])
        p.lift([p.clips[1].id])
        XCTAssertEqual(p.mediaFiles, ["f0.mov", "f2.mov"])
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertTrue(back.clips[1].isGap)
        XCTAssertTrue(back.clips[1].isOff)
        XCTAssertEqual(back.clips[1].duration, 1, accuracy: 1e-6)
    }
}
