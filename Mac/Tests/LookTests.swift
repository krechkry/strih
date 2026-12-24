import XCTest
@testable import Bombocut

/// The commands for the look, the sound and the captions.
final class LookTests: XCTestCase {
    private func said(_ d: ProjectDoc) -> [String: [Spoken.Word]] { Dictionary(uniqueKeysWithValues: d.spoken.map { ($0.media, $0.words) }) }

    func testLooks() throws {
        var d = EditTests.doc()
        let was = d.project, c = was.clips.map(\.id)
        var e = Effects()
        e.contrast = 0.2
        var t = ClipTransform()
        t.scale = 1.2
        try d.perform([.filter(clip: c[0], LookFilter(id: "bw", strength: 0.5)), .adjust(clip: c[0], e), .effects(clip: c[1], [.factory(.vhs)]), .frame(clip: c[1], fill: true, t),
                       .transition(clip: c[2], CutTransition()), .fades(clip: c[2], in: 0.5, out: 0.2)], what: "vzhled")
        let p = d.project
        XCTAssertEqual(p.clips[0].filter?.id, "bw")
        XCTAssertEqual(p.clips[0].effects.contrast, 0.2)
        XCTAssertEqual(p.clips[1].fxs.map(\.kind), [.vhs])
        XCTAssertTrue(p.clips[1].fill)
        XCTAssertNotNil(p.clips[2].cut)
        XCTAssertEqual(d.log.last?.touches.contains(.clip(c[0], .look)), true)
        // the same edit once more changes nothing
        var again = p
        try again.apply(.effects(clip: c[1], [.factory(.vhs)]))
        XCTAssertEqual(again.clips, p.clips)
        for bad: EditCommand in [.filter(clip: c[0], LookFilter(id: "bw", strength: 3)), .transition(clip: c[0], CutTransition()), .effects(clip: c[0], [.factory(.vhs), .factory(.vhs)]),
                                 .frame(clip: c[0], fill: true, { var x = ClipTransform(); x.scale = .nan; return x }()), .range(clip: c[0], from: 5, to: 5), .range(clip: c[0], from: 5, to: 50)] {
            XCTAssertThrowsError(try d.perform([bad], what: "x"), "\(bad)")
        }
        try d.undo()
        XCTAssertEqual(d.project.clips, was.clips)
    }

    /// What a model writes and what it reads back: opacity and the mode on every track.
    @MainActor func testComposite() async throws {
        var d = EditTests.doc()
        let c = d.project.clips.map(\.id), t = d.project.overlays[0].id
        func edit(_ list: [[String: Any]]) async throws -> [String] {
            let i = try await EditInput.read(list, d, why: false)
            try d.perform(i.steps.map(\.command), what: "x")
            return i.notes
        }
        let told = try await edit([["do": "composite", "clip": "c1", "mode": "screen", "opacity": 0.6], ["do": "composite", "layer": d.name(t), "mode": "multiply"]])
        XCTAssertTrue(told.contains { $0.contains("background") }, "\(told)")
        XCTAssertEqual(d.project.clips[0].blend, .screen)
        XCTAssertEqual(d.project.clips[0].opacity, 0.6)
        XCTAssertEqual(d.project.overlays[0].blend, .multiply)
        XCTAssertEqual(d.project.overlays[0].opacity, 1)
        let read = DocText(doc: d).timeline(d.project)
        XCTAssertTrue(read.contains("opacity 0.60 mixes by screen"), read)
        XCTAssertTrue(read.contains("mixes by multiply"), read)
        // only the opacity: the mode stays
        _ = try await edit([["do": "composite", "clip": "c1", "opacity": 1]])
        XCTAssertEqual(d.project.clips[0].blend, .screen)
        _ = try await edit([["do": "composite", "clip": "c1", "mode": "normal"]])
        XCTAssertNil(d.project.clips[0].blend)
        XCTAssertEqual(d.log.last?.touches, [.clip(c[0], .look)])
        for bad: [String: Any] in [["do": "composite", "clip": "c1"], ["do": "composite", "clip": "c1", "mode": "glow"], ["do": "composite", "clip": "c1", "opacity": 3]] {
            do { _ = try await edit([bad]); XCTFail("\(bad)") } catch {}
        }
    }

    /// The person grades a clip while a model changes many: theirs stays.
    func testManyClipsWhileThePersonWorks() throws {
        var d = EditTests.doc()
        let c = d.project.clips.map(\.id), base = d.rev
        try d.perform([.filter(clip: c[1], LookFilter(id: "retro"))], what: "ruka")
        let left = try d.perform(c.map { .filter(clip: $0, LookFilter(id: "bw")) }, what: "hromadně", who: .model("m"), base: base, loose: [0, 1, 2])
        XCTAssertEqual(Array(left.keys), [1])
        XCTAssertEqual(d.project.clips.map { $0.filter?.id }, ["bw", "retro", "bw"])
        // a volume the person changed is no reason to leave out a color
        try d.perform([.volume(clip: c[0], to: 0.3)], what: "ruka")
        XCTAssertNoThrow(try d.perform([.adjust(clip: c[0], Effects())], what: "x", who: .model("m"), base: d.rev - 1))
    }

    func testMusic() throws {
        var d = EditTests.doc()
        let c = d.project.clips.map(\.id)
        var a = AudioItem(file: "song.wav", name: "song", sourceDuration: 90, start: 0, duration: 15)
        a.inPoint = 30
        try d.perform([.addSound(a, clip: c[1], at: 15)], what: "hudba")
        // the end of the second clip
        XCTAssertEqual(d.project.audio.last!.start, 20, accuracy: 1e-6)
        XCTAssertThrowsError(try d.perform([.addSound(a, clip: c[1], at: 7)], what: "x"))
        XCTAssertThrowsError(try d.perform([.sound(a.id, .init(from: 80, length: 15, volume: 1, fadeIn: 0, fadeOut: 0))], what: "x")) { XCTAssertTrue("\($0)".contains("90.00 s long"), "\($0)") }
        try d.perform([.sound(a.id, .init(from: 40, length: 10, volume: 0.5, fadeIn: 0, fadeOut: 2))], what: "kratší")
        XCTAssertEqual(d.project.audio.last!.fadeOut, 2)
        XCTAssertEqual(d.log.last?.touches, [.sound(a.id)])
        // footage before it goes, the song stays at its clip
        try d.perform([.cut(media: "a.mov", from: 0, to: 4)], what: "střih")
        XCTAssertEqual(d.project.audio.last!.start, 16, accuracy: 0.01)
        try d.perform([.deleteSound(a.id)], what: "pryč")
        XCTAssertEqual(d.project.audio.count, 1)
    }

    func testCaptionsFromWhatIsHeard() throws {
        var d = EditTests.doc()
        let c = d.project.clips.map(\.id), words = said(d)
        var seed = UUID()
        func plan(_ only: Set<UUID>? = nil) -> EditCommand { .captions(.init(language: "cs", style: CaptionTemplate.builtIns[1].style, template: nil, words: words, clips: only, seed: seed)) }
        try d.perform([.volume(clip: c[1], to: 0), plan()], what: "titulky")
        let t = d.project.captionTracks[0]
        XCTAssertEqual(d.project.captionTracks.count, 1)
        // a muted clip says nothing
        XCTAssertEqual(t.words.count, 20)
        XCTAssertFalse(t.cues.contains { $0.end > 10.01 && $0.start < 19.99 })
        // no line over a cut, none past the end, and the same ids every time
        XCTAssertFalse(t.cues.contains { $0.start < 9.9 && $0.end > 20 })
        XCTAssertLessThanOrEqual(t.cues.map(\.end).max()!, d.project.duration)
        var again = d.project
        try again.apply(plan())
        XCTAssertEqual(again.captionTracks, d.project.captionTracks)
        // only some clips: the lines of the others stay as they are, also a corrected one
        let first = d.project.captionTracks[0].cues[0].id
        try d.perform([.caption(line: first, text: "Opraveno")], what: "oprava")
        seed = UUID()
        try d.perform([plan([c[2]])], what: "jen konec")
        XCTAssertEqual(d.project.captionTracks[0].words.count, 20)
        XCTAssertEqual(d.project.captionTracks[0].cues.first { $0.id == first }?.text, "Opraveno")
        XCTAssertEqual(Set(d.project.captionTracks[0].cues.map(\.id)).count, d.project.captionTracks[0].cues.count)
        XCTAssertThrowsError(try d.perform([plan([c[1]])], what: "x")) { XCTAssertTrue("\($0)".contains("nothing is said"), "\($0)") }

        var style = d.project.captionTracks[0].style
        style.y = 0.5
        let ids = d.project.captionTracks[0].cues.map(\.id)
        try d.perform([.captionStyle(track: 0, style, template: nil)], what: "výš")
        XCTAssertEqual(d.project.captionTracks[0].cues.map(\.id), ids)
        XCTAssertEqual(d.project.captionTracks[0].style.y, 0.5)
        let o = d.project.overlays[0].id
        try d.perform([.textStyle(layer: o, style)], what: "text")
        XCTAssertEqual(d.project.overlays[0].style.y, 0.5)
    }

    /// A short sentence was heard as a noise, so it got no captions. The words in it decide.
    @MainActor
    func testWordsDecideWhatIsSpeech() {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        (c.inPoint, c.outPoint) = (2, 4)
        func word(_ a: Double, _ b: Double) -> Spoken.Word { .init(text: "x", from: a, to: b) }
        func talk(_ w: [Spoken.Word]) -> [TimeSpan]? { Mixing.talk(c, [Spoken(name: "A1", media: "a.mov", words: w)], share: 0.3) }
        XCTAssertEqual(talk([word(2.2, 2.6), word(2.6, 3.2)])?.first?.start ?? -1, 0.2, accuracy: 0.001)
        XCTAssertNil(talk([word(2.2, 2.3), word(2.4, 2.5)]), "two short words in a long noise")
        XCTAssertNil(talk([word(2.2, 3.8)]), "one word may be a shout")
        XCTAssertNil(talk([word(5, 6), word(6, 7)]), "said elsewhere in the footage")
    }

    /// Music that plays alone for most of its time is as loud as the voice there, and goes deep under it.
    func testMix() throws {
        var d = EditTests.doc()
        let p = d.project, c = p.clips.map(\.id), song = p.audio[0].id
        func source(_ id: UUID, clip: Bool, _ k: MixCategory, _ a: Double, _ b: Double, speech: [TimeSpan] = []) -> AutoMixSource {
            AutoMixSource(id: id, isClip: clip, name: "", guessed: k, category: k, lufs: -20, speechLUFS: -20, peakLUFS: -20, span: TimeSpan(start: a, end: b), speech: speech, before: 1)
        }
        var set = AutoMixSettings()
        set.duckDB = 14
        let st = AutoMixState(settings: set, sources: [source(c[0], clip: true, .dialogue, 0, 10, speech: [TimeSpan(start: 1, end: 6)]), source(c[1], clip: true, .effects, 10, 20), source(song, clip: false, .music, 0, 30)])
        try d.perform([.volume(clip: c[2], to: 0), .mix(st)], what: "mix")
        let q = d.project
        XCTAssertEqual(q.audio[0].volume, q.clips[0].volume, accuracy: 0.001)
        XCTAssertLessThan(q.clips[1].volume, q.clips[0].volume)
        XCTAssertEqual(q.clips[2].volume, 0)
        XCTAssertEqual(q.autoMix?.ducks.first?.depthDB, 14)
        XCTAssertLessThanOrEqual(q.clips.map(\.volume).max()!, 1)
    }

    @MainActor
    func testTheLookOfOneTextOnAllOfThem() async throws {
        var d = EditTests.doc()
        let clip = d.project.clips[0].id
        for (k, t) in ["Druhý", "Třetí"].enumerated() { try d.perform([.addText(new: UUID(), text: t, clip: clip, at: Double(k + 1), length: 1)], what: "text") }
        let l = d.project.overlays.map { d.name($0.id) }
        func edit(_ list: [[String: Any]]) async throws { try d.perform(try await EditInput.read(list, d, why: false).steps.map(\.command), what: "x") }
        try await edit([["do": "text_style", "layer": l[0], "set": ["y": 0.31, "size": 0.09]]])
        try await edit([["do": "text_style", "layer": "all", "like": l[0]], ["do": "caption_style", "track": "all", "like": l[0], "set": ["y": 0.7]]])
        XCTAssertEqual(d.project.overlays.map(\.style.size), [0.09, 0.09, 0.09])
        XCTAssertEqual(d.project.captionTracks[0].style.y, 0.7)
        // the place of a text is its own, the first one was moved up
        XCTAssertEqual(d.project.overlays.map { ($0.transform.y * 100).rounded() }, [-19, 0, 0])
    }

    /// Captions dressed like a title keep their size and rows, "bigger" is a number of times, nonsense is refused, and a
    /// row is written the way look shows it.
    @MainActor
    func testSizesOfTexts() async throws {
        var d = EditTests.doc()
        func edit(_ list: [[String: Any]]) async throws { try d.perform(try await EditInput.read(list, d, why: false).steps.map(\.command), what: "x") }
        let l = d.name(d.project.overlays[0].id), was = d.project.captionTracks[0]
        try await edit([["do": "text_style", "layer": l, "set": ["size": 0.1, "fontName": "Anton-Regular", "caps": true]], ["do": "caption_style", "like": l]])
        let now = d.project.captionTracks[0]
        XCTAssertEqual([now.style.size, now.style.y, Double(now.style.lines), Double(now.style.maxChars)], [was.style.size, was.style.y, Double(was.style.lines), Double(was.style.maxChars)])
        XCTAssertEqual(now.style.fontName, "Anton-Regular")
        XCTAssertTrue(now.style.caps)
        XCTAssertEqual(now.cues.map(\.id), was.cues.map(\.id), "the same rows, the same names")

        try await edit([["do": "text_style", "layer": "all", "scale": 1.5], ["do": "caption_style", "scale": 2]])
        XCTAssertEqual(d.project.overlays[0].style.size, 0.15, accuracy: 1e-9)
        XCTAssertEqual(d.project.captionTracks[0].style.size, was.style.size * 2, accuracy: 1e-9)
        for bad: [String: Any] in [["set": ["size": 50]], ["set": ["size": 1.4]], ["scale": 9], ["set": ["lines": 40]], ["set": ["maxChars": 1]]] {
            do { try await edit([bad.merging(["do": "text_style", "layer": l]) { a, _ in a }]); XCTFail("\(bad)") } catch { XCTAssertTrue((error as? EditError)?.text.contains("can't be right") == true, "\(error)") }
        }
        do { try await edit([["do": "text_style", "layer": l, "set": ["y": 3]]]); XCTFail() } catch { XCTAssertTrue("\(error)".contains("y goes from"), "\(error)") }

        XCTAssertEqual(Review.texts(d.project, d), [])
        try await edit([["do": "text_style", "layer": l, "set": ["x": 0.95]]])
        XCTAssertTrue(Review.texts(d.project, d).first?.contains("runs out of the picture") == true, "\(Review.texts(d.project, d))")
        try await edit([["do": "text_style", "layer": l, "set": ["x": 0.5]]])

        let line = d.name(d.project.captionTracks[0].cues[0].id)
        try await edit([["do": "caption", "line": line, "text": "jeden / druhý"]])
        XCTAssertEqual(d.project.captionTracks[0].cues[0].text, "jeden\ndruhý")
        let text = DocText(doc: d).timeline(d.project, captions: true)
        XCTAssertTrue(text.contains("size 0.150 at x 0.50 y 0.50") && text.contains("\"jeden / druhý\""), text)
    }

    func testAdjustedIsSaidInNumbers() {
        var e = Effects()
        (e.temperature, e.bloom) = (0.3, 0.45)
        XCTAssertEqual(DocText.changed(e), "glow 0.45, temperature 0.30")
    }

    func testPatches() throws {
        let e = try Patch.apply(["contrast": 0.3], to: Effects(), "the picture")
        XCTAssertEqual(e.contrast, 0.3)
        XCTAssertThrowsError(try Patch.apply(["kontrast": 0.3], to: Effects(), "the picture")) { XCTAssertTrue("\($0)".contains("only"), "\($0)") }
        XCTAssertThrowsError(try Patch.apply(["contrast": "hodně"], to: Effects(), "the picture")) { XCTAssertTrue("\($0)".contains("not right"), "\($0)") }
        let s = try Patch.apply(["text": ["g": 0]], to: CaptionStyle(), "the style")
        XCTAssertEqual([s.text.r, s.text.g, s.text.b], [1, 0, 1])
    }

    /// A wrong value is named and it says what it looks like, the right ones next to it are not blamed.
    func testAWrongStyleValueIsNamed() throws {
        XCTAssertThrowsError(try Patch.apply(["size": 0.05, "stroke": false], to: CaptionStyle(), "the style")) { e in
            let m = (e as? EditError)?.text ?? "\(e)"
            XCTAssertTrue(m.contains("\"stroke\", now it is {"), m)
            XCTAssertFalse(m.contains("size"), m)
        }
        XCTAssertEqual(try Patch.apply(["size": 0.05], to: CaptionStyle(), "the style").size, 0.05)
    }
}
