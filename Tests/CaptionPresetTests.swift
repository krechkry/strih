import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import CoreText
@testable import Bombocut

/// The caption presets of 1.4 (eight looks) and what happens to the old Clean / Punch / Box.
final class CaptionPresetTests: XCTestCase {
    private var legacy: [CaptionTemplate] { CaptionTemplate.legacyBuiltIns }

    func testEightPresetsWithTheirOwnIds() {
        let b = CaptionTemplate.builtIns
        XCTAssertEqual(b.map(\.name), ["Clean", "Brainrot", "Box highlight", "Mixed font", "Cinematic", "Cinematic 2",
                                       "Write on basic", "Popping", "Yellow Box", "Stacked emphasis", "Box karaoke", "VHS retro"])
        XCTAssertEqual(Set(b.map(\.id)).count, b.count)
        XCTAssertFalse(b.contains { $0.id == CaptionTemplate.punchID || $0.id == CaptionTemplate.boxID })
        XCTAssertTrue(b.allSatisfy(\.builtIn))
    }

    func testCleanIsUnchanged() {
        let clean = CaptionTemplate.builtIns[0]
        XCTAssertEqual(clean.id, UUID(uuidString: "00000000-0000-0000-0000-0000000000C1"))
        XCTAssertEqual(clean.style, legacy[0].style)
    }

    func testEveryLookIsWhatItSays() {
        let s = Dictionary(uniqueKeysWithValues: CaptionTemplate.builtIns.map { ($0.name, $0.style) })
        XCTAssertEqual(s["Brainrot"]?.anim, .bounce)
        XCTAssertNil(s["Brainrot"]?.wordColors)
        XCTAssertEqual(s["Brainrot"]?.activeColors, CaptionStyle.brainrotActive)
        XCTAssertEqual(s["Brainrot"]?.text, .white)
        XCTAssertEqual(s["Mixed font"]?.anim, .words)
        XCTAssertEqual(s["Box highlight"]?.wordBox, true)
        XCTAssertEqual(s["Box highlight"]?.anim, .highlight)
        XCTAssertNotNil(s["Mixed font"]?.mixFontName)
        XCTAssertEqual(s["Cinematic 2"]?.boxTight, true)
        XCTAssertNotEqual(s["Cinematic 2"]?.fontName, s["Cinematic"]?.fontName)
        XCTAssertEqual(s["Cinematic"]?.maxChars, 42)
        XCTAssertEqual(s["Cinematic 2"]?.box, true)
        XCTAssertEqual(s["Cinematic 2"]?.boxRadius, 0)
        XCTAssertEqual(s["Write on basic"]?.anim, .typewriter)
        XCTAssertEqual(s["Popping"]?.anim, .popWords)
    }

    /// Fonts are all in the app (no downloading): every preset font is found.
    func testPresetFontsComeWithTheApp() {
        for t in CaptionTemplate.builtIns {
            if let n = t.style.fontName {
                XCTAssertNotNil(FontCatalog.font(n, weight: t.style.fontWeight, size: 20), "\(t.name): \(n)")
            }
        }
    }

    /// A project saved with Punch or Box keeps exactly its look.
    func testOldPunchAndBoxProjectsKeepTheirLook() throws {
        for old in legacy.dropFirst() {
            let caps = Captions(language: "cs", words: [], cues: [], style: old.style, templateID: old.id)
            let back = try JSONDecoder().decode(Captions.self, from: JSONEncoder().encode(caps))
            XCTAssertEqual(back.style, old.style)
            XCTAssertEqual(back.templateID, old.id)
        }
    }

    /// The new style settings stay out of old files, and an animation from a newer version does not break a project.
    func testStyleFilesStayCompatible() throws {
        let json = String(data: try JSONEncoder().encode(CaptionStyle()), encoding: .utf8)!
        for k in ["wordColors", "shadowColor", "boxRadius", "wordBox", "mixFontName", "mixFontWeight", "boxTight", "activeColors", "boxPadX", "boxPadY"] { XCTAssertFalse(json.contains(k)) }
        let future = #"{"anim":"somethingNew","size":0.05}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(CaptionStyle.self, from: future)
        XCTAssertEqual(s.anim, .fade)
        XCTAssertEqual(s.size, 0.05)
        let brainrot = CaptionTemplate.builtIns[1].style
        XCTAssertEqual(try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(brainrot)), brainrot)
    }

    func testNewPersonGetsAllEight() {
        let mine = CaptionTemplate(name: "Mine", style: CaptionStyle())
        let out = TemplateStore.seed([mine], hadOldSet: false)
        XCTAssertEqual(out.map(\.id), CaptionTemplate.builtIns.map(\.id) + [mine.id])
        XCTAssertFalse(out.contains { $0.builtIn })
    }

    func testOldSetMakesWayForTheNewOne() {
        let mine = CaptionTemplate(name: "Mine", style: CaptionStyle())
        let copies = legacy.map { t -> CaptionTemplate in var c = t; c.builtIn = false; return c }
        let out = TemplateStore.seed(copies + [mine], hadOldSet: true)
        XCTAssertEqual(out.map(\.id), CaptionTemplate.builtIns.map(\.id) + [mine.id])
    }

    func testChangedPunchStaysAndDeletedCleanStaysGone() {
        var punch = legacy[1]
        punch.builtIn = false
        punch.style.size = 0.1
        let out = TemplateStore.seed([punch], hadOldSet: true)
        XCTAssertEqual(out.last?.id, CaptionTemplate.punchID)
        XCTAssertEqual(out.last?.style.size, 0.1)
        XCTAssertFalse(out.contains { $0.id == CaptionTemplate.cleanID })
        XCTAssertEqual(out.count, CaptionTemplate.builtIns.count)
    }

    /// Brainrot's spoken word color: from the set, never the same twice in a row, fixed per word, more than one.
    func testBrainrotSpokenWordColorIsFixedPerWord() {
        let st = CaptionTemplate.builtIns.first { $0.name == "Brainrot" }!.style
        let set = CaptionStyle.brainrotActive
        let inks = (0..<60).map { st.activeInk($0)! }
        XCTAssertTrue(inks.allSatisfy { c in set.contains { $0.near(c) } })
        for i in 1..<inks.count { XCTAssertFalse(inks[i].near(inks[i - 1]), "word \(i)") }
        XCTAssertEqual(Set(inks.map { "\($0.r),\($0.g),\($0.b)" }).count, 3)
        XCTAssertEqual((0..<60).map { st.activeInk($0)! }, inks)
        var one = st
        one.activeColors = [.red]
        XCTAssertEqual(one.activeInk(7), .red)
        one.activeColors = nil
        XCTAssertNil(one.activeInk(0))
    }

    /// On the video: the words not being said are white, the spoken one in its color from the set, the same on
    /// every render.
    func testBrainrotWhiteWordsAndColoredSpokenWord() throws {
        var st = CaptionTemplate.builtIns.first { $0.name == "Brainrot" }!.style
        st.strokeWidth = 0
        st.shadow = false
        st.anim = .none
        st.activeColors = [.brainrotGreen]
        let words = [CaptionWord(text: "AAA", start: 0, end: 0.5), CaptionWord(text: "BBB", start: 0.5, end: 1)]
        var caps = Captions(language: "en", words: words, cues: [], style: st, templateID: nil)
        caps.cues = [CaptionCue(start: 0, end: 1, text: "AAA BBB", words: words)]
        let canvas = CGSize(width: 1080, height: 1920)
        func shot() throws -> CGImage {
            let img = try XCTUnwrap(CaptionRenderer.shared.overlay(caps, at: 0.7, canvas: canvas))
            return try XCTUnwrap(CIContext().createCGImage(img, from: img.extent))
        }
        let a = try shot()
        CaptionRenderer.shared.clearCache()
        let b = try shot()
        XCTAssertEqual(UIImage(cgImage: a).pngData(), UIImage(cgImage: b).pngData())
        // left half (AAA, not said) white, right half (BBB, being said) green
        let left = try XCTUnwrap(Self.inkColor(a, half: 0)), right = try XCTUnwrap(Self.inkColor(a, half: 1))
        XCTAssertTrue(left.near(.white), "\(left)")
        XCTAssertTrue(right.near(.brainrotGreen) || (abs(right.g - 0.95) < 0.03 && right.r < 0.4), "\(right)")
    }

    /// The most common fully opaque color in the left (0) or right (1) half of a picture.
    static func inkColor(_ img: CGImage, half: Int) -> RGBA? {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var counts: [Int: Int] = [:]
        for y in 0..<h { for x in (half == 0 ? 0 : w / 2)..<(half == 0 ? w / 2 : w) {
            let i = (y * w + x) * 4
            guard px[i + 3] == 255 else { continue }
            counts[Int(px[i]) << 16 | Int(px[i + 1]) << 8 | Int(px[i + 2]), default: 0] += 1
        } }
        guard let top = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        return RGBA(r: Double(top >> 16 & 255) / 255, g: Double(top >> 8 & 255) / 255, b: Double(top & 255) / 255)
    }

    /// Mixed font writes on word by word: a word is not there before it is said, and the spoken word takes the
    /// second font (the words already there do not move).
    func testMixedFontWritesOn() throws {
        var st = CaptionTemplate.builtIns.first { $0.name == "Mixed font" }!.style
        st.shadow = false
        let words = [("jedna", 0.0), ("dva", 0.5), ("tři", 1.0)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.1 + 0.45) }
        var caps = Captions(language: "cs", words: words, cues: [], style: st, templateID: nil)
        caps.cues = [CaptionCue(start: 0, end: 1.5, text: "jedna dva tři", words: words)]
        let canvas = CGSize(width: 1080, height: 1920)
        var extents: [CGRect] = []
        func ink(_ t: Double) throws -> CGRect {
            let img = try XCTUnwrap(CaptionRenderer.shared.overlay(caps, at: t, canvas: canvas))
            extents.append(img.extent)
            let cg = try XCTUnwrap(CIContext().createCGImage(img, from: img.extent))
            return try XCTUnwrap(Self.inkBounds(cg))
        }
        let first = try ink(0.2), second = try ink(0.7), all = try ink(1.2)
        XCTAssertLessThan(first.width, second.width - 20)
        XCTAssertLessThan(second.width, all.width - 20)
        // the first word stays where it was when the next one comes (left edge of the ink)
        XCTAssertEqual(first.minX, second.minX, accuracy: 15)
        // the caption picture keeps its size and place while the words come
        XCTAssertEqual(Set(extents.map { "\($0)" }).count, 1, "\(extents)")
    }

    /// Mixed font: the second font sits on a fixed word of the caption (the longest), it does not jump to the
    /// word being said (Krystof 5. 12.).
    func testMixedFontStaysOnItsWord() throws {
        var st = CaptionTemplate.builtIns.first { $0.name == "Mixed font" }!.style
        st.anim = .none
        st.shadow = false
        let words = [("aa", 0.0), ("bbbbbb", 0.5), ("cc", 1.0)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.1 + 0.45) }
        var caps = Captions(language: "cs", words: words, cues: [], style: st, templateID: nil)
        caps.cues = [CaptionCue(start: 0, end: 1.5, text: "aa bbbbbb cc", words: words)]
        func shot(_ t: Double) throws -> Data? {
            CaptionRenderer.shared.clearCache()
            let img = try XCTUnwrap(CaptionRenderer.shared.overlay(caps, at: t, canvas: CGSize(width: 1080, height: 1920)))
            return UIImage(cgImage: try XCTUnwrap(CIContext().createCGImage(img, from: img.extent))).pngData()
        }
        XCTAssertEqual(try shot(0.2), try shot(1.2))
    }

    /// Both fonts are kept with the captions (project file) and come back the same.
    func testMixedFontChoiceIsSaved() throws {
        var st = CaptionTemplate.builtIns.first { $0.name == "Mixed font" }!.style
        st.fontName = "Inter-Regular"
        st.fontWeight = 700
        st.mixFontName = "LuckiestGuy-Regular"
        st.mixFontWeight = nil
        let caps = Captions(language: "cs", words: [], cues: [], style: st, templateID: nil)
        let back = try JSONDecoder().decode(Captions.self, from: JSONEncoder().encode(caps))
        XCTAssertEqual(back.style.mixFontName, "LuckiestGuy-Regular")
        XCTAssertEqual(back.style.fontName, "Inter-Regular")
        XCTAssertEqual(back.style, st)
        // an old project without spoken word colors opens without them
        let old = try JSONDecoder().decode(CaptionStyle.self, from: #"{"size":0.05}"#.data(using: .utf8)!)
        XCTAssertNil(old.activeColors)
    }

    /// The second refresh only gives Brainrot and Mixed font their new look; other copies stay as they are.
    func testSecondRefreshOnlyBrainrotAndMixed() {
        let old = CaptionTemplate.builtIns.map { t -> CaptionTemplate in var c = t; c.builtIn = false; c.style.size = 0.01; return c }
        let out = TemplateStore.refreshLooks(old, only: TemplateStore.looks3IDs)
        for (o, b) in zip(out, CaptionTemplate.builtIns) {
            if b.name == "Brainrot" || b.name == "Mixed font" { XCTAssertEqual(o.style, b.style, b.name) }
            else { XCTAssertEqual(o.style.size, 0.01, b.name) }
        }
    }

    /// Mixed font really mixes: the longest word is in another font, and the picture changes with it.
    func testMixedFontChangesTheFont() throws {
        let st = CaptionTemplate.builtIns.first { $0.name == "Mixed font" }!.style
        let base = try XCTUnwrap(CaptionRenderer.uiFont(st, size: 40))
        let mix = try XCTUnwrap(FontCatalog.font(try XCTUnwrap(st.mixFontName), weight: st.mixFontWeight, size: 40))
        XCTAssertNotEqual(base.familyName, mix.familyName)
        XCTAssertEqual(CaptionStyle.mixWord(["to", "je", "hrozně", "dobrý"]), 2)
        XCTAssertEqual(CaptionStyle.mixWord(["Aa", "Bb"]), 1)
        XCTAssertNil(CaptionStyle.mixWord([]))
        var one = st
        one.mixFontName = nil
        let a = try XCTUnwrap(CaptionRenderer.shared.sample(st, text: "jedno slovíčko"))
        let b = try XCTUnwrap(CaptionRenderer.shared.sample(one, text: "jedno slovíčko"))
        XCTAssertNotEqual(a.pngData(), b.pngData())
    }

    /// Cinematic 2: the black block hugs the letters (measured on the drawn picture: the block is as tall as the
    /// letters plus the small fixed room, not the font's whole line height).
    func testCinematic2BoxHugsTheLetters() throws {
        let st = CaptionTemplate.builtIns.first { $0.name == "Cinematic 2" }!.style
        let px: CGFloat = 100
        let img = try XCTUnwrap(CaptionRenderer.shared.sample(st, text: "Aa Bb", fontPixels: px)?.cgImage)
        let ink = try XCTUnwrap(Self.inkBounds(img))
        let font = CaptionRenderer.uiFont(st, size: px)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Aa Bb", attributes: [.font: font]))
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let pad = CaptionRenderer.tightPad
        XCTAssertEqual(ink.height, glyphs.height + pad.y * px * 2, accuracy: 4)
        XCTAssertEqual(ink.width, glyphs.width + pad.x * px * 2, accuracy: 4)
        XCTAssertLessThan(ink.height, font.lineHeight + 4, "the block is no taller than a line of text")
    }

    /// Where a picture has anything drawn (alpha above a trace), in pixels.
    static func inkBounds(_ img: CGImage) -> CGRect? {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// Presets saved with their first look take the new one; a renamed copy and Clean stay as they are.
    func testOldLooksAreRefreshed() {
        var old = CaptionTemplate.builtIns.map { t -> CaptionTemplate in var c = t; c.builtIn = false; c.style.size = 0.01; return c }
        old[2].name = "Moje box"
        let out = TemplateStore.refreshLooks(old)
        XCTAssertEqual(out[1].style, CaptionTemplate.builtIns[1].style)
        XCTAssertEqual(out[2].style.size, 0.01)
        XCTAssertEqual(out[0].style.size, 0.01)
        XCTAssertEqual(out.map(\.id), old.map(\.id))
    }

    /// Each preset draws (card picture and a frame mid-word), the moving word and the word box included.
    func testEveryPresetDraws() {
        let words = [("one", 0.0), ("two", 0.4), ("three", 0.8)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.1 + 0.35) }
        for t in CaptionTemplate.builtIns {
            XCTAssertNotNil(CaptionRenderer.shared.sample(t.style, text: "Aa Bb"), t.name)
            var caps = Captions(language: "en", words: words, cues: [], style: t.style, templateID: t.id)
            caps.cues = [CaptionCue(start: 0, end: 1.2, text: "one two three", words: words)]
            for time in [0.05, 0.5, 0.9] {
                let img = CaptionRenderer.shared.overlay(caps, at: time, canvas: CGSize(width: 1080, height: 1920))
                XCTAssertNotNil(img, "\(t.name) at \(time)")
                XCTAssertGreaterThan(img?.extent.width ?? 0, 10)
                // BOMBOCUT_PRESET_SHOTS=folder: each frame on gray saved as a PNG, to look at by eye
                if let dir = ProcessInfo.processInfo.environment["BOMBOCUT_PRESET_SHOTS"], let img {
                    let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
                    let frame = img.composited(over: CIImage(color: CIColor(red: 0.3, green: 0.32, blue: 0.35)).cropped(to: canvas))
                    let ctx = CIContext()
                    if let cg = ctx.createCGImage(frame, from: canvas), let png = UIImage(cgImage: cg).pngData() {
                        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(t.name)-\(time).png"))
                    }
                }
            }
        }
    }

    // MARK: SUBS-01 Yellow Box

    private var yellowBox: CaptionTemplate { CaptionTemplate.builtIns.first { $0.name == "Yellow Box" }! }

    /// The look: warm yellow regular sans in the transcript's case, a solid black square box per line, no outline,
    /// no shadow, no animation, lower third.
    func testYellowBoxLook() {
        let st = yellowBox.style
        XCTAssertEqual(yellowBox.id, UUID(uuidString: "00000000-0000-0000-0000-000000001421"))
        XCTAssertEqual(st.text, .subtitleYellow)
        XCTAssertEqual(st.fontName, "Inter-Regular")
        XCTAssertEqual(st.fontWeight, 400)
        XCTAssertFalse(st.caps)
        XCTAssertTrue(st.box)
        XCTAssertEqual(st.boxTight, true)
        XCTAssertEqual(st.boxColor, .black)
        XCTAssertEqual(st.boxOpacity, 1)
        XCTAssertEqual(st.boxRadius, 0)
        XCTAssertEqual(st.strokeWidth, 0)
        XCTAssertFalse(st.shadow)
        XCTAssertEqual(st.anim, .none)
        XCTAssertNil(st.activeColors)
        XCTAssertNil(st.wordColors)
        XCTAssertNil(st.mixFontName)
        XCTAssertEqual(st.x, 0)
        XCTAssertGreaterThan(st.y, 0.75)
        // padding in em: 0.25 to 0.3 sideways, 0.15 to 0.2 above and below
        XCTAssertTrue((0.25...0.3).contains(try XCTUnwrap(st.boxPadX)))
        XCTAssertTrue((0.15...0.2).contains(try XCTUnwrap(st.boxPadY)))
    }

    /// Saved with the project and as a preset, it comes back the same; someone who has the 1.4 set already gets it
    /// added once, at the end, and the copy is theirs.
    func testYellowBoxIsSavedAndAdded() throws {
        let caps = Captions(language: "cs", words: [], cues: [], style: yellowBox.style, templateID: yellowBox.id)
        let back = try JSONDecoder().decode(Captions.self, from: JSONEncoder().encode(caps))
        XCTAssertEqual(back.style, yellowBox.style)
        XCTAssertEqual(back.templateID, yellowBox.id)
        let list = try JSONDecoder().decode([CaptionTemplate].self, from: JSONEncoder().encode([yellowBox]))
        XCTAssertEqual(list.first?.style, yellowBox.style)

        let had = CaptionTemplate.builtIns.filter { $0.name != "Yellow Box" }.map { t -> CaptionTemplate in var c = t; c.builtIn = false; return c }
        let out = TemplateStore.addPreset(had, named: "Yellow Box")
        XCTAssertEqual(out.map(\.id), had.map(\.id) + [yellowBox.id])
        XCTAssertFalse(try XCTUnwrap(out.last).builtIn)
        XCTAssertEqual(TemplateStore.addPreset(out, named: "Yellow Box").count, out.count)
        XCTAssertTrue(TemplateStore.laterPresets.contains { $0.name == "Yellow Box" })
    }

    /// The box hugs one line with the room set in em (measured on the drawn picture).
    func testYellowBoxPaddingInEm() throws {
        let st = yellowBox.style
        let px: CGFloat = 100
        let text = "Aa Bb"
        let img = try XCTUnwrap(CaptionRenderer.shared.sample(st, text: text, fontPixels: px)?.cgImage)
        let ink = try XCTUnwrap(Self.inkBounds(img))
        let font = CaptionRenderer.uiFont(st, size: px)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let up = max(glyphs.maxY, font.capHeight), down = max(-glyphs.minY, 0)
        XCTAssertEqual(ink.height, up + down + CGFloat(st.boxPadY!) * px * 2, accuracy: 4)
        XCTAssertEqual(ink.width, glyphs.width + CGFloat(st.boxPadX!) * px * 2, accuracy: 4)
    }

    /// Two lines: two boxes with clear picture between them, not one block.
    func testYellowBoxOneBoxPerLine() throws {
        let img = try XCTUnwrap(CaptionRenderer.shared.sample(yellowBox.style, text: "první řádek\ndruhý řádek",
                                                                fontPixels: 100)?.cgImage)
        let rows = Self.inkRows(img)
        // runs of rows with something drawn, down the picture
        var runs: [ClosedRange<Int>] = []
        for y in rows {
            if let last = runs.last, last.upperBound == y - 1 { runs[runs.count - 1] = last.lowerBound...y }
            else { runs.append(y...y) }
        }
        XCTAssertEqual(runs.count, 2, "\(runs)")
        if runs.count == 2 { XCTAssertGreaterThan(runs[1].lowerBound - runs[0].upperBound, 3) }
    }

    /// Czech accents and descenders stay inside the black box: the box reaches past the tallest accent and the
    /// lowest descender, and the edges of the picture are black box, never yellow letters.
    func testYellowBoxKeepsCzechAccentsInside() throws {
        let st = yellowBox.style
        let px: CGFloat = 100
        let text = "ŮČŘŽ ůčřž gj"
        let img = try XCTUnwrap(CaptionRenderer.shared.sample(st, text: text, fontPixels: px)?.cgImage)
        let ink = try XCTUnwrap(Self.inkBounds(img))
        let font = CaptionRenderer.uiFont(st, size: px)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // the box is the glyphs (accents included) plus the room on both sides
        XCTAssertGreaterThanOrEqual(ink.height + 2, glyphs.height + CGFloat(st.boxPadY!) * px * 2)
        // the top and bottom few rows of the box are black: no accent or descender pokes out
        let colors = Self.rowColors(img, rows: [Int(ink.minY) + 2, Int(ink.maxY) - 2], from: Int(ink.minX), to: Int(ink.maxX))
        for c in colors { XCTAssertTrue(c.r < 0.05 && c.g < 0.05 && c.b < 0.05, "\(c)") }
    }

    /// Static: the frame does not change while the line is on screen.
    func testYellowBoxDoesNotAnimate() throws {
        let words = [("jedna", 0.0), ("dva", 0.5), ("tři", 1.0)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.1 + 0.45) }
        var caps = Captions(language: "cs", words: words, cues: [], style: yellowBox.style, templateID: yellowBox.id)
        caps.cues = [CaptionCue(start: 0, end: 1.5, text: "jedna dva tři", words: words)]
        let canvas = CGSize(width: 1080, height: 1920)
        func shot(_ t: Double) throws -> Data? {
            let img = try XCTUnwrap(CaptionRenderer.shared.overlay(caps, at: t, canvas: canvas))
            return UIImage(cgImage: try XCTUnwrap(CIContext().createCGImage(img, from: img.extent))).pngData()
        }
        let a = try shot(0.02), b = try shot(0.7), c = try shot(1.45)
        XCTAssertEqual(a, b)
        XCTAssertEqual(b, c)
        XCTAssertNil(CaptionRenderer.shared.overlay(caps, at: 1.6, canvas: canvas))
    }

    /// Rows of a picture with anything drawn.
    static func inkRows(_ img: CGImage) -> [Int] {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<h).filter { y in (0..<w).contains { px[(y * w + $0) * 4 + 3] > 8 } }
    }

    /// The colors along the given rows (only fully drawn pixels), between two columns.
    static func rowColors(_ img: CGImage, rows: [Int], from x0: Int, to x1: Int) -> [RGBA] {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var out: [RGBA] = []
        for y in rows where y >= 0 && y < h { for x in max(x0 + 2, 0)..<min(x1 - 1, w) {
            let i = (y * w + x) * 4
            guard px[i + 3] == 255 else { continue }
            out.append(RGBA(r: Double(px[i]) / 255, g: Double(px[i + 1]) / 255, b: Double(px[i + 2]) / 255))
        } }
        return out
    }
}
