import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import Bombocut

/// SUBS-02 Stacked emphasis, SUBS-03 Box karaoke and SUBS-04 VHS retro (1.4, 5. 12. 2026).
final class CaptionSubsPresetTests: XCTestCase {
    private func preset(_ name: String) -> CaptionTemplate { CaptionTemplate.builtIns.first { $0.name == name }! }
    private let canvas = CGSize(width: 1080, height: 1920)

    private func shot(_ caps: Captions, at t: Double) throws -> CGImage {
        CaptionRenderer.shared.clearCache()
        let img = try XCTUnwrap(CaptionRenderer.shared.overlay(caps, at: t, canvas: canvas))
        return try XCTUnwrap(CIContext().createCGImage(img, from: img.extent))
    }

    private func pixels(_ img: CGImage) -> [UInt8] {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return px
    }

    /// Bands of rows (top to bottom) that have ink, with the leftmost and rightmost inked pixel of each band.
    private func inkRows(_ img: CGImage) -> [(top: Int, bottom: Int, minX: Int, maxX: Int)] {
        let w = img.width, h = img.height, px = pixels(img)
        var out: [(top: Int, bottom: Int, minX: Int, maxX: Int)] = []
        var cur: (top: Int, bottom: Int, minX: Int, maxX: Int)? = nil
        for y in 0..<h {
            var x0 = w, x1 = -1
            for x in 0..<w where px[(y * w + x) * 4 + 3] > 128 { x0 = min(x0, x); x1 = max(x1, x) }
            if x1 >= 0 {
                if cur == nil { cur = (y, y, x0, x1) } else { cur!.bottom = y; cur!.minX = min(cur!.minX, x0); cur!.maxX = max(cur!.maxX, x1) }
            } else if let c = cur {
                out.append(c); cur = nil
            }
        }
        if let c = cur { out.append(c) }
        return out
    }

    func testThreeNewPresetsLookLikeTheBrief() {
        let stacked = preset("Stacked emphasis").style
        XCTAssertEqual(stacked.stacked, true)
        XCTAssertEqual(stacked.anim, .popRows)
        XCTAssertTrue(stacked.caps)
        XCTAssertFalse(stacked.box)
        XCTAssertTrue(stacked.shadow)
        XCTAssertLessThan(stacked.x, 0, "beside the speaker, not in the middle")

        let karaoke = preset("Box karaoke").style
        XCTAssertEqual(karaoke.wordBox, true)
        XCTAssertEqual(karaoke.wordBoxSlide, true)
        XCTAssertEqual(karaoke.anim, .highlight)
        XCTAssertEqual(karaoke.highlight, .karaokeAmber)
        XCTAssertEqual(karaoke.highlight.a, 0.85, accuracy: 0.001)
        XCTAssertEqual(karaoke.boxRadius, 0.25)
        XCTAssertEqual(karaoke.text, .white)
        XCTAssertEqual(karaoke.lines, 1)

        let vhs = preset("VHS retro").style
        XCTAssertEqual(vhs.vhs, true)
        XCTAssertEqual(vhs.rules, .vhsRed)
        XCTAssertEqual(vhs.text, .vhsYellow)
        XCTAssertEqual(vhs.shadowBlur, 0, "a hard shadow")
        XCTAssertEqual(vhs.shadowAngle, 45, "down and to the right")
        XCTAssertTrue(vhs.caps)

        let ids = TemplateStore.subs24IDs
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(ids.map(\.uuidString), ["00000000-0000-0000-0000-000000001410", "00000000-0000-0000-0000-000000001411",
                                               "00000000-0000-0000-0000-000000001412"])
    }

    /// The new settings stay out of old files and come back the same.
    func testStylesSaveAndLoad() throws {
        let json = String(data: try JSONEncoder().encode(CaptionStyle()), encoding: .utf8)!
        for k in ["stacked", "wordBoxSlide", "vhs", "rules"] { XCTAssertFalse(json.contains(k)) }
        for name in ["Stacked emphasis", "Box karaoke", "VHS retro"] {
            let st = preset(name).style
            XCTAssertEqual(try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(st)), st, name)
        }
        let w = CaptionWord(text: "ROOM", start: 0, end: 1, big: false)
        XCTAssertEqual(try JSONDecoder().decode(CaptionWord.self, from: JSONEncoder().encode(w)).big, false)
        let old = try JSONDecoder().decode(CaptionWord.self, from: #"{"text":"a","start":0,"end":1}"#.data(using: .utf8)!)
        XCTAssertNil(old.big)
    }

    /// Big words: no fillers, at most two, the longest; your taps win.
    func testBigWordsAndRows() {
        let w = ["RAN", "INTO", "THE", "OTHER", "ROOM"]
        let big = CaptionStyle.bigWords(w)
        XCTAssertEqual(big, [true, false, false, false, true])
        XCTAssertEqual(CaptionStyle.stackRows(big), [[0], [1, 2, 3], [4]])
        XCTAssertEqual(CaptionStyle.bigWords(["že", "na", "konci", "bolo"]), [false, false, true, true])
        XCTAssertEqual(CaptionStyle.bigWords(["a", "to", "je"]).filter { $0 }.count, 1, "always one big word")
        XCTAssertEqual(CaptionStyle.bigWords(w, marks: [false, nil, nil, true, nil]), [false, false, false, true, true])
        XCTAssertEqual(CaptionStyle.stackRows([false, true, false]), [[0], [1], [2]])
    }

    /// A tapped word stays big after the lines are cut again.
    func testTappedWordSurvivesANewCut() {
        let words = ["ran", "into", "the", "other", "room"].enumerated().map { CaptionWord(text: $1, start: Double($0) * 0.3, end: Double($0) * 0.3 + 0.25) }
        var caps = Captions(language: "en", words: words, cues: [], style: preset("Stacked emphasis").style, templateID: nil)
        caps.recut()
        let ci = caps.cues.firstIndex { $0.words.contains { $0.text == "other" } }!
        let cue = caps.cues[ci]
        let k = cue.words.firstIndex { $0.text == "other" }!
        caps.toggleBig(cue: cue.id, word: k)
        XCTAssertEqual(caps.cues[ci].words[k].big, true)
        caps.restyle { $0.maxChars = 24 }
        let again = caps.cues.flatMap(\.words).first { $0.text == "other" }
        XCTAssertEqual(again?.big, true)
    }

    private func stackedCaps() -> Captions {
        var st = preset("Stacked emphasis").style
        st.shadow = false
        let words = ["RAN", "INTO", "THE", "OTHER", "ROOM"].enumerated().map { CaptionWord(text: $1, start: Double($0) * 0.3, end: Double($0) * 0.3 + 0.25) }
        var caps = Captions(language: "en", words: words, cues: [], style: st, templateID: nil)
        caps.cues = [CaptionCue(start: 0, end: 1.6, text: "RAN INTO THE OTHER ROOM", words: words)]
        return caps
    }

    /// Three rows: big, small, big; the small row is far smaller; the rows step from left to right.
    func testStackedRowsAreStaggeredAndSized() throws {
        let rows = inkRows(try shot(stackedCaps(), at: 1.55))
        XCTAssertEqual(rows.count, 3, "\(rows)")
        guard rows.count == 3 else { return }
        let h = rows.map { $0.bottom - $0.top }
        XCTAssertGreaterThan(Double(h[0]), Double(h[1]) * 2, "\(h)")
        XCTAssertGreaterThan(Double(h[2]), Double(h[1]) * 2, "\(h)")
        XCTAssertLessThan(rows[0].minX, rows[1].minX)
        XCTAssertLessThan(rows[0].minX + 20, rows[2].minX, "the last big word is pushed right")
        XCTAssertGreaterThan(rows[2].maxX, rows[0].maxX)
    }

    /// Pop rows: a row is not there before its first word is said, and the picture keeps its place.
    func testStackedRowsPopInAsSaid() throws {
        let caps = stackedCaps()
        XCTAssertEqual(CaptionRenderer.rowStarts(caps.cues[0], caps.style), [0, 1, 4])
        XCTAssertEqual(inkRows(try shot(caps, at: 0.1)).count, 1)
        XCTAssertEqual(inkRows(try shot(caps, at: 0.65)).count, 2)
        XCTAssertEqual(inkRows(try shot(caps, at: 1.5)).count, 3)
    }

    /// Czech capitals with accents fit in a stacked picture (nothing cut at the top).
    func testStackedAccentsAreNotCut() throws {
        var caps = stackedCaps()
        caps.cues = [CaptionCue(start: 0, end: 1.6, text: "ŘÍKÁM ŽE ČÁST", words: [])]
        let img = try shot(caps, at: 1.5)
        let rows = inkRows(img)
        XCTAssertGreaterThan(rows.first?.top ?? 0, 0)
        XCTAssertLessThan(rows.last?.bottom ?? img.height, img.height - 1)
    }

    /// Where the amber karaoke box is (mean x of its pixels).
    private func boxCenter(_ img: CGImage) -> Double? {
        let w = img.width, h = img.height, px = pixels(img)
        var sum = 0.0, n = 0.0
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            let a = Double(px[i + 3])
            guard a > 180 else { continue }
            let r = Double(px[i]) / a, g = Double(px[i + 1]) / a, b = Double(px[i + 2]) / a
            if r > 0.35, r < 0.6, g > 0.22, g < 0.45, b < 0.3, r - b > 0.15 { sum += Double(x); n += 1 }
        } }
        return n > 50 ? sum / n : nil
    }

    /// The box slides from the word before to the spoken one (half way a moment after the word starts).
    func testKaraokeBoxSlides() throws {
        var st = preset("Box karaoke").style
        st.shadow = false
        let words = [("ŽE", 0.0), ("NA", 0.5), ("KONCI", 1.0)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.1 + 0.45) }
        var caps = Captions(language: "cs", words: words, cues: [], style: st, templateID: nil)
        caps.cues = [CaptionCue(start: 0, end: 1.5, text: "ŽE NA KONCI", words: words)]
        let onNa = try XCTUnwrap(boxCenter(try shot(caps, at: 0.9)))
        let onKonci = try XCTUnwrap(boxCenter(try shot(caps, at: 1.4)))
        let moving = try XCTUnwrap(boxCenter(try shot(caps, at: 1.04)))
        XCTAssertGreaterThan(onKonci, onNa + 50)
        XCTAssertGreaterThan(moving, onNa + 10, "on its way")
        XCTAssertLessThan(moving, onKonci - 10, "not there yet")
        // jump instead of slide: right there at once
        caps.style.wordBoxSlide = nil
        caps.style.anim = .highlight
        let jumped = try XCTUnwrap(boxCenter(try shot(caps, at: 1.2)))
        XCTAssertEqual(jumped, onKonci, accuracy: 25)
    }

    /// VHS retro: red fringes and red lines, the same picture for the same time, a small jitter.
    func testVhsLookIsThereAndRepeatable() throws {
        let st = preset("VHS retro").style
        let words = [CaptionWord(text: "HOW", start: 0, end: 0.4), CaptionWord(text: "TO", start: 0.4, end: 0.8)]
        var caps = Captions(language: "en", words: words, cues: [], style: st, templateID: nil)
        caps.cues = [CaptionCue(start: 0, end: 1, text: "HOW TO", words: words)]
        let a = try shot(caps, at: 0.5), b = try shot(caps, at: 0.5)
        XCTAssertEqual(UIImage(cgImage: a).pngData(), UIImage(cgImage: b).pngData())
        let px = pixels(a)
        var redish = 0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 150 {
            if Int(px[i]) > Int(px[i + 1]) + 90 { redish += 1 }
        }
        XCTAssertGreaterThan(redish, 200, "red lines and red fringes")
        // two rule bands outside the letters: ink above and below the text rows
        XCTAssertGreaterThanOrEqual(inkRows(a).count, 3)
        for t in stride(from: 0.0, to: 3, by: 0.07) {
            let j = CaptionRenderer.vhsJitter(t, fontSize: 100)
            XCTAssertLessThanOrEqual(abs(j), 4.5)
            XCTAssertEqual(j, CaptionRenderer.vhsJitter(t, fontSize: 100))
        }
        XCTAssertNotNil(CaptionRenderer.shared.sample(st, text: "Aa Bb"))
    }

    /// Someone whose presets came before 5. 12. gets the three new ones once, after the starting ones.
    func testNewPresetsAreAddedOnce() {
        let older = CaptionTemplate.builtIns.filter { !TemplateStore.subs24IDs.contains($0.id) }
            .map { t -> CaptionTemplate in var c = t; c.builtIn = false; return c }
        let mine = CaptionTemplate(name: "Mine", style: CaptionStyle())
        let out = TemplateStore.addMissing(older + [mine], ids: TemplateStore.subs24IDs)
        XCTAssertEqual(out.map(\.id), older.map(\.id) + TemplateStore.subs24IDs + [mine.id])
        XCTAssertFalse(out.contains { $0.builtIn })
        XCTAssertEqual(TemplateStore.addMissing(out, ids: TemplateStore.subs24IDs), out)
    }
}
