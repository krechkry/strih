import XCTest
@testable import Bombocut

/// Data this version doesn't know survives everything a project goes through (iOS 1.5.2 41, KeepUnknown.swift).
final class KeepUnknownTests: XCTestCase {
    private func tree(_ d: Data) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: d) }
    private func json(_ v: JSONValue) throws -> Data { try JSONEncoder().encode(v) }
    static var shared: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/projects")
    }

    /// Every object in `v` gets fields nobody has heard of, a different kind of value each time.
    static func futured(_ v: JSONValue, _ n: inout Int) -> JSONValue {
        switch v {
        case .array(let a):
            var out: [JSONValue] = []
            for x in a { out.append(futured(x, &n)) }
            return .array(out)
        case .object(let o):
            var out: [String: JSONValue] = [:]
            for k in o.keys.sorted() { out[k] = futured(o[k]!, &n) }
            n += 1
            let values: [JSONValue] = [.string("new \(n)"), .int(Int64(n)), .double(Double(n) + 0.25), .bool(true), .null,
                                       .array([.int(1), .object(["deep": .string("er")])]), .object(["file": .string("future-\(n).mov")]), .uint(UInt64.max)]
            out["fromTheFuture"] = values[n % values.count]
            // even a field called like the holder itself
            if n % 5 == 0 { out["extra"] = .object(["a": .int(Int64(n))]) }
            return .object(out)
        default: return v
        }
    }

    /// Where two trees differ (nil: nowhere).
    static func difference(_ a: JSONValue?, _ b: JSONValue?, _ path: String = "") -> String? {
        if a == b { return nil }
        switch (a, b) {
        case (.object(let x)?, .object(let y)?):
            // (next to `groupKeys` the shared keyframes are written anew from those, with what they carry)
            let made: Set<String> = x["groupKeys"] != nil && y["groupKeys"] != nil ? ["keyframes", "keys"] : []
            for k in Set(x.keys).union(y.keys).subtracting(made).sorted() { if let d = difference(x[k], y[k], path + "." + k) { return d } }
            return nil
        case (.array(let x)?, .array(let y)?) where x.count == y.count:
            for i in x.indices { if let d = difference(x[i], y[i], path + "[\(i)]") { return d } }
            return nil
        default: return "\(path): \(String(describing: a).prefix(200)) became \(String(describing: b).prefix(200))"
        }
    }

    /// The full project with unknown fields in every object, as a file.
    private func futureFile() throws -> (data: Data, tree: JSONValue, count: Int) {
        var n = 0
        let t = Self.futured(try tree(ProjectCoder.encode(FullProject.make())), &n)
        return (try json(t), t, n)
    }

    /// Every struct of ours reached in `v`, and the ones that can't hold unknown fields.
    private func walk(_ v: Any, _ seen: inout Set<String>, _ without: inout Set<String>) {
        let m = Mirror(reflecting: v)
        let name = String(reflecting: type(of: v))
        if m.displayStyle == .struct, name.hasPrefix("Bombocut."), !(v is Extra) {
            let short = String(describing: type(of: v))
            seen.insert(short)
            if !m.children.contains(where: { $0.label == "extra" }) { without.insert(short) }
        }
        if v is Extra || v is UUID || v is Date { return }
        for c in m.children { walk(c.value, &seen, &without) }
    }

    /// A new saved type has to hold unknown fields too, and be in the full project, or these tests don't cover it.
    func testEveryTypeIsCovered() throws {
        var seen = Set<String>(), without = Set<String>()
        walk(FullProject.make(), &seen, &without)
        XCTAssertEqual(without, [], "needs `var extra = Extra()`")
        XCTAssertEqual(FullProject.types.subtracting(seen), [], "missing in FullProject.make")
        XCTAssertEqual(seen.subtracting(FullProject.types), [], "missing in FullProject.types")
    }

    func testOpenAndSaveKeepsEverything() throws {
        let f = try futureFile()
        XCTAssertGreaterThan(f.count, 150)
        let p = try ProjectCoder.decode(Project.self, from: f.data)
        XCTAssertFalse(p.isSealed)
        XCTAssertNil(Self.difference(f.tree, try tree(ProjectCoder.encode(p))))
        // and once more (a file saved by this version)
        let again = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(again, p)
        // the unknown fields change nothing about what plays
        let plain = try JSONDecoder().decode(Project.self, from: f.data)
        XCTAssertEqual(plain.duration, p.duration)
        XCTAssertEqual(plain.clips.count, p.clips.count)
    }

    /// The shared file (Android and the Mac app read the same one): the whole way of a project, open, split, copy,
    /// undo, save, compare.
    func testSharedProjectGoesTheWholeWay() async throws {
        // (delete the file and run this test to make it again, say after a new saved type; when the clips then end up
        // with the same unknown value, add the new fields to the old file by hand instead)
        let url = Self.shared.appendingPathComponent("unknown-fields.json")
        if !FileManager.default.fileExists(atPath: url.path) {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(futureFile().tree).write(to: url)
        }
        let data = try Data(contentsOf: url)
        let before = try tree(data)
        let p = try ProjectCoder.decode(Project.self, from: data)
        XCTAssertNil(Self.difference(before, try tree(ProjectCoder.encode(p))))

        try await MainActor.run {
            let store = ProjectStore(persist: false)
            store.save(p)
            let model = EditorModel(project: p, store: store)
            defer { model.tearDown() }
            @MainActor func saved() throws -> JSONValue {
                let now = store.projects.first { $0.id == p.id }
                return try tree(ProjectCoder.encode(XCTUnwrap(now)))
            }
            func list(_ t: JSONValue, _ key: String) -> [JSONValue] { if case .array(let a)? = t[key] { return a }; return [] }
            let start = try tree(ProjectCoder.encode(model.project))

            // split the first clip: both halves have the clip's fields
            model.currentTime = 1
            let first = list(start, "clips")[0]
            model.split()
            var now = list(try saved(), "clips")
            XCTAssertEqual(now.count, list(start, "clips").count + 1)
            for half in now[0...1] {
                XCTAssertEqual(half["fromTheFuture"], first["fromTheFuture"])
                XCTAssertEqual(half["effects"]?["fromTheFuture"], first["effects"]?["fromTheFuture"])
            }

            // a copy of a clip
            model.selectedClipID = model.project.clips[2].id
            let from = now[2]
            model.duplicateSelected()
            now = list(try saved(), "clips")
            XCTAssertEqual(now.filter { $0["fromTheFuture"] == from["fromTheFuture"] }.count, 2)

            // the layers, words and styles nobody touched
            let end = try saved()
            for key in ["overlays", "captionTracks", "audio", "stacks"] {
                let was = list(start, key), isNow = list(end, key)
                XCTAssertEqual(was.count, isNow.count, key)
                for (a, b) in zip(was, isNow) { XCTAssertEqual(a["fromTheFuture"], b["fromTheFuture"], key) }
            }
            XCTAssertEqual(end["fromTheFuture"], before["fromTheFuture"])

            // undo twice: everything as it was, but the time it was saved
            model.undo()
            model.undo()
            guard case .object(var back) = try saved(), case .object(var was) = start else { return XCTFail("not a project") }
            back["modified"] = nil
            was["modified"] = nil
            XCTAssertNil(Self.difference(.object(was), .object(back)))

            // a copy of the whole project
            let copy = store.duplicate(p)
            guard case .object(var c) = try tree(ProjectCoder.encode(copy)), case .object(var o) = before else { return XCTFail("not a project") }
            for k in ["id", "name", "created", "modified"] { c[k] = nil; o[k] = nil }
            XCTAssertNil(Self.difference(.object(o), .object(c)))
        }
    }

    /// Captions cut and joined by hand keep what a newer version put on the words and lines.
    func testCaptionEditsKeepFields() throws {
        var p = try ProjectCoder.decode(Project.self, from: futureFile().data)
        let cue = try XCTUnwrap(p.captionTracks[0].cues.first)
        let words = cue.words.map(\.extra)
        XCTAssertFalse(words[0].isEmpty)
        p.captionTracks[0].splitCue(cue.id, at: 0.65)
        XCTAssertEqual(p.captionTracks[0].cues.count, 2)
        XCTAssertEqual(p.captionTracks[0].cues.map(\.extra), [cue.extra, cue.extra])
        XCTAssertEqual(p.captionTracks[0].cues.flatMap(\.words).map(\.extra), words)
        p.captionTracks[0].mergeCue(p.captionTracks[0].cues[0].id)
        XCTAssertEqual(p.captionTracks[0].cues[0].words.map(\.extra), words)
        // cut again after a style change: from the words underneath, which have their own
        p.captionTracks[0].restyle { $0.lines = 1 }
        XCTAssertEqual(p.captionTracks[0].cues.flatMap(\.words).map(\.extra), p.captionTracks[0].words.map(\.extra))
        XCTAssertFalse(p.captionTracks[0].words.contains { $0.extra.isEmpty })
        // moved along with their footage
        var q = p
        q.clips[0].inPoint += 0.1
        let moved = p.captionTracks[0].remapped(from: p, to: q)
        XCTAssertEqual(moved.words.map(\.extra), p.captionTracks[0].words.map(\.extra))
    }

    /// A value this version can't read in a field it knows stays in the file, until that field is changed here.
    func testUnreadableValuesStay() throws {
        let made = try tree(ProjectCoder.encode(FullProject.make()))
        guard case .object(var top) = made, case .array(var clips)? = top["clips"], case .object(var clip) = clips[0],
              case .object(var style)? = top["captionTracks"].flatMap({ v -> JSONValue? in if case .array(let a) = v { return a[0]["style"] }; return nil })
        else { return XCTFail("shape") }
        clip["anim"] = .object(["inAnim": .string("teleport"), "outAnim": .string("fade"), "inDur": .double(0.5), "outDur": .double(0.75)])
        clip["mask"] = .object(["kind": .string("aura"), "blur": .double(0.5), "dim": .int(0), "desaturate": .int(0), "feather": .int(0),
                                "grow": .int(0), "invert": .bool(false)])
        clips[0] = .object(clip)
        top["clips"] = .array(clips)
        style["anim"] = .string("hologram")
        if case .array(var tracks)? = top["captionTracks"], case .object(var t) = tracks[0] {
            t["style"] = .object(style)
            tracks[0] = .object(t)
            top["captionTracks"] = .array(tracks)
        }
        var p = try ProjectCoder.decode(Project.self, from: json(.object(top)))
        XCTAssertFalse(p.isSealed, "a value alone doesn't lock the project")
        XCTAssertEqual(p.clips[0].anim.inAnim, .none)
        XCTAssertEqual(p.captionTracks[0].style.anim, .fade)
        XCTAssertNil(Self.difference(.object(top), try tree(ProjectCoder.encode(p))))
        // another field changed: still there
        p.clips[0].volume = 0.25
        p.captionTracks[0].style.size = 0.08
        var out = try tree(ProjectCoder.encode(p))
        func clip0(_ t: JSONValue) -> JSONValue? { if case .array(let a)? = t["clips"] { return a[0] }; return nil }
        XCTAssertEqual(clip0(out)?["anim"]?["inAnim"], .string("teleport"))
        XCTAssertEqual(clip0(out)?["mask"]?["kind"], .string("aura"))
        // the field itself changed: ours goes
        p.clips[0].anim.inAnim = .pop
        out = try tree(ProjectCoder.encode(p))
        XCTAssertEqual(clip0(out)?["anim"]?["inAnim"], .string("pop"))
        XCTAssertEqual(clip0(out)?["mask"]?["kind"], .string("aura"))
    }

    /// Projects without anything new read and write exactly as with the plain coders (1.5.1 opens what 1.5.2 saves).
    func testNothingChangesForTodaysProjects() throws {
        struct Input: Codable { var name: String, json: String }
        var inputs = try JSONDecoder().decode([Input].self, from: Data(contentsOf: Self.shared.appendingPathComponent("v152.json")))
        inputs += ParityFixtures.legacyJSON.map { Input(name: $0.0, json: $0.1) }
        inputs.append(Input(name: "full", json: String(decoding: try JSONEncoder().encode(FullProject.make()), as: UTF8.self)))
        for i in inputs where !i.json.contains("fromTheFuture") {
            // the ids and times a file doesn't have are made up on opening: fixed first
            let d = try JSONEncoder().encode(JSONDecoder().decode(Project.self, from: Data(i.json.utf8)))
            let plain = try JSONDecoder().decode(Project.self, from: d), ours = try ProjectCoder.decode(Project.self, from: d)
            XCTAssertEqual(plain, ours, i.name)
            XCTAssertFalse(ours.isSealed, i.name)
            guard case .object(var saved) = try tree(ProjectCoder.encode(ours)) else { return XCTFail(i.name) }
            XCTAssertEqual(saved.removeValue(forKey: "format"), .int(1), i.name)
            // (the full one has every effect, also the ones older versions don't know)
            XCTAssertEqual(saved.removeValue(forKey: "needs"), .array(i.name == "full" ? [ProjectFormat.paper, ProjectFormat.lensDistortion, ProjectFormat.fisheye, ProjectFormat.shapes, ProjectFormat.grow, ProjectFormat.wheels, ProjectFormat.glow].map { .string($0) } : []), i.name)
            guard case .object(var was) = try tree(JSONEncoder().encode(plain)) else { return XCTFail(i.name) }
            (was["format"], was["needs"]) = (nil, nil)      // (the plain coder says it only when something is needed)
            XCTAssertNil(Self.difference(.object(was), .object(saved)), i.name)
        }
    }

    // MARK: Projects this version can't edit

    private struct Newer: Codable { var name: String, editable: Bool, json: String }

    /// Made with something this version can't do: only to look at, saved back as it was, and a copy opens to edit.
    func testProjectsFromANewerApp() throws {
        let cases = try JSONDecoder().decode([Newer].self, from: Data(contentsOf: Self.shared.appendingPathComponent("newer-app.json")))
        XCTAssertGreaterThan(cases.count, 5)
        for c in cases {
            let data = Data(c.json.utf8)
            var p = try ProjectCoder.decode(Project.self, from: data)
            XCTAssertEqual(p.isSealed, !c.editable, c.name)
            XCTAssertEqual(p.clips.count, 2, c.name)
            guard p.isSealed else { continue }
            XCTAssertNil(Self.difference(try tree(data), try tree(ProjectCoder.encode(p))), c.name)
            // whatever the app does to it in memory never reaches the file, but its name and dates
            p.clips.removeAll()
            p.overlays.removeAll()
            p.name = "Other"
            guard case .object(var was) = try tree(data) else { return XCTFail(c.name) }
            was["name"] = .string("Other")
            XCTAssertNil(Self.difference(.object(was), try tree(ProjectCoder.encode(p))), c.name)
            // through a project file and an iCloud note too
            let note = CloudBackup.Note(id: p.id, name: p.name, modified: p.modified, device: "Mac", deleted: nil, project: p, media: [:], fonts: [], luts: [], reversed: [])
            let back = try ProjectCoder.decode(CloudBackup.Note.self, from: ProjectCoder.encode(note))
            XCTAssertTrue(back.foreign, c.name)
            XCTAssertNil(Self.difference(.object(was), try tree(ProjectCoder.encode(back.project))), c.name)
            // the copy: with everything known, the unknown fields too, and nothing to stop editing it
            let copy = try XCTUnwrap(ProjectCoder.decode(Project.self, from: data).editableCopy(name: "Copy"))
            XCTAssertFalse(copy.isSealed, c.name)
            XCTAssertEqual(copy.clips.count, 2, c.name)
            XCTAssertNotEqual(copy.id, p.id)
            let again = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(copy))
            XCTAssertFalse(again.isSealed, c.name)
            XCTAssertEqual(again, copy, c.name)
        }
        let layer = try ProjectCoder.decode(Project.self, from: Data(cases[2].json.utf8))
        XCTAssertEqual(layer.overlays.count, 1, "what it can read still shows")
    }

    /// 1.5.1 and older open what this version saves (they read with the plain decoder, `format` and `needs` are new).
    func testOlderVersionsOpenWhatWeSave() throws {
        var p = FullProject.make()
        XCTAssertEqual(try tree(ProjectCoder.encode(p))["needs"], .array([ProjectFormat.paper, ProjectFormat.lensDistortion, ProjectFormat.fisheye, ProjectFormat.shapes, ProjectFormat.grow, ProjectFormat.wheels, ProjectFormat.glow].map { .string($0) }))
        // (an effect or a mask of more shapes or with its edge moved, which they don't know, locks it there: `PaperFXTests`, `LensFXTests`,
        // `CropShapesTests`, `MaskGrowTests`, `WheelMathTests`,
        // `BackdropTests`)
        p.backdrop.kind = .color
        for i in p.clips.indices {
            p.clips[i].fxs.removeAll { $0.kind == .paper || $0.kind.isLens }
            p.clips[i].crop?.moreShapes = nil
            p.clips[i].crop?.grow = nil
            p.clips[i].effects.wheels = Effects.flatWheels
            for k in p.clips[i].keyframes.indices {
                p.clips[i].keyframes[k].crop?.moreShapes = nil
                p.clips[i].keyframes[k].crop?.grow = nil
            }
        }
        let d = try ProjectCoder.encode(p)
        let old = try JSONDecoder().decode(Project.self, from: d)
        XCTAssertEqual(old, p)
        let top = try tree(d)
        XCTAssertEqual(top["format"], .int(1))
        XCTAssertEqual(top["needs"], .array([]))
    }

    /// Reading and writing a .bbc file keeps it all, and takes along a video only an unknown field names.
    func testProjectFileKeepsUnknown() throws {
        let fm = FileManager.default
        Paths.ensure()
        let known = UUID().uuidString + ".mov", hidden = UUID().uuidString + ".mov"
        for n in [known, hidden] { try Data(n.utf8).write(to: Paths.mediaURL(n)) }
        defer { for n in [known, hidden] { try? fm.removeItem(at: Paths.mediaURL(n)) } }
        var p = Project(name: "Pack")
        p.clips = [Clip(mediaFile: known, sourceDuration: 2)]
        guard case .object(var o) = try tree(ProjectCoder.encode(p)) else { return XCTFail("project") }
        o["storyboard"] = .array([.object(["clip": .string(hidden)])])
        p = try ProjectCoder.decode(Project.self, from: json(.object(o)))
        let out = fm.temporaryDirectory.appendingPathComponent("KeepUnknown-" + UUID().uuidString)
        defer { try? fm.removeItem(at: out) }
        let file = try ProjectFile.pack(p, into: out, progress: Progress())
        for n in [known, hidden] { try fm.removeItem(at: Paths.mediaURL(n)) }
        let got = try ProjectFile.unpack(file, progress: Progress())
        try? fm.removeItem(at: got.temp)
        XCTAssertEqual(got.project, p)
        XCTAssertNil(Self.difference(.object(o), try tree(ProjectCoder.encode(got.project))))
        for n in [known, hidden] { XCTAssertEqual(try Data(contentsOf: Paths.mediaURL(n)), Data(n.utf8)) }
    }

    /// Big projects still open and save quickly.
    func testSpeed() throws {
        var p = FullProject.make()
        let clips = p.clips
        for n in 0..<30 {
            p.clips += clips.map { c in
                var x = c
                x.id = UUID()
                if n % 5 == 0 { x.stabilization = Stabilization(strength: 0.5, path: (0..<600).map { PathSample(t: Double($0) / 30, x: 0.01, y: 0.02) }) }
                return x
            }
        }
        let data = try ProjectCoder.encode(p)
        func time(_ f: () throws -> Void) rethrows -> Double { let t = Date(); for _ in 0..<3 { try f() }; return Date().timeIntervalSince(t) / 3 }
        let read = try time { _ = try ProjectCoder.decode(Project.self, from: data) }, readPlain = try time { _ = try JSONDecoder().decode(Project.self, from: data) }
        let write = try time { _ = try ProjectCoder.encode(p) }, writePlain = try time { _ = try JSONEncoder().encode(p) }
        print(String(format: "SPEED %.1f MB, read %.0f ms (plain %.0f), write %.0f ms (plain %.0f)", Double(data.count) / 1e6, read * 1000, readPlain * 1000, write * 1000, writePlain * 1000))
        XCTAssertLessThan(read, 3)
        XCTAssertLessThan(write, 3)
    }
}
