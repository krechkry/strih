import XCTest
@testable import Bombocut

/// The gyro in the edits a model writes.
final class GyroCommandTests: GyroFilmCase {
    /// The words a model says, and what it reads back.
    @MainActor func testWritten() async throws {
        let c = clip(try await film(110, focal: 40, written: false, blind: 50..<56), 110.0 / 30)
        var p = Project(name: "Gyro")
        p.clips = [c]
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        var d = ProjectDoc(p)
        func edit(_ x: [String: Any]) async throws -> [String] {
            let r = try await EditInput.read([x], d, why: false)
            try d.perform(r.steps.map(\.command), what: "x")
            return r.notes
        }
        let said = try await edit(["do": "steady", "clip": "c1"])
        XCTAssertTrue(said.contains { $0.contains("by the gyro on") }, "\(said)")
        XCTAssertTrue(DocText(doc: d).timeline(d.project).contains("by the gyro on"))
        XCTAssertEqual(d.project.clips[0].stabilization?.gyro?.by, .auto)
        _ = try await edit(["do": "steady", "clip": "c1", "by": "gyro", "focal": 40, "calm": 0.4])
        XCTAssertEqual(d.project.clips[0].stabilization?.gyro?.by, .gyro)
        XCTAssertEqual(d.project.clips[0].stabilization?.gyro?.typed, 40)
        XCTAssertEqual(d.project.clips[0].stabilization?.steady.calm, 0.4)
        _ = try await edit(["do": "steady", "clip": "c1", "by": "picture"])
        XCTAssertEqual(d.project.clips[0].stabilization?.motion?.isGyro, false)
        for bad: [String: Any] in [["do": "steady", "clip": "c1", "by": "wind"], ["do": "steady", "clip": "c1", "focal": -4]] {
            do { _ = try await edit(bad); XCTFail("\(bad)") } catch {}
        }
    }
}
