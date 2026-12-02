import XCTest
@testable import Bombocut

/// The timeline rows' switches (Mac track headers): saved in the project, what they do to the sound mix and the
/// picture, and that they stay on their rows when rows are added, removed or repacked.
@MainActor
final class TrackStateTests: XCTestCase {
    private func text(_ s: String, row: Int, start: Double = 0, duration: Double = 2) -> Overlay {
        var o = Overlay(kind: .text(s), start: start, duration: duration)
        o.track = row
        return o
    }

    private func sound(_ name: String, start: Double, duration: Double, volume: Double = 1) -> AudioItem {
        var a = AudioItem(file: "\(name).m4a", name: name, sourceDuration: 60, start: start, duration: duration)
        a.volume = volume
        return a
    }

    private func project() -> Project {
        var p = Project(name: "Rows")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        return p
    }

    // MARK: Saving

    func testNothingSwitchedIsNotSaved() throws {
        var p = project()
        p.setTrackState("a1") { $0.muted = true }
        p.setTrackState("a1") { $0.muted = nil }
        XCTAssertNil(p.trackStates)
        p.setTrackState("a2") { $0.volume = 1 }
        XCTAssertNil(p.trackStates, "a row volume of 100 % is nothing switched")
        let json = String(data: try JSONEncoder().encode(p), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("trackStates"))
    }

    func testSwitchesRoundTrip() throws {
        var p = project()
        p.setTrackState("v1") { $0.locked = true }
        p.setTrackState("v2") { $0.hidden = true }
        p.setTrackState("a1") { $0.muted = true; $0.volume = 0.4 }
        p.setTrackState("a2") { $0.solo = true }
        p.setTrackState("c1") { $0.hidden = true }
        let back = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertEqual(back.trackStates, p.trackStates)
        XCTAssertTrue(back.trackState("v1").isLocked)
        XCTAssertTrue(back.trackState("v2").isHidden)
        XCTAssertEqual(back.trackState("a1").gain, 0.4, accuracy: 1e-9)
        XCTAssertTrue(back.trackState("a2").isSolo)
    }

    func testOldProjectsHaveNoSwitches() throws {
        let p = project()
        var dict = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(p)) as! [String: Any]
        dict.removeValue(forKey: "trackStates")
        let back = try JSONDecoder().decode(Project.self, from: try JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(back.trackStates)
        XCTAssertEqual(back.trackState("a1"), TrackState())
    }

    // MARK: Rows

    func testLayerRowsCountFromTheClipsUp() {
        var p = project()
        p.overlays = [text("top", row: 0), text("middle", row: 1), text("bottom", row: 2)]
        let rows = p.rowOfItems()
        XCTAssertEqual(rows[p.overlays[2].id], "v2", "the row right above the clips is V2")
        XCTAssertEqual(rows[p.overlays[1].id], "v3")
        XCTAssertEqual(rows[p.overlays[0].id], "v4")
    }

    func testSoundRowsPackLikeTheTimeline() {
        var p = project()
        p.audio = [sound("song", start: 0, duration: 10), sound("whoosh", start: 2, duration: 1), sound("bell", start: 12, duration: 1)]
        let rows = p.rowOfItems()
        XCTAssertEqual(rows[p.audio[0].id], "a1")
        XCTAssertEqual(rows[p.audio[1].id], "a2", "overlaps the song: a row below")
        XCTAssertEqual(rows[p.audio[2].id], "a1", "fits after the song")
    }

    // MARK: Picture

    func testHiddenLayerRowAndCaptions() {
        var p = project()
        p.overlays = [text("top", row: 0), text("bottom", row: 1)]
        p.captionTracks = [Captions(language: "cs", words: [], cues: [], style: CaptionStyle(), templateID: nil),
                           Captions(language: "en", words: [], cues: [], style: CaptionStyle(), templateID: nil)]
        XCTAssertTrue(p.hiddenLayerIDs.isEmpty)
        p.setTrackState("v3") { $0.hidden = true }
        XCTAssertEqual(p.hiddenLayerIDs, [p.overlays[0].id])
        p.setTrackState("c2") { $0.hidden = true }
        XCTAssertEqual(p.shownCaptionTracks.map(\.isOff), [false, true])
        XCTAssertEqual(p.captionTracks.map(\.isOff), [false, false], "the project itself keeps its tracks on")
        XCTAssertFalse(p.mainHidden)
        p.setTrackState(TrackKey.main) { $0.hidden = true }
        XCTAssertTrue(p.mainHidden)
    }

    // MARK: Sound

    func testMuteSoloAndRowVolume() {
        var p = project()
        p.clips[0].volume = 0.8
        var layer = Overlay(kind: .video(file: "b.mov", sourceDuration: 5, inPoint: 0), start: 0, duration: 3)
        layer.volume = 0.7
        p.overlays = [layer]
        p.audio = [sound("song", start: 0, duration: 10, volume: 0.5), sound("whoosh", start: 2, duration: 1)]

        XCTAssertEqual(p.withTrackSound(), p, "nothing switched: the mix is the project's own")

        p.setTrackState("a1") { $0.volume = 0.5 }
        var m = p.withTrackSound()
        XCTAssertEqual(m.audio[0].volume, 0.25, accuracy: 1e-9, "the row volume on top of the sound's own")
        XCTAssertEqual(m.audio[1].volume, 1, accuracy: 1e-9)
        XCTAssertEqual(m.clips[0].volume, 0.8, accuracy: 1e-9)

        p.setTrackState("a2") { $0.muted = true }
        m = p.withTrackSound()
        XCTAssertEqual(m.audio[1].volume, 0, "muted")
        XCTAssertEqual(m.audio[0].volume, 0.25, accuracy: 1e-9)

        p.setTrackState("a2") { $0.muted = nil }
        p.setTrackState("a2") { $0.solo = true }
        m = p.withTrackSound()
        XCTAssertEqual(m.audio[1].volume, 1, accuracy: 1e-9, "solo: heard")
        XCTAssertEqual(m.audio[0].volume, 0, "another row is solo")
        XCTAssertEqual(m.clips[0].volume, 0, "solo: no clip sound")
        XCTAssertEqual(m.overlays[0].volume, 0, "solo: no sound of layer videos")
        XCTAssertEqual(p.otherSoundGain, 0)

        p.setTrackState("a1") { $0.solo = true }
        m = p.withTrackSound()
        XCTAssertEqual(m.audio[0].volume, 0.25, accuracy: 1e-9, "two rows solo: both heard")

        p.setTrackState("a1") { $0.muted = true }
        XCTAssertEqual(p.audioRowGain(0), 0, "muted wins over solo")
    }

    // MARK: Keeping the switches on their rows

    func testLayerRowGoneSwitchesMoveDown() {
        var before = project()
        before.overlays = [text("top", row: 0), text("middle", row: 1), text("bottom", row: 2)]
        before.setTrackState("v4") { $0.hidden = true }   // top
        before.setTrackState("v2") { $0.locked = true }   // bottom
        var after = before
        after.overlays.removeAll { $0.id == before.overlays[2].id }
        after.normalizeOverlays()
        after.carryTrackStates(from: before)
        XCTAssertTrue(after.trackState("v3").isHidden, "the top row is V3 now and stays hidden")
        XCTAssertNil(after.trackStates?["v4"])
        XCTAssertFalse(after.trackState("v2").isLocked, "the locked row went with its block")
    }

    func testNewRowOnTopKeepsNumbers() {
        var before = project()
        before.overlays = [text("a", row: 0), text("b", row: 1)]
        before.setTrackState("v2") { $0.hidden = true }
        var after = before
        var n = Overlay(kind: .text("new"), start: 0, duration: 2)
        after.placeNewOverlay(&n)
        after.overlays.append(n)
        after.normalizeOverlays()
        after.carryTrackStates(from: before)
        XCTAssertTrue(after.trackState("v2").isHidden)
        XCTAssertEqual(after.rowOfItems()[n.id], "v4")
        XCTAssertFalse(after.trackState("v4").isHidden)
    }

    func testSoundRowRepackedSwitchesFollow() {
        var before = project()
        before.audio = [sound("song", start: 0, duration: 10), sound("whoosh", start: 2, duration: 1),
                        sound("bell", start: 3, duration: 1)]
        // song a1; whoosh and bell overlap the song, so both go into a2 (one after the other)
        before.setTrackState("a2") { $0.muted = true }
        var after = before
        after.audio.removeFirst()   // the song goes: whoosh and bell move up into a1
        after.carryTrackStates(from: before)
        XCTAssertTrue(after.trackState("a1").isMuted, "the muted sounds are still muted")
        XCTAssertNil(after.trackStates?["a2"])
    }

    func testSwitchOnlyEditKeepsIt() {
        var before = project()
        before.audio = [sound("song", start: 0, duration: 10)]
        var after = before
        after.setTrackState("a1") { $0.muted = true }
        after.carryTrackStates(from: before)
        XCTAssertTrue(after.trackState("a1").isMuted, "rows didn't change: the new switch stays")
    }

    func testCaptionTrackRemovedShiftsSwitches() {
        var p = project()
        p.captionTracks = [Captions(language: "cs", words: [], cues: [], style: CaptionStyle(), templateID: nil),
                           Captions(language: "en", words: [], cues: [], style: CaptionStyle(), templateID: nil),
                           Captions(language: "de", words: [], cues: [], style: CaptionStyle(), templateID: nil)]
        p.setTrackState("c1") { $0.locked = true }
        p.setTrackState("c3") { $0.hidden = true }
        p.activeCaption = 1
        p.captions = nil
        XCTAssertEqual(p.captionTracks.map(\.language), ["cs", "de"])
        XCTAssertTrue(p.trackState("c1").isLocked)
        XCTAssertTrue(p.trackState("c2").isHidden, "German moved up and stays hidden")
        XCTAssertNil(p.trackStates?["c3"])
    }

    // MARK: In the editor

    func testEditorCarriesSwitchesAndUndoPutsThemBack() {
        var p = project()
        p.overlays = [text("top", row: 0), text("bottom", row: 1)]
        p.setTrackState("v3") { $0.hidden = true }
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        let bottom = p.overlays[1].id
        model.mutate { $0.overlays.removeAll { $0.id == bottom } }
        XCTAssertTrue(model.project.trackState("v2").isHidden, "the hidden top row is V2 now")
        model.undo()
        XCTAssertTrue(model.project.trackState("v3").isHidden)
        XCTAssertFalse(model.project.trackState("v2").isHidden)
        model.redo()
        XCTAssertTrue(model.project.trackState("v2").isHidden)
    }

    func testLockingLetsGoOfTheSelection() {
        var p = project()
        p.overlays = [text("only", row: 0)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = p.overlays[0].id
        model.toggleTrack("v2", \.locked)
        XCTAssertTrue(model.trackLocked("v2"))
        XCTAssertNil(model.selectedOverlayID)
        model.toggleTrack("v2", \.locked)
        XCTAssertFalse(model.trackLocked("v2"))
    }

    // MARK: Block 33: colors, names, row volume past 0 dB

    func testColorsAndNamesRoundTrip() throws {
        var p = project()
        p.overlays = [text("hello", row: 0)]
        p.audio = [sound("song", start: 0, duration: 4)]
        p.captionTracks = [Captions(language: "cs", words: [], cues: [CaptionCue(start: 0, end: 1, text: "hi", words: [])],
                                    style: CaptionStyle(), templateID: nil)]
        p.setTrackState("v1") { $0.color = TrackColor.teal.rawValue; $0.name = "Interview" }
        p.setTrackState("a1") { $0.color = TrackColor.navy.rawValue }
        p.setItemColor(.orange, ids: [p.clips[0].id, p.overlays[0].id, p.audio[0].id, p.captionTracks[0].cues[0].id])
        let back = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertEqual(back.trackColor("v1"), .teal)
        XCTAssertEqual(back.trackName("v1"), "Interview")
        XCTAssertEqual(back.trackColor("a1"), .navy)
        XCTAssertEqual(back.clips[0].color, "orange")
        XCTAssertEqual(back.overlays[0].color, "orange")
        XCTAssertEqual(back.audio[0].color, "orange")
        XCTAssertEqual(back.captionTracks[0].cues[0].color, "orange")
        XCTAssertEqual(back, p)
    }

    func testOldProjectsHaveNoColors() throws {
        var p = project()
        p.overlays = [text("hello", row: 0)]
        p.audio = [sound("song", start: 0, duration: 4)]
        let json = String(data: try JSONEncoder().encode(p), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("\"color\""), "no color: nothing new in the file")
        XCTAssertFalse(json.contains("trackStates"))
        let back = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertNil(back.clips[0].color)
        XCTAssertNil(back.color(ofClip: back.clips[0]))
        XCTAssertEqual(back.trackName("v1"), "V1")
        XCTAssertEqual(back.trackName("a1", fallback: "A3"), "A3")
    }

    func testStrangeColorsDontBreakTheProject() throws {
        let p = project()
        var dict = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(p)) as! [String: Any]
        var clips = dict["clips"] as! [[String: Any]]
        clips[0]["color"] = 7                     // not a name at all
        dict["clips"] = clips
        dict["trackStates"] = ["v1": ["color": "ultraviolet", "name": "Main"]]   // a color this app doesn't know
        let back = try JSONDecoder().decode(Project.self, from: try JSONSerialization.data(withJSONObject: dict))
        XCTAssertEqual(back.clips.count, 1)
        XCTAssertNil(back.clips[0].color)
        XCTAssertNil(back.trackColor("v1"))
        XCTAssertEqual(back.trackName("v1"), "Main")
    }

    func testClipColorWinsOverTrackColor() {
        var p = project()
        p.overlays = [text("hello", row: 0)]
        p.setTrackState("v1") { $0.color = TrackColor.blue.rawValue }
        p.setTrackState("v2") { $0.color = TrackColor.pink.rawValue }
        XCTAssertEqual(p.color(ofClip: p.clips[0]), .blue, "the track's color")
        XCTAssertEqual(p.color(ofLayer: p.overlays[0], row: "v2"), .pink)
        p.setItemColor(.yellow, ids: [p.clips[0].id])
        XCTAssertEqual(p.color(ofClip: p.clips[0]), .yellow, "its own color wins")
        p.setItemColor(nil, ids: [p.clips[0].id])
        XCTAssertEqual(p.color(ofClip: p.clips[0]), .blue, "No color: the track's again")
    }

    func testNameAndColorAloneAreSaved() {
        var p = project()
        p.setTrackState("a1") { $0.name = "  " }
        XCTAssertNil(p.trackStates, "a blank name is no name")
        p.setTrackState("a1") { $0.name = "Music" }
        XCTAssertNotNil(p.trackStates?["a1"])
        p.setTrackState("a1") { $0.name = nil; $0.color = "olive" }
        XCTAssertEqual(p.trackColor("a1"), .olive)
        p.setTrackState("a1") { $0.color = nil }
        XCTAssertNil(p.trackStates)
    }

    func testRowVolumePast0dB() throws {
        var p = project()
        p.audio = [sound("song", start: 0, duration: 10, volume: 0.5)]
        p.setTrackState("a1") { $0.volume = Gain.gain(db: 12) }
        XCTAssertEqual(Gain.db(p.trackState("a1").gain), 12, accuracy: 1e-9, "no longer stops at 0 dB")
        let m = p.withTrackSound()
        XCTAssertEqual(m.audio[0].volume, 0.5 * Gain.gain(db: 12), accuracy: 1e-9, "the sound gets louder than 0 dB")
        XCTAssertEqual(GainTap.split(m.audio[0].volume).boost, m.audio[0].volume, accuracy: 1e-9, "the tap makes it louder")
        let back = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertEqual(Gain.db(back.trackState("a1").gain), 12, accuracy: 1e-9)
        p.setTrackState("a1") { $0.volume = 1000 }
        XCTAssertEqual(p.trackState("a1").gain, Gain.max, accuracy: 1e-9, "at most +32 dB")
    }

    // MARK: Block 33 in the editor

    func testColorsAreOneUndoStep() {
        var p = project()
        p.clips.append(Clip(mediaFile: "b.mov", sourceDuration: 5))
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id
        model.moreClipIDs = [p.clips[1].id]
        let ids = model.colorTargets(clip: p.clips[1].id)
        XCTAssertEqual(ids, Set(p.clips.map(\.id)), "a right click on a selected clip colors all selected clips")
        model.setItemColor(.green, ids: ids)
        XCTAssertTrue(model.project.clips.allSatisfy { $0.color == "green" })
        model.undo()
        XCTAssertTrue(model.project.clips.allSatisfy { $0.color == nil }, "one undo step")
        model.setTrackColor("v1", .violet)
        XCTAssertEqual(model.project.trackColor("v1"), .violet)
        model.renameTrack("v1", "  Main ")
        XCTAssertEqual(model.project.trackName("v1"), "Main")
        model.renameTrack("v1", "")
        XCTAssertEqual(model.project.trackName("v1"), "V1")
    }

    func testOptionClickAndShiftClick() {
        var p = project()
        p.audio = [sound("a", start: 0, duration: 4), sound("b", start: 1, duration: 4), sound("c", start: 2, duration: 4)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.toggleTrack("a1", \.solo)
        model.toggleTrack("a2", \.solo)
        model.toggleTrackOnly("a3", \.solo)
        XCTAssertEqual(["a1", "a2", "a3"].map { model.project.trackState($0).isSolo }, [false, false, true], "only this one")
        model.toggleTrackOnly("a3", \.solo)
        XCTAssertFalse(model.project.anySolo, "again: off")
        model.toggleTrackOnly("a2", \.muted)
        XCTAssertEqual(["a1", "a2", "a3"].map { model.project.trackState($0).isMuted }, [false, true, false])

        model.toggleAllLocks()
        XCTAssertTrue(model.project.allTrackKeys.allSatisfy { model.project.trackState($0).isLocked }, "every row locked")
        model.undo()
        XCTAssertFalse(model.project.allTrackKeys.contains { model.project.trackState($0).isLocked }, "one undo step")
        model.toggleAllLocks()
        model.toggleAllLocks()
        XCTAssertFalse(model.project.allTrackKeys.contains { model.project.trackState($0).isLocked }, "all locked: Shift-click unlocks all")
    }
}
