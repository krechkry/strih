import XCTest
@testable import Bombocut

/// Syncing projects between devices without real iCloud (iOS 1.5.2 41): two "devices", each with its own projects,
/// memory and iCloud folder, and an `Ether` between them that passes files on and does what iCloud does when both
/// sent the same file while offline: one version stays, the other is put aside.
@MainActor
final class CloudSyncTests: XCTestCase {
    /// iCloud between the devices.
    final class Ether: @unchecked Sendable {
        var devices: [Device] = []
        private var files: [String: (data: Data, version: Int)] = [:]
        private var known: [String: [String: (data: Data, version: Int)]] = [:]
        /// Versions put aside, by file name.
        var aside: [String: [Data]] = [:]

        func versions(_ name: String) -> [AsideVersions.Version] {
            (aside[name] ?? []).map { d in
                AsideVersions.Version(data: d) { [weak self] in self?.aside[name]?.removeAll { $0 == d } }
            }
        }

        /// The device is online for a moment: what it changed goes out, what others changed comes in.
        func pass(_ d: Device) {
            let fm = FileManager.default
            let base = d.root.path + "/"
            var mine: [String: Data] = [:]
            for case let u as URL in fm.enumerator(at: d.root, includingPropertiesForKeys: nil)! {
                if let data = try? Data(contentsOf: u) { mine[String(u.path.replacingOccurrences(of: "/private", with: "").dropFirst(base.replacingOccurrences(of: "/private", with: "").count))] = data }
            }
            var seen = known[d.name] ?? [:]
            for (path, data) in mine where seen[path]?.data != data {
                if let there = files[path], there.version != seen[path]?.version ?? 0, there.data != data {
                    aside[(path as NSString).lastPathComponent, default: []].append(data)
                } else {
                    files[path] = (data, (files[path]?.version ?? 0) + 1)
                }
            }
            for path in seen.keys where mine[path] == nil && files[path]?.version == seen[path]?.version { files[path] = nil }
            for path in Set(files.keys).union(mine.keys) {
                let url = d.root.appendingPathComponent(path)
                if let f = files[path] {
                    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if mine[path] != f.data { try? f.data.write(to: url) }
                } else {
                    try? fm.removeItem(at: url)
                }
            }
            seen = files
            known[d.name] = seen
        }
    }

    /// Every edit a second after the one before (two within a millisecond would count as the same one).
    private static var ticks = 0.0
    static func tick() -> Date {
        ticks += 1
        return Date(timeIntervalSinceNow: -1800 + ticks)
    }

    @MainActor
    final class Device {
        nonisolated let name: String
        nonisolated let root: URL
        let store: ProjectStore
        let sync: CloudBackup
        let defaults: UserDefaults
        let folder: URL
        let media: URL

        init(_ name: String, _ ether: Ether, on: Bool = true) throws {
            self.name = name
            let fm = FileManager.default
            let home = fm.temporaryDirectory.appendingPathComponent("CloudSyncTests/" + UUID().uuidString)
            root = home.appendingPathComponent("iCloud")
            folder = home.appendingPathComponent("Projects")
            media = home.appendingPathComponent("Media")
            for u in [root, folder, media] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
            let suite = "CloudSyncTests." + UUID().uuidString
            defaults = UserDefaults(suiteName: suite)!
            defaults.set(on, forKey: CloudBackup.enabledKey)
            let root = root
            sync = CloudBackup(defaults: defaults, device: name, aside: AsideVersions { ether.versions($0.lastPathComponent) }, root: { root })
            store = ProjectStore(folder: folder, media: media, cloud: sync)
            ether.devices.append(self)
            sync.start(store)
        }

        func rest() async throws {
            for _ in 0..<600 where !sync.idle { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertTrue(sync.idle, "\(name) still working")
        }

        /// What the app does when it comes to the front: sends what changed, looks at iCloud.
        func look() async throws {
            sync.backUp(store.projects)
            sync.sync()
            try await rest()
        }

        func project(_ id: UUID) -> Project? { store.projects.first { $0.id == id } }

        func edit(_ id: UUID, _ exposure: Double) throws {
            var p = try XCTUnwrap(project(id))
            p.clips[0].effects.exposure = exposure
            p.modified = CloudSyncTests.tick()
            XCTAssertTrue(store.save(p))
        }

        /// The exposures of its projects: which edits are still somewhere.
        var edits: [Double] { store.projects.map { $0.clips.first?.effects.exposure ?? -1 }.sorted() }

        var notes: URL { root.appendingPathComponent("Projects") }
        func noteData(_ id: UUID) throws -> Data { try Data(contentsOf: notes.appendingPathComponent(id.uuidString + ".json")) }
        func writeNote(_ id: UUID, _ v: JSONValue) throws {
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            try JSONEncoder().encode(v).write(to: notes.appendingPathComponent(id.uuidString + ".json"))
        }
    }

    private func pair() throws -> (Ether, Device, Device) {
        let e = Ether()
        return (e, try Device("iPhone", e), try Device("iPad", e))
    }

    private func project(_ name: String = "Skate") -> Project {
        var p = Project(name: name)
        p.clips = [Clip(mediaFile: "nowhere-\(UUID().uuidString).mov", sourceDuration: 5)]
        p.modified = Date(timeIntervalSinceNow: -3600)
        return p
    }

    /// A project both devices have, with everything sent.
    private func shared(_ e: Ether, _ a: Device, _ b: Device) async throws -> UUID {
        let p = project()
        a.store.save(p)
        try await a.look(); e.pass(a); e.pass(b)
        try await b.look(); e.pass(b)
        XCTAssertEqual(b.project(p.id)?.modified, p.modified)
        return p.id
    }

    /// Everybody online, until nothing moves.
    private func settle(_ e: Ether) async throws {
        for _ in 0..<3 {
            for d in e.devices { e.pass(d); try await d.look(); e.pass(d) }
        }
    }

    // MARK: Both changed it

    func testBothEditedAndSentOffline() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        try a.edit(id, 0.1)
        try await a.look()
        try b.edit(id, 0.2)
        try await b.look()
        // online: A's goes first, B's is put aside and B's own folder now has A's
        e.pass(a); e.pass(b)
        XCTAssertEqual(e.aside.values.first?.count, 1)
        try await settle(e)
        XCTAssertEqual(a.edits, [0.1, 0.2])
        XCTAssertEqual(b.edits, [0.1, 0.2])
        XCTAssertEqual(Set(a.store.projects.map(\.id)), Set(b.store.projects.map(\.id)), "the same copy on both, made once")
        XCTAssertEqual(a.project(id)?.clips[0].effects.exposure, 0.1)
        let copy = try XCTUnwrap(b.store.projects.first { $0.id != id })
        XCTAssertTrue(copy.name.hasPrefix("Skate (iPad, "), copy.name)
        XCTAssertEqual(e.aside.values.first?.count, 0, "settled only after it was saved")
        // and it stays that way
        try await settle(e)
        XCTAssertEqual(a.store.projects.count, 2)
        XCTAssertEqual(b.store.projects.count, 2)
    }

    /// Another device settled it before this one looked: this one still notices its change isn't in what iCloud has.
    func testChangeMissingFromICloudsPast() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        try a.edit(id, 0.1); try await a.look()
        try b.edit(id, 0.2); try await b.look()
        e.pass(a); e.pass(b)
        e.aside = [:]   // iCloud forgot B's version without anybody saving it
        try await b.look()
        XCTAssertEqual(b.edits, [0.1, 0.2])
        try await settle(e)
        XCTAssertEqual(a.edits, [0.1, 0.2])
        XCTAssertEqual(b.edits, [0.1, 0.2])
    }

    func testOneSentTheOtherNot() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        try a.edit(id, 0.1); try await a.look()
        try b.edit(id, 0.2)
        e.pass(a); e.pass(b)
        try await b.look()
        XCTAssertEqual(b.project(id)?.clips[0].effects.exposure, 0.2, "the device you are on keeps its version")
        XCTAssertEqual(b.edits, [0.1, 0.2])
        try await settle(e)
        XCTAssertEqual(a.edits, [0.1, 0.2])
        XCTAssertEqual(a.project(id)?.clips[0].effects.exposure, 0.2)
        XCTAssertEqual(Set(a.store.projects.map(\.id)), Set(b.store.projects.map(\.id)))
    }

    func testOneAfterTheOtherMakesNoCopies() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        for (k, d) in [a, b, b, a, b].enumerated() {
            try d.edit(id, Double(k + 1) / 10)
            try await d.look(); e.pass(d)
            for o in [a, b] where o !== d { e.pass(o); try await o.look() }
        }
        XCTAssertEqual(a.edits, [0.5])
        XCTAssertEqual(b.edits, [0.5])
        // offline through several changes made elsewhere, nothing changed here: no copy either
        for k in 1...3 { try a.edit(id, Double(k)); try await a.look(); e.pass(a) }
        e.pass(b); try await b.look()
        XCTAssertEqual(b.edits, [3])
    }

    func testEditedHereDeletedThere() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        a.sync.deleteEverywhere(try XCTUnwrap(a.project(id)), store: a.store)
        try await Task.sleep(nanoseconds: 500_000_000)
        try await a.rest()
        try b.edit(id, 0.2); try await b.look()
        e.pass(a); e.pass(b)
        try await settle(e)
        XCTAssertEqual(b.edits, [0.2], "the edit survives the delete")
        XCTAssertEqual(a.edits, [0.2])
    }

    func testDeletedThereNothingChangedHere() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        a.sync.deleteEverywhere(try XCTUnwrap(a.project(id)), store: a.store)
        try await Task.sleep(nanoseconds: 500_000_000)
        try await a.rest()
        try await settle(e)
        XCTAssertEqual(b.store.projects.count, 0)
        XCTAssertEqual(b.sync.recentlyDeleted.map(\.id), [id])
    }

    /// The version put aside waits when its clips are still on the way, and iCloud keeps it until then.
    func testAsideVersionItCannotReadStays() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        let junk = Data(#"{"id":"\#(id.uuidString)","shape":"of things to come"}"#.utf8)
        e.aside[id.uuidString + ".json"] = [junk]
        try a.edit(id, 0.1)
        try await a.look()
        XCTAssertEqual(e.aside[id.uuidString + ".json"], [junk])
        XCTAssertEqual(a.edits, [0.1])
        XCTAssertNotNil(a.sync.failure(id), "and Home says why it doesn't sync")
    }

    func testOpenProjectIsNeverSwapped() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        b.sync.editing = id
        try a.edit(id, 0.1); try await a.look(); e.pass(a); e.pass(b)
        try await b.look()
        XCTAssertEqual(b.edits, [0])
        try b.edit(id, 0.2)
        b.sync.editing = nil
        try await settle(e)
        XCTAssertEqual(b.edits, [0.1, 0.2])
        XCTAssertEqual(a.edits, [0.1, 0.2])
    }

    func testOpeningTakesTheNewerVersionAndCountsAsOpen() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        try a.edit(id, 0.1)
        // (its clip isn't anywhere in this test, so the note's list is emptied: nothing has to download)
        try await a.look(); e.pass(a); e.pass(b)
        guard case .object(var n) = try JSONDecoder().decode(JSONValue.self, from: b.noteData(id)) else { return XCTFail("note") }
        n["media"] = .object([:])
        try b.writeNote(id, .object(n))
        let opened = await b.sync.beforeOpening(try XCTUnwrap(b.project(id)))
        XCTAssertEqual(opened?.clips[0].effects.exposure, 0.1)
        XCTAssertEqual(b.sync.editing, id)
    }

    // MARK: Newer versions

    private func future(_ d: Device, _ id: UUID, _ change: (inout [String: JSONValue]) -> Void) throws {
        guard case .object(var n) = try JSONDecoder().decode(JSONValue.self, from: d.noteData(id)) else { return XCTFail("note") }
        change(&n)
        try d.writeNote(id, .object(n))
    }

    func testNoteFieldsOfANewerVersionStay() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        try future(b, id) { $0["starred"] = .object(["by": .string("Mac"), "at": .int(5)]) }
        try b.edit(id, 0.3)
        try await b.look()
        let now = try JSONDecoder().decode(JSONValue.self, from: b.noteData(id))
        XCTAssertEqual(now["starred"], .object(["by": .string("Mac"), "at": .int(5)]))
        XCTAssertEqual(now["project"]?["clips"].flatMap { v -> JSONValue? in if case .array(let c) = v { return c[0]["effects"]?["exposure"] }; return nil }, .double(0.3))
        XCTAssertEqual(now["format"], .int(1))
        XCTAssertEqual(now["needs"], .array([]))
    }

    /// The project needs something this version can't do: it comes to look at only, the note is never written, and
    /// what was changed here before becomes a project of its own.
    func testProjectFromANewerVersion() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        try future(a, id) { n in
            guard case .object(var p)? = n["project"] else { return }
            p["needs"] = .array([.string("fx.hologram")])
            p["hologram"] = .object(["file": .string("holo.mov")])
            p["modified"] = .double(Self.tick().timeIntervalSinceReferenceDate)
            n["modified"] = p["modified"]
            n["project"] = .object(p)
            n["needs"] = p["needs"]
        }
        e.pass(a); e.pass(b)
        let note = try b.noteData(id)
        try b.edit(id, 0.2)
        try await b.look()
        try await b.look()
        XCTAssertEqual(try b.noteData(id), note, "never written")
        XCTAssertTrue(try XCTUnwrap(b.project(id)).isSealed)
        XCTAssertFalse(b.sync.canDeleteEverywhere(try XCTUnwrap(b.project(id))))
        let mine = try XCTUnwrap(b.store.projects.first { $0.id != id })
        XCTAssertEqual(mine.clips[0].effects.exposure, 0.2)
        XCTAssertFalse(mine.isSealed)
        XCTAssertTrue(mine.name.hasPrefix("Skate (iPad, "))
        // deleting it "everywhere" from here only takes it off this device
        b.sync.deleteEverywhere(try XCTUnwrap(b.project(id)), store: b.store)
        try await b.look()
        XCTAssertEqual(try b.noteData(id), note)
        XCTAssertNil(b.project(id))
    }

    /// A note this version can't read at all, even an old one marked deleted: not a byte changes, and nothing is
    /// cleaned out of iCloud while it is there.
    func testStrangeNoteIsLeftAlone() async throws {
        let (e, a, _) = try pair()
        let id = UUID()
        try a.writeNote(id, .object(["id": .string(id.uuidString), "deleted": .double(0), "timeline": .array([])]))
        let was = try a.noteData(id)
        let media = a.root.appendingPathComponent("ProjectMedia")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data([1]).write(to: media.appendingPathComponent("orphan.mov"))
        a.defaults.set(["m/orphan.mov": 1.0], forKey: "icloud.orphans")
        try await a.look()
        XCTAssertEqual(try a.noteData(id), was)
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.appendingPathComponent("orphan.mov").path))
        // without it the unneeded file goes (it has waited its day)
        try FileManager.default.removeItem(at: a.notes.appendingPathComponent(id.uuidString + ".json"))
        try await a.look()
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.appendingPathComponent("orphan.mov").path))
        _ = e
    }

    /// A video only named in a field nobody here knows stays in iCloud.
    func testCloudCleanUpKeepsWhatAnythingMentions() async throws {
        let (_, a, _) = try pair()
        var p = project()
        p = try ProjectCoder.decode(Project.self, from: {
            guard case .object(var o) = try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(p)) else { throw CocoaError(.coderInvalidValue) }
            o["storyboard"] = .array([.object(["clip": .string("later.mov")])])
            return try JSONEncoder().encode(JSONValue.object(o))
        }())
        let media = a.root.appendingPathComponent("ProjectMedia")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        for n in ["later.mov", "orphan.mov"] { try Data([1]).write(to: media.appendingPathComponent(n)) }
        a.defaults.set(["m/orphan.mov": 1.0, "m/later.mov": 1.0], forKey: "icloud.orphans")
        a.store.save(p)
        try await a.look()
        try await a.look()
        XCTAssertEqual(CloudBackup.names(media), ["later.mov"])
    }

    /// Sync turned off on a device that doesn't have the project: the note, maybe the last place holding it, keeps it.
    func testStoppingKeepsAProjectNobodyHereHas() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        b.sync.removeHere(try XCTUnwrap(b.project(id)), store: b.store)
        b.defaults.set(false, forKey: CloudBackup.enabledKey)
        b.sync.stopSyncing([])
        XCTAssertEqual(CloudBackup.readNote(b.notes.appendingPathComponent(id.uuidString + ".json")).note?.holdsProject, true)
    }

    // MARK: Audit 1.5.2

    /// No room on the device: the project is on the screen, but only in memory. That is said, and it is tried again.
    func testAFailedSaveIsKnownAndTriedAgain() throws {
        let d = try Device("iPhone", Ether(), on: false)
        let p = project()
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: d.folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.folder.path) }
        XCTAssertFalse(d.store.save(p))
        XCTAssertEqual(d.store.unsaved, [p.id])
        XCTAssertNotNil(d.project(p.id), "still there to work on")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.folder.path)
        d.store.saveUnsaved()
        XCTAssertEqual(d.store.unsaved, [])
        XCTAssertEqual(ProjectStore(folder: d.folder, media: d.media, cloud: d.sync).projects.map(\.id), [p.id])
    }

    /// Both changed it and this device has no room for the other version: it isn't taken for saved (it was gone the
    /// next time the app started, and iCloud had already let go of it).
    func testAVersionThatCannotBeWrittenIsNotSettled() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        // (here only this project syncs: with all of them the copy would go up to iCloud from memory)
        b.defaults.set(false, forKey: CloudBackup.enabledKey)
        b.sync.startSyncing([id]); try await b.rest()
        try a.edit(id, 0.1); try await a.look()
        try b.edit(id, 0.2); try await b.look()
        e.pass(a); e.pass(b)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: b.folder.path)
        try await b.look()
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: b.folder.path)
        try await b.look()
        // the app starts again: only what was written is there
        b.store.load()
        try await settle(e)
        XCTAssertEqual(a.edits, [0.1, 0.2])
        XCTAssertEqual(b.edits, [0.1, 0.2])
    }

    /// Deleted for good here while another device had just brought the project back: it stays.
    func testDeletedForGoodAfterItWasBroughtBack() async throws {
        let (e, a, b) = try pair()
        let id = try await shared(e, a, b)
        a.sync.deleteEverywhere(try XCTUnwrap(a.project(id)), store: a.store)
        try await Task.sleep(nanoseconds: 500_000_000)
        try await a.rest()
        try await settle(e)
        let note = try XCTUnwrap(a.sync.recentlyDeleted.first { $0.id == id })
        b.sync.bringBack(try XCTUnwrap(b.sync.recentlyDeleted.first { $0.id == id }))
        try await Task.sleep(nanoseconds: 500_000_000)
        try await b.rest()
        XCTAssertNotNil(b.project(id))
        e.pass(b); e.pass(a)
        // A still shows the older list
        a.sync.deleteForGood([note])
        try await Task.sleep(nanoseconds: 500_000_000)
        try await a.rest()
        try await settle(e)
        XCTAssertNotNil(b.project(id), "brought back, so it stays")
        XCTAssertNotNil(a.project(id))
    }

    /// Sync turned off before everything came down, then on again: the project comes (it was never seen again).
    func testSyncOnAgainBringsWhatHadNotComeYet() async throws {
        let (e, a, b) = try pair()
        let p = project()
        a.store.save(p)
        try await a.look(); e.pass(a); e.pass(b)
        b.sync.setEnabled(false, store: b.store)
        try await b.rest()
        XCTAssertNil(b.project(p.id))
        XCTAssertEqual(CloudBackup.readNote(b.notes.appendingPathComponent(p.id.uuidString + ".json")).note?.live, false)
        b.sync.setEnabled(true, store: b.store)
        try await b.look()
        try await b.look()
        XCTAssertNotNil(b.project(p.id))
        b.sync.setEnabled(false, store: b.store)
        try await b.rest()
    }

    /// "Remove from this device, it stays in iCloud" is offered only for a project that is there as it is now.
    func testOnlyAProjectThatIsInICloudCanBeRemovedHere() async throws {
        let (_, a, _) = try pair()
        let p = project()
        a.store.save(p)
        XCTAssertFalse(a.sync.isUp(p), "not sent yet: the only copy is here")
        try await a.look()
        XCTAssertTrue(a.sync.isUp(try XCTUnwrap(a.project(p.id))))
        try a.edit(p.id, 0.4)
        XCTAssertFalse(a.sync.isUp(try XCTUnwrap(a.project(p.id))), "the last change isn't there")
        try await a.look()
        XCTAssertTrue(a.sync.isUp(try XCTUnwrap(a.project(p.id))))
    }

    /// A file just copied in for a project being added carries the date of the original: a clean up running meanwhile
    /// took it for an old one nobody uses.
    func testCleanUpLeavesAFileThatJustCame() throws {
        let original = FileManager.default.temporaryDirectory.appendingPathComponent("old-\(UUID().uuidString).mov")
        try Data([1]).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -30 * 86400)], ofItemAtPath: original.path)
        let copy = try Media.copyIn(original)
        defer { try? FileManager.default.removeItem(at: copy) }
        let d = try Device("iPhone", Ether(), on: false)
        let inside = d.media.appendingPathComponent(copy.lastPathComponent)
        try FileManager.default.copyItem(at: copy, to: inside)   // (copying keeps its date)
        d.store.cleanupMedia()
        XCTAssertEqual(left(d), [copy.lastPathComponent])
    }

    // MARK: Files on the device

    private func put(_ d: Device, _ names: [String]) throws {
        for n in names {
            let u = d.media.appendingPathComponent(n)
            try Data([1]).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: u.path)
        }
    }
    private func left(_ d: Device) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: d.media.path)) ?? []).sorted() }

    func testVideosAnythingMentionsStay() throws {
        let d = try Device("iPhone", Ether(), on: false)
        // a known clip, one only an unknown field names, and nobody's
        var o = try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(project()))
        guard case .object(var p) = o else { return XCTFail("project") }
        p["storyboard"] = .array([.object(["clip": .string("later.mov")])])
        o = .object(p)
        d.store.save(try ProjectCoder.decode(Project.self, from: JSONEncoder().encode(o)))
        try put(d, ["later.mov", "nobody.mov"])
        d.store.cleanupMedia()
        XCTAssertEqual(left(d), ["later.mov"])

        // a project from a newer version may name files in its own way
        p["id"] = .string(UUID().uuidString)
        p["needs"] = .array([.string("fx.hologram")])
        p["storyboard"] = .string("media://ABC-123?proxy=1")
        d.store.save(try ProjectCoder.decode(Project.self, from: JSONEncoder().encode(JSONValue.object(p))))
        try put(d, ["ABC-123.mov", "nobody.mov"])
        d.store.cleanupMedia()
        XCTAssertEqual(left(d), ["ABC-123.mov", "later.mov"])

        // open in the editor: undo may still need it
        try put(d, ["undo.mov"])
        d.sync.editing = UUID()
        d.store.cleanupMedia()
        XCTAssertEqual(left(d), ["ABC-123.mov", "later.mov", "undo.mov"])
        d.sync.editing = nil
        d.store.cleanupIfLeft()
        XCTAssertEqual(left(d), ["ABC-123.mov", "later.mov"])
    }

    func testUnreadableProjectKeepsItsFileAndVideos() throws {
        let d = try Device("iPhone", Ether(), on: false)
        let id = UUID()
        let url = d.folder.appendingPathComponent(id.uuidString + ".json")
        let strange = Data(#"{"id":7,"name":"Tomorrow","clips":{"main":"x1.mov"}}"#.utf8)
        try strange.write(to: url)
        try put(d, ["x1.mov", "x2.mov"])
        d.store.load()
        XCTAssertEqual(d.store.projects.count, 0)
        XCTAssertEqual(d.store.unreadable.map(\.name), ["Tomorrow"])
        d.store.cleanupMedia()
        XCTAssertEqual(left(d), ["x1.mov"])
        // damaged, not even JSON: it could need any of them
        try Data("{\"id\":\"cut o".utf8).write(to: d.folder.appendingPathComponent(UUID().uuidString + ".json"))
        d.store.load()
        try put(d, ["x2.mov"])
        d.store.cleanupMedia()
        XCTAssertEqual(left(d), ["x1.mov", "x2.mov"])
        // the same project comes from iCloud, readable: the strange file steps aside
        var p = project()
        p.id = id
        d.store.save(p)
        XCTAssertEqual(d.store.unreadable.count, 2)
        XCTAssertTrue(d.store.unreadable.contains { (try? Data(contentsOf: $0.url)) == strange })
        // until you delete them
        for u in d.store.unreadable { d.store.deleteUnreadable(u) }
        XCTAssertEqual(left(d), [])
        XCTAssertEqual(d.store.projects.map(\.id), [id])
    }

    // MARK: The rules alone

    func testRules() {
        func at(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + s) }
        func t(_ s: Double) -> Double { 1_700_000_000 + s }
        func note(_ s: Double, _ h: [Double]? = nil, deleted: Bool = false, stopped: Bool = false, foreign: Bool = false) -> SyncRules.Side {
            .init(modified: at(s), live: !deleted && !stopped, deleted: deleted, history: h?.map(t), foreign: foreign)
        }
        func step(_ mine: Double, _ base: Double?, _ n: SyncRules.Side?, wanted: Bool = true) -> SyncRules.Step {
            SyncRules.step(mine: at(mine), base: base.map(t), note: n, wanted: wanted)
        }
        XCTAssertEqual(step(1, 1, note(1)), .synced)
        XCTAssertEqual(step(2, 1, note(1)), .send(force: false))
        XCTAssertEqual(step(1, 1, note(2)), .take, "from 1.5.1: its past isn't known")
        XCTAssertEqual(step(1, 1, note(2, [0, 1])), .take)
        XCTAssertEqual(step(1, 1, note(5, [3, 4])), .take, "its past starts later")
        XCTAssertEqual(step(1, 1, note(2, [0])), .copyMineThenTake)
        XCTAssertEqual(step(3, 1, note(2, [1])), .copyTheirsThenSend)
        XCTAssertEqual(step(3, nil, note(2)), .copyTheirsThenSend)
        XCTAssertEqual(step(1, nil, note(2, [1])), .take, "sent once, but not remembered here")
        XCTAssertEqual(step(3, 1, note(2, foreign: true)), .copyMineThenTake)
        XCTAssertEqual(step(3, 1, note(1, foreign: true)), .copyMineThenTake)
        XCTAssertEqual(step(1, 1, note(1, deleted: true)), .delete)
        XCTAssertEqual(step(1, 1, note(2, [1], deleted: true)), .delete)
        XCTAssertEqual(step(1, 1, note(0, [-1], deleted: true)), .send(force: true), "deleted without having seen this version")
        XCTAssertEqual(step(2, 1, note(1, deleted: true)), .send(force: true))
        XCTAssertEqual(step(2, 1, note(1, deleted: true, foreign: true)), .copyMineThenDelete)
        XCTAssertEqual(step(1, 1, note(1, stopped: true), wanted: false), .forget)
        XCTAssertEqual(step(1, nil, nil, wanted: false), .nothing)
        XCTAssertEqual(step(1, 1, nil), .send(force: true))

        XCTAssertFalse(SyncRules.needsCopy(note(1), winner: note(1)))
        XCTAssertFalse(SyncRules.needsCopy(note(1), winner: note(3, [1, 2])))
        XCTAssertTrue(SyncRules.needsCopy(note(1), winner: note(3, [2])))
        XCTAssertTrue(SyncRules.needsCopy(note(1), winner: note(3)))
        XCTAssertTrue(SyncRules.needsCopy(note(2), winner: note(1, deleted: true)))
        XCTAssertFalse(SyncRules.needsCopy(note(1, deleted: true), winner: note(3)))
        XCTAssertTrue(SyncRules.needsCopy(note(1), winner: nil))

        XCTAssertEqual(SyncRules.history(after: note(2, [0, 1]), base: t(2), now: at(3)), [t(0), t(1), t(2)])
        XCTAssertEqual(SyncRules.history(after: nil, base: t(2), now: at(3)), [t(2)])
        XCTAssertEqual(SyncRules.history(after: nil, base: nil, now: at(3)), [])
        XCTAssertEqual(SyncRules.history(after: note(3, (0..<900).map { Double($0) / 1000 - 2 }), base: nil, now: at(4)).count, 400)

        let id = UUID()
        XCTAssertEqual(SyncRules.copyID(of: id, modified: at(1)), SyncRules.copyID(of: id, modified: at(1.00001)))
        XCTAssertNotEqual(SyncRules.copyID(of: id, modified: at(1)), SyncRules.copyID(of: id, modified: at(2)))
        XCTAssertNotEqual(SyncRules.copyID(of: id, modified: at(1)), SyncRules.copyID(of: UUID(), modified: at(1)))
    }
}
