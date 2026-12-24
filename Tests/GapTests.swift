import XCTest
@testable import Bombocut

/// The timeline begins and ends with a text, picture, video or GIF (iOS 1.6 05): the empty places on the main track, who
/// holds them, and that a project without them is as it was.
@MainActor
final class GapTests: XCTestCase {
    /// Two clips of 5 s, a text from 1 to 3 s.
    private func project() -> Project {
        var p = Project(name: "ends")
        p.clips = ["a.mov", "b.mov"].map { Clip(mediaFile: $0, sourceDuration: 5) }
        p.overlays = [text(1, 2)]
        return p
    }

    private func text(_ start: Double, _ length: Double) -> Overlay { Overlay(kind: .text("Title"), start: start, duration: length) }

    #if os(iOS)
    private func editor(_ p: Project) -> EditorModel {
        let m = EditorModel(project: p, store: ProjectStore())
        addTeardownBlock { @MainActor in m.tearDown() }
        return m
    }

    /// Drags a layer to `start` and lets go.
    private func drag(_ m: EditorModel, _ id: UUID, to start: Double, _ length: Double? = nil) {
        let o = m.project.overlays.first { $0.id == id }!
        m.overlayTiming(id, start: start, duration: length ?? o.duration, done: false)
        let now = m.project.overlays.first { $0.id == id }!
        m.overlayTiming(id, start: now.start, duration: now.duration, done: true)
    }
    #endif

    private func track(_ p: Project) -> String {
        p.clips.map { ($0.isGap ? "gap" : String($0.mediaFile.prefix(1))) + String(format: "%.1f", $0.duration) }.joined(separator: " ")
    }

    // MARK: Projects as they were

    #if os(iOS)
    /// A layer and music hanging out past the last clip: as long as before, saved the same, also after other edits.
    func testAProjectWithoutGapsStaysAsItWas() throws {
        var p = project()
        p.overlays.append(text(8, 6))
        p.audio = [AudioItem(file: "song.m4a", name: "song", sourceDuration: 60, start: 0, duration: 60)]
        XCTAssertEqual(p.duration, 10, accuracy: 1e-9)
        let m = editor(p)
        m.mutateLook { $0.overlays[0].opacity = 0.5 }
        m.mutate { $0.clips[0].volume = 0.4 }
        XCTAssertEqual(track(m.project), "a5.0 b5.0")
        // the last clip trimmed shorter under the text
        m.trimBegan(p.clips[1].id, leading: false)
        m.trimChanged(p.clips[1].id, leading: false, delta: -2)
        m.trimEnded(p.clips[1].id, leading: false)
        XCTAssertEqual(track(m.project), "a5.0 b3.0")
        XCTAssertEqual(m.duration, 8, accuracy: 1e-6)
        // cut, copied, deleted
        m.scrub(to: 2)
        m.splitAll()
        m.selectedClipID = m.project.clips[0].id
        m.deleteSelected()
        XCTAssertFalse(m.project.hasGaps)
        // a copy of the text that hangs over, and one more text inside
        m.selectOverlay(m.project.overlays.last!.id)
        m.duplicateOverlay()
        m.scrub(to: 1)
        m.addText("in")
        XCTAssertFalse(m.project.hasGaps)
        // a sound longer than the picture
        m.audioTiming(p.audio[0].id, start: 3, duration: 60, done: true)
        XCTAssertFalse(m.project.hasGaps)
        let json = try XCTUnwrap(String(data: ProjectCoder.encode(m.project), encoding: .utf8))
        XCTAssertFalse(json.contains("\"gap\""))
    }

    func testAnAdjustmentLayerMakesNoRoom() {
        var p = project()
        p.overlays = [Overlay(kind: .adjustment, start: 7, duration: 3)]
        let m = editor(p)
        drag(m, p.overlays[0].id, to: 9)
        XCTAssertFalse(m.project.hasGaps)
        XCTAssertEqual(m.duration, 10, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(m.project.overlays[0].end, 10 + 1e-6)
        drag(m, p.overlays[0].id, to: -3)
        XCTAssertFalse(m.project.hasGaps)
    }
    #endif

    // MARK: The start

    #if os(iOS)
    func testATextInFrontOfTheFirstClip() {
        var p = project()
        p.overlays.append(text(6, 1))
        p.audio = [AudioItem(file: "song.m4a", name: "song", sourceDuration: 60, start: 1, duration: 6)]
        var caps = Captions(language: "en", words: [CaptionWord(text: "hi", start: 1, end: 1.5)], cues: [], style: CaptionTemplate.builtIns[0].style,
                            templateID: CaptionTemplate.builtIns[0].id)
        caps.recut()
        p.captionTracks = [caps]
        let m = editor(p)
        m.scrub(to: 4)
        let id = p.overlays[0].id
        drag(m, id, to: -2)
        XCTAssertEqual(track(m.project), "gap2.0 a5.0 b5.0")
        XCTAssertEqual(m.duration, 12, accuracy: 1e-6)
        XCTAssertEqual(m.project.overlays.first { $0.id == id }?.start ?? -1, 0, accuracy: 1e-6)
        XCTAssertEqual(m.project.overlays.first { $0.id != id }?.start ?? -1, 8, accuracy: 1e-6)
        XCTAssertEqual(m.project.audio[0].start, 3, accuracy: 1e-6)
        XCTAssertEqual(m.project.captionTracks[0].words[0].start, 3, accuracy: 1e-6)
        XCTAssertEqual(m.currentTime, 6, accuracy: 0.02, "the playhead stays on the same moment")
        // further out, then back over the clip: the video begins where the text does
        drag(m, id, to: -1)
        XCTAssertEqual(track(m.project), "gap3.0 a5.0 b5.0")
        drag(m, id, to: 1)
        XCTAssertEqual(track(m.project), "gap2.0 a5.0 b5.0")
        drag(m, id, to: 5)
        XCTAssertEqual(track(m.project), "a5.0 b5.0")
        XCTAssertEqual(m.project.overlays.first { $0.id == id }?.start ?? -1, 3, accuracy: 1e-6)
        XCTAssertEqual(m.project.audio[0].start, 1, accuracy: 1e-6)
        for _ in 0..<4 { m.undo() }
        XCTAssertEqual(m.project.clips, p.clips)
        XCTAssertEqual(m.project.overlays.map(\.start).sorted(), [1, 6])
        m.redo()
        XCTAssertEqual(track(m.project), "gap2.0 a5.0 b5.0")
    }

    func testTheHeadOfALayerPulledOutAndItsDelete() {
        let p = project(), m = editor(p)
        let id = p.overlays[0].id
        drag(m, id, to: -1.5, 4.5)   // its end stays at 3
        XCTAssertEqual(track(m.project), "gap1.5 a5.0 b5.0")
        XCTAssertEqual(m.project.overlays[0].start, 0, accuracy: 1e-6)
        XCTAssertEqual(m.project.overlays[0].duration, 4.5, accuracy: 0.05)
        m.selectOverlay(id)
        m.deleteOverlay()
        XCTAssertEqual(track(m.project), "a5.0 b5.0", "nothing shows there any more")
    }
    #endif

    // MARK: The end

    #if os(iOS)
    func testATextPastTheLastClip() {
        let p = project(), m = editor(p)
        let id = p.overlays[0].id
        drag(m, id, to: 9)
        XCTAssertEqual(track(m.project), "a5.0 b5.0 gap1.0")
        drag(m, id, to: 12)
        XCTAssertEqual(m.duration, 14, accuracy: 1e-6)
        // the clips are cut as always, the end goes along
        m.selectedClipID = p.clips[0].id
        m.deleteSelected()
        XCTAssertEqual(track(m.project), "b5.0 gap4.0")
        XCTAssertEqual(m.project.overlays[0].start, 7, accuracy: 1e-6)
        drag(m, id, to: 2)
        XCTAssertEqual(track(m.project), "b5.0")
    }

    func testANewTextOnTheVeryEnd() {
        let m = editor(project())
        m.scrub(to: 9)
        m.addText("inside")
        XCTAssertEqual(track(m.project), "a5.0 b5.0", "a second before the end: as long as there is room")
        m.scrub(to: m.lastFrameTime)
        m.addText("after")
        XCTAssertEqual(m.project.overlays.last { $0.isText && $0.start > 9.5 }?.start ?? 0, 10, accuracy: 1e-6)
        XCTAssertEqual(m.duration, 10 + Defaults.layerLength, accuracy: 1e-6)
    }
    #endif

    // MARK: Nothing but layers

    #if os(iOS)
    func testAnEmptyProjectBegunWithAText() {
        let m = editor(Project(name: "empty"))
        m.addText("first")
        XCTAssertEqual(m.duration, Defaults.layerLength, accuracy: 1e-6)
        let id = m.project.overlays[0].id
        drag(m, id, to: 5)
        XCTAssertEqual(m.project.overlays[0].start, 0, accuracy: 1e-6)
        XCTAssertEqual(m.duration, Defaults.layerLength, accuracy: 1e-6)
        m.selectedClipID = m.project.clips[0].id
        XCTAssertFalse(m.canCloseGap)
        // the first clip comes after the title, wherever the playhead is
        m.scrub(to: 0)
        m.addClips([Clip(mediaFile: "a.mov", sourceDuration: 5)])
        XCTAssertEqual(m.project.clips.map(\.isGap), [true, false])
        XCTAssertEqual(m.duration, Defaults.layerLength + 5, accuracy: 1e-6)
        m.undo()
        m.selectOverlay(id)
        m.deleteOverlay()
        XCTAssertTrue(m.project.clips.isEmpty)
        XCTAssertEqual(m.duration, 0)
    }
    #endif

    // MARK: Closing

    #if os(iOS)
    func testClosingTheEmptyPlaces() {
        var p = project()
        p.overlays.append(text(6, 1))
        let m = editor(p)
        let first = p.overlays[0].id, last = p.overlays[1].id
        drag(m, first, to: -2)
        drag(m, last, to: 13)
        XCTAssertEqual(track(m.project), "gap2.0 a5.0 b5.0 gap2.0")
        m.tapClip(m.project.clips[0].id)
        XCTAssertNil(m.selectedIndex, "no clip tools on nothing")
        XCTAssertTrue(m.canCloseGap)
        m.deleteSelected()
        XCTAssertEqual(track(m.project), "a5.0 b5.0 gap2.0")
        XCTAssertEqual(m.project.overlays.first { $0.id == first }?.start ?? -1, 0, accuracy: 1e-6)
        m.tapClip(m.project.clips[2].id)
        m.closeSelectedGap()
        XCTAssertEqual(track(m.project), "a5.0 b5.0")
        XCTAssertEqual(m.project.overlays.first { $0.id == last }?.end ?? -1, 10, accuracy: 1e-6, "it ends with the video now")
    }

    /// A clip put in front of a title: the title stays with its empty place, now between two clips.
    func testATitleBetweenClips() {
        let p = project(), m = editor(p)
        let id = p.overlays[0].id
        drag(m, id, to: -2)
        m.moveClip(from: 2, to: 0)
        XCTAssertEqual(track(m.project), "b5.0 gap2.0 a5.0")
        XCTAssertEqual(m.project.overlays[0].start, 5, accuracy: 0.01)
        XCTAssertTrue(m.project.cutButtons(pxPerSec: 60).isEmpty, "no transitions into nothing")
        m.selectOverlay(id)
        m.deleteOverlay()
        XCTAssertEqual(track(m.project), "b5.0 a5.0")
    }

    func testNoToolsOnAnEmptyPlace() {
        let p = project(), m = editor(p)
        drag(m, p.overlays[0].id, to: -2)
        let q = m.project
        XCTAssertEqual(q.cutButtons(pxPerSec: 60).map(\.cut), [1])
        XCTAssertEqual(q.edgeButtons(pxPerSec: 60).map(\.start), [false])
        XCTAssertFalse(m.canRoll(q.clips[1].id, leading: true))
        XCTAssertTrue(m.canRoll(q.clips[1].id, leading: false))
        XCTAssertEqual(q.stackableCount, 3)
        XCTAssertEqual(m.silenceTargets(all: true).count, 2)
        m.scrub(to: 1)
        m.selectedClipID = nil
        m.split()
        XCTAssertEqual(m.project.clips.count, 3)
        // a title in the empty place and a clip make a Stack
        let s = q.stackOf([q.overlays[0].id, q.clips[2].id])
        XCTAssertEqual(s?.stack.clipIDs.count, 3)
    }
    #endif

    // MARK: The Mac

    #if os(iOS)
    /// A project from the Mac: gaps at the start, between clips and at the end, one held by music only.
    func testAProjectFromTheMacComesAndGoesUntouched() throws {
        let gap = #"{"id":"7C4E3E0C-0000-4000-8000-00000000000%","mediaFile":"gap","sourceDuration":36000,"inPoint":0,"outPoint":2,"disabled":true,"still":true,"volume":0}"#
        func g(_ n: Int) -> String { gap.replacingOccurrences(of: "%", with: String(n)) }
        let json = #"{"id":"7C4E3E0C-0000-4000-8000-0000000000AA","name":"Mac","clips":[\#(g(1)),{"id":"7C4E3E0C-0000-4000-8000-00000000000A","mediaFile":"a.mov","sourceDuration":5},\#(g(2)),{"id":"7C4E3E0C-0000-4000-8000-00000000000B","mediaFile":"b.mov","sourceDuration":5},\#(g(3))],"layerRows":true,"overlays":[],"audio":[{"id":"7C4E3E0C-0000-4000-8000-00000000000C","inPoint":0,"speed":1,"volume":1,"file":"s.m4a","name":"s","sourceDuration":60,"start":0,"duration":16}]}"#
        let p = try ProjectCoder.decode(Project.self, from: Data(json.utf8))
        XCTAssertEqual(track(p), "gap2.0 a5.0 gap2.0 b5.0 gap2.0")
        XCTAssertEqual(p.duration, 16, accuracy: 1e-9)
        XCTAssertEqual(p.mediaFiles, ["a.mov", "b.mov", "s.m4a"], "an empty place is no missing file")
        XCTAssertEqual(p.footage.count, 2)
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertTrue(back.clips == p.clips)
        // edits that have nothing to do with the empty places leave them alone
        let m = editor(p)
        m.mutate { $0.clips[1].volume = 0.5 }
        m.scrub(to: 3)
        m.addText("over the clip")
        m.selectOverlay(m.project.overlays[0].id)
        m.deleteOverlay()
        XCTAssertEqual(track(m.project), "gap2.0 a5.0 gap2.0 b5.0 gap2.0")
        XCTAssertEqual(m.project.clips.filter(\.isGap), p.clips.filter(\.isGap))
    }
    #endif

    /// What the phone makes is what the Mac makes (Mac/App/Cuts.swift `Clip.gap`).
    func testAGapIsTheSameAsOnTheMac() throws {
        let g = Clip.gap(2)
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: ProjectCoder.encode(g)) as? [String: Any])
        XCTAssertEqual(o["mediaFile"] as? String, "gap")
        XCTAssertEqual(o["sourceDuration"] as? Double, 36_000)
        XCTAssertEqual(o["inPoint"] as? Double, 0)
        XCTAssertEqual(o["outPoint"] as? Double, 2)
        XCTAssertEqual(o["disabled"] as? Bool, true)
        XCTAssertEqual(o["still"] as? Bool, true)
        XCTAssertEqual(o["volume"] as? Double, 0)
    }

    // MARK: The finger

    /// Slid quickly to the start or the end a layer stops there; the video gets longer only when it is pushed on.
    func testTheEndsHoldALayerFirst() {
        func past(_ s: Double, _ l: Double = 2) -> Double { TimelineSnap.past(start: s, length: l, end: 10, hold: 0.7) }
        XCTAssertEqual(past(3), 3)
        XCTAssertEqual(past(-0.6), 0)
        XCTAssertEqual(past(-2.7), -2, accuracy: 1e-9)
        XCTAssertEqual(past(8.5), 8)
        XCTAssertEqual(past(10.7), 10, accuracy: 1e-9)
        XCTAssertEqual(past(0, 14), 0, "longer than the video: it doesn't jump out in front")
        XCTAssertEqual(TimelineSnap.past(10.5, end: 10, hold: 0.7), 10)
        XCTAssertEqual(TimelineSnap.past(12.7, end: 10, hold: 0.7), 12, accuracy: 1e-9)
    }
}
