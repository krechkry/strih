import XCTest
@testable import Bombocut

final class CaptionImportTests: XCTestCase {
    private let basic = "1\n00:00:01,000 --> 00:00:02,500\nAhoj řeko\n\n2\n00:00:03,000 --> 00:00:04,000\nDruhý řádek\n"

    func testSeconds() {
        XCTAssertEqual(CaptionImport.seconds("01:02:05,500"), 3725.5)
        XCTAssertEqual(CaptionImport.seconds("01:02:05.500"), 3725.5)
        XCTAssertEqual(CaptionImport.seconds("1:02:05.5"), 3725.5)
        XCTAssertEqual(CaptionImport.seconds("02:05,250"), 125.25)
        XCTAssertEqual(CaptionImport.seconds("00:00:07"), 7)
        XCTAssertNil(CaptionImport.seconds("00:61:00,000"))
        XCTAssertNil(CaptionImport.seconds("ahoj"))
        XCTAssertNil(CaptionImport.seconds(""))
    }

    func testBasic() throws {
        let cues = try CaptionImport.parse(basic)
        XCTAssertEqual(cues, [.init(start: 1, end: 2.5, text: "Ahoj řeko"), .init(start: 3, end: 4, text: "Druhý řádek")])
    }

    /// Comma or full stop before the milliseconds, both work.
    func testDotTimes() throws {
        let cues = try CaptionImport.parse("1\n00:00:01.000 --> 00:00:02.500\nAhoj\n")
        XCTAssertEqual(cues, [.init(start: 1, end: 2.5, text: "Ahoj")])
    }

    func testCRLFAndBOM() throws {
        let text = "\u{FEFF}" + basic.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(try CaptionImport.parse(text).map(\.text), ["Ahoj řeko", "Druhý řádek"])
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(basic.utf8)
        XCTAssertEqual(CaptionImport.decode(data), basic)
    }

    func testMultiLineAndExtraBlankLines() throws {
        let text = "\n\n1\n00:00:01,000 --> 00:00:03,000\nPrvní řádek\n<i>druhý řádek</i>\n\n\n\n2\n00:00:04,000 --> 00:00:05,000 X1:40 X2:600\n{\\an8}Nahoře\n\n"
        let cues = try CaptionImport.parse(text)
        XCTAssertEqual(cues.map(\.text), ["První řádek\ndruhý řádek", "Nahoře"])
        XCTAssertEqual(cues[1].end, 5)
    }

    /// No blank line between blocks, missing numbers, a block with an unreadable time: the rest still comes in.
    func testLooseBlocks() throws {
        let text = "00:00:01,000 --> 00:00:02,000\nBez čísla\n2\n00:00:02,000 --> 00:00:03,000\nBez mezery\n\n3\n00:00:xx --> 00:00:05,000\nRozbitý čas\n\n4\n00:00:06,000 --> 00:00:07,000\nKonec"
        let cues = try CaptionImport.parse(text)
        XCTAssertEqual(cues.map(\.text), ["Bez čísla", "Bez mezery", "Konec"])
    }

    func testUTF8() {
        let s = "1\n00:00:01,000 --> 00:00:02,000\nŽluťoučký kůň úpěl ďábelské ódy\n"
        XCTAssertEqual(CaptionImport.decode(Data(s.utf8)), s)
    }

    /// Old Czech files are Windows-1250: the accents must come back right.
    func testWindows1250() throws {
        let s = "1\n00:00:01,000 --> 00:00:02,000\nŽluťoučký kůň úpěl ďábelské ódy\n"
        let data = try XCTUnwrap(s.data(using: .windowsCP1250))
        XCTAssertNil(String(data: data, encoding: .utf8))
        XCTAssertEqual(CaptionImport.decode(data), s)
        XCTAssertEqual(try CaptionImport.parse(CaptionImport.decode(data)!).first?.text, "Žluťoučký kůň úpěl ďábelské ódy")
    }

    func testUTF16() {
        let s = "1\n00:00:01,000 --> 00:00:02,000\nČau\n"
        let data = Data([0xFF, 0xFE]) + s.data(using: .utf16LittleEndian)!
        XCTAssertEqual(CaptionImport.decode(data), s)
    }

    func testBrokenFiles() {
        XCTAssertThrowsError(try CaptionImport.parse("Tohle není titulkový soubor.\nVůbec.")) {
            XCTAssertEqual($0 as? CaptionImport.Failure, .notSRT)
        }
        XCTAssertThrowsError(try CaptionImport.parse("")) { XCTAssertEqual($0 as? CaptionImport.Failure, .notSRT) }
        XCTAssertThrowsError(try CaptionImport.parse("1\n00:00:01,000 --> 00:00:02,000\n\n")) {
            XCTAssertEqual($0 as? CaptionImport.Failure, .noLines)
        }
        // a binary file (a video picked by mistake) isn't text
        XCTAssertNil(CaptionImport.decode(Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0xFF, 0xD8])))
        // the error reads like a sentence
        XCTAssertFalse((CaptionImport.Failure.notSRT.errorDescription ?? "").isEmpty)
    }

    /// Lines become editable caption lines with their words spread over them; the file's times stay.
    func testCaptions() throws {
        let cues = try CaptionImport.parse(basic)
        let c = try CaptionImport.captions(cues, language: "cs", style: CaptionStyle(), templateID: nil, duration: 10)
        XCTAssertEqual(c.cues.map(\.text), ["Ahoj řeko", "Druhý řádek"])
        XCTAssertEqual(c.cues.map(\.start), [1, 3])
        XCTAssertEqual(c.cues[0].words.map(\.text), ["Ahoj", "řeko"])
        XCTAssertEqual(c.cues[0].words.first?.start, 1)
        XCTAssertEqual(c.cues[0].words.last?.end ?? 0, 2.5, accuracy: 0.0001)
        XCTAssertEqual(c.words.count, 4)
        XCTAssertEqual(c.cuts, [3])
        // round trip: exported again it is the same file (CRLF aside)
        XCTAssertEqual(CaptionExport.srt(c, duration: 10).replacingOccurrences(of: "\r\n", with: "\n"),
                       "1\n00:00:01,000 --> 00:00:02,500\nAhoj řeko\n\n2\n00:00:03,000 --> 00:00:04,000\nDruhý řádek\n")
    }

    /// Past the video's end: cut there, or left out; all of it past the end is an error. Overlaps are trimmed.
    func testCaptionsEndAndOverlap() throws {
        let cues: [CaptionImport.Cue] = [.init(start: 0, end: 3, text: "a"), .init(start: 2, end: 6, text: "b"), .init(start: 8, end: 9, text: "c")]
        let c = try CaptionImport.captions(cues, language: "en", style: CaptionStyle(), templateID: nil, duration: 5)
        XCTAssertEqual(c.cues.map(\.text), ["a", "b"])
        XCTAssertEqual(c.cues.map(\.end), [2, 5])
        XCTAssertThrowsError(try CaptionImport.captions([.init(start: 8, end: 9, text: "c")], language: "en",
                                                        style: CaptionStyle(), templateID: nil, duration: 5)) {
            XCTAssertEqual($0 as? CaptionImport.Failure, .pastEnd)
        }
    }

    /// Added into a track: the old lines it overlaps go, the others and the style stay.
    func testAdding() throws {
        var style = CaptionStyle()
        style.caps = true
        let old = try CaptionImport.captions([.init(start: 0, end: 1, text: "stará jedna"), .init(start: 2, end: 3, text: "stará dvě")],
                                             language: "cs", style: style, templateID: nil, duration: 10)
        let c = try CaptionImport.adding([.init(start: 2.5, end: 4, text: "nová")], to: old, duration: 10)
        XCTAssertEqual(c.cues.map(\.text), ["stará jedna", "nová"])
        XCTAssertEqual(c.words.map(\.text), ["stará", "jedna", "nová"])
        XCTAssertTrue(c.style.caps)
    }

    func testGuessLanguage() {
        let cz: [CaptionImport.Cue] = [.init(start: 0, end: 1, text: "Dobrý den, jak se dneska máte? Já se mám docela dobře, děkuji za optání.")]
        XCTAssertEqual(CaptionImport.guessLanguage(cz), "cs")
        let en: [CaptionImport.Cue] = [.init(start: 0, end: 1, text: "Hello there, how are you doing today? I am doing quite well, thank you for asking.")]
        XCTAssertEqual(CaptionImport.guessLanguage(en), "en")
    }
}

/// shared/srt: the same files the Android app reads in its CaptionImportTest, with the lines both must find.
final class CaptionImportSharedTests: XCTestCase {
    private struct Want: Decodable { var start: Double; var end: Double; var text: String }
    private struct Case: Decodable { var file: String; var cues: [Want]?; var error: String? }
    private struct Fixture: Decodable { var cases: [Case] }

    func testSharedFiles() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/srt", isDirectory: true)
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: dir.appendingPathComponent("expected.json")))
        XCTAssertFalse(fixture.cases.isEmpty)
        for c in fixture.cases {
            let data = try Data(contentsOf: dir.appendingPathComponent(c.file))
            if let error = c.error {
                XCTAssertThrowsError(try CaptionImport.parse(data: data), c.file) {
                    XCTAssertEqual("\($0 as? CaptionImport.Failure ?? .noLines)", error, c.file)
                }
                continue
            }
            let got = try CaptionImport.parse(data: data)
            let want = c.cues ?? []
            XCTAssertEqual(got.map(\.text), want.map(\.text), c.file)
            XCTAssertEqual(got.map(\.start), want.map(\.start), c.file)
            XCTAssertEqual(got.map(\.end), want.map(\.end), c.file)
        }
    }
}
