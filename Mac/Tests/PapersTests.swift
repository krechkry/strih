import XCTest
@testable import Bombocut

/// Captions and what is said as files.
@MainActor
final class PapersTests: XCTestCase {
    func testVTT() {
        XCTAssertEqual(Papers.vtt("1\r\n00:00:01,500 --> 00:00:02,000\r\nVy & já, <3\r\n"), "WEBVTT\n\n1\n00:00:01.500 --> 00:00:02.000\nVy &amp; já, &lt;3\n")
        XCTAssertEqual([0, 65.9, 3725].map(Papers.clock), ["0:00", "1:05", "1:02:05"])
    }

    func testFiles() throws {
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("papers-" + UUID().uuidString)
        var d = EditTests.doc()
        let a = try Papers.save(d, ["srt", "vtt", "text", "transcript", "description"], text: " Popis ", to: to), b = try Papers.save(d, ["srt"], text: nil, to: to)
        XCTAssertEqual(a.map(\.lastPathComponent), ["Zkouška.srt", "Zkouška.vtt", "Zkouška text.txt", "Zkouška přepis.txt", "Zkouška popis.txt"])
        XCTAssertEqual(b.map(\.lastPathComponent), ["Zkouška 2.srt"])
        XCTAssertEqual(try String(contentsOf: a[4], encoding: .utf8), "Popis\n")
        XCTAssertTrue(try String(contentsOf: a[0], encoding: .utf8).contains("00:00:00,200 --> 00:00:04,800\r\nslovo0 slovo1"))
        XCTAssertTrue(try String(contentsOf: a[3], encoding: .utf8).hasPrefix("0:00  slovo0 slovo1"))
        XCTAssertThrowsError(try Papers.save(d, ["docx"], text: nil, to: to))
        XCTAssertThrowsError(try Papers.save(d, ["description"], text: nil, to: to))
        try d.perform(d.project.captionTracks[0].cues.map { .deleteCaption(line: $0.id) }, what: "bez")
        XCTAssertEqual(Delivery.free("a/b: c", "mp4", in: to).lastPathComponent, "a b  c.mp4")
    }

    func testSentences() throws {
        let d = EditTests.doc()
        let t = try Papers.sentences(d, "A1")
        XCTAssertTrue(t.hasPrefix("A1, words 1 to 20 of 20\n1-10 0:00 slovo0 slovo1"), t)
        XCTAssertTrue(try Papers.sentences(d, "A1", from: 3, to: 5).contains("(go on from word 6)"))
        XCTAssertThrowsError(try Papers.sentences(d, "A1", from: 30))
    }
}
