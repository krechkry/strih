import XCTest
@testable import Bombocut

/// The LOG question on import (iOS 1.5.2 31): the import card goes before the question shows, and the answer
/// lands on the new clips (Convert = the Log Neutral filter on the LOG ones only).
@MainActor
final class LogAskTests: XCTestCase {
    private var saved: String?

    override func setUp() async throws {
        saved = UserDefaults.standard.string(forKey: LogFootage.settingKey)
        LogFootage.choice = .ask
    }

    override func tearDown() async throws {
        if let saved { UserDefaults.standard.set(saved, forKey: LogFootage.settingKey) }
        else { UserDefaults.standard.removeObject(forKey: LogFootage.settingKey) }
    }

    private func clips() -> (log: Clip, normal: Clip) {
        (Clip(mediaFile: "log.mov", sourceDuration: 12), Clip(mediaFile: "normal.mov", sourceDuration: 5))
    }

    /// Runs `treat`, waits for the question, checks the card was gone by then, and answers it.
    private func run(convert: Bool, remember: Bool = false) async throws -> [Clip] {
        let (log, normal) = clips()
        let ask = LogAsk()
        var cardUp = true
        let job = Task { @MainActor in
            await ask.treat([log, normal], beforeAsking: { cardUp = false },
                            detect: { _ in [log.id] })
        }
        for _ in 0..<200 where ask.count == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(ask.count, 1)
        XCTAssertFalse(cardUp, "the import card must be gone when the LOG question shows")
        ask.answer(convert, remember: remember)
        XCTAssertNil(ask.count)
        return await job.value
    }

    func testConvertPutsLogNeutralOnTheLogClipOnly() async throws {
        let out = try await run(convert: true)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].filter?.id, "logNeutral")
        XCTAssertEqual(out[0].filter?.id, LogFootage.convertFilter)
        XCTAssertNotNil(FilterLibrary.def(LogFootage.convertFilter))
        XCTAssertNil(out[1].filter)
        XCTAssertEqual(LogFootage.choice, .ask)
    }

    func testDontConvertLeavesTheClipsFlat() async throws {
        let out = try await run(convert: false)
        XCTAssertNil(out[0].filter)
        XCTAssertNil(out[1].filter)
    }

    func testDontAskAgainKeepsTheAnswer() async throws {
        _ = try await run(convert: true, remember: true)
        XCTAssertEqual(LogFootage.choice, .convert)
        // no question any more: converted straight away, the card isn't touched
        let (log, normal) = clips()
        var asked = false
        let out = await LogAsk().treat([log, normal], beforeAsking: { asked = true }, detect: { _ in [log.id] })
        XCTAssertFalse(asked)
        XCTAssertEqual(out[0].filter?.id, "logNeutral")
        XCTAssertNil(out[1].filter)
    }

    func testNoLogClipsNoQuestion() async throws {
        let (log, normal) = clips()
        var asked = false
        let out = await LogAsk().treat([log, normal], beforeAsking: { asked = true }, detect: { _ in [] })
        XCTAssertFalse(asked)
        XCTAssertNil(out[0].filter)
    }
}
