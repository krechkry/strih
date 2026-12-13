import XCTest
@testable import Bombocut

/// Bombo dances (iOS 1.5 06): animated stickers that loop on the beat.
final class BomboDanceTests: XCTestCase {
    func testOneLoopIsFourBeatsAt132() {
        XCTAssertEqual(BomboDance.deadpanWave.loop, 20.0 / 11.0, accuracy: 1e-12)
        XCTAssertEqual(BomboDance.armWave.loop, 40.0 / 11.0, accuracy: 1e-12)    // the arm wave: 8 beats
    }

    func testSpeedFollowsTheProjectTempo() {
        XCTAssertEqual(BomboDance.speed(for: nil), 1)
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 132)), 1, accuracy: 1e-9)
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 120)), 120.0 / 132, accuracy: 1e-9)
        // half or double tempo: the dance stays near the speed it was drawn at
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 66)), 1, accuracy: 1e-9)
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 256)), 128.0 / 132, accuracy: 1e-9)
        // the grid switched off: as drawn
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 90, on: false)), 1)
    }

    func testLoopEndsLandOnTheBeatAtTheProjectTempo() {
        let speed = BomboDance.speed(for: ProjectTempo(bpm: 100))
        let ends = GifLoop.ends(origin: 0, loop: BomboDance.squat.loop, rate: speed, from: 0, to: 10)
        let beat = 60.0 / 100
        for e in ends { XCTAssertEqual((e / beat).rounded(), e / beat, accuracy: 1e-9) }
    }
}
