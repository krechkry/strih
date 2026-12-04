import XCTest
@testable import Bombocut

/// A clip lifted from the main track into the layers keeps its subject tracking, but up there it is not used
/// (it would drag the whole layer to the subject's spot, against its pin). Back on the main track it works again.
final class OverlayTrackingTests: XCTestCase {
    private func tracking() -> Tracking {
        Tracking(samples: (0..<30).map { TrackSample(t: Double($0) / 10, x: 0.2 + Double($0) / 100, y: 0.5, w: 0.1, h: 0.2) })
    }

    func testSubjectTrackingKeptButNotUsedOnALayer() {
        var o = Overlay(kind: .video(file: "a.mp4", sourceDuration: 3, inPoint: 0), start: 0, duration: 3)
        o.tracking = tracking()
        XCTAssertNotNil(o.tracking?.curve())
        let store = OverlayStore()
        store.update([o], canvasAspect: 9.0 / 16)
        // nothing to move the layer with: no subject following up here
        XCTAssertNil(store.motion(o.id)?.track)
        // and it is still in the saved project
        let back = try! JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.tracking, o.tracking)
    }

    func testMainClipStillFollowsItsSubject() {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 3)
        c.tracking = tracking()
        XCTAssertNotNil(c.lookState.track)
    }
}
