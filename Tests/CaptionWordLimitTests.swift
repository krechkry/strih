import XCTest
@testable import Bombocut

/// Titulky > Styl > Rozložení > Slov najednou (iOS 1.6 15): the most words a caption shows at once.
final class CaptionWordLimitTests: XCTestCase {
    /// Words said one after another, `gap` seconds between them.
    private func words(_ text: String, each: Double = 0.2, gap: Double = 0.04, from: Double = 1) -> [CaptionWord] {
        var t = from
        return text.split(separator: " ").map { w in
            defer { t += each + gap }
            return CaptionWord(text: String(w), start: t, end: t + each)
        }
    }

    private func style(_ words: Int?, lines: Int = 1, chars: Int = 18, natural: Bool = true) -> CaptionStyle {
        var s = CaptionStyle()
        s.maxWords = words
        s.lines = lines
        s.maxChars = chars
        s.naturalBreaks = natural
        return s
    }

    private let speech = "Jdu v lese a najednou nejneobhospodařovávatelnějšímu medvědovi došla řeč. Tak jsem utekl, a on taky."

    private func captions(_ s: CaptionStyle, _ ws: [CaptionWord]) -> Captions {
        var c = Captions(language: "cs", words: ws, cues: [], style: s, templateID: nil)
        c.recut()
        return c
    }

    // MARK: Cutting

    func testOneWordAtATime() {
        for natural in [true, false] {
            for lines in [1, 2] {
                let ws = words(speech)
                let cues = CaptionCutter.cues(from: ws, style: style(1, lines: lines, chars: 8, natural: natural))
                XCTAssertEqual(cues.map(\.text), ws.map { CaptionCutter.stripPunctuation($0.text) })
            }
        }
    }

    func testTheLimitIsNeverPassed() {
        let ws = words(speech)
        for natural in [true, false] {
            for most in 1...CaptionStyle.mostWords {
                for chars in [8, 18, 48] {
                    let cues = CaptionCutter.cues(from: ws, style: style(most, lines: 2, chars: chars, natural: natural))
                    XCTAssertEqual(cues.flatMap(\.words).count, ws.count)
                    for c in cues {
                        XCTAssertLessThanOrEqual(c.words.count, most, "\(natural) \(chars): \(c.text)")
                        if c.words.count > 1, natural { XCTAssertLessThanOrEqual(c.text.count, chars * 2) }
                    }
                }
            }
        }
    }

    func testCharactersStillEndACaptionFirst() {
        let cues = CaptionCutter.cues(from: words("nejlepší kamarádi chodí spolu"), style: style(4, chars: 18))
        XCTAssertTrue(cues.allSatisfy { $0.text.count <= 18 })
        XCTAssertGreaterThan(cues.count, 1)
    }

    func testNoLimitCutsAsBefore() {
        // the very lines the version before the limit made
        let cues = CaptionCutter.cues(from: words(speech), style: style(nil, lines: 2, chars: 20))
        for (a, b) in zip(cues, cues.dropFirst()) { XCTAssertEqual(a.end, min(a.end, b.start - 0.04), accuracy: 1e-9) }
        XCTAssertFalse(captions(style(nil), words(speech)).joins(0).after)
    }

    func testADashIsNoCaptionOfItsOwn() {
        for natural in [true, false] {
            let cues = CaptionCutter.cues(from: words("sleva 50 % – jenom dnes"), style: style(1, natural: natural))
            XCTAssertEqual(cues.map(\.text), ["sleva", "50 % –", "jenom", "dnes"])
        }
    }

    func testYourSplitsStay() {
        var c = captions(style(3, chars: 40), words("jedna dva tři čtyři pět šest"))
        XCTAssertEqual(c.cues.count, 2)
        c.splitCue(c.cues[0].id, at: c.cues[0].words[1].start)
        let cut = c.cues[1].start
        c.restyle { $0.maxWords = 2 }
        XCTAssertTrue(c.cues.allSatisfy { !($0.start < cut - 0.01 && $0.words.last!.start > cut) })
        XCTAssertEqual(c.cues[0].text, "jedna")
    }

    // MARK: Timing

    func testFastSpeechDoesNotBlinkAndAPauseStaysEmpty() {
        var ws = words("a v lese byl", each: 0.12, gap: 0.2)
        ws += words("medvěd", from: ws.last!.end + 1.5)
        let c = captions(style(1), ws)
        for t in stride(from: ws[0].start, to: ws[3].end, by: 1.0 / 60) {
            XCTAssertNotNil(c.cue(at: t), "\(t)")
        }
        XCTAssertNil(c.cue(at: ws[3].end + 1))
        XCTAssertTrue(c.joins(1).before && c.joins(1).after)
        XCTAssertFalse(c.joins(3).after)
        XCTAssertFalse(c.joins(4).before)
        // every caption shows its word from the moment it is said
        for (q, w) in zip(c.cues, ws) { XCTAssertEqual(q.start, w.start, accuracy: 1e-9) }
    }

    func testWordsStampedAtTheSameMomentAllShow() {
        let ws = [CaptionWord(text: "to", start: 1, end: 1.02), CaptionWord(text: "je", start: 1, end: 1.02),
                  CaptionWord(text: "ono", start: 1.02, end: 1.4)]
        let c = captions(style(1), ws)
        XCTAssertEqual(c.cues.count, 3)
        for q in c.cues { XCTAssertGreaterThanOrEqual(q.end - q.start, 1.0 / 30) }
        for (a, b) in zip(c.cues, c.cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start) }
    }

    func testStillNoGapAfterACutInTheVideo() {
        var p = Project(name: "t")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 20)]
        let c = captions(style(1), words("jedna dva tři čtyři pět"))
        var q = p
        q.clips[0].inPoint = 0.5
        let moved = c.remapped(from: p, to: q)
        XCTAssertEqual(moved.cues.count, 5)
        for (a, b) in zip(moved.cues, moved.cues.dropFirst()) { XCTAssertEqual(a.end, b.start, accuracy: 1e-6) }
    }

    // MARK: Edits stay

    func testEditsAndDisabledLinesSurvive() {
        var c = captions(style(nil, chars: 30), words("jedna dva tři. Čtyři pět šest"))
        let first = c.cues[0].id
        c.cues[0].setText("raz dva tři")
        c.cues[c.cues.count - 1].disabled = true
        let off = c.cues.last!.words.count
        c.restyle { $0.maxWords = 1 }
        XCTAssertEqual(Array(c.cues.map(\.text).prefix(3)), ["raz", "dva", "tři"])
        XCTAssertEqual(c.cues.filter { $0.disabled == true }.count, off)
        XCTAssertNotEqual(c.cues[0].id, first)
        c.restyle { $0.maxWords = nil }
        XCTAssertEqual(c.cues.map(\.text), ["raz dva tři", "Čtyři pět šest"])
        XCTAssertEqual(c.cues.map { $0.disabled == true }, [false, true])
    }

    func testCommasComeBackAfterOneWordAtATime() {
        var c = captions(style(1), words("Ahoj, tady jsem. Nazdar."))
        XCTAssertEqual(c.cues[0].text, "Ahoj")
        c.restyle { $0.punctuation = true; $0.maxWords = nil }
        XCTAssertEqual(c.cues.map(\.text).joined(separator: " "), "Ahoj, tady jsem. Nazdar.")
    }

    // MARK: Lines cut elsewhere

    func testALineHeardAgainKeepsToTheLimit() {
        var c = captions(style(2, chars: 30), words("jedna dva tři čtyři", each: 0.4))
        let q = c.cues[0]
        let heard = [CaptionWord(text: "úplně", start: q.start, end: q.start + 0.2),
                     CaptionWord(text: "něco", start: q.start + 0.2, end: q.start + 0.4),
                     CaptionWord(text: "jiného", start: q.start + 0.4, end: q.start + 0.6)]
        XCTAssertTrue(c.replaceWords(ofCue: q.id, with: heard))
        XCTAssertEqual(c.cues.map(\.text), ["úplně něco", "jiného", "tři čtyři"])
        XCTAssertEqual(c.cues[0].id, q.id)
        XCTAssertEqual(c.cues[0].start, q.start)
        XCTAssertEqual(c.cues[0].end, c.cues[1].start)
        XCTAssertEqual(c.cues[1].end, q.end)
    }

    func testAnSRTIntoATrackWithALimit() throws {
        let file = [CaptionImport.Cue(start: 1, end: 3, text: "tohle je řádek\nze souboru"),
                    CaptionImport.Cue(start: 5, end: 6, text: "krátký")]
        let c = try CaptionImport.captions(file, language: "cs", style: style(2, chars: 30), templateID: nil, duration: 10)
        XCTAssertEqual(c.cues.map(\.text), ["tohle je", "řádek", "ze souboru", "krátký"])
        XCTAssertEqual(c.cues[2].end, 3, accuracy: 1e-9)
        XCTAssertEqual(c.cues[3].start, 5, accuracy: 1e-9)
        let plain = try CaptionImport.captions(file, language: "cs", style: style(nil), templateID: nil, duration: 10)
        XCTAssertEqual(plain.cues.map(\.text), ["tohle je řádek\nze souboru", "krátký"])
        let added = try CaptionImport.adding(file, to: captions(style(1), words("ahoj", from: 8)), duration: 10)
        XCTAssertEqual(added.cues.map(\.text), ["tohle", "je", "řádek", "ze", "souboru", "krátký", "ahoj"])
    }

    func testATranslationKeepsToTheLimit() {
        let c = captions(style(1), words("Jdeme domů. Prší."))
        let sentences = CaptionTranslate.sentences(c.words)
        let out = CaptionTranslate.captions(c, sentences: sentences, translated: ["We are going home now.", "It rains."],
                                            timedBy: true, language: "en")
        XCTAssertEqual(out.cues.map(\.text), ["We", "are", "going", "home", "now", "It", "rains"])
        for (a, b) in zip(out.cues, out.cues.dropFirst()) { XCTAssertEqual(a.end, b.start, accuracy: 1e-6) }
    }

    // MARK: The file

    func testAnOldStyleSavesAsItWas() throws {
        let data = try ProjectCoder.encode(style(nil))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("maxWords"))
        XCTAssertNil(try ProjectCoder.decode(CaptionStyle.self, from: data).maxWords)
        let limited = try ProjectCoder.decode(CaptionStyle.self, from: ProjectCoder.encode(style(3)))
        XCTAssertEqual(limited.maxWords, 3)
        XCTAssertTrue(CaptionTemplate.builtIns.allSatisfy { $0.style.maxWords == nil })
    }

    // MARK: Drawing

    /// How much of the picture is covered at time t.
    private func ink(_ c: Captions, _ t: Double) -> Double {
        let size = CGSize(width: 360, height: 640)
        guard let img = CaptionRenderer.shared.overlay(c, at: t, canvas: size) else { return 0 }
        let area = CGRect(origin: .zero, size: size)
        let mean = img.composited(over: CIImage(color: .clear).cropped(to: area)).cropped(to: area)
            .applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: area)])
        var px = [Float](repeating: 0, count: 4)
        CIContext().render(mean, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return Double(px[3])
    }

    func testNoAnimationBlinksBetweenWords() {
        for anim in CaptionAnim.allCases {
            var s = style(1)
            s.anim = anim
            s.shadow = false
            s.size = 0.12
            // the same word again and again: only the animation can change how much of it shows
            let c = captions(s, words("medvěd medvěd medvěd medvěd", each: 0.18, gap: 0.05))
            let full = ink(c, c.cues[3].start + (anim == .wordRise ? 0.38 : 0.25))
            XCTAssertGreaterThan(full, 0.005, anim.rawValue)
            for t in stride(from: c.cues[1].start, to: c.cues[3].start, by: 1.0 / 60) {
                // (the ones that bring a word in on its own start with a part of it)
                let least = anim == .typewriter || anim == .wordRise ? 0.2 : anim == .pop || anim == .popWords || anim == .popRows ? 0.2 : 0.9
                XCTAssertGreaterThan(ink(c, t), full * least, "\(anim.rawValue) \(t)")
            }
        }
    }
}
