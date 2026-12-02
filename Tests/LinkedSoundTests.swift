import XCTest
@testable import Bombocut

/// Mac, block 28: every video's sound as a linked block on its own sound row (A1 = V1), and the one new field it
/// saves (`soundDetached`) stays backward compatible: projects from before open, projects with it open in builds
/// that don't know it (the key is just extra).
@MainActor
final class LinkedSoundTests: XCTestCase {
    private func clip(_ name: String, _ len: Double = 4) -> Clip {
        var c = Clip(mediaFile: name, sourceDuration: 10)
        c.aspect = 16.0 / 9
        c.outPoint = len
        return c
    }

    func testRowsV1FirstThenLayerRowsFromTheLowest() {
        var p = Project(name: "Rows")
        p.clips = [clip("a.mov"), clip("b.mov")]
        var top = Overlay(kind: .video(file: "c.mov", sourceDuration: 10, inPoint: 1), start: 2, duration: 3)
        top.track = 0
        var text = Overlay(kind: .text("Hi"), start: 0, duration: 2)
        text.track = 1
        var low = Overlay(kind: .video(file: "d.mov", sourceDuration: 10, inPoint: 0), start: 5, duration: 2)
        low.track = 2
        p.overlays = [top, text, low]
        let rows = p.linkedSoundRows()
        // V1, then the lowest video row (V2), then the top one (V4); the text row has no sound row
        XCTAssertEqual(rows.map(\.video), [TrackKey.main, "v2", "v4"])
        XCTAssertEqual(rows[0].items.map(\.start), [0, 4])
        XCTAssertEqual(rows[2].items.first?.from, 1)
        XCTAssertEqual(rows[2].items.first?.length ?? 0, 3, accuracy: 1e-9)
    }

    func testDetachedSoundIsNotListed() {
        var p = Project(name: "Detached")
        var a = clip("a.mov")
        a.soundDetached = true
        a.volume = 0
        p.clips = [a, clip("b.mov")]
        XCTAssertEqual(p.linkedSoundRows().first?.items.count, 1)
    }

    func testOldProjectsOpenAndTheFieldIsKept() throws {
        // a clip saved before block 28 has no soundDetached
        var old = clip("a.mov")
        let data = try JSONEncoder().encode(old)
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertNil(json["soundDetached"], "nothing new is written while it is off")
        json["soundDetached"] = nil
        let back = try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.soundDetached)
        // on: saved and read back
        old.soundDetached = true
        let again = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(again.soundDetached, true)
        var o = Overlay(kind: .video(file: "c.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 2)
        o.soundDetached = true
        XCTAssertEqual(try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o)).soundDetached, true)
    }

    func testDetachedStaysWhenMovingBetweenTracks() {
        var p = Project(name: "Move")
        var mid = clip("b.mov")
        mid.soundDetached = true
        mid.volume = 0
        p.clips = [clip("a.mov"), mid, clip("c.mov")]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = mid.id
        model.moveClipToLayer()
        XCTAssertEqual(model.project.overlays.first?.soundDetached, true)
        model.selectOverlay(model.project.overlays[0].id)
        model.moveOverlayToMainTrack()
        XCTAssertEqual(model.project.clips[1].soundDetached, true)
    }
}
