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
                            detect: { _ in [log.id: .appleLog] })
        }
        for _ in 0..<200 where ask.asking == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(ask.asking, [.appleLog])
        XCTAssertFalse(cardUp, "the import card must be gone when the LOG question shows")
        ask.answer(convert, remember: remember)
        XCTAssertNil(ask.asking)
        return await job.value
    }

    func testConvertPutsLogNeutralOnTheLogClipOnly() async throws {
        let out = try await run(convert: true)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].filter?.id, "logNeutral")
        XCTAssertNotNil(FilterLibrary.def("logNeutral"))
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
        let out = await LogAsk().treat([log, normal], beforeAsking: { asked = true }, detect: { _ in [log.id: .appleLog] })
        XCTAssertFalse(asked)
        XCTAssertEqual(out[0].filter?.id, "logNeutral")
        XCTAssertNil(out[1].filter)
    }

    func testNoLogClipsNoQuestion() async throws {
        let (log, normal) = clips()
        var asked = false
        let out = await LogAsk().treat([log, normal], beforeAsking: { asked = true }, detect: { _ in [:] })
        XCTAssertFalse(asked)
        XCTAssertNil(out[0].filter)
    }

    /// An iPhone, a Sony and an ordinary clip in one import: one question about both log clips, each gets the
    /// conversion made for its own log (iOS 1.5.2 39).
    func testMixedImportGetsItsOwnConversions() async throws {
        let (iphone, normal) = clips()
        let sony = Clip(mediaFile: "C0001.MP4", sourceDuration: 8), wide = Clip(mediaFile: "C0002.MP4", sourceDuration: 8)
        let ask = LogAsk()
        let job = Task { @MainActor in
            await ask.treat([sony, normal, iphone, wide],
                            detect: { _ in [iphone.id: .appleLog, sony.id: .sLog3(.cine), wide.id: .sLog3(.full)] })
        }
        for _ in 0..<200 where ask.asking == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(ask.asking, [.sLog3(.cine), .appleLog, .sLog3(.full)])
        ask.answer(true, remember: false)
        let out = await job.value
        XCTAssertEqual(out.map { $0.filter?.id }, ["sLog3Neutral", nil, "logNeutral", "sGamut3Neutral"])
        for c in out { if let f = c.filter { XCTAssertNotNil(FilterLibrary.def(f.id)) } }
    }
}
