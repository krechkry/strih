import XCTest
@testable import Bombocut

/// Project BPM: the typed-in tempo's grid, snapping to it and old projects without one.
final class TempoTests: XCTestCase {
    func testGridAt120WithOffset() {
        let t = ProjectTempo(bpm: 120, offset: 0.5)
        let m = t.marks(from: 0.5, to: 4.5)
        assertTimes(m.map(\.t), [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5], accuracy: 1e-9)
        // bars every 4 beats, from the first beat
        XCTAssertEqual(m.map(\.level), [2, 1, 1, 1, 2, 1, 1, 1, 2])
    }

    func testGridRunsBackBeforeTheFirstBeat() {
        let t = ProjectTempo(bpm: 120, offset: 0.5)
        let m = t.marks(from: 0, to: 0.6)
        assertTimes(m.map(\.t), [0.0, 0.5], accuracy: 1e-9)
        XCTAssertEqual(m.map(\.level), [1, 2])   // 0.0 is the 4th beat of the bar before
    }

    func testNoteValues() {
        let t = ProjectTempo(bpm: 120)
        assertTimes(t.times(from: 0, to: 4, note: 1), [0, 2, 4], accuracy: 1e-9)
        assertTimes(t.times(from: 0, to: 2, note: 2), [0, 1, 2], accuracy: 1e-9)
        let eighths = t.marks(from: 0, to: 1, note: 8)
        assertTimes(eighths.map(\.t), [0, 0.25, 0.5, 0.75, 1], accuracy: 1e-9)
        XCTAssertEqual(eighths.map(\.level), [2, 0, 1, 0, 1])
        // 3/4: a bar every 3 beats
        let waltz = ProjectTempo(bpm: 60, beatsPerBar: 3)
        XCTAssertEqual(waltz.marks(from: 0, to: 6).map(\.level), [2, 1, 1, 2, 1, 1, 2])
    }

    func testSnapToNearestBeat() {
        let t = ProjectTempo(bpm: 120, offset: 0.5)
        XCTAssertEqual(t.nearest(1.2), 1.0, accuracy: 1e-9)
        XCTAssertEqual(t.nearest(1.3), 1.5, accuracy: 1e-9)
        XCTAssertEqual(t.nearest(0.1), 0.0, accuracy: 1e-9)
        XCTAssertEqual(ProjectTempo(bpm: 100).nearest(10.31), 10.2, accuracy: 1e-9)
    }

    func testDecimalTempoAndLimits() {
        let t = ProjectTempo(bpm: 128.5)
        XCTAssertEqual(t.beat, 60 / 128.5, accuracy: 1e-12)
        XCTAssertEqual(ProjectTempo(bpm: 5).bpm, 20)
        XCTAssertEqual(ProjectTempo(bpm: 9000).bpm, 400)
        XCTAssertEqual(ProjectTempo(bpm: .nan).bpm, 120)
    }

    func testTidyOffsetKeepsTheGrid() {
        // a first beat at 5.3 s at 120 BPM (2 s bars) is the same grid as one at 1.3 s
        XCTAssertEqual(ProjectTempo.tidyOffset(5.3, bpm: 120, beatsPerBar: 4), 1.3, accuracy: 1e-9)
        XCTAssertEqual(ProjectTempo.tidyOffset(-0.5, bpm: 120, beatsPerBar: 4), 1.5, accuracy: 1e-9)
    }

    func testTapTempo() {
        var tap = TapTempo()
        XCTAssertNil(tap.tap(10))
        XCTAssertEqual(tap.tap(10.5)!, 120, accuracy: 1e-9)
        XCTAssertEqual(tap.tap(11.0)!, 120, accuracy: 1e-9)
        // a long pause starts over
        XCTAssertNil(tap.tap(20))
    }

    func testOldProjectLoadsWithoutTempo() throws {
        var p = Project(name: "Old")
        p.clips = []
        let data = try JSONEncoder().encode(p)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("tempo"), "a project without BPM writes no tempo key")
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertNil(back.tempo)
        // a file from before Project BPM (no key at all) opens the same
        let old = #"{"id":"6B1E3E57-5C4A-4C67-9D64-0B4C1B0B7A10","name":"Old","clips":[],"audio":[]}"#
        XCTAssertNil(try JSONDecoder().decode(Project.self, from: Data(old.utf8)).tempo)
    }

    func testTempoRoundTrips() throws {
        var p = Project(name: "Song")
        p.tempo = ProjectTempo(bpm: 128.5, offset: 0.25, beatsPerBar: 3, on: false, note: 8)
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.tempo, p.tempo)
        // only the tempo is required, the rest has defaults
        let short = try JSONDecoder().decode(ProjectTempo.self, from: Data(#"{"bpm":90}"#.utf8))
        XCTAssertEqual(short, ProjectTempo(bpm: 90))
    }

    func testGridDensityFollowsZoom() {
        let t = ProjectTempo(bpm: 120, note: 16)
        XCTAssertEqual(TempoGridView.least(t, pxPerSec: 200), 0)   // quarters 25 pt apart
        XCTAssertEqual(TempoGridView.least(t, pxPerSec: 20), 1)    // beats 10 pt apart
        XCTAssertEqual(TempoGridView.least(t, pxPerSec: 6), 2)     // bars 12 pt apart
        XCTAssertEqual(TempoGridView.least(t, pxPerSec: 2), 3)     // nothing
    }
}

private func assertTimes(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, "\(a) vs \(b)", file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, "\(a) vs \(b)", file: file, line: line) }
}
