import XCTest
@testable import Bombocut

/// Presets and favorites on several devices, merged one by one (iOS 1.5.2 41). iCloud's key-value store is played by
/// `Sky`: it keeps the last value sent for a whole key, like the real one, so one device's list can replace another's.
final class SyncedListsTests: XCTestCase {
    private final class Sky { var values: [String: NSObject] = [:] }

    private final class Phone: KeyValueCloud {
        let sky: Sky, lists: SyncedLists, folder: URL, defaults: UserDefaults
        private var values: [String: NSObject] = [:]
        private var unsent = Set<String>()
        private let relay = Relay()
        private let suite = "SyncedListsTests." + UUID().uuidString

        private final class Relay: KeyValueCloud {
            weak var to: Phone?
            func object(forKey key: String) -> Any? { to?.object(forKey: key) }
            func set(_ value: Any?, forKey key: String) { to?.set(value, forKey: key) }
        }

        init(_ sky: Sky, clock: @escaping () -> Int64) throws {
            self.sky = sky
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defaults = UserDefaults(suiteName: suite)!
            lists = SyncedLists(cloud: relay, defaults: defaults, folder: folder)
            lists.now = clock
            relay.to = self
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }

        func object(forKey key: String) -> Any? { values[key] }
        func set(_ value: Any?, forKey key: String) {
            values[key] = value as? NSObject
            unsent.insert(key)
        }

        private var met = false

        /// Online: what waits goes up, everything newer comes down and is merged, what that made goes up. The very
        /// first time what is in iCloud comes down before anything goes up (Apple's store does it that way).
        func online() {
            if !met { values = sky.values; unsent = []; met = true }
            for _ in 0..<2 {
                lists.syncAll()
                for k in unsent { sky.values[k] = values[k] }
                unsent = []
                values = sky.values
                lists.syncAll()
            }
            for k in unsent { sky.values[k] = values[k] }
            unsent = []
        }

        /// What waits goes up first, before anything came down: the other device's list is replaced in iCloud.
        func sendBlindly() {
            lists.syncAll()
            for k in unsent { sky.values[k] = values[k] }
            unsent = []
        }

        var presets: [TextPreset] { lists.load(TextPreset.self, "text-presets.json") }
        var names: [String] { presets.map(\.name) }
        func save(_ p: [TextPreset]) { lists.save(p, "text-presets.json") }
        func add(_ name: String) -> TextPreset {
            let p = TextPreset(name: name, style: CaptionStyle())
            save(presets + [p])
            return p
        }
        func rename(_ id: UUID, _ name: String) { save(presets.map { p in var n = p; if p.id == id { n.name = name }; return n }) }
        func delete(_ id: UUID) { lists.delete([id.uuidString], "text-presets.json") }
        var file: Data? { try? Data(contentsOf: folder.appendingPathComponent("text-presets.json")) }

        /// 1.5.1 and older: takes the whole list, and sends the whole list back with what it knows.
        func oldVersion(_ change: (inout [TextPreset]) -> Void) throws {
            var all = try JSONDecoder().decode([TextPreset].self, from: XCTUnwrap(sky.values["file.textPresets"] as? Data))
            change(&all)
            for i in all.indices { all[i].extra = Extra() }     // it drops what it doesn't know
            sky.values["file.textPresets"] = try JSONEncoder().encode(all) as NSData
        }
    }

    private var time: Int64 = 1_000_000
    private let sky = Sky()
    private func phone() throws -> Phone { try Phone(sky) { [unowned self] in time += 1000; return time } }

    private func settle(_ all: Phone...) {
        for _ in 0..<3 { all.forEach { $0.online() } }
        for p in all.dropFirst() {
            XCTAssertEqual(p.presets, all[0].presets, "every device ends up with the same")
        }
        // and then it is quiet: nothing keeps going back and forth
        let before = sky.values
        all.forEach { $0.online() }
        XCTAssertEqual(before, sky.values)
    }

    func testBothOfflineBothKept() throws {
        let a = try phone(), b = try phone()
        let one = a.add("One")
        settle(a, b)
        XCTAssertEqual(b.names, ["One"])
        _ = a.add("From A")
        _ = b.add("From B")
        a.rename(one.id, "One, renamed")
        a.sendBlindly()
        b.sendBlindly()     // its list lands over A's
        settle(a, b)
        XCTAssertEqual(Set(a.names), ["One, renamed", "From A", "From B"])
    }

    func testDeletedStaysDeleted() throws {
        let a = try phone(), b = try phone()
        let one = a.add("One"), two = a.add("Two")
        settle(a, b)
        a.delete(one.id)
        _ = b.add("Three")
        a.sendBlindly()
        b.sendBlindly()     // has "One" in it, and no word of it being deleted
        settle(a, b)
        XCTAssertEqual(Set(a.names), ["Two", "Three"])
        // a device that was away the whole time
        a.delete(two.id)
        settle(a, b)
        XCTAssertEqual(b.names, ["Three"])
    }

    /// Deleted on one, changed later on the other: the later one counts. The other way round it is gone.
    func testDeletedAgainstChanged() throws {
        let a = try phone(), b = try phone()
        let one = a.add("One"), two = a.add("Two")
        settle(a, b)
        a.delete(one.id)
        b.rename(one.id, "One, still used")
        b.rename(two.id, "Two, renamed")
        a.delete(two.id)
        settle(a, b)
        XCTAssertEqual(a.names, ["One, still used"])
    }

    func testLaterChangeWins() throws {
        let a = try phone(), b = try phone()
        let one = a.add("One")
        settle(a, b)
        b.rename(one.id, "Earlier")
        a.rename(one.id, "Later")
        a.sendBlindly()
        b.sendBlindly()
        settle(a, b)
        XCTAssertEqual(a.names, ["Later"])
    }

    func testWithAnOlderVersion() throws {
        let a = try phone(), b = try phone()
        let one = a.add("One"), two = a.add("Two")
        settle(a, b)
        // changed and added there: taken
        try a.oldVersion { $0[0].name = "One from 1.5.1"; $0.append(TextPreset(name: "Three", style: CaptionStyle())) }
        settle(a, b)
        XCTAssertEqual(Set(a.names), ["One from 1.5.1", "Two", "Three"])
        // an old list sent again: our newer change stays, and what we deleted stays deleted
        let stale = sky.values["file.textPresets"]
        a.rename(one.id, "One, newest")
        a.delete(two.id)
        settle(a, b)
        sky.values["file.textPresets"] = stale
        settle(a, b)
        XCTAssertEqual(Set(a.names), ["One, newest", "Three"])
        // missing in its list: not a reason to throw ours away
        try a.oldVersion { $0.removeAll() }
        settle(a, b)
        XCTAssertEqual(Set(a.names), ["One, newest", "Three"])
    }

    /// The first start after the update: lists without any marks on both sides, nothing is lost.
    func testFirstStart() throws {
        let a = try phone(), b = try phone()
        let shared = TextPreset(name: "Shared", style: CaptionStyle())
        var other = shared
        other.name = "Shared, in iCloud"
        let enc = JSONEncoder()
        try enc.encode([shared, TextPreset(name: "Only A", style: CaptionStyle())]).write(to: a.folder.appendingPathComponent("text-presets.json"))
        try enc.encode([TextPreset(name: "Only B", style: CaptionStyle())]).write(to: b.folder.appendingPathComponent("text-presets.json"))
        sky.values["file.textPresets"] = try enc.encode([other]) as NSData
        settle(a, b)
        XCTAssertEqual(Set(a.names), ["Shared, in iCloud", "Only A", "Only B"])
    }

    /// Presets with unknown fields, and ones this version can't read, stay in the file through every change.
    func testUnknownPresetsStay() throws {
        let a = try phone(), b = try phone()
        let one = a.add("One")
        guard case .array(var all) = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(a.file)), case .object(var first) = all[0] else { return XCTFail("file") }
        first["glow"] = .object(["size": .int(3)])
        all = [.object(first), .object(["id": .string("X"), "hologram": .bool(true)])]
        try JSONEncoder().encode(all).write(to: a.folder.appendingPathComponent("text-presets.json"))
        XCTAssertEqual(a.names, ["One"])
        a.rename(one.id, "Renamed")
        settle(a, b)
        _ = b.add("Two")
        b.rename(one.id, "Renamed twice")
        settle(a, b)
        for p in [a, b] {
            let now = try JSONDecoder().decode([JSONValue].self, from: XCTUnwrap(p.file))
            XCTAssertEqual(now.count, 3)
            XCTAssertEqual(now.first { $0["id"] == .string(one.id.uuidString) }?["glow"], .object(["size": .int(3)]))
            XCTAssertEqual(now.first { $0["id"] == .string("X") }?["hologram"], .bool(true))
        }
        let before = try JSONDecoder().decode([JSONValue].self, from: XCTUnwrap(b.file))
        // an older version drops the field it doesn't know but changes nothing: ours stays whole
        sky.values["file.textPresets"] = try JSONEncoder().encode(a.presets.map { p -> TextPreset in var n = p; n.extra = Extra(); return n }) as NSData
        settle(a, b)
        let after = try JSONDecoder().decode([JSONValue].self, from: XCTUnwrap(b.file))
        XCTAssertNotNil(after.first { $0["id"] == .string(one.id.uuidString) }?["glow"], "\(KeepUnknownTests.difference(.array(before), .array(after)) ?? "")")
    }

    /// A list written in a way this version can't read is left alone, here and in iCloud.
    func testForeignListIsLeftAlone() throws {
        let a = try phone()
        _ = a.add("One")
        sky.values["file.textPresets"] = Data(#"{"format":9}"#.utf8) as NSData
        a.online()
        let was = sky.values["file.textPresets"]
        _ = a.add("Two")
        a.online()
        XCTAssertEqual(a.names, ["One", "Two"])
        XCTAssertEqual(sky.values["file.textPresets"], was)
        // a broken file on the device is put aside, not written over
        try Data("broken".utf8).write(to: a.folder.appendingPathComponent("text-presets.json"))
        _ = a.add("Three")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: a.folder.path).filter { $0.hasPrefix("unreadable-") }.count, 1)
    }

    /// Liked fonts, colors and categories: plain settings, merged the same way.
    func testFavorites() throws {
        let a = try phone(), b = try phone()
        a.defaults.set("Anton,Inter", forKey: "likedFonts")
        a.defaults.set(#"["Skate"]"#, forKey: "filterCategories")
        a.defaults.set(#"{"bw":"f:Skate"}"#, forKey: "filterFolders")
        settle(a, b)
        XCTAssertEqual(b.defaults.string(forKey: "likedFonts"), "Anton,Inter")
        a.defaults.set("Lobster,Anton,Inter", forKey: "likedFonts")
        b.defaults.set("Anton,Bangers", forKey: "likedFonts")     // Inter not liked any more, Bangers new
        a.defaults.set(#"["Skate","Night"]"#, forKey: "filterCategories")
        b.defaults.set(#"["Skate","Beach"]"#, forKey: "filterCategories")
        b.defaults.set(#"{"bw":"f:Skate","vhs":"f:Beach"}"#, forKey: "filterFolders")
        a.sendBlindly()
        b.sendBlindly()
        settle(a, b)
        for p in [a, b] {
            XCTAssertEqual(Set(p.defaults.string(forKey: "likedFonts")!.split(separator: ",")), ["Lobster", "Anton", "Bangers"])
            XCTAssertEqual(Set(FilterFolders.decodeNames(p.defaults.string(forKey: "filterCategories")!)), ["Skate", "Night", "Beach"])
            XCTAssertEqual(FilterFolders.decodeMap(p.defaults.string(forKey: "filterFolders")!), ["bw": "f:Skate", "vhs": "f:Beach"])
        }
        // liked again after it was taken out
        a.defaults.set("Inter,Anton", forKey: "likedFonts")
        settle(a, b)
        XCTAssertEqual(Set(b.defaults.string(forKey: "likedFonts")!.split(separator: ",")), ["Anton", "Inter"])
    }

    /// Starting presets a new device puts in by itself don't bring back one deleted elsewhere.
    func testStartingPresetsDontReturn() throws {
        let a = try phone(), b = try phone()
        let all = CaptionTemplate.builtIns.map { t -> CaptionTemplate in var c = t; c.builtIn = false; return c }
        let file = "caption-templates.json"
        // A had deleted one before 1.5.2 (no mark), and changes and deletes one with it
        a.lists.save(Array(all.dropFirst()), file, .seeded)
        for k in ["presetsSeeded14"] + TemplateStore.seedKeys { sky.values[k] = true as NSNumber }
        a.online()
        var mine = all[1]
        mine.style.size = 0.123
        a.lists.save([mine], file)
        a.lists.delete([all[2].id.uuidString], file)
        a.online()
        // B put all of them in before iCloud came
        b.lists.save(all, file, .seeded)
        b.online()
        a.online()
        b.online()
        for p in [a, b] {
            let now = p.lists.load(CaptionTemplate.self, file)
            XCTAssertEqual(now.count, all.count - 2)
            XCTAssertFalse(now.contains { $0.id == all[0].id || $0.id == all[2].id })
            XCTAssertEqual(now.first { $0.id == mine.id }?.style.size, 0.123)
        }
        XCTAssertTrue(b.lists.isDeleted(all[2].id.uuidString, file))
    }

    /// The app's own stores on this device: delete deletes, save never takes away what it wasn't given.
    func testStores() throws {
        let url = Paths.docs.appendingPathComponent("text-presets.json")
        let was = try? Data(contentsOf: url)
        defer { if let was { try? was.write(to: url) } else { try? FileManager.default.removeItem(at: url) } }
        try? FileManager.default.removeItem(at: url)
        let a = TextPreset(name: "A", style: CaptionStyle()), b = TextPreset(name: "B", style: CaptionStyle())
        TextPresetStore.save([a])
        TextPresetStore.save([b])      // a list from a screen that didn't know about A
        XCTAssertEqual(Set(TextPresetStore.load().map(\.name)), ["A", "B"])
        TextPresetStore.delete(a.id)
        XCTAssertEqual(TextPresetStore.load(), [b])
        TextPresetStore.delete(b.id)
    }
}
