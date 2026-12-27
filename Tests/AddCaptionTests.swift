import XCTest
@testable import Bombocut

/// Add in the captions' tools (iOS 1.6 17): an empty line at the playhead. Where it goes and how long it is, that no
/// other line moves, that an empty line draws nothing and that nothing takes it away by itself.
@MainActor
final class AddCaptionTests: XCTestCase {
    private func line(_ text: String, _ start: Double, _ end: Double) -> CaptionCue {
        var c = CaptionCue(start: start, end: end, text: "", words: [])
        c.setText(text)
        return c
    }

    private func captions(_ cues: [CaptionCue], words most: Int? = nil) -> Captions {
        var s = CaptionStyle()
        s.maxWords = most
        return Captions(language: "cs", words: cues.flatMap(\.words), cues: cues, style: s, templateID: nil)
    }

    /// Lines at 2 to 3 s and 6 to 7 s of a 10 s video.
    private var two: [CaptionCue] { [line("Ahoj všichni", 2, 3), line("tohle je konec", 6, 7)] }

    private func open(_ tracks: [Captions], active: Int = 0) -> EditorModel {
        var p = Project(name: "add a caption")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        p.captionTracks = tracks
        p.activeCaption = active
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        addTeardownBlock { @MainActor in m.tearDown() }
        m.captionsSelected = true
        return m
    }

    private func place(_ c: Captions, _ t: Double, until end: Double = 10, _ from: Double?, _ to: Double? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        let p = c.freePlace(at: t, until: end)
        guard let from, let to else { XCTAssertNil(p, file: file, line: line); return }
        XCTAssertEqual(p?.start ?? -1, from, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(p?.end ?? -1, to, accuracy: 1e-9, file: file, line: line)
    }

    // MARK: Where it goes

    func testTwoSecondsWhereThereIsRoom() {
        place(captions(two), 3.5, 3.5, 5.5)
        place(captions(two), 7.5, 7.5, 9.5)
        place(captions([]), 0, 0, 2)
    }

    func testLessRoomIsFilledExactly() {
        // up to the next line, as close as a line can be dragged to it
        place(captions(two), 5, 5, 5.98)
        place(captions(two), 0.5, 0.5, 1.98)
        // with a word limit lines touch
        place(captions(two, words: 1), 5, 5, 6)
        // and up to the end of the video
        place(captions(two), 9, 9, 10)
    }

    func testInsideALineItGoesRightAfterIt() {
        place(captions(two), 2.4, 3.02, 5.02)
        place(captions(two), 2, 3.02, 5.02)
        place(captions(two, words: 1), 2.4, 3, 5)
        place(captions(two), 6.5, until: 8, 7.02, 8)
        // the line after it is close
        place(captions([line("a", 2, 3), line("b", 3.5, 4)]), 2.5, 3.02, 3.48)
    }

    func testNoRoom() {
        place(captions([line("a", 2, 3), line("b", 3.1, 4)]), 2.5, nil)
        place(captions([line("a", 2, 3), line("b", 3.02, 4)]), 2.5, nil)
        place(captions(two), 5.9, nil)
        place(captions(two), 6.5, until: 7.1, nil)
        place(captions(two), 10, nil)
        // the shortest one fits exactly
        place(captions(two), 5.78, 5.78, 5.98)
    }

    func testTheButton() {
        let m = open([captions(two)])
        for (t, on) in [(0.0, true), (2.5, true), (3.5, true), (5.9, false), (6.5, true), (9.9, false), (10, false)] {
            m.scrub(to: t)
            XCTAssertEqual(m.canAddCaption, on, "\(t)")
        }
        // greyed out: nothing happens, not even an undo step
        m.scrub(to: 5.9)
        m.addCaption()
        XCTAssertEqual(m.project.captions?.cues.count, 2)
        XCTAssertFalse(m.canUndo)
        // no captions: no track to put it in
        m.scrub(to: 1)
        m.setCaptions(nil)
        XCTAssertFalse(m.canAddCaption)
    }

    // MARK: Putting it in

    func testItIsSelectedAndReadyToWrite() throws {
        let m = open([captions(two)])
        m.scrub(to: 3.5)
        m.captionTab = 1
        m.addCaption()
        let cues = try XCTUnwrap(m.project.captions).cues
        XCTAssertEqual(cues.count, 3)
        XCTAssertTrue(cues[1].isBlank)
        XCTAssertEqual(cues.map(\.start), [2, 3.5, 6])
        XCTAssertEqual([cues[0], cues[2]].map(\.text), two.map(\.text), "the others stay")
        XCTAssertEqual([cues[0], cues[2]].map(\.end), [3, 7])
        XCTAssertEqual(m.tappedCue, cues[1].id)
        XCTAssertEqual(m.captionLineForEditing, cues[1].id)
        XCTAssertEqual(m.captionFocus, cues[1].id)
        XCTAssertTrue(m.openCaptions)
        XCTAssertTrue(m.captionsEditable)
        XCTAssertTrue(m.captionsSelected)
        XCTAssertTrue((cues[1].start..<cues[1].end).contains(m.currentTime))
        // again: right after the one just put in, as far as the next line
        m.addCaption()
        let more = try XCTUnwrap(m.project.captions).cues
        XCTAssertEqual(more[2].start, 5.52, accuracy: 1e-9)
        XCTAssertEqual(more[2].end, 5.98, accuracy: 1e-9)
        XCTAssertFalse(m.canAddCaption)
    }

    func testOneUndo() {
        let m = open([captions(two)])
        let before = m.project.captionTracks
        m.scrub(to: 3.5)
        m.addCaption()
        m.undo()
        XCTAssertEqual(m.project.captionTracks, before)
        XCTAssertFalse(m.canUndo)
        XCTAssertNil(m.captionLineForEditing, "the line that is gone is not the one to edit")
        m.redo()
        XCTAssertEqual(m.project.captions?.cues.count, 3)
        // what is written is a step of its own, like in a new text
        let id = m.project.captions!.cues[1].id
        m.liveEditBegan()
        m.editCaptions { $0.cues[1].setText("Nový titulek") }
        m.liveEditEnded()
        m.undo()
        XCTAssertEqual(m.project.captions?.cues.first { $0.id == id }?.text, "")
        m.undo()
        XCTAssertEqual(m.project.captionTracks, before)
    }

    /// iPad: the tools stay beside the open panel, so Add can come while a line is being typed.
    func testAddWhileTyping() {
        let m = open([captions(two)])
        m.scrub(to: 2.5)
        m.liveEditBegan()
        m.editCaptions { $0.cues[0].setText("Nazdar") }
        m.addCaption()
        XCTAssertEqual(m.project.captions?.cues.map(\.text), ["Nazdar", "", "tohle je konec"])
        m.undo()
        XCTAssertEqual(m.project.captions?.cues.map(\.text), ["Nazdar", "tohle je konec"])
        m.undo()
        XCTAssertEqual(m.project.captions?.cues.map(\.text), two.map(\.text))
    }

    func testOnlyTheActiveTrack() {
        let m = open([captions(two), captions([line("Hello", 3, 5)])], active: 1)
        m.scrub(to: 3.5)
        m.addCaption()
        XCTAssertEqual(m.project.captionTracks.map(\.cues.count), [2, 2])
        XCTAssertEqual(m.project.captionTracks[1].cues[1].start, 5.02, accuracy: 1e-9)
    }

    // MARK: What is written gets its times

    func testWordsHaveTimesInsideTheLine() throws {
        var c = captions(two)
        let id = try XCTUnwrap(c.addBlank(at: 3.5, until: 10)).id
        let i = try XCTUnwrap(c.cues.firstIndex { $0.id == id })
        c.cues[i].setText("Tohle jsem napsal sám")
        let cue = c.cues[i]
        XCTAssertEqual(cue.words.map(\.text), ["Tohle", "jsem", "napsal", "sám"])
        XCTAssertEqual(cue.words[0].start, 3.5, accuracy: 1e-9)
        XCTAssertEqual(cue.words[3].end, 5.5, accuracy: 1e-9)
        for (a, b) in zip(cue.words, cue.words.dropFirst()) {
            XCTAssertGreaterThan(a.end, a.start)
            XCTAssertEqual(a.end, b.start, accuracy: 1e-9)
        }
        // one word at a time: it is cut like the others
        c.restyle { $0.maxWords = 1 }
        XCTAssertEqual(c.cues.map(\.text), ["Ahoj", "všichni", "Tohle", "jsem", "napsal", "sám", "tohle", "je", "konec"])
    }

    // MARK: Empty

    func testNothingIsDrawn() {
        var styles = CaptionTemplate.builtIns.map(\.style)
        for anim in CaptionAnim.allCases {
            var s = CaptionStyle()
            s.anim = anim
            s.box = true
            s.wordColors = CaptionStyle.brainrotColors
            s.activeColors = CaptionStyle.brainrotActive
            styles.append(s)
        }
        for most in [nil, 1] {
            for var s in styles {
                s.maxWords = most
                for text in ["", " \n "] {
                    var c = captions(two)
                    c.style = s
                    c.cues.insert(line(text, 3.5, 5.5), at: 1)
                    for t in [3.5, 3.6, 4.5, 5.49] {
                        XCTAssertNil(CaptionRenderer.shared.overlay(c, at: t, canvas: CGSize(width: 180, height: 320)), "\(s.anim)")
                    }
                    XCTAssertNotNil(CaptionRenderer.shared.overlay(c, at: 6.9, canvas: CGSize(width: 180, height: 320)), "\(s.anim)")
                }
            }
        }
    }

    /// Few words at a time: a line beside an empty one fades as if nothing was there.
    func testNoHandoverToAnEmptyLine() {
        let c = captions([line("a", 1, 2), line("", 2, 3), line("b", 3, 4), line("c", 4, 5)], words: 1)
        XCTAssertFalse(c.joins(0).after)
        XCTAssertFalse(c.joins(2).before)
        XCTAssertTrue(c.joins(2).after)
    }

    func testFilesLeaveItOut() {
        var c = captions(two)
        c.addBlank(at: 3.5, until: 10)
        let srt = CaptionExport.srt(c, duration: 10)
        XCTAssertEqual(srt, CaptionExport.srt(captions(two), duration: 10))
        XCTAssertTrue(srt.contains("2\r\n00:00:06,000"))
        XCTAssertEqual(CaptionExport.plainText(c), CaptionExport.plainText(captions(two)))
    }

    func testItStaysInTheProjectFile() throws {
        var p = Project(name: "saved")
        var c = captions(two)
        let id = c.addBlank(at: 3.5, until: 10)?.id
        p.captionTracks = [c]
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.captionTracks, p.captionTracks)
        XCTAssertEqual(back.captionTracks[0].cues[1].id, id)
    }

    /// Lines, length, punctuation, words at once: every one of them cuts the lines again from their words.
    func testANewCutKeepsIt() throws {
        for most in [nil, 1, 3] {
            var c = captions(two)
            let blank = try XCTUnwrap(c.addBlank(at: 3.1, until: 10))
            for change: (inout CaptionStyle) -> Void in [{ $0.maxWords = most }, { $0.lines = 1 }, { $0.maxChars = 8 },
                                                         { $0.punctuation = true }, { $0.naturalBreaks = false }] {
                c.restyle(change)
                XCTAssertEqual(c.cues.filter(\.isBlank).map(\.id), [blank.id])
                XCTAssertEqual(c.cues.filter { !$0.isBlank }.flatMap(\.words).map(\.text), ["Ahoj", "všichni", "tohle", "je", "konec"])
                for (a, b) in zip(c.cues, c.cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 1e-9) }
            }
        }
        // a short pause with an empty line in it: the words around it don't become one line over it
        var c = captions([line("jedna dva", 1, 2), line("tři čtyři", 2.5, 3.5)])
        let blank = try XCTUnwrap(c.addBlank(at: 2.1, until: 10))
        c.restyle { $0.lines = 2; $0.maxChars = 40 }
        XCTAssertEqual(c.cues.map(\.text), ["jedna dva", "", "tři čtyři"])
        XCTAssertEqual(c.cues[1].id, blank.id)
        XCTAssertLessThanOrEqual(c.cues[0].end, c.cues[1].start)
        // switched off, it stays off
        c.cues[1].disabled = true
        c.restyle { $0.maxChars = 30 }
        XCTAssertEqual(c.cues.map { $0.disabled == true }, [false, true, false])
    }

    func testSplitMergeMoveTrimDelete() throws {
        let m = open([captions(two)])
        m.scrub(to: 3.5)
        m.addCaption()
        let id = try XCTUnwrap(m.tappedCue)
        func cue() -> CaptionCue? { m.project.captions?.cues.first { $0.id == id } }
        XCTAssertFalse(m.canSplitCaption)
        m.splitCaption()
        XCTAssertEqual(m.project.captions?.cues.count, 3)
        m.cueTiming(track: 0, id, start: 3.8, end: 5.8, done: true)
        XCTAssertEqual(cue()?.start ?? 0, 3.8, accuracy: 1e-9)
        m.cueTiming(track: 0, id, start: 3.8, end: 4.5, done: true)
        XCTAssertEqual(cue()?.end ?? 0, 4.5, accuracy: 1e-9)
        // a cut in front of it takes it along
        let old = m.project
        var new = old
        new.clips[0].inPoint = 1
        let moved = try XCTUnwrap(old.captions).remapped(from: old, to: new)
        XCTAssertEqual(moved.cues.first { $0.id == id }?.start ?? 0, 2.8, accuracy: 0.001)
        // merged with the line before, the text is that line's
        m.scrub(to: 4)
        m.mergeCaption()
        m.finishMerge(with: m.project.captions!.cues[0].id)
        XCTAssertEqual(m.project.captions?.cues.map(\.text), two.map(\.text))
        XCTAssertEqual(m.project.captions?.cues[0].end ?? 0, 4.5, accuracy: 1e-9)
        m.undo()
        // two empty ones merge into an empty one
        var c = try XCTUnwrap(m.project.captions)
        let second = try XCTUnwrap(c.addBlank(at: 4.6, until: 10))
        XCTAssertTrue(c.mergeCue(id))
        XCTAssertNil(c.cues.first { $0.id == second.id })
        XCTAssertEqual(c.cues[1].text, "")
        m.scrub(to: 4)
        m.tapCaption(cue()!)
        m.deleteTappedCue()
        XCTAssertEqual(m.project.captions?.cues.count, 2)
    }

    func testATranslationKeepsIt() throws {
        for most in [nil, 2] {
            var c = captions(two, words: most)
            let blank = try XCTUnwrap(c.addBlank(at: 3.5, until: 10))
            c.absorbEdits()
            let s = CaptionTranslate.sentences(c.words)
            let t = CaptionTranslate.captions(c, sentences: s, translated: s.map { _ in "Hello this is it" }, timedBy: true, language: "en")
            let kept = t.cues.filter(\.isBlank)
            XCTAssertEqual(kept.count, 1)
            XCTAssertEqual(kept.first?.start ?? 0, blank.start, accuracy: 1e-9)
        }
    }

    /// Generate just that line: what is said there goes into it.
    func testHeardAgain() throws {
        var c = captions(two)
        let id = try XCTUnwrap(c.addBlank(at: 3.5, until: 10)).id
        XCTAssertTrue(c.replaceWords(ofCue: id, with: [CaptionWord(text: "Něco", start: 3.7, end: 4), CaptionWord(text: "navíc", start: 4, end: 4.4)]))
        XCTAssertEqual(c.cues[1].text, "Něco navíc")
        XCTAssertEqual(c.words.count, 7)
    }

    /// Dragged up into the layers it is an empty text, not a crash.
    func testIntoTheLayers() throws {
        let m = open([captions(two)])
        m.scrub(to: 3.5)
        m.addCaption()
        m.cueToText(track: 0, try XCTUnwrap(m.tappedCue), at: 3.5)
        let o = try XCTUnwrap(m.project.overlays.first)
        XCTAssertEqual(o.kind, .text(""))
        _ = OverlayRenderer.shared.baseSize(o, canvas: CGSize(width: 180, height: 320), canvasAspect: 9.0 / 16, at: 4)
    }

    // MARK: The tool

    func testSecondAfterSplitAndWhite() {
        let bar = ToolGroup.sorted(labels: ["Split", "Add", "Merge", "Edit text", "Style"])
        XCTAssertEqual(bar.prefix(2), ["Split", "Add"])
        XCTAssertNil(ToolGroup.of("Add").tint)
        let cs = Bundle(for: EditorModel.self).path(forResource: "cs", ofType: "lproj").flatMap(Bundle.init(path:))
        XCTAssertEqual(cs?.localizedString(forKey: "Add", value: nil, table: nil), "Přidat")
        XCTAssertEqual(cs?.localizedString(forKey: "Add caption", value: nil, table: nil), "Přidat titulek")
    }
}
