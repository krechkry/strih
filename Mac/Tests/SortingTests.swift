import XCTest
@testable import Bombocut

/// Telling footage apart: what goes where, what gets a name, what is left alone, and that a sort is one step back.
@MainActor final class SortingTests: XCTestCase {
    private func ear(_ length: Double, _ top: [String: Double], mean: [String: Double]? = nil, _ more: (inout Ear) -> Void = { _ in }) -> Ear {
        var e = Ear()
        (e.length, e.heard, e.top, e.mean) = (length, length, top, mean ?? top)
        (e.peak, e.sway, e.pitch, e.low, e.hiss) = (0.4, 4, 900, 0.1, -18)
        more(&e)
        return e
    }
    private func sound(_ name: String, _ e: Ear?, said: Sorting.Said? = nil, way: [String] = []) -> Sorting.Guess {
        Sorting.guess(Sorting.Item(file: "a", name: name, way: way, kind: .sound, length: e?.length ?? 1, ear: e, said: said))
    }

    func testPictures() {
        func video(_ s: Sorting.Said?) -> Sorting.Drawer? { Sorting.guess(Sorting.Item(file: "a", name: "C0004", kind: .video, length: 20, said: s)).drawer }
        XCTAssertEqual(Sorting.guess(Sorting.Item(file: "a", name: "IMG_1", kind: .photo)).drawer, .photos)
        XCTAssertEqual(video(nil), .video)
        XCTAssertEqual(video(Sorting.Said(words: 40, share: 0.7, voice: true)), .spoken)
        XCTAssertEqual(video(Sorting.Said()), .illustrative)
        // a word from behind the camera
        XCTAssertEqual(video(Sorting.Said(words: 2, share: 0.04, voice: true)), .illustrative)
        XCTAssertEqual(video(Sorting.Said(words: 12, share: 0.2, voice: true)), .video)
        XCTAssertEqual(video(Sorting.Said(voice: true, unwritten: true)), .video)
        // names from a camera are never changed
        XCTAssertNil(Sorting.guess(Sorting.Item(file: "a", name: "C0004", kind: .video, length: 20, said: Sorting.Said())).name)
    }

    func testSounds() {
        let song = sound("audio_c0c8b1e2f4", ear(140, ["music": 0.95, "piano": 0.8], mean: ["music": 0.9, "piano": 0.7]), said: Sorting.Said(bpm: 92.3))
        XCTAssertEqual(song.drawer, .music)
        XCTAssertEqual(song.name?.cs, "Hudba, klidná, klavír, 92 BPM")
        let whoosh = sound("8c1f77aa03", ear(0.8, ["whoosh_swoosh_swish": 0.9]))
        XCTAssertEqual(whoosh.drawer, .effects)
        XCTAssertEqual(whoosh.name, Sorting.Both("Whoosh", "Švih"))
        let voice = sound("PTT-20240512-WA0011", ear(8, ["speech": 0.95]), said: Sorting.Said(words: 12, share: 0.8, begins: "Tak jo jedeme", voice: true))
        XCTAssertEqual(voice.drawer, .voice)
        XCTAssertEqual(voice.name?.cs, "Hlas: Tak jo jedeme")
        // rain for half a minute is a place, for two seconds an effect
        XCTAssertEqual(sound("001", ear(40, ["rain": 0.8])).drawer, .ambience)
        XCTAssertEqual(sound("001", ear(2, ["rain": 0.8])).drawer, .effects)
        // nobody knows what it is: a short one is an effect without a name, a longer one stays where it is
        let short = sound("001", ear(1.5, ["tap": 0.3]) { $0.hiss = -20; $0.sway = 4 })
        XCTAssertEqual(short.drawer, .effects)
        XCTAssertTrue(short.nameless)
        XCTAssertNil(short.name)
        XCTAssertNil(sound("001", ear(12, ["tap": 0.3])).drawer)
        // two things heard the same: it doesn't choose
        XCTAssertNil(Sorting.sign(ear(3, ["cough": 0.85, "dog_bark": 0.82])))
        // among many birds one croak: they are still birds, a croak as sure as they are is a frog
        XCTAssertEqual(Sorting.sign(ear(60, ["bird": 0.95, "frog_croak": 0.78], mean: ["bird": 0.7, "frog_croak": 0.05]))?.name.cs, "Ptáci")
        XCTAssertEqual(Sorting.sign(ear(60, ["bird": 0.78, "frog_croak": 0.95], mean: ["bird": 0.3, "frog_croak": 0.75]))?.name.cs, "Žáby")
        // deep and loudest at once: a blow, not a whoosh
        XCTAssertNotEqual(sound("001", ear(3, ["whoosh_swoosh_swish": 0.9]) { $0.low = 0.85; $0.peak = 0.05; $0.pitch = 180 }).name?.cs, "Švih")
        // the number on a record and an artist nobody knows aren't a name
        let titled = sound("audio_c0c8b1e2f4", ear(140, ["music": 0.95]) { $0.title = "07 - Ranní káva"; $0.artist = "Unknown artist" })
        XCTAssertEqual(titled.name?.cs, "Ranní káva")
        XCTAssertNil(sound("001", nil).drawer)
        XCTAssertNil(sound("001", ear(3, [:])).drawer)
    }

    func testWhatItCannotRead() {
        let why = Sorting.Both("the file can't be read", "soubor nejde přečíst")
        let g = Sorting.guess(Sorting.Item(file: "a", name: "001", kind: .sound, trouble: why))
        XCTAssertNil(g.drawer)
        XCTAssertEqual(g.why, why)
    }

    func testNames() {
        for bad in ["mixkit-1490", "audio_c0c8b1e2f4", "WhatsApp Audio 2024-05-12 at 14.22.31", "AUD-20240512-WA0007", "REC001", "ZOOM0012_LR", "20240512_142231", "videoplayback (3)", "ssstik.io_1714567890123",
                    "Nahrávka 7", "Nový záznam 4", "sfx_014", "untitled-1-final-FINAL2", "f3a9c2e1-88b1-4a0e-9b0e-112233445566", "dQw4w9WgXcQ", "Kopie - zvuk1", "Audio 01", "qwrtzp", "file_example_400"] {
            XCTAssertTrue(Sorting.Words(bad).isNonsense, bad)
        }
        for good in ["Rozhovor kuchyň", "potlesk sál", "Hudba na titulky", "krk", "Sneaky Snitch", "BOOM_deep_hit", "01 - Intro"] {
            XCTAssertFalse(Sorting.Words(good).isNonsense, good)
            XCTAssertNil(Sorting.Words(good).cleaned, good)
        }
        XCTAssertEqual(Sorting.Words("mixkit-fast-whoosh-transition-1490.wav").cleaned, "Fast whoosh transition")
        XCTAssertEqual(Sorting.Words("ES_Gentle Rain - Epidemic Sound").cleaned, "Gentle Rain")
        XCTAssertEqual(Sorting.Words("123456__somebody__door-front-closing-a").cleaned, "Door front closing")
        XCTAssertFalse(sound("krk", ear(1.5, ["tap": 0.3])).nameless)
        // a good name stays, whatever is heard
        XCTAssertNil(sound("potlesk sál", ear(5, ["applause": 0.9])).name)
        var n = Sorting.Names(["Švih", "Klik"])
        XCTAssertEqual(["Švih", "Švih", "Riser", "Riser"].map { n.free($0) }, ["Švih 2", "Švih 3", "Riser", "Riser 2"])
    }

    func testIntoFolders() {
        var s = Shelf(), n = 0
        let id: (Int) -> UUID = { k in UUID(uuidString: "00000000-0000-0000-0000-" + String(format: "%012X", k + n * 100))! }
        s.names["x"] = "Moje"
        s.sort([.init(file: "a", to: .spoken), .init(file: "b", to: .illustrative), .init(file: "c", to: .effects, name: "Švih"), .init(file: "d", to: .ambience), .init(file: "e", name: "Hlas")], czech: true, id: id)
        XCTAssertEqual(s.path(s.place["a"]), "Video / Mluvené")
        XCTAssertEqual(s.path(s.place["d"]), "Zvukové efekty / Atmosféry")
        XCTAssertEqual(s.names, ["x": "Moje", "c": "Švih", "e": "Hlas"])
        XCTAssertNil(s.place["e"])
        XCTAssertTrue(s.mine.isEmpty && s.called.isEmpty)
        // the same folders again, whatever they are called and wherever they lie
        let effects = s.place["c"]!
        s.rename(effects, "SFX")
        n = 1
        s.sort([.init(file: "f", to: .effects)], czech: false, id: id)
        XCTAssertEqual(s.place["f"], effects)
        XCTAssertEqual(s.folders.count, 5)
        // what the person has placed isn't offered, what the app has placed is
        s.put(["a"], in: nil, hand: true)
        XCTAssertEqual(s.sortable(["a", "b", "g"]), ["b", "g"])
        // a folder of the person with the right name is used
        var t = Shelf()
        let mine = t.make("hudba")
        t.sort([.init(file: "a", to: .music)], czech: true, id: id)
        XCTAssertEqual(t.place["a"], mine)
        XCTAssertEqual(t.folders.count, 1)
        // inside of a folder everything stays in it
        var u = Shelf()
        let root = u.make("Stažené")
        u.sort([.init(file: "a", to: .music)], czech: true, id: id)
        n = 2
        u.sort([.init(file: "b", to: .music)], in: root, czech: true, id: id)
        XCTAssertEqual(u.path(u.place["b"]), "Stažené / Hudba")
        XCTAssertEqual(u.path(u.place["a"]), "Hudba")
    }

    func testOneStepBack() throws {
        var d = ProjectDoc(Project(name: "Zkouška"))
        let id: (Int) -> UUID = { UUID(uuidString: "00000000-0000-0000-0000-" + String(format: "%012X", $0))! }
        d.arrange("Roztřídit") { $0.sort([.init(file: "a", to: .music, name: "Hudba"), .init(file: "b", to: .effects, name: "Švih")], czech: true, id: id) }
        XCTAssertEqual(d.shelf.folders.count, 2)
        _ = try d.undo()
        XCTAssertTrue(d.shelf.isEmpty)
        _ = try d.redo()
        XCTAssertEqual(d.shelf.names["b"], "Švih")
    }

    func testSaid() {
        var f = FootageFile(key: "k", name: "a")
        f.length = 10
        f.words = ["Ahoj,", "tak", "jsme", "konečně", "tady", "na", "tom", "krásném", "místě."].enumerated().map { Spoken.Word(text: $1, from: Double($0) * 0.5 + 1, to: Double($0) * 0.5 + 1.4) }
        let s = Sorting.Said(f)
        XCTAssertEqual(s.words, 9)
        XCTAssertEqual(s.share, 0.44, accuracy: 0.001)
        XCTAssertEqual(s.begins, "Ahoj, tak jsme konečně tady na tom")
        XCTAssertTrue(s.voice)
    }
}
