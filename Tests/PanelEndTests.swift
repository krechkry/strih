import XCTest
@testable import Bombocut

/// The cross or the check that closes a panel (Krystof 2026-12-24): a cross while nothing happened yet, a check once
/// what the panel is for is there.
@MainActor
final class PanelEndTests: XCTestCase {
    private func editor(_ change: (inout Project) -> Void = { _ in }) -> EditorModel {
        var p = Project(name: "Ends")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        change(&p)
        let model = EditorModel(project: p, store: ProjectStore())
        model.selectedClipID = model.project.clips[0].id
        return model
    }

    /// The big button does the work and the panel goes with it, or a tap picks: the cross never confirms anything.
    func testPanelsWithABigButtonHaveACross() {
        let model = editor()
        for s in [EditorSheet.silence, .canvas, .export, .trackPick] { XCTAssertEqual(s.end(model), .close, s.rawValue) }
    }

    /// Sliders, switches and tiles change the video at once.
    func testPanelsThatChangeAtOnceHaveACheck() {
        let model = editor()
        for s in [EditorSheet.adjust, .volume, .speed, .crop, .filters, .fx, .animation, .background, .overlay, .mask, .beats, .audioFX] {
            XCTAssertEqual(s.end(model), .done, s.rawValue)
        }
    }

    func testCaptionsTurnFromACrossIntoACheckAndBack() {
        let model = editor()
        XCTAssertEqual(EditorSheet.captions.end(model), .close)
        let words = [CaptionWord(text: "Hi", start: 0.2, end: 0.5)]
        var caps = Captions(language: "en", words: words, cues: [], style: CaptionStyle(), templateID: nil)
        caps.recut()
        model.setCaptions(caps)
        XCTAssertEqual(EditorSheet.captions.end(model), .done)
        // Generate again: the page with the big button is back
        model.captionsGenerator = true
        XCTAssertEqual(EditorSheet.captions.end(model), .close)
    }

    func testStabilizeAndTrackHaveACheckOnceMeasured() {
        let model = editor()
        XCTAssertEqual(EditorSheet.stabilize.end(model), .close)
        XCTAssertEqual(EditorSheet.track.end(model), .close)
        model.mutate { p in
            p.clips[0].stabilization = Stabilization(StabMotion(aspect: 1, t: [0, 1], moves: [StabVec(), StabVec()], sure: [1, 1],
                                                                cuts: [], readout: [0, 0]))
            p.clips[0].tracking = Tracking(samples: [TrackSample(t: 0, x: 0.5, y: 0.5, w: 0.2, h: 0.2)], mode: .center, smooth: 0.5)
        }
        XCTAssertEqual(EditorSheet.stabilize.end(model), .done)
        XCTAssertEqual(EditorSheet.track.end(model), .done)
    }

    func testAutoMixHasACheckOnceMixed() {
        let model = editor()
        XCTAssertEqual(EditorSheet.autoMix.end(model), .close)
        model.mutate { $0.autoMix = AutoMixState(settings: AutoMixSettings(), sources: [], ducks: []) }
        XCTAssertEqual(EditorSheet.autoMix.end(model), .done)
        model.autoMixWorking = 0.4
        XCTAssertEqual(EditorSheet.autoMix.end(model), .close)
    }
}
