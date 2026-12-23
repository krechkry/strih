import AVFoundation
import XCTest
@testable import Bombocut

/// The stand-in for a clip that isn't on this device: a file left half written never stops a project from opening
/// (904fe4fd, 2026-12-23).
final class MissingClipTests: XCTestCase {
    private func plays(_ u: URL) async -> Bool {
        let tracks = try? await AVURLAsset(url: u).loadTracks(withMediaType: .video)
        return tracks?.isEmpty == false
    }

    func testAHalfWrittenLeftoverIsMadeAgain() async throws {
        let first = await MissingClip.url()
        let url = try XCTUnwrap(first)
        let whole = try Data(contentsOf: url)
        let ok = await plays(url)
        XCTAssertTrue(ok)
        // empty, cut off early, and cut off near the end
        for part in [0, 600, whole.count / 2, whole.count - 200] {
            try whole.prefix(part).write(to: url)
            let again = await MissingClip.url()
            XCTAssertEqual(again, url)
            let good = await plays(url)
            XCTAssertTrue(good, "leftover of \(part) of \(whole.count) bytes")
        }
    }
}
