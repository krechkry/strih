import XCTest
@testable import Bombocut

final class KeymapTests: XCTestCase {
    func testReadsAndWritesKeys() {
        XCTAssertEqual(Stroke("cmd+b"), Stroke("b", .cmd))
        XCTAssertEqual(Stroke("shift+cmd+z"), Stroke("z", [.cmd, .shift]))
        XCTAssertEqual(Stroke("cmd++"), Stroke("+", .cmd))
        XCTAssertEqual(Stroke("cmd+-"), Stroke("-", .cmd))
        XCTAssertEqual(Stroke("alt+up").name, "⌥↑")
        XCTAssertEqual(Stroke("shift+cmd+z").name, "⇧⌘Z")
        XCTAssertEqual(Stroke("f12").name, "F12")
    }

    /// In every set one key does one thing, and what is most needed has a key.
    func testNoKeyDoesTwoThings() {
        for b in Keymap.Base.allCases {
            let t = Keymap(base: b).table, all = t.values.flatMap { $0 }
            XCTAssertEqual(all.count, Set(all).count, "\(b)")
            for id in Keymap.standard.keys { XCTAssertNotNil(t[id], "\(b): \(id) has no key") }
            XCTAssertTrue(all.allSatisfy { !$0.isTaken })
        }
        // none is written twice in the lists themselves either
        for list in [Keymap.standard, Keymap.resolve, Keymap.premiere] { let all = Keymap.read(list).values.flatMap { $0 }; XCTAssertEqual(all.count, Set(all).count) }
        XCTAssertEqual(Keymap().table["split"], [Stroke("cmd+b"), Stroke("b")])
        XCTAssertEqual(Keymap(base: .premiere).table["split"], [Stroke("cmd+k")])
        XCTAssertEqual(Keymap(base: .resolve).table["tool.speed"], [Stroke("r"), Stroke("cmd+r")])
    }

    func testAKeyMovesToTheCommandItIsGivenTo() throws {
        var m = Keymap()
        XCTAssertEqual(m.set(Stroke("t"), for: "tool.speed"), "slip")
        XCTAssertEqual(m.table["tool.speed"], [Stroke("t")])
        XCTAssertNil(m.table["slip"])
        // one of two keys goes, the other one stays
        XCTAssertEqual(m.set(Stroke("b"), for: "tool.crop"), "split")
        XCTAssertEqual(m.table["split"], [Stroke("cmd+b")])
        XCTAssertNil(m.set(nil, for: "off"))
        XCTAssertNil(m.table["off"])
        XCTAssertNil(m.set(Stroke("cmd+b"), for: "split"), "its own key again")
        XCTAssertEqual(try JSONDecoder().decode(Keymap.self, from: JSONEncoder().encode(m)), m)
        m.own = [:]
        XCTAssertEqual(m, Keymap())
    }

    // MARK: DaVinci

    /// A file as Resolve writes it, with made up names.
    private func file(_ presets: [(String, [(String, [Int])])]) -> Data {
        var b: [UInt8] = []
        func number(_ n: Int, _ to: inout [UInt8]) { to += [24, 16, 8, 0].map { UInt8(n >> $0 & 0xFF) } }
        func word(_ t: String, _ to: inout [UInt8]) { let u = Array(t.utf16); number(u.count * 2, &to); for x in u { to += [UInt8(x >> 8), UInt8(x & 0xFF)] } }
        number(1, &b); number(presets.count, &b)
        for (name, all) in presets {
            word(name, &b)
            var inside: [UInt8] = []
            number(1, &inside); number(all.count, &inside)
            for (n, keys) in all { word(n, &inside); number(keys.count, &inside); for k in keys { number(1, &inside); number(k, &inside) } }
            number(inside.count, &b)
            b += inside
        }
        return Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<SmKeyboardPresetList DbId=\"x\">\n <FieldsBlob/>\n <PresetListBA>" + b.map { String(format: "%02x", $0) }.joined() + "</PresetListBA>\n</SmKeyboardPresetList>\n").utf8)
    }

    func testReadsAPresetOfResolve() throws {
        let cmd = 0x0400_0000, shift = 0x0200_0000, alt = 0x0800_0000
        let some = file([("Moje ruce", [("editBlade", [0x42]), ("editBladeRazor", [cmd | 0x4B]), ("editSnapping", [0x53]), ("controlStepReverse", [0x0100_0012]), ("controlClipPrev", [0x0100_0013, 0x0100_0012]),
                                        ("editInsertOverwriteActionInsert", [0x0100_0038]), ("editDelete", [shift | 0x0100_0003]), ("editPasteAttributes", [alt | 0x56]), ("fileNewProject", [0]), ("nodesAddSerial", [0x4E])]),
                         ("Druhá", [("markIn", [0x49])])])
        let all = try XCTUnwrap(Keymap.resolvePresets(some))
        XCTAssertEqual(all.map(\.name), ["Moje ruce", "Druhá"])
        XCTAssertEqual(all[0].keys, ["split": [Stroke("cmd+k"), Stroke("b")], "snap": [Stroke("s")], "stepBack": [Stroke("left")], "cutBack": [Stroke("up"), Stroke("left")],
                                     "insert": [Stroke("f9")], "deleteClose": [Stroke("shift+back")], "pasteStyle": [Stroke("alt+v")]])
        let t = Keymap(base: .resolve, own: all[0].keys).table
        XCTAssertEqual(all[0].others, 1, "a command with a key that isn't here (one without a key doesn't count)")
        let new = Keymap(base: .resolve, own: all[0].keys), c = Keymap().changes(to: new)
        XCTAssertEqual(c["split"]?.from, Keymap().table["split"])
        XCTAssertEqual(c["split"]?.to, [Stroke("cmd+k"), Stroke("b")])
        XCTAssertNil(c["new"], "the same as before")
        XCTAssertTrue(new.changes(to: new).isEmpty)
        XCTAssertNil(Keymap(own: ["split": [Stroke("b"), Stroke("cmd+b")]]).changes(to: Keymap(own: ["split": [Stroke("cmd+b"), Stroke("b")]]))["split"], "the same keys in another order")
        XCTAssertEqual(t["stepBack"], [Stroke("left")])
        XCTAssertEqual(t["cutBack"], [Stroke("up")], "the second key belongs to somebody else")
        XCTAssertEqual(t["new"], [Stroke("cmd+n")], "what has no key there keeps ours")
        XCTAssertEqual(t["snap"], [Stroke("s")])
    }

    func testAnotherFileIsRefused() {
        XCTAssertNil(Keymap.resolvePresets(Data("hello".utf8)))
        XCTAssertNil(Keymap.resolvePresets(Data("<PresetListBA>zz</PresetListBA>".utf8)))
        XCTAssertNil(Keymap.resolvePresets(Data("<PresetListBA>000000010000000100000fff0044</PresetListBA>".utf8)))
        XCTAssertNil(Keymap.resolvePresets(Data("<PresetListBA>0000000100000001ffffffffffffffffffffffffffffffff</PresetListBA>".utf8)))
        // cut in the middle
        let whole = file([("a", [("markIn", [0x49]), ("markOut", [0x4F])])]), t = String(decoding: whole, as: UTF8.self), cut = t.replacingOccurrences(of: "0000004f</", with: "</")
        XCTAssertNotEqual(cut, t)
        XCTAssertNil(Keymap.resolvePresets(Data(cut.utf8)))
    }
}
