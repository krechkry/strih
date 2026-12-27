import XCTest
@testable import Bombocut

/// Remove silence (2026-11-24): pauses found from loudness, cut with what's kept around speech.
@MainActor
final class SilenceTests: XCTestCase {
    /// Loudness steps: -20 dB speech, -60 dB pauses; `pattern` is (seconds, speaking).
    private func levels(_ pattern: [(Double, Bool)]) -> [Float] {
        pattern.flatMap { len, talk in [Float](repeating: talk ? -20 : -60, count: Int(len * Silence.rate)) }
    }

    func testPausesAreFoundAndShortOnesStay() {
        // 0.5 s quiet, 2 s talk, 0.3 s pause (too short), 2 s talk, 1 s pause, 1 s talk
        let lv = levels([(0.5, false), (2, true), (0.3, false), (2, true), (1, false), (1, true)])
        let q = Silence.quiet(lv, threshold: -40, minSilence: 0.5)
        XCTAssertEqual(q.count, 2)
        XCTAssertEqual(q[0].lowerBound, 0, accuracy: 0.011)
        XCTAssertEqual(q[1].lowerBound, 4.8, accuracy: 0.011)
        XCTAssertEqual(q[1].upperBound, 5.8, accuracy: 0.011)
    }

    func testABlipDoesNotBreakAPause() {
        var lv = levels([(1, true), (1, false), (1, true)])
        lv[150] = -10               // a click in the middle of the pause
        let q = Silence.quiet(lv, threshold: -40, minSilence: 0.5)
        XCTAssertEqual(q.count, 1)
        XCTAssertEqual(q[0].upperBound - q[0].lowerBound, 1, accuracy: 0.011)
    }

    func testCutsKeepAroundSpeech() {
        var s = Silence.Settings()
        s.before = 0.1
        s.after = 0.2
        let cuts = Silence.cuts([0...0.5, 3...4, 6...7], length: 7, settings: s)
        XCTAssertEqual(cuts.count, 3)
        // the start goes whole, up to what's kept before the first word
        XCTAssertEqual(cuts[0].lowerBound, 0)
        XCTAssertEqual(cuts[0].upperBound, 0.4, accuracy: 1e-9)
        XCTAssertEqual(cuts[1].lowerBound, 3.2, accuracy: 1e-9)
        XCTAssertEqual(cuts[1].upperBound, 3.9, accuracy: 1e-9)
        // the end goes whole after what's kept after the last word
        XCTAssertEqual(cuts[2].upperBound, 7)
    }

    // MARK: Auto and Manual (iOS 1.6 13)

    /// The saved settings as they were before a test, put back after it.
    private func withSaved(_ own: Silence.Settings?, _ test: () throws -> Void) rethrows {
        let d = UserDefaults.standard, keys = [Silence.Settings.key, Silence.Settings.manualKey]
        let was = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, was) { d.set(v, forKey: k) } }
        for k in keys { d.removeObject(forKey: k) }
        if let own { Silence.Settings.saved = own }
        try test()
    }

    private var mine: Silence.Settings {
        var s = Silence.Settings()
        s.threshold = -30
        s.minSilence = 0.3
        return s
    }

    func testAutoIsAlwaysPlainAndKeepsYourOwn() throws {
        withSaved(mine) {
            let auto = Silence.Settings.used(manual: false, own: mine), manual = Silence.Settings.used(manual: true, own: mine)
            XCTAssertEqual(auto, Silence.Settings())
            XCTAssertEqual(manual, mine)
            var p = Project(name: "Talk")
            p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
            let m = EditorModel(project: p, store: ProjectStore())
            defer { m.tearDown() }
            // the 0.4 s pause goes only with Manual's shorter limit
            let c = m.project.clips[0]
            m.silenceLevels[EditorModel.silenceKey(c)] = levels([(1, true), (0.4, false), (1.6, true), (1, false), (1, true)])
            XCTAssertEqual(m.silenceCuts(c, auto)?.count, 1)
            XCTAssertEqual(m.silenceCuts(c, manual)?.count, 2)
            // cut on Auto: Manual still has its own settings
            m.removeSilence([c], auto)
            XCTAssertEqual(m.project.clips.count, 2)
            XCTAssertEqual(Silence.Settings.saved, mine)
            m.undo()
            m.removeSilence([m.project.clips[0]], manual)
            XCTAssertEqual(m.project.clips.count, 3)
        }
    }

    func testWhoHadSettingsStartsOnManual() {
        withSaved(nil) { XCTAssertFalse(Silence.Settings.manual, "a new user") }
        withSaved(Silence.Settings()) { XCTAssertFalse(Silence.Settings.manual, "cut before, changed nothing") }
        withSaved(mine) {
            XCTAssertTrue(Silence.Settings.manual, "settings of their own from before")
            XCTAssertEqual(Silence.Settings.saved, mine)
            // from then on it is what was picked, whatever the wheels say
            Silence.Settings.saved = Silence.Settings()
            XCTAssertTrue(Silence.Settings.manual)
            Silence.Settings.manual = false
            Silence.Settings.saved = mine
            XCTAssertFalse(Silence.Settings.manual)
        }
    }

    func testAutoThresholdSitsBetweenNoiseAndVoice() {
        let t = Silence.autoThreshold(levels([(3, true), (3, false)]))
        XCTAssertLessThan(t, -20)
        XCTAssertGreaterThan(t, -60)
    }

    func testPiecesCutTheClip() throws {
        var c = Clip(mediaFile: "talk.mov", sourceDuration: 20)
        c.inPoint = 2
        c.outPoint = 12
        c.fadeIn = 0.5
        c.fadeOut = 0.4
        let pieces = try XCTUnwrap(Silence.pieces(c, cutting: [0...1, 4...5], fade: 0.03))
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[0].id, c.id)
        XCTAssertEqual(pieces[0].inPoint, 3, accuracy: 1e-9)
        XCTAssertEqual(pieces[0].outPoint, 6, accuracy: 1e-9)
        XCTAssertEqual(pieces[1].inPoint, 7, accuracy: 1e-9)
        XCTAssertEqual(pieces[1].outPoint, 12, accuracy: 1e-9)
        // cut in at both sides of a cut, the clip's own fade out at its end
        XCTAssertEqual(pieces[0].fadeOut, 0.03, accuracy: 1e-9)
        XCTAssertEqual(pieces[1].fadeIn, 0.03, accuracy: 1e-9)
        XCTAssertEqual(pieces[1].fadeOut, 0.4, accuracy: 1e-9)
        XCTAssertNotEqual(pieces[1].id, c.id)
    }

    func testNothingToCutChangesNothing() {
        let c = Clip(mediaFile: "talk.mov", sourceDuration: 5)
        XCTAssertNil(Silence.pieces(c, cutting: [], fade: 0.03))
    }

    /// A word written down a little early begins in the pause before it. It is said after the cut, so its caption stays.
    func testCaptionOfAWordThatBeginsInThePauseStays() throws {
        var was = Project(name: "Pauses")
        let c = Clip(mediaFile: "talk.mov", sourceDuration: 10)
        was.clips = [c]
        let words = [("one", 0.5), ("two", 1.0), ("three", 5.8), ("four", 6.5)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.1 + 0.45) }
        was.captionTracks = [Captions(language: "en", words: words, cues: [CaptionCue(start: 0.5, end: 1.45, text: "one two", words: Array(words[0...1])),
                                                                           CaptionCue(start: 5.8, end: 6.95, text: "three four", words: Array(words[2...3]))], style: CaptionStyle())]
        // the sound begins at 6.0, the word is written from 5.8
        let pause = 2.0...6.0, pieces = try XCTUnwrap(Silence.pieces(c, cutting: [pause], fade: 0.03))
        XCTAssertEqual(was.timeline([pause], of: c), [pause])
        func cut(_ first: (inout Project) -> Void) -> Captions {
            var p = was
            first(&p)
            p.clips = pieces
            p.follow(from: was)
            return p.captionTracks[0]
        }
        XCTAssertEqual(cut { _ in }.words.map(\.text), ["one", "two", "four"], "what happened before")
        let now = cut { $0.captionTracks[0].startAfter([pause]) }
        XCTAssertEqual(now.words.map(\.text), ["one", "two", "three", "four"])
        XCTAssertEqual(now.cues.map(\.text), ["one two", "three four"])
        XCTAssertEqual(now.words[2].start, 2, accuracy: 0.02)
    }
}
