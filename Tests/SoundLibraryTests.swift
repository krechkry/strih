import AVFoundation
import XCTest
@testable import Bombocut

/// Bombo Library (AUD-04): the manifest is read and checked (a license is required, only CC0 / public domain),
/// the starter set inside the app works offline, hearts are kept, and a library sound lands at the playhead as a
/// normal sound.
@MainActor
final class SoundLibraryTests: XCTestCase {
    private func item(_ id: String, license: String = "CC0-1.0", kind: String = "sfx", category: String = "UI",
                      title: String = "Click", file: String? = nil, source: String = "https://opengameart.org/content/x") -> [String: Any] {
        ["id": id, "title": title, "kind": kind, "category": category, "author": "Kenney", "license": license,
         "source": source, "duration": 1.5, "file": file ?? "audio/\(id).m4a", "checked": "2026-12-03"]
    }

    private func manifest(_ items: [[String: Any]], categories: [[String: Any]]? = nil) throws -> Data {
        var m: [String: Any] = ["version": categories == nil ? 1 : 2, "items": items]
        if let categories { m["categories"] = categories }
        return try JSONSerialization.data(withJSONObject: m)
    }

    private func category(_ id: String, kind: String = "sfx", en: String, cs: String,
                          subtypes: [(String, String, String)] = []) -> [String: Any] {
        ["id": id, "kind": kind, "name": ["en": en, "cs": cs], "icon": "wind",
         "subtypes": subtypes.map { ["id": $0.0, "name": ["en": $0.1, "cs": $0.2], "icon": $0.0 == "fast" ? "hare.fill" : "no.such.symbol"] }]
    }

    func testOnlyCC0AndPublicDomainGetIn() throws {
        var noLicense = item("d")
        noLicense.removeValue(forKey: "license")
        var newer = item("f")
        newer["kind"] = "video"   // a kind this app doesn't know: skipped alone, the rest stays
        let list = try LibraryManifest.read(try manifest([
            item("a"), item("b", license: "Public domain", kind: "music", category: "Classical"),
            item("c", license: "CC-BY-4.0"), noLicense, item("e", source: "not a link"),
            newer, item("a"), item("g", file: "../../secret"),
        ]))
        XCTAssertEqual(list.map(\.id), ["a", "b"])
        XCTAssertEqual(list[1].licenseName, loc("Public domain"))
    }

    func testBrokenManifestThrows() {
        XCTAssertThrowsError(try LibraryManifest.read(Data("nope".utf8)))
    }

    /// The starter set inside the app: a valid manifest, every file is there, music and effects, under 10 MB.
    func testStarterSetWorksOffline() throws {
        let dir = try XCTUnwrap(Bundle.main.url(forResource: "BomboLibrary", withExtension: nil), "starter set missing")
        let list = try LibraryManifest.read(try Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        XCTAssertGreaterThan(list.filter { $0.kind == .sfx }.count, 10)
        XCTAssertGreaterThanOrEqual(list.filter(\.isMusic).count, 3)
        var bytes = 0
        for i in list {
            let u = dir.appendingPathComponent(i.file)
            XCTAssertTrue(FileManager.default.fileExists(atPath: u.path), i.file)
            bytes += (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        }
        XCTAssertLessThan(bytes, 10_500_000)
        let lib = SoundLibrary(folder: tempFolder(), bundled: dir, defaults: suite())
        XCTAssertEqual(lib.items.count, list.count)
        XCTAssertNotNil(lib.localFile(try XCTUnwrap(list.first)))
    }

    func testHeartsAreKept() throws {
        let dir = tempFolder()
        try manifest([item("a"), item("b", kind: "music", category: "Lo-fi")]).write(to: dir.appendingPathComponent("manifest.json"))
        let d = suite()
        let lib = SoundLibrary(folder: tempFolder(), bundled: dir, defaults: d)
        lib.toggleLike(lib.items[1])
        XCTAssertEqual(lib.list(.liked, category: nil, search: "").map(\.id), ["b"])
        let again = SoundLibrary(folder: tempFolder(), bundled: dir, defaults: d)
        XCTAssertTrue(again.isLiked(again.items[1]))
        again.toggleLike(again.items[1])
        XCTAssertTrue(SoundLibrary(folder: tempFolder(), bundled: dir, defaults: d).liked.isEmpty)
    }

    func testTabsCategoriesAndSearch() throws {
        let dir = tempFolder()
        try manifest([item("a", title: "Click soft"), item("b", category: "Whoosh", title: "Swish"),
                      item("c", kind: "music", category: "Ragtime", title: "The Entertainer")])
            .write(to: dir.appendingPathComponent("manifest.json"))
        let lib = SoundLibrary(folder: tempFolder(), bundled: dir, defaults: suite())
        XCTAssertEqual(lib.list(.sfx, category: nil, search: "").count, 2)
        XCTAssertEqual(lib.list(.music, category: nil, search: "").map(\.id), ["c"])
        XCTAssertEqual(lib.categories(.sfx), ["UI", "Whoosh"])   // no category list: by name
        XCTAssertEqual(lib.list(.sfx, category: "Whoosh", search: "").map(\.id), ["b"])
        XCTAssertEqual(lib.list(.music, category: nil, search: "entertainer").map(\.id), ["c"])
        XCTAssertEqual(lib.list(.sfx, category: nil, search: "kenney").count, 2)
    }

    /// The curated library (manifest version 2): categories in the library's order (not the alphabet), inside a
    /// category the curator's order cut into subtype sections, names from the library.
    func testCuratedOrderCategoriesAndSubtypes() throws {
        let dir = tempFolder()
        var items: [[String: Any]] = []
        for (id, cat, sub, order) in [("w2", "whoosh", "slow", 2), ("u1", "ui", "click", 3), ("w1", "whoosh", "fast", 1),
                                      ("w3", "whoosh", "fast", 0), ("z", "zzz", "", 4)] {
            var i = item(id, category: cat, title: "Sound \(id)")
            i["order"] = order
            if !sub.isEmpty { i["subtype"] = sub }
            items.append(i)
        }
        items[0]["titles"] = ["cs": "Pomalý whoosh"]
        items[0]["tags"] = ["airy"]
        try manifest(items, categories: [
            category("whoosh", en: "Swooshes & whooshes", cs: "Swooshe a whooshe",
                     subtypes: [("fast", "Fast", "Rychlé"), ("slow", "Slow", "Pomalé")]),
            category("ui", en: "Clicks & UI", cs: "Kliky a UI"),
            ["id": "broken"],   // can't be read: skipped alone
        ]).write(to: dir.appendingPathComponent("manifest.json"))
        let lib = SoundLibrary(folder: tempFolder(), bundled: dir, defaults: suite())
        XCTAssertEqual(lib.categoryList.map(\.id), ["whoosh", "ui"])
        XCTAssertEqual(lib.categories(.sfx), ["whoosh", "ui", "zzz"])
        let all = lib.list(.sfx, category: nil, search: "")
        XCTAssertEqual(all.map(\.id), ["w3", "w1", "w2", "u1", "z"])
        XCTAssertEqual(lib.sections(all, category: nil).map(\.items.count), [3, 1, 1])
        let whoosh = lib.list(.sfx, category: "whoosh", search: "")
        let sections = lib.sections(whoosh, category: "whoosh")
        XCTAssertEqual(sections.map { $0.items.map(\.id) }, [["w3", "w1"], ["w2"]])
        XCTAssertNotNil(sections[0].title)
        XCTAssertEqual(lib.list(.sfx, category: nil, search: "airy").map(\.id), ["w2"])   // a tag
        XCTAssertEqual(lib.categoryName("zzz"), loc("zzz"))
        let cs = try XCTUnwrap(lib.category("whoosh")).name["cs"]
        XCTAssertEqual(cs, "Swooshe a whooshe")
        XCTAssertEqual(all[2].titles?["cs"], "Pomalý whoosh")
        // icons: the subtype's, a missing symbol falls back to the category's, unknown category to a wave
        XCTAssertEqual(lib.icon(all[0]), "hare.fill")
        XCTAssertEqual(lib.icon(all[2]), "wind")
        XCTAssertEqual(lib.icon(all[4]), "waveform")
        // the Liked filter inside a tab: only hearted sounds of that tab, in the order they were liked
        lib.toggleLike(all[3])
        lib.toggleLike(all[0])
        XCTAssertEqual(lib.list(.sfx, category: nil, search: "", likedOnly: true).map(\.id), ["w3", "u1"])
        XCTAssertTrue(lib.list(.music, category: nil, search: "", likedOnly: true).isEmpty)
        XCTAssertEqual(lib.list(.sfx, category: "ui", search: "", likedOnly: true).map(\.id), ["u1"])
    }

    /// A liked sound the curated library dropped: no crash, it shows as gone (with its title) once the full list
    /// is here, and the heart takes it away.
    func testLikedSoundThatLeftTheLibrary() throws {
        let starter = tempFolder()
        try manifest([item("a"), item("b")]).write(to: starter.appendingPathComponent("manifest.json"))
        let folder = tempFolder()
        let d = suite()
        let lib = SoundLibrary(folder: folder, bundled: starter, defaults: d)
        lib.toggleLike(lib.items[0])
        lib.toggleLike(lib.items[1])
        d.set(["old-id"] + lib.liked, forKey: "libraryLiked")   // liked in the first library
        // no full list yet (offline, first visit): nothing is called gone
        var again = SoundLibrary(folder: folder, bundled: starter, defaults: d)
        XCTAssertTrue(again.goneLiked.isEmpty)
        // the full list arrives without "b"
        try manifest([item("a"), item("c")], categories: []).write(to: folder.appendingPathComponent("manifest-v2.json"))
        try manifest([item("a")]).write(to: starter.appendingPathComponent("manifest.json"))
        again = SoundLibrary(folder: folder, bundled: starter, defaults: d)
        XCTAssertEqual(again.list(.liked, category: nil, search: "").map(\.id), ["a"])
        XCTAssertEqual(Set(again.goneLiked.map(\.id)), ["b", "old-id"])
        XCTAssertEqual(again.goneLiked.first { $0.id == "b" }?.title, "Click")
        XCTAssertNil(again.goneLiked.first { $0.id == "old-id" }?.title)
        again.forget("b")
        again.forget("old-id")
        XCTAssertTrue(again.goneLiked.isEmpty)
        XCTAssertEqual(SoundLibrary(folder: folder, bundled: starter, defaults: d).liked, [again.items[0].id])
    }

    /// The list of the first library (manifest.json in the cache) is not read any more.
    func testOldCachedListIsDropped() throws {
        let folder = tempFolder()
        try manifest([item("old")]).write(to: folder.appendingPathComponent("manifest.json"))
        let lib = SoundLibrary(folder: folder, bundled: nil, defaults: suite())
        XCTAssertTrue(lib.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path))
    }

    /// A library sound becomes a normal sound at the playhead (not a robo song), so it exports like any sound.
    func testAddPutsANormalSoundAtThePlayhead() async throws {
        let url = try tone()
        let model = EditorModel(project: Project(name: "Library"), store: ProjectStore())
        defer { model.tearDown() }
        await model.addAudioFile(url, name: "Swish")
        XCTAssertNil(model.audioError)
        XCTAssertEqual(model.project.audio.count, 1)
        let a = try XCTUnwrap(model.project.audio.first)
        XCTAssertEqual(a.name, "Swish")
        XCTAssertFalse(a.isRobo)
        XCTAssertEqual(a.sourceDuration, 1, accuracy: 0.05)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(a.file).path))
        try? FileManager.default.removeItem(at: Paths.mediaURL(a.file))
    }

    /// 1.4 shipped with the library off (SoundLibraryFeature): a project that got a library sound in an earlier build
    /// still opens with it, its file in the project, so it plays and exports without the library.
    func testOldProjectWithALibrarySoundOpensWithTheLibraryOff() async throws {
        let url = try tone()
        let model = EditorModel(project: Project(name: "Library"), store: ProjectStore())
        defer { model.tearDown() }
        await model.addAudioFile(url, name: "Swish")
        let data = try JSONEncoder().encode(model.project)
        let opened = MusicFeature.opening(try JSONDecoder().decode(Project.self, from: data))
        let a = try XCTUnwrap(opened.audio.first)
        XCTAssertEqual(a.name, "Swish")
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(a.file).path))
        try? FileManager.default.removeItem(at: Paths.mediaURL(a.file))
    }

    // MARK: Helpers

    private func tempFolder() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func suite() -> UserDefaults {
        let name = "lib-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    /// One second of a quiet tone as a .caf file.
    private func tone() throws -> URL {
        let u = tempFolder().appendingPathComponent("tone.caf")
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let f = try AVAudioFile(forWriting: u, settings: fmt.settings)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44_100)!
        buf.frameLength = 44_100
        for i in 0..<44_100 { buf.floatChannelData![0][i] = 0.2 * sin(Float(i) * 0.06) }
        try f.write(from: buf)
        return u
    }
}
