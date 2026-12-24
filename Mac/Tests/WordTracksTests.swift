import XCTest
@testable import Bombocut

/// Captions in two languages, more tracks, what was left out by the listening, and names changed by hand.
final class WordTracksTests: XCTestCase {
    private func word(_ t: String, _ a: Double, _ b: Double) -> CaptionWord { CaptionWord(text: t, start: a, end: b) }
    private func captions(_ text: String, _ lang: String = "cs") -> Captions {
        var t = 0.0, c = Captions(language: lang, words: [], cues: [], style: CaptionStyle())
        c.words = text.split(separator: " ").map { let w = word(String($0), t, t + 0.3); t += 0.35; return w }
        c.recut()
        return c
    }

    // MARK: Translating

    func testTranslationKeepsLinesTimesAndNames() async throws {
        let c = captions("Ahoj, já jsem Bombocut. Dneska jdeme ven a bude hezky, takže si vezmeme kameru a pustíme se do toho.")
        XCTAssertGreaterThan(c.cues.count, 1)
        var asked: [[String]] = []
        let made = try await Translating.captions(c, to: "en", names: "Bombocut", with: { texts, _ in asked.append(texts); return texts.map { $0.uppercased() } })
        XCTAssertEqual(asked.count, 1)
        XCTAssertFalse(asked[0].joined().contains("Bombocut"), "a name isn't given to the translator")
        XCTAssertTrue(made.cues.map(\.text).joined(separator: " ").contains("Bombocut"))
        XCTAssertEqual(made.language, "en")
        XCTAssertEqual(made.cues.map(\.start), c.cues.map(\.start))
        XCTAssertEqual(made.cues.map(\.end), c.cues.map(\.end))
        XCTAssertTrue(Set(made.cues.map(\.id)).isDisjoint(with: c.cues.map(\.id)))
        let again = try await Translating.captions(c, to: "en", names: "Bombocut", with: { t, _ in t.map { $0.uppercased() } })
        XCTAssertEqual(made.cues.map(\.id), again.cues.map(\.id), "the same edit makes the same lines")
    }

    func testANameTheTranslatorLostIsTranslatedPlainly() async throws {
        let c = captions("Tohle je Bombocut.")
        var n = 0
        let made = try await Translating.captions(c, to: "en", names: "Bombocut", with: { t, _ in n += 1; return n == 1 ? ["This is it."] : ["This is Bombocut."] })
        XCTAssertEqual(n, 2)
        XCTAssertTrue(made.cues[0].text.hasPrefix("This is Bombocut"))
    }

    func testTracksGoInAndOut() throws {
        var p = EditTests.doc().project
        let had = p.captionTracks.count, en = captions("Hello there my friends", "en")
        try p.apply(.captionTrack(en, at: nil))
        XCTAssertEqual(p.captionTracks.count, had + 1)
        XCTAssertThrowsError(try p.apply(.captionTrack(en, at: nil)), "the same one isn't there twice")
        try p.apply(.captionTrack(captions("Second one here", "en"), at: nil))
        XCTAssertEqual(p.captionName(had), "English")
        XCTAssertEqual(p.captionName(had + 1), "English 2")
        try p.apply(.deleteCaptionTrack(had))
        XCTAssertEqual(p.captionTracks.count, had + 1)
        XCTAssertThrowsError(try p.apply(.deleteCaptionTrack(9)))
        // a new project of an old app reads it
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back.captionTracks, p.captionTracks)
    }

    /// Found again by its lines, also when another one before it was deleted meanwhile.
    func testATrackIsFoundByItsLines() {
        var p = Project(name: "x")
        p.captionTracks = [captions("Ahoj lidi"), captions("Hello people", "en")]
        let was = p
        XCTAssertEqual(p.track(1, of: was), 1)
        p.captionTracks.remove(at: 0)
        XCTAssertEqual(p.track(1, of: was), 0)
        XCTAssertNil(p.track(0, of: was))
        XCTAssertNil(p.track(5, of: was))
    }
    func testTracksStandOverEachOtherNotIn() {
        var p = Project(name: "x")
        for _ in 0..<4 {
            var c = captions("Ahoj lidi")
            c.style.y = p.freeHeight(0.72)
            p.captionTracks.append(c)
        }
        let y = p.captionTracks.map(\.style.y)
        XCTAssertEqual(y[0], 0.72)
        for (a, b) in zip(y, y.dropFirst()) { XCTAssertLessThan(b, a - 0.07) }
        p.captionTracks[0].disabled = true
        XCTAssertEqual(p.freeHeight(0.72), 0.72, "a hidden one is in nobody's way")
    }
    func testNothingIsCutByATranslation() {
        var p = Project(name: "x"), cs = captions("Ahoj lidi")
        for k in cs.words.indices { cs.words[k].confidence = 0.9 }
        p.captionTracks = [captions("Hello people", "en"), cs]
        XCTAssertEqual(p.spokenTrack(0), 1)
        XCTAssertEqual(p.spokenTrack(1), 1)
        p.captionTracks.removeLast()
        XCTAssertEqual(p.spokenTrack(0), 0)
    }

    func testBehindThePersonGivesClipsAMask() throws {
        var p = EditTests.doc().project
        if p.captionTracks.isEmpty { p.captionTracks = [captions("Jedna dva tři")] }
        XCTAssertTrue(p.clips.allSatisfy { $0.mask == nil })
        var st = p.captionTracks[0].style
        st.behindSubject = true
        try p.apply(.captionStyle(track: 0, st, template: nil))
        XCTAssertTrue(p.clips.allSatisfy { $0.isGap || $0.mask != nil })
        st.behindSubject = false
        try p.apply(.captionStyle(track: 0, st, template: nil))
        XCTAssertTrue(p.clips.allSatisfy { $0.mask == nil })
    }

    // MARK: Listening

    func testWhatOneListeningLeftOutTheOtherOneHas() {
        let a = [word("Tak", 0, 0.2), word("jsme", 0.25, 0.5), word("konec", 5, 5.4)], b = [word("tak", 0.05, 0.25), word("jsme", 0.3, 0.55), word("tady", 1, 1.4), word("hele", 1.5, 1.8), word("Konec", 5.05, 5.5)]
        XCTAssertEqual(TwoListens.merged(a, b).map(\.text), ["Tak", "jsme", "tady", "hele", "konec"])
        XCTAssertEqual(TwoListens.merged([], b).count, 5)
        XCTAssertEqual(TwoListens.merged(a, []), a)
    }
    func testWindowsAndHoles() {
        XCTAssertEqual(TwoListens.windows(20...25, of: 60), [16...29, 11...27])
        XCTAssertEqual(TwoListens.windows(0...3, of: 3.2).count, 1, "nothing around it")
        let w = [word("a", 2, 2.5), word("b", 3, 3.5), word("c", 9, 9.5)]
        XCTAssertEqual(TwoListens.holes(w, of: 10), [0...2, 3.5...9])
        XCTAssertEqual(TwoListens.holes(w, of: 10, most: 1), [3.5...9])
        XCTAssertFalse(TwoListens.isSpeech([word("hm", 1, 1.2)]))
    }

    // MARK: Names

    private func named(_ title: String = "ředitelka") throws -> (Project, UUID) {
        var p = EditTests.doc().project
        let id = UUID()
        try p.apply(.lowerThird(LowerThird(new: id, name: "Jana Nová", title: title, clip: p.clips[0].id, at: p.clips[0].inPoint + 0.5, length: 4, side: .left, dress: LowerThird.dress(.plain, for: p.canvas))))
        return (p, id)
    }
    private func left(_ p: Project, _ k: Int) -> Double { let o = p.overlays[k]; return o.transform.x + 0.5 - LowerThird.room(o.words, o.style, p.canvas).w / 2 }

    func testOtherWordsStayAtTheEdge() throws {
        var (p, id) = try named()
        let at = p.name(of: id)!, was = left(p, at.name)
        p.retell(id, name: "Jana Novotná Dlouhá", title: "herečka")
        let now = p.name(of: id)!
        XCTAssertEqual(p.overlays[now.name].words, "Jana Novotná Dlouhá")
        XCTAssertEqual(p.overlays[now.title!].words, "herečka")
        XCTAssertEqual(left(p, now.name), was, accuracy: 0.002)
        XCTAssertEqual(left(p, now.title!), left(p, now.name), accuracy: 0.002)
    }
    func testATitleGoesAndComesBack() throws {
        var (p, id) = try named()
        let n = p.overlays.count
        p.retell(id, name: "Jana", title: " ")
        XCTAssertEqual(p.overlays.count, n - 1)
        XCTAssertNil(p.name(of: id)!.title)
        p.retell(id, name: "Jana", title: "herečka")
        XCTAssertEqual(p.overlays.count, n)
        let at = p.name(of: id)!
        XCTAssertEqual(p.overlays[at.title!].tag?.group, p.overlays[at.name].tag?.group)
        XCTAssertGreaterThan(p.overlays[at.title!].transform.y, p.overlays[at.name].transform.y, "under the name")
    }
    func testATitleBeingWrittenStaysWhileItIsEmpty() throws {
        var (p, id) = try named()
        let n = p.overlays.count
        p.retell(id, name: "Jana", title: "", keep: true)
        XCTAssertEqual(p.overlays.count, n)
        p.retell(id, name: "Jana", title: "herečka")
        XCTAssertEqual(p.overlays[p.name(of: id)!.title!].words, "herečka")
    }
    func testANameLeavesNoEmptyTrack() throws {
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 20)]
        try p.apply(.lowerThird(LowerThird(new: UUID(), name: "Jana", title: "herečka", clip: p.clips[0].id, at: 1, length: 4, side: .left, dress: LowerThird.dress(.plain, for: p.canvas))))
        XCTAssertEqual(Set(p.overlayLanes.values), [2, 3])
    }
    func testReadyLooksKeepSizeAndLine() throws {
        var (p, id) = try named()
        let d = p.nameDress!
        for look in LowerThird.Look.allCases {
            p.dressNames(look, nil)
            XCTAssertEqual(p.nameLook?.look, look)
            XCTAssertEqual(p.nameDress!.name.size, d.name.size, accuracy: 0.0001)
        }
        p.dressNames(.color, .red)
        XCTAssertTrue(p.nameLook!.color!.near(.red))
        p.turnName(id, to: .right)
        XCTAssertEqual(p.overlays[p.name(of: id)!.name].tag?.side, .right)
        XCTAssertGreaterThan(p.overlays[p.name(of: id)!.name].transform.x, 0)
    }
}
