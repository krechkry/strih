import XCTest
@testable import Bombocut

/// Captions on long videos: how many windows the speech model reads at once, by the phone's memory.
final class SpeechWorkersTests: XCTestCase {
    private let gib: UInt64 = 1 << 30

    func testSmallPhonesReadOneWindowAtATime() {
        // iPhone 13 / 14 / 15: 4 or 6 GB (iOS reports a little less)
        XCTAssertEqual(SpeechEngine.chunkWorkers(memory: 4 * gib - 200 * (1 << 20)), 1)
        XCTAssertEqual(SpeechEngine.chunkWorkers(memory: 6 * gib), 1)
    }

    func testBigPhonesKeepFourWindows() {
        // iPhone 15 Pro / 16 / 16 Pro, iPads: 8 GB and more (iOS reports about 7.5 GiB)
        XCTAssertEqual(SpeechEngine.chunkWorkers(memory: 7 * gib + gib / 2), 4)
        XCTAssertEqual(SpeechEngine.chunkWorkers(memory: 16 * gib), 4)
    }

    func testConfigUsesThisDevice() {
        XCTAssertEqual(SpeechEngine.config.parallelChunkConcurrency, SpeechEngine.chunkWorkers())
    }
}
