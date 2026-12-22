import XCTest
@testable import Bombocut

/// Saved effect stacks (iOS 1.5.2 37, Krystof 2026-12-22: "uložit Stack efektů do oblíbených"): the effects in order
/// with their settings under a name, kept on the phone, put on what is selected instead of its effects.
final class FXFavoriteStacksTests: XCTestCase {
    private var sample: [ClipFX] {
        var vhs = ClipFX.factory(.vhs)
        vhs.vhs?.intensity = 0.8
        var wig = ClipFX.factory(.wiggle)
        wig.wiggle = WiggleFX(amount: 0.6, size: 0.2, speed: 0)
        return [vhs, wig, ClipFX.factory(.gaussianBlur)]
    }

    func testEncodeDecodeKeepsOrderAndSettings() throws {
        let s = SavedFXStack(name: "Tape wobble", effects: sample)
        let back = try JSONDecoder().decode(SavedFXStack.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(back.effects.map(\.kind), [.vhs, .wiggle, .gaussianBlur])
        XCTAssertEqual(back.effects[0].vhsSettings.intensity, 0.8)
        XCTAssertEqual(back.effects[1].wiggleSettings, WiggleFX(amount: 0.6, size: 0.2, speed: 0))
        // the list as it is saved in the file
        let list = FXFavoriteStacks.decode(FXFavoriteStacks.encode([s, SavedFXStack(name: "B", effects: [sample[2]])])!)
        XCTAssertEqual(list?.map(\.name), ["Tape wobble", "B"])
    }

    func testAnUnknownEffectIsLeftOutTheRestOpens() throws {
        let json = #"[{"id":"6D3F1C2A-1111-2222-3333-444455556666","name":"New","effects":[{"kind":"vhs","vhs":{}},{"kind":"hologram"},{"kind":"wiggle","wiggle":{"amount":0.5}}]},{"name":"Empty","effects":[{"kind":"hologram"}]}]"#
        let list = try XCTUnwrap(FXFavoriteStacks.decode(Data(json.utf8)))
        XCTAssertEqual(list.count, 1)                   // a stack with nothing this app knows is dropped
        XCTAssertEqual(list[0].effects.map(\.kind), [.vhs, .wiggle])
        XCTAssertEqual(list[0].effects[1].wiggleSettings.amount, 0.5)
        XCTAssertEqual(list[0].effects[1].wiggleSettings.size, WiggleFX().size)
        XCTAssertNil(FXFavoriteStacks.decode(Data("nope".utf8)))
    }

    func testNameAndWhatBelongsToOneClip() {
        XCTAssertEqual(SavedFXStack.autoName(sample), "VHS Overlay + Wiggle + Gaussian Blur")
        // Censor's tracking and found faces belong to one clip: left out like when it is remembered
        var censor = ClipFX.factory(.censor)
        censor.censor?.faces = true
        censor.censor?.track = true
        let s = SavedFXStack(name: "x", effects: [censor, censor, sample[0]])
        XCTAssertEqual(s.effects.map(\.kind), [.censor, .vhs])   // one of each kind
        XCTAssertFalse(s.effects[0].censorSettings.faces)
        XCTAssertFalse(s.effects[0].censorSettings.track)
        XCTAssertTrue(s.matches([censor, sample[0]]))
        XCTAssertFalse(s.matches([sample[0], censor]))           // another order is another look
        // what works where: a text takes no VHS
        let text = Overlay(kind: .text("Hi"), start: 0, duration: 1)
        XCTAssertEqual(SavedFXStack(name: "y", effects: sample).fitting { $0.fits(text) }.map(\.kind), [.wiggle, .gaussianBlur])
    }

    func testAddRenameDelete() {
        let store = FXFavoriteStacks(url: nil)
        XCTAssertNil(store.add([]))
        let a = store.add(sample)
        let b = store.add([sample[2], sample[1]])
        XCTAssertEqual(store.all.map(\.id), [b?.id, a?.id].compactMap { $0 })   // the newest first
        XCTAssertEqual(store.all[0].name, "Gaussian Blur + Wiggle")
        store.rename(a!.id, to: "  Mine  ")
        XCTAssertEqual(store.all[1].name, "Mine")
        store.rename(a!.id, to: "   ")
        XCTAssertEqual(store.all[1].name, "Mine")
        store.delete(b!.id)
        XCTAssertEqual(store.all.map(\.name), ["Mine"])
    }

    func testKeptInTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fx-stacks-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        FXFavoriteStacks(url: url).add(sample)
        let again = FXFavoriteStacks(url: url)
        XCTAssertEqual(again.all.count, 1)
        XCTAssertEqual(again.all[0].effects, SavedFXStack.cleaned(sample))
    }
}
