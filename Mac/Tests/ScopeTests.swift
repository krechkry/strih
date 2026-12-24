import XCTest
@testable import Bombocut

/// What is picked, then the marked stretch, otherwise everything. And captions made only for a part of the video.
final class ScopeTests: XCTestCase {
    private func word(_ t: String, _ a: Double, _ b: Double) -> CaptionWord { CaptionWord(text: t, start: a, end: b) }
    /// The same words as in the test project, written differently: what a second listening brings.
    private func heard(_ from: Int, _ to: Int, shift: Double = 0) -> [CaptionWord] {
        (from..<to).map { word("nove\($0)", Double($0) + 0.2 + shift, Double($0) + 0.8 + shift) }
    }
    private func clean(_ c: Captions, _ line: UInt = #line) {
        for (a, b) in zip(c.cues, c.cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.001, "\(a.text) | \(b.text)", line: line) }
        for q in c.cues { XCTAssertGreaterThan(q.end, q.start, q.text, line: line); XCTAssertFalse(q.text.isEmpty, line: line) }
        XCTAssertEqual(Set(c.cues.map(\.id)).count, c.cues.count, "two lines with one id", line: line)
        XCTAssertEqual(c.words, c.words.sorted { $0.start < $1.start }, line: line)
    }

    // MARK: The rule

    func testRule() {
        let p = EditTests.doc().project, one: Set = [p.clips[0].id]
        XCTAssertEqual(Scope.rule(picked: one, marked: 2...5, in: p), .picked(one))
        XCTAssertEqual(Scope.rule(picked: [], marked: 2...5, in: p), .part(2...5))
        XCTAssertEqual(Scope.rule(picked: [], marked: nil, in: p), .all)
        // only as far as the video goes, and nothing past its end
        XCTAssertEqual(Scope.rule(picked: [], marked: 25...50, in: p), .part(25...30))
        XCTAssertEqual(Scope.rule(picked: [], marked: 31...50, in: p), .all)
        XCTAssertEqual(Scope.rule(picked: [], marked: 5...5, in: p), .all)
    }

    /// Pauses and "um"s of a part: only what lies in it, a pause over its edge only up to the edge.
    func testCleaningOfAPart() {
        // (set one by one: with private values inside, the compiler of the build machine has no other way in)
        var all = Cleaning()
        all.pauses = [1...3, 8...12, 20...22]
        all.fillers = [4...4.5, 14...14.5]
        let some = all.only(in: [10...15])
        XCTAssertEqual(some.pauses, [10...12])
        XCTAssertEqual(some.fillers, [14...14.5])
        XCTAssertEqual(all.only(in: [0...30]), all)
    }

    func testWhatLiesInIt() {
        let p = EditTests.doc().project, c = p.clips.map(\.id), title = p.overlays[0].id, music = p.audio[0].id
        XCTAssertEqual(p.things(in: 2...5), [c[0], music])
        // to the edge of a clip and a frame over it: the next one isn't meant
        XCTAssertEqual(p.things(in: 2...10.04), [c[0], music])
        XCTAssertEqual(p.things(in: 9...13), [c[0], c[1], title, music])
        XCTAssertEqual(p.places(of: [c[0], c[1]]), [0...20], "next to each other, one stretch")
        XCTAssertEqual(p.places(of: [c[0], c[2]]), [0...10, 20...30])
        XCTAssertEqual(p.stretches(.all), [0...30])
    }

    func testWithoutWhatWentOut() {
        XCTAssertEqual((10.0...20.0).without([12...14, 18...19]), 10...17)
        XCTAssertEqual((10.0...20.0).without([2...4]), 8...18)
        XCTAssertNil((10.0...20.0).without([5...25]))
    }

    // MARK: Captions

    func testOnlyTheMarkedPart() {
        let was = EditTests.doc().project.captionTracks[0]
        var c = was
        c.cues[0].text = "Opravený první řádek tady je"
        let fixed = c.cues[0]
        c.renew(heard(10, 15), in: [10...15], seed: UUID())
        clean(c)
        XCTAssertEqual(c.cues.first { $0.id == fixed.id }, fixed, "a correction outside stays to the letter")
        for q in was.cues where q.start < 9 && q.id != fixed.id || q.start > 15 { XCTAssertEqual(c.cues.first { $0.id == q.id }, q) }
        XCTAssertEqual(c.words.count, 30)
        XCTAssertEqual(c.words.filter { $0.text.hasPrefix("nove") }.map(\.text), (10..<15).map { "nove\($0)" })
    }

    /// The edges in the middle of lines: they keep the words outside, nothing is there twice.
    func testLinesOverTheEdges() {
        var c = EditTests.doc().project.captionTracks[0]
        c.renew(heard(11, 19), in: [12...18], seed: UUID())
        clean(c)
        let said = c.cues.map(\.text).joined(separator: " ").replacingOccurrences(of: "\n", with: " ").split(separator: " ").map(String.init)
        XCTAssertEqual(said, (0..<30).map { 12..<18 ~= $0 ? "nove\($0)" : "slovo\($0)" })
    }

    /// An edge in the middle of a word: it stays whole and once, also when it is heard a little elsewhere this time.
    func testEdgeInsideAWord() {
        for edge in stride(from: 12.0, through: 13.0, by: 0.05) {
            for shift in [-0.15, 0, 0.15] {
                var c = EditTests.doc().project.captionTracks[0]
                c.renew(heard(11, 20, shift: shift), in: [edge...18], seed: UUID())
                clean(c)
                let numbers = c.words.compactMap { Int($0.text.drop { !$0.isNumber }) }
                XCTAssertEqual(numbers, Array(0..<30), "edge \(edge), shift \(shift)")
            }
        }
    }

    /// In and Out are put by the picture, not by the sentences: lines are taken whole.
    func testWholeLines() {
        let c = EditTests.doc().project.captionTracks[0]   // lines 0.2-4.8, 5.2-9.8, 10.2-14.8…
        XCTAssertEqual(c.whole(6...14), 5.2...14.8, "most of both is inside")
        XCTAssertEqual(c.whole(8...21), 9.8...20.2, "most of both is outside")
        XCTAssertEqual(c.whole(5...10), 5...10, "between the lines")
        XCTAssertEqual(c.whole(6...7), 5.2...9.8, "inside one line")
        var n = c
        n.renew(heard(5, 16), in: [n.whole(6...14)], seed: UUID())
        clean(n)
        for q in c.cues where q.end < 5 || q.start > 15 { XCTAssertTrue(n.cues.contains(q), "the others to the letter") }
        XCTAssertEqual(n.words.count, 30)
    }

    func testFirstCaptionsOnlyForAPart() {
        var c = Captions(language: "cs", words: [], cues: [], style: CaptionStyle())
        let made = c.renew(heard(9, 16), in: [10...15], seed: UUID())
        clean(c)
        XCTAssertEqual(made, c.cues.map(\.id))
        XCTAssertEqual(c.words.map(\.text), (10..<15).map { "nove\($0)" })
    }

    /// Doing the same again gives the same ids (an edit runs again on what is on the disk).
    func testSameEveryTime() {
        let seed = UUID()
        var a = EditTests.doc().project.captionTracks[0], b = a
        a.renew(heard(11, 19), in: [12...18], seed: seed)
        b.renew(heard(11, 19), in: [12...18], seed: seed)
        XCTAssertEqual(a, b)
    }

    func testOneStepBack() throws {
        var d = EditTests.doc()
        let was = d.project, new = heard(12, 18), seed = UUID()
        try d.change("Titulky") { $0.captionTracks[0].renew(new, in: [12...18], seed: seed) }
        XCTAssertNotEqual(d.project.captionTracks, was.captionTracks)
        try d.undo()
        XCTAssertEqual(d.project.captionTracks, was.captionTracks)
    }

    // MARK: Picked things

    func testListeningToAPickedClip() {
        var p = EditTests.doc().project
        let c = p.clips.map(\.id)
        let one = p.hearing(only: [c[1]])
        XCTAssertEqual(one.clips.map { $0.volume > 0 }, [false, true, false])
        XCTAssertTrue(one.audio.isEmpty)
        // its voice was taken out onto a track of its own: the clip says what that track says
        p.clips[1].volume = 0
        p.audio.append(AudioItem(file: "b.mov", name: "hlas", sourceDuration: 40, start: 10, duration: 10))
        let voice = p.hearing(only: [c[1]])
        XCTAssertTrue(voice.audio.contains { $0.file == "b.mov" })
        XCTAssertTrue(voice.sounds(in: 10...20))
        // and a sound picked by itself
        let sound = p.hearing(only: [p.audio.last!.id])
        XCTAssertEqual(sound.audio.map(\.file), ["b.mov"])
        XCTAssertTrue(sound.clips.allSatisfy { $0.volume == 0 })
    }

    func testAClipOnAHigherTrack() throws {
        var p = EditTests.doc().project
        let id = p.clips[1].id
        p.carry([id], by: 0, up: 2)
        XCTAssertTrue(p.overlays.contains { $0.id == id })
        XCTAssertEqual(p.places(of: [id]), [10...20])
        let only = p.hearing(only: [id])
        XCTAssertTrue(only.sounds(in: 10...20))
        XCTAssertFalse(only.sounds(in: 0...10))
    }

    /// Everything stays at its time when only a piece is built for listening.
    func testAPieceOfALongProject() {
        var p = EditTests.doc().project
        p.clips[0].speed = 2
        let r = 12.0...14.0, near = p.near(r)
        XCTAssertLessThanOrEqual(near.clips.count, 3)
        for c in near.clips where !c.isGap {
            let k = near.clips.firstIndex { $0.id == c.id }!, w = p.clips.firstIndex { $0.id == c.id }!
            XCTAssertEqual(near.clipStarts[k], p.clipStarts[w], accuracy: 1e-6)
        }
        XCTAssertEqual(near.audio, p.audio)
    }

    // MARK: Edited while it listened

    func testWordsGoWithTheirFootage() {
        let was = EditTests.doc().project, id = was.clips[1].id
        var now = was
        now.clips.swapAt(0, 1)
        let (words, places) = was.follow(heard(10, 20), of: [id], to: now)
        XCTAssertEqual(words.first?.start ?? -1, 0.2, accuracy: 0.01)
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places[0].lowerBound, 0, accuracy: 0.01)
        XCTAssertEqual(places[0].upperBound, 10, accuracy: 0.05)
        XCTAssertEqual(was.moved([12...14], to: now).first?.lowerBound ?? -1, 2, accuracy: 0.05)
    }

    /// At double speed the words are where they are heard.
    /// A pause found by how loud it is can end in the middle of a word that was written down early.
    @MainActor func testAWordOverTheEndOfAPauseStays() throws {
        let was = EditTests.doc().project, c = was.clips[0], w = was.captionTracks[0].words
        let k = try XCTUnwrap(w.firstIndex { $0.start > 3 }), hole = (w[k].start - 0.3)...(w[k].start + 0.2)
        let parts = try XCTUnwrap(Silence.pieces(c, cutting: [hole], fade: 0))
        func cut(_ first: (inout Project) -> Void) -> Project {
            var q = was
            first(&q)
            q.clips.replaceSubrange(0...0, with: parts)
            q.follow(from: was)
            return q
        }
        XCTAssertEqual(cut { _ in }.captionTracks[0].words.count, w.count - 1, "this is why it is needed")
        let now = cut { $0.captionTracks[0].startAfter([hole]) }.captionTracks[0]
        XCTAssertEqual(now.words.map(\.text), w.map(\.text))
        XCTAssertEqual(now.cues.map(\.text), was.captionTracks[0].cues.map(\.text))
        XCTAssertEqual(now.words[k].start, hole.lowerBound, accuracy: 0.01)
        clean(now)
    }

    func testSpeed() {
        let was = EditTests.doc().project, id = was.clips[1].id
        var now = was
        now.clips[1].speed = 2
        let (words, places) = was.follow(heard(10, 20), of: [id], to: now)
        XCTAssertEqual(words.count, 10)
        XCTAssertEqual(words[4].start, 10 + 4.2 / 2, accuracy: 0.05)
        XCTAssertEqual(places.first?.upperBound ?? 0, 15, accuracy: 0.05)
    }

    // MARK: A look of a part

    func testALookOverAPart() {
        var p = EditTests.doc().project
        let title = p.overlays[0].id, new = UUID(), clips = p.clips
        XCTAssertEqual(p.coat(11...14, new: new), new)
        let o = p.overlays.first { $0.id == new }!
        XCTAssertEqual([o.start, o.end], [11, 14])
        XCTAssertEqual(p.clips, clips, "no clip is cut")
        // under the title: a look on the clips themselves wouldn't change it either
        XCTAssertGreaterThan(o.track!, p.overlays.first { $0.id == title }!.track!)
        // the same part again is the same layer, another part another one
        XCTAssertEqual(p.coat(11...14, new: UUID()), new)
        let other = UUID()
        XCTAssertEqual(p.coat(11...15, new: other), other)
        XCTAssertEqual(p.overlays.count, 3)
    }

    /// Time that goes out under a look goes out of the look too, so it ends where its footage does.
    func testALookGoesWithItsFootage() throws {
        func look(_ r: ClosedRange<Double>, _ body: (inout Project) throws -> Void, settled: Bool = true) rethrows -> Overlay {
            var p = EditTests.doc().project
            p.overlays.append({ var o = Overlay(kind: .adjustment, start: r.lowerBound, duration: r.long); o.id = p.clips[0].id; return o }())
            p.normalizeOverlays()
            let was = p
            try body(&p)
            p.keepLooks(since: was, settled: settled)
            return p.overlays.first { $0.isAdjustment }!
        }
        // the second clip plays twice as fast: 5 seconds are gone from the inside
        var o = look(8...25) { $0.clips[1].speed = 2 }
        XCTAssertEqual(o.start, 8, accuracy: 0.01)
        XCTAssertEqual(o.end, 20, accuracy: 0.01)
        // something before it: it moves and stays as long
        o = look(12...18) { $0.clips[0].speed = 2 }
        XCTAssertEqual(o.start, 7, accuracy: 0.01)
        XCTAssertEqual(o.end, 13, accuracy: 0.01)
        // slower: longer
        o = look(10...20) { $0.clips[1].speed = 0.5 }
        XCTAssertEqual(o.end, 30, accuracy: 0.01)
        // nothing under it changed
        o = look(2...9) { $0.clips[2].speed = 2 }
        XCTAssertEqual([o.start, o.end], [2, 9])
        // its footage went out whole, or it goes on past the clips: it is let be
        o = look(12...18) { $0.clips.remove(at: 1) }
        XCTAssertEqual(o.duration, 6)
        o = look(25...34) { $0.clips[2].speed = 2 }
        XCTAssertEqual([o.start, o.end], [25, 34])
        // when what lies above is still to be moved, the start is said in the old time
        o = look(8...25, { $0.clips[0].outPoint = 7 }, settled: false)
        XCTAssertEqual(o.start, 10, accuracy: 0.01)
        XCTAssertEqual(o.duration, 15, accuracy: 0.01)
    }

    // MARK: The marks

    func testMarking() {
        let p = EditTests.doc().project   // 30 seconds
        XCTAssertEqual(p.marking(nil, start: true, at: 10), 10...30)
        XCTAssertEqual(p.marking(10...30, start: false, at: 20), 10...20)
        XCTAssertEqual(p.marking(10...20, start: true, at: 12), 12...20)
        // another part further on: the old Out goes, the new In stays
        XCTAssertEqual(p.marking(10...20, start: true, at: 24), 24...30)
        XCTAssertEqual(p.marking(24...30, start: false, at: 28), 24...28)
        // and one before: the old In goes
        XCTAssertEqual(p.marking(10...20, start: false, at: 5), 0...5)
        XCTAssertEqual(p.marking(0...5, start: true, at: 2), 2...5)
        XCTAssertEqual(p.marking(10...20, start: true, at: 20), 20...30)
        XCTAssertNil(p.marking(10...20, start: true, at: 30))
        XCTAssertNil(p.marking(10...20, start: false, at: 0))
    }

    /// The stretch goes with its footage when something before it changes.
    func testAPartByItsFootage() throws {
        var p = EditTests.doc().project
        let s = p.named(12...24)!
        XCTAssertEqual(try p.stretch(s), 12...24)
        p.clips[0].speed = 2
        XCTAssertEqual(try p.stretch(s).lowerBound, 7, accuracy: 0.01)
        XCTAssertEqual(try p.stretch(s).upperBound, 19, accuracy: 0.01)
        p.clips.removeLast()
        XCTAssertThrowsError(try p.stretch(s))
    }

    // MARK: What Claude does

    @MainActor
    private func edit(_ d: inout ProjectDoc, _ list: [[String: Any]], marked: ClosedRange<Double>? = nil) async throws -> [String] {
        let i = try await EditInput.read(list, d, marked: marked, why: false)
        try d.perform(i.steps.map(\.command), what: "x")
        return i.notes
    }

    @MainActor
    func testClaudeKeepsToTheMarkedPart() async throws {
        var d = EditTests.doc()
        let c = d.project.clips.map(\.id)
        var notes = try await edit(&d, [["do": "volume", "clip": "all", "to": 0.5]], marked: 12...18)
        XCTAssertEqual(d.project.clips.map(\.volume), [1, 0.5, 1])
        XCTAssertTrue(notes.contains { $0.contains("marked") }, "\(notes)")
        // the whole video when it is said, and a named clip is what was meant
        notes = try await edit(&d, [["do": "volume", "clip": "all", "to": 0.7, "part": "all"], ["do": "volume", "clip": d.name(c[2]), "to": 0.2]], marked: 12...18)
        XCTAssertEqual(d.project.clips.map(\.volume), [0.7, 0.7, 0.2])
        XCTAssertTrue(notes.isEmpty, "\(notes)")
        // only the cuts inside get a transition
        _ = try await edit(&d, [["do": "transition", "clip": "all", "kind": "fade"]], marked: 5...15)
        XCTAssertEqual(d.project.clips.map { $0.cut != nil }, [false, true, false])
        // another part than the marked one
        _ = try await edit(&d, [["do": "volume", "clip": "all", "to": 1, "part": [21, 29]]], marked: 12...18)
        XCTAssertEqual(d.project.clips.map(\.volume), [0.7, 0.7, 1])
        do { _ = try await edit(&d, [["do": "volume", "clip": "all", "to": 1, "part": "marked"]]); XCTFail("nothing is marked") } catch {}
    }

    @MainActor
    func testClaudePutsALookOverAPart() async throws {
        var d = EditTests.doc()
        let was = d.project
        _ = try await edit(&d, [["do": "adjust", "clip": "all", "set": ["exposure": 0.1]]], marked: 12...18)
        let o = d.project.overlays.first { $0.isAdjustment }
        XCTAssertEqual(o.map { [$0.start, $0.end] }, [12, 18])
        XCTAssertEqual(d.project.clips, was.clips)
        // the same place again: the same layer
        _ = try await edit(&d, [["do": "adjust", "set": ["contrast": 1.2]]], marked: 12...18)
        XCTAssertEqual(d.project.overlays.filter(\.isAdjustment).count, 1)
        XCTAssertNotEqual(d.project.overlays.first { $0.isAdjustment }?.effects, o?.effects)
        try d.undo()
        try d.undo()
        XCTAssertEqual(d.project.overlays, was.overlays)
    }

    /// Captions of a part from what is known of the footage, and lines outside to the letter.
    @MainActor
    func testClaudeCaptionsAPart() throws {
        var d = EditTests.doc()
        let was = d.project.captionTracks[0]
        let words = Dictionary(uniqueKeysWithValues: ["a.mov", "b.mov"].map { m in
            (m, (0..<40).map { Spoken.Word(text: "\(m.prefix(1))\($0)", from: Double($0) + 0.2, to: Double($0) + 0.8) })
        })
        func plan(_ r: ClosedRange<Double>) -> EditCommand { .captions(.init(language: "cs", style: CaptionStyle(), template: nil, words: words, clips: nil, part: d.project.named(r), seed: UUID())) }
        try d.perform([plan(10...20)], what: "x")
        let c = d.project.captionTracks[0]
        clean(c)
        XCTAssertEqual(c.words.map(\.text), (0..<30).map { 10..<20 ~= $0 ? "b\($0 - 5)" : "slovo\($0)" })
        for q in was.cues where q.end < 10 || q.start > 20 { XCTAssertTrue(c.cues.contains(q)) }
        try d.undo()
        XCTAssertEqual(d.project.captionTracks[0], was)
    }

    /// A voice taken out onto a track of its own is heard there, and once.
    func testCaptionsOfASoundOnItsOwn() {
        var p = EditTests.doc().project
        p.clips[1].volume = 0
        p.audio.append(AudioItem(file: "b.mov", name: "hlas", sourceDuration: 40, start: 10, duration: 5))
        p.audio[1].inPoint = 5
        p.audio[1].speed = 2
        let words = ["b.mov": (0..<40).map { Spoken.Word(text: "b\($0)", from: Double($0) + 0.2, to: Double($0) + 0.8) }]
        let t = EditCommand.CaptionPlan(language: "cs", style: CaptionStyle(), template: nil, words: words, clips: nil, part: nil, seed: UUID()).track(for: p)
        XCTAssertEqual(t.words.map(\.text), (5..<15).map { "b\($0)" })
        XCTAssertEqual(t.words[2].start, 10 + 2.2 / 2, accuracy: 0.001)
        p.clips[1].volume = 1
        p.audio[1].speed = 1
        let twice = EditCommand.CaptionPlan(language: "cs", style: CaptionStyle(), template: nil, words: words, clips: nil, part: nil, seed: UUID()).track(for: p)
        XCTAssertEqual(twice.words.count, 10, "heard twice at once is one voice")
    }

    // MARK: A mix of a part

    func testMixOfAPart() throws {
        var d = EditTests.doc()
        let c = d.project.clips.map(\.id), song = d.project.audio[0].id
        func source(_ id: UUID, clip: Bool, _ k: MixCategory, _ a: Double, _ b: Double, _ lufs: Double) -> AutoMixSource {
            AutoMixSource(id: id, isClip: clip, name: "", guessed: k, category: k, lufs: lufs, speechLUFS: lufs, peakLUFS: lufs, span: TimeSpan(start: a, end: b), speech: k == .dialogue ? [TimeSpan(start: a, end: b)] : [], before: 1)
        }
        var set = AutoMixSettings()
        set.duckDB = 12
        // the voice of the second clip only, with the music that lies there too
        var m = AutoMixState(settings: set, sources: [source(c[1], clip: true, .dialogue, 10, 20, -30), source(song, clip: false, .music, 0, 30, -14)])
        m.part = d.project.mixParts(in: 12...18)
        m.only = [c[1], song]
        try d.perform([.volume(clip: c[0], to: 0.8), .mix(m)], what: "x")
        let p = d.project
        XCTAssertEqual(p.clips[0].volume, 0.8, "what lies outside stays")
        XCTAssertEqual(p.clips[2].volume, 1)
        XCTAssertEqual(p.clips[1].volume, 1, accuracy: 0.001, "one voice alone keeps the loudness it had")
        XCTAssertLessThan(p.audio[0].volume, 0.5, "the music fits under it")
        XCTAssertNotNil(p.autoMix?.part)
        XCTAssertEqual(p.autoMix?.setsLoudness, false, "a mix of a part leaves the loudness of the rest")
        XCTAssertNil(p.autoMix?.only)
        XCTAssertFalse(p.mixIsOld)
        XCTAssertEqual(p.heard(c[1], p.autoMix!.part!), [12...18])
        XCTAssertEqual(p.heard(c[0], p.autoMix!.part!), [])
        // the measured part stays with its footage
        var q = p
        q.clips[0].speed = 2
        XCTAssertEqual(q.heard(c[1], m.part!)[0].lowerBound, 7, accuracy: 0.01)
    }

    /// Off in a part leaves the mix on everywhere else.
    func testMixOffInAPart() {
        var p = EditTests.doc().project
        let c = p.clips.map(\.id)
        XCTAssertNil(p.mix(without: 5...8))
        p.autoMix = AutoMixState()
        let m = p.mix(without: 12...18)
        XCTAssertEqual(p.heard(c[0], m?.part ?? []), [0...10])
        XCTAssertEqual(p.heard(c[1], m?.part ?? []), [10...12, 18...20])
        XCTAssertEqual(p.heard(c[2], m?.part ?? []), [20...30])
        XCTAssertEqual(m?.setsLoudness, true, "the finished video is as loud as before")
        // twice: only what is left of it
        p.autoMix = m
        XCTAssertEqual(p.heard(c[1], p.mix(without: 0...19)?.part ?? []), [19...20])
        XCTAssertNil(p.mix(without: 0...30))
        XCTAssertNotNil(p.autoMix)
    }
}
