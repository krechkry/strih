import XCTest
@testable import Bombocut

final class CaptionExportTests: XCTestCase {
    private func caps(_ cues: [CaptionCue], words: [CaptionWord]? = nil, caps: Bool = false) -> Captions {
        var style = CaptionStyle()
        style.caps = caps
        return Captions(language: "cs", words: words ?? cues.flatMap(\.words), cues: cues, style: style, templateID: nil)
    }

    private func cue(_ s: Double, _ e: Double, _ text: String) -> CaptionCue {
        var c = CaptionCue(start: s, end: e, text: text, words: [])
        c.setText(text)
        c.text = text
        return c
    }

    func testTimestamp() {
        XCTAssertEqual(CaptionExport.timestamp(0), "00:00:00,000")
        XCTAssertEqual(CaptionExport.timestamp(3725.5), "01:02:05,500")
        XCTAssertEqual(CaptionExport.timestamp(59.9996), "00:01:00,000")
        XCTAssertEqual(CaptionExport.timestamp(-1), "00:00:00,000")
    }

    /// Numbered blocks, CRLF, line breaks kept, Czech letters intact, sorted by time.
    func testSRTBlocks() {
        let c = caps([cue(2.5, 4, "a půl mega\nza Vetements"), cue(0.25, 2, "Žluťoučký kůň")])
        let srt = CaptionExport.srt(c, duration: 10)
        let want = "1\r\n00:00:00,250 --> 00:00:02,000\r\nŽluťoučký kůň\r\n\r\n"
            + "2\r\n00:00:02,500 --> 00:00:04,000\r\na půl mega\r\nza Vetements\r\n"
        XCTAssertEqual(srt, want)
        XCTAssertEqual(String(decoding: Data(srt.utf8), as: UTF8.self), srt)
    }

    /// CAPS style shows in the file; lines past the video's end are cut there or dropped.
    func testSRTCapsAndEnd() {
        let c = caps([cue(1, 3, "ahoj řeko"), cue(4.5, 6, "pryč")], caps: true)
        let srt = CaptionExport.srt(c, duration: 2)
        XCTAssertEqual(srt, "1\r\n00:00:01,000 --> 00:00:02,000\r\nAHOJ ŘEKO\r\n")
    }

    func testEmptyLinesSkipped() {
        let c = caps([cue(0, 1, " "), cue(1, 2, "jo")])
        XCTAssertEqual(CaptionExport.srt(c, duration: 5), "1\r\n00:00:01,000 --> 00:00:02,000\r\njo\r\n")
        XCTAssertEqual(CaptionExport.srt(caps([]), duration: 5), "")
    }

    /// Plain text: one line of words, the full stops a style hides come back for untouched lines, edits win.
    func testPlainText() {
        let words = [CaptionWord(text: "Ahoj,", start: 0, end: 0.5), CaptionWord(text: "lidi.", start: 0.5, end: 1),
                     CaptionWord(text: "Jak", start: 1.2, end: 1.5), CaptionWord(text: "se", start: 1.5, end: 1.7),
                     CaptionWord(text: "máte?", start: 1.7, end: 2)]
        // style hides commas and full stops: the cue shows the words without them
        let first = CaptionCue(start: 0, end: 1, text: "Ahoj lidi",
                               words: [CaptionWord(text: "Ahoj", start: 0, end: 0.5), CaptionWord(text: "lidi", start: 0.5, end: 1)])
        var second = CaptionCue(start: 1.2, end: 2, text: "", words: [])
        second.setText("Jak se\nmáš?")   // typed by hand
        let c = caps([first, second], words: words)
        XCTAssertEqual(CaptionExport.plainText(c), "Ahoj, lidi. Jak se máš?")
    }

    func testFileName() {
        XCTAssertEqual(CaptionExport.fileName(project: "My project"), "My project.srt")
        XCTAssertEqual(CaptionExport.fileName(project: "a/b: c", language: "English"), "a-b- c (English).srt")
        XCTAssertEqual(CaptionExport.fileName(project: "  "), "Captions.srt")
        XCTAssertEqual(CaptionExport.fileName(project: ".hidden"), "hidden.srt")
    }
}
