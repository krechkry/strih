import XCTest
@testable import Bombocut

/// Captions and the phone's memory: small phones are told apart, low memory stops captions with a message, and
/// the app being closed while captions were made is remembered for the captions panel.
final class SpeechMemoryTests: XCTestCase {
    private let gib: UInt64 = 1 << 30
    private let mib = 1024 * 1024

    override func tearDown() {
        SpeechMemory.listening(false)
        SpeechMemory.closedLastTime = false
        super.tearDown()
    }

    func testSmallPhones() {
        // iPhone XS / 13: 4 GB (iOS reports a little less), iPhone 15: 6 GB
        XCTAssertTrue(SpeechMemory.isSmall(4 * gib - 200 * (1 << 20)))
        XCTAssertTrue(SpeechMemory.isSmall(6 * gib))
        // 8 GB phones keep the model loaded and read four windows at once
        XCTAssertFalse(SpeechMemory.isSmall(7 * gib + gib / 2))
        XCTAssertEqual(SpeechEngine.chunkWorkers(memory: 4 * gib), 1)
        XCTAssertEqual(SpeechEngine.chunkWorkers(memory: 8 * gib), 4)
    }

    func testRoomForTheModel() {
        // not loaded yet: it needs more room than once loaded
        XCTAssertFalse(SpeechMemory.enough(free: 300 * mib, loaded: false))
        XCTAssertTrue(SpeechMemory.enough(free: 300 * mib, loaded: true))
        XCTAssertTrue(SpeechMemory.enough(free: 900 * mib, loaded: false))
        XCTAssertFalse(SpeechMemory.enough(free: 100 * mib, loaded: true))
        // iOS doesn't say (Simulator): go on
        XCTAssertTrue(SpeechMemory.enough(free: 0, loaded: false))
    }

    func testStopsOnlyWhenReallyLow() {
        XCTAssertTrue(SpeechMemory.tooLow(free: 80 * mib))
        XCTAssertFalse(SpeechMemory.tooLow(free: 400 * mib))
        XCTAssertFalse(SpeechMemory.tooLow(free: 0))
    }

    func testGuardedPassesResultsAndErrorsThrough() async throws {
        let v = try await SpeechMemory.guarded { 42 }
        XCTAssertEqual(v, 42)
        struct Boom: Error {}
        do {
            _ = try await SpeechMemory.guarded { () async throws -> Int in throw Boom() }
            XCTFail("should throw")
        } catch {
            XCTAssertTrue(error is Boom)
        }
    }

    func testLowMemoryHasAMessage() {
        XCTAssertFalse((SpeechMemory.LowMemory().errorDescription ?? "").isEmpty)
    }

    func testClosedWhileListeningIsRememberedOnce() {
        SpeechMemory.closedLastTime = false
        SpeechMemory.listening(true)
        // next launch: the mark is still there
        XCTAssertTrue(SpeechMemory.closedWhileListening())
        XCTAssertTrue(SpeechMemory.closedLastTime)
        // the mark is gone after that one look
        XCTAssertFalse(SpeechMemory.closedWhileListening())
    }

    func testFinishedListeningLeavesNoMark() {
        SpeechMemory.listening(true)
        SpeechMemory.listening(false)
        XCTAssertFalse(SpeechMemory.closedWhileListening())
    }
}
