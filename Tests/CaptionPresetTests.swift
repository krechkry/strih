import XCTest
@testable import Bombocut

/// The caption presets of 1.4 (eight looks) and what happens to the old Clean / Punch / Box.
final class CaptionPresetTests: XCTestCase {
    private var legacy: [CaptionTemplate] { CaptionTemplate.legacyBuiltIns }

    func testEightPresetsWithTheirOwnIds() {
        let b = CaptionTemplate.builtIns
        XCTAssertEqual(b.map(\.name), ["Clean", "Brainrot", "Box highlight", "Mixed font", "Cinematic", "Cinematic 2",
                                       "Write on basic", "Popping"])
        XCTAssertEqual(Set(b.map(\.id)).count, 8)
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
        XCTAssertNotNil(s["Brainrot"]?.wordColors)
        XCTAssertEqual(s["Box highlight"]?.wordBox, true)
        XCTAssertEqual(s["Box highlight"]?.anim, .highlight)
        XCTAssertEqual(s["Mixed font"]?.shadowDistance, 0)
        XCTAssertNotNil(s["Mixed font"]?.shadowColor)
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
        for k in ["wordColors", "shadowColor", "boxRadius", "wordBox"] { XCTAssertFalse(json.contains(k)) }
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
        XCTAssertEqual(out.count, 8)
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
}
