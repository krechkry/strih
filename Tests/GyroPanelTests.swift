import AVFoundation
import Combine
import SwiftUI
import XCTest
@testable import Bombocut

/// The gyro in the Stabilize panel (iOS 1.6 08), through the editor itself: measuring, choosing, undo, copies, saving and the
/// export. The footage is made up (`GyroFilmCase`).
@MainActor
final class GyroPanelTests: GyroFilmCase {
    private var folder: URL!, store: ProjectStore!, models: [EditorModel] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("GyroPanel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Media"), withIntermediateDirectories: true)
        let quiet = UserDefaults(suiteName: "GyroPanel." + UUID().uuidString)!
        store = ProjectStore(folder: folder, media: folder.appendingPathComponent("Media"), cloud: CloudBackup(defaults: quiet, device: "test", root: { nil }))
    }

    override func tearDown() async throws {
        for m in models { m.stopGyro(); m.tearDown() }
        models = []
        StackStore.shared.update(Project(name: "none"))
        OverlayStore.shared.update(Project(name: "none"))
        try? FileManager.default.removeItem(at: folder)
    }

    private func editor(_ clips: [Clip]) -> EditorModel {
        var p = Project(name: "Gyro")
        p.clips = clips
        p.canvas = Bombocut.Canvas(ratioW: 16, ratioH: 9)
        return editor(p)
    }
    private func editor(_ p: Project) -> EditorModel {
        store.save(p)
        let m = EditorModel(project: p, store: store)
        m.selectedClipID = p.clips.first?.id
        models.append(m)
        return m
    }
    private func wait(_ what: String, line: UInt = #line, _ done: () -> Bool) async throws {
        for _ in 0..<1500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), what, line: line)
    }
    private func measure(_ m: EditorModel, line: UInt = #line) async throws {
        m.analyzeStabilization()
        XCTAssertNotNil(m.analysis, line: line)
        try await wait("measured", line: line) { m.analysis == nil }
    }
    private func go(_ m: EditorModel, _ by: SteadyGyro.By, line: UInt = #line) async throws {
        m.setSteadyBy(by)
        try await wait("read", line: line) { m.gyroReads.isEmpty }
    }
    private func stab(_ m: EditorModel, _ i: Int = 0) throws -> Stabilization { try XCTUnwrap(m.project.clips[i].stabilization) }
    /// The project as it lies on the disk.
    private func saved(_ m: EditorModel) throws -> Project {
        let p = try XCTUnwrap(store.projects.first { $0.id == m.project.id })
        return try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
    }

    // MARK: Measuring

    /// Automatic by itself, and the whole of it is one step.
    func testMeasuringReadsTheGyroToo() async throws {
        let m = editor([clip(try await film(110, blind: 50..<56), 110.0 / 30)])
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .auto)
        var titles: [String] = []
        let watch = m.$analysis.sink { if let t = $0?.title, t != titles.last { titles.append(t) } }
        defer { watch.cancel() }
        try await measure(m)
        XCTAssertEqual(titles, ["Analyzing shake", "Reading the gyro"])
        let st = try stab(m)
        XCTAssertEqual(st.gyroRecord?.by, .auto)
        XCTAssertGreaterThan(st.helped, 4)
        XCTAssertFalse(try XCTUnwrap(st.motion).isGyro)
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .auto)
        m.undo()
        XCTAssertNil(m.project.clips[0].stabilization)
        XCTAssertFalse(m.canUndo)
        m.redo()
        XCTAssertEqual(try stab(m), st)
        XCTAssertEqual(try saved(m).clips[0].stabilization, st)
    }

    /// A choice made before the clip is measured, and the same one when it is measured again.
    func testAChoiceBeforeMeasuring() async throws {
        let m = editor([clip(try await film(90), 3)])
        m.setSteadyBy(.gyro)
        XCTAssertFalse(m.canUndo, "nothing of the project has changed yet")
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .gyro)
        try await measure(m)
        XCTAssertTrue(try XCTUnwrap(try stab(m).motion).isGyro)
        XCTAssertTrue(m.steadyWants.isEmpty)
        try await measure(m)
        XCTAssertTrue(try XCTUnwrap(try stab(m).motion).isGyro)
        try await go(m, .picture)
        try await measure(m)
        XCTAssertEqual(try stab(m).gyroRecord?.by, .picture)
        XCTAssertFalse(try XCTUnwrap(try stab(m).motion).isGyro)
    }

    /// Cancel while the gyro is read: the clip stays as it was.
    func testCancelWhileTheGyroIsRead() async throws {
        let m = editor([clip(try await film(90), 3)])
        var seen = false
        let watch = m.$analysis.sink { a in
            if a?.title == "Reading the gyro", !seen { seen = true; Task { @MainActor in m.cancelAnalysis() } }
        }
        defer { watch.cancel() }
        m.analyzeStabilization()
        let task = m.analysisTask
        await task?.value
        XCTAssertTrue(seen)
        XCTAssertNil(m.project.clips[0].stabilization)
        XCTAssertFalse(m.canUndo)
    }

    /// A phone or another camera: no trace of a gyro anywhere.
    func testAClipWithoutAGyro() async throws {
        let c = clip(try await film(90), 3), bare = try await copied(c)
        let camera = await GyroCamera.of(bare)
        XCTAssertNil(camera)
        let m = editor([bare])
        var titles: Set<String> = []
        let watch = m.$analysis.sink { if let t = $0?.title { titles.insert(t) } }
        defer { watch.cancel() }
        try await measure(m)
        XCTAssertEqual(titles, ["Analyzing shake"])
        XCTAssertNil(try stab(m).gyro)
        XCTAssertFalse(String(decoding: try ProjectCoder.encode(m.project), as: UTF8.self).contains("gyro\""))
    }
    /// The same video with the picture alone in it, like one that went through another app.
    private func copied(_ c: Clip) async throws -> Clip {
        let asset = AVURLAsset(url: Paths.mediaURL(c.mediaFile)), whole = AVMutableComposition()
        let video = try await asset.loadTracks(withMediaType: .video)[0], to = try XCTUnwrap(whole.addMutableTrack(withMediaType: .video, preferredTrackID: 1))
        try to.insertTimeRange(try await video.load(.timeRange), of: video, at: .zero)
        let name = "gyro-test-\(UUID().uuidString).mp4", session = try XCTUnwrap(AVAssetExportSession(asset: whole, presetName: AVAssetExportPresetPassthrough))
        made.append(name)
        try await session.export(to: Paths.mediaURL(name), as: .mp4)
        var n = c
        (n.id, n.mediaFile) = (UUID(), name)
        return n
    }

    // MARK: Choosing

    /// Each choice is one step, the sliders stay, and the way back measures nothing.
    func testChoosingAndUndo() async throws {
        let m = editor([clip(try await film(110, blind: 50..<56), 110.0 / 30)])
        try await measure(m)
        m.liveEditBegan(); m.editStabilization { $0.steady.calm = 0.6 }; m.liveEditEnded()
        let auto = try stab(m)
        try await go(m, .picture)
        let picture = try stab(m)
        XCTAssertNotEqual(picture.motion, auto.motion)
        XCTAssertEqual(picture.steady, auto.steady)
        try await go(m, .gyro)
        let gyro = try stab(m)
        XCTAssertTrue(try XCTUnwrap(gyro.motion).isGyro)
        XCTAssertEqual(gyro.steady, auto.steady)
        try await go(m, .gyro)
        XCTAssertEqual(try saved(m).clips[0].stabilization, gyro)
        m.undo(); XCTAssertEqual(try stab(m), picture)
        m.undo(); XCTAssertEqual(try stab(m), auto)
        m.redo(); m.redo(); XCTAssertEqual(try stab(m), gyro)

        // opened again, also with the original away: what was measured only changes places
        let again = editor(try saved(m))
        try FileManager.default.removeItem(at: Paths.mediaURL(again.project.clips[0].mediaFile))
        XCTAssertEqual(again.steadyBy(of: again.project.clips[0]), .gyro)
        try await go(again, .auto)
        XCTAssertEqual(try stab(again), auto)
        try await go(again, .picture)
        XCTAssertEqual(try stab(again), picture)
        // and the gyro alone can't be read now: it says so and nothing changes
        var said: [String] = []
        let watch = again.$buildError.sink { if let t = $0 { said.append(t) } }
        defer { watch.cancel() }
        try await go(again, .gyro)
        XCTAssertEqual(try stab(again), picture)
        XCTAssertTrue(said.contains(SteadyBy.Problem.noOriginal.localizedDescription), "\(said)")
    }

    /// The gyro doesn't tell everything that moved: asking for it says why and the picture stays.
    func testAGyroThatCantBeUsed() async throws {
        let m = editor([clip(try await film(60, silent: true), 2)])
        try await measure(m)
        let motion = try stab(m).motion
        try await go(m, .gyro)
        XCTAssertEqual(try stab(m).motion, motion)
        let found = await GyroCamera.of(m.project.clips[0]), camera = try XCTUnwrap(found)
        try await wait("said why") { m.buildError == GyroWords(try? self.stab(m), camera).why }
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .auto)
    }

    /// Stopped by the button, by another choice and by Undo: nothing comes late.
    func testStopping() async throws {
        let m = editor([clip(try await film(90), 3)])
        try await measure(m)
        m.liveEditBegan(); m.editStabilization { $0.steady.power = 0.5 }; m.liveEditEnded()
        let st = try stab(m)
        m.setSteadyBy(.gyro)
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .gyro, "it shows what it is going to be")
        m.stopGyro()
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .auto)
        await m.gyroLast?.value
        XCTAssertEqual(try stab(m), st)

        m.setSteadyBy(.gyro)
        m.setSteadyBy(.auto)
        XCTAssertTrue(m.gyroReads.isEmpty)
        await m.gyroLast?.value
        XCTAssertEqual(try stab(m), st)

        m.setSteadyBy(.gyro)
        m.undo()
        await m.gyroLast?.value
        XCTAssertEqual(try stab(m).power ?? 1, 1)
        XCTAssertFalse(try XCTUnwrap(try stab(m).motion).isGyro)
        XCTAssertTrue(m.canRedo, "nothing was written over it")

        // taken off meanwhile
        m.setSteadyBy(.gyro)
        m.removeStabilization()
        await m.gyroLast?.value
        XCTAssertNil(m.project.clips[0].stabilization)
        XCTAssertNil(m.buildError)
    }

    /// The gyro is read while a slider is held: both are there after it, each as its own step.
    func testASliderHeldMeanwhile() async throws {
        let m = editor([clip(try await film(90), 3)])
        try await measure(m)
        let st = try stab(m)
        m.setSteadyBy(.gyro)
        m.liveEditBegan()
        m.editStabilization { $0.steady.power = 0.7 }
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(try stab(m).motion, st.motion)
        m.editStabilization { $0.steady.power = 0.4 }
        m.liveEditEnded()
        try await wait("read") { m.gyroReads.isEmpty }
        XCTAssertTrue(try XCTUnwrap(try stab(m).motion).isGyro)
        XCTAssertEqual(try stab(m).steady.power, 0.4)
        m.undo()
        XCTAssertEqual(try stab(m).motion, st.motion)
        XCTAssertEqual(try stab(m).steady.power, 0.4)
        m.undo()
        XCTAssertEqual(try stab(m), st)
    }

    // MARK: The lens

    func testTheLens() async throws {
        let m = editor([clip(try await film(110, focal: 40, written: false, blind: 50..<56), 110.0 / 30)])
        try await measure(m)
        XCTAssertEqual(try XCTUnwrap(try stab(m).gyro?.found), 40, accuracy: 2)
        XCTAssertNil(try stab(m).gyro?.typed)
        m.setSteadyLens(41)
        try await wait("read") { m.gyroReads.isEmpty }
        XCTAssertEqual(try stab(m).gyro?.typed, 41)
        XCTAssertEqual(try stab(m).gyroRecord?.by, .auto)
        XCTAssertEqual(GyroLens.last, 41)
        try await go(m, .gyro)
        XCTAssertEqual(try stab(m).gyro?.typed, 41)
        let typed = try stab(m)
        // empty: what the picture says
        m.setSteadyLens(nil)
        try await wait("read") { m.gyroReads.isEmpty }
        XCTAssertNil(try stab(m).gyro?.typed)
        XCTAssertNil(GyroLens.last)
        XCTAssertTrue(try XCTUnwrap(try stab(m).motion).isGyro, "it still goes by the gyro")
        XCTAssertNotEqual(try stab(m).motion, typed.motion)
        m.undo()
        XCTAssertEqual(try stab(m), typed)

        // said before the clip is measured
        let n = editor([clip(m.project.clips[0].mediaFile, 110.0 / 30)])
        n.setSteadyLens(39)
        XCTAssertEqual(n.steadyBy(of: n.project.clips[0]), .auto)
        try await measure(n)
        XCTAssertEqual(try stab(n).gyro?.typed, 39)
    }

    // MARK: Copies, older projects, Stacks

    /// A copy, a half and a video layer have their own of everything.
    func testCopies() async throws {
        let m = editor([clip(try await film(90), 3)])
        try await measure(m)
        try await go(m, .gyro)
        let gyro = try stab(m)
        m.duplicateSelected()
        XCTAssertEqual(try stab(m, 1), gyro)
        XCTAssertEqual(m.selectedClipID, m.project.clips[1].id)
        try await go(m, .picture)
        XCTAssertFalse(try XCTUnwrap(try stab(m, 1).motion).isGyro)
        XCTAssertEqual(try stab(m, 0), gyro, "the first one is as it was")

        m.selectedClipID = m.project.clips[0].id
        m.currentTime = 1.4
        m.split()
        XCTAssertEqual(m.project.clips.count, 3)
        XCTAssertEqual(try stab(m, 0), gyro)
        XCTAssertEqual(try stab(m, 1), gyro)

        m.selectedClipID = m.project.clips[0].id
        m.copyClipAsOverlay()
        XCTAssertEqual(m.project.overlays.first?.stabilization, gyro)
        let back = try saved(m)
        XCTAssertEqual(back.clips.map(\.stabilization), m.project.clips.map(\.stabilization))
        XCTAssertEqual(back.overlays.first?.stabilization, gyro)
        // a project copied on the home screen
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(back)).clips[0].stabilization, gyro)
    }

    /// Stabilized by the first builds of 1.6 or on another device: it goes by the picture and stays so, and saving it writes
    /// nothing new. Somebody may choose then.
    func testAnOlderProject() async throws {
        let c = clip(try await film(110, blind: 50..<56), 110.0 / 30)
        var old = c
        old.stabilization = try await measured(c)
        var p = Project(name: "Older")
        p.clips = [old]
        let file = try ProjectCoder.encode(p)
        XCTAssertFalse(String(decoding: file, as: UTF8.self).contains("gyro\""))
        let m = editor(try ProjectCoder.decode(Project.self, from: file))
        XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), .picture)
        m.setSteadyBy(.picture)
        XCTAssertFalse(m.canUndo)
        m.liveEditBegan(); m.editStabilization { $0.steady.power = 0.9 }; m.liveEditEnded()
        XCTAssertNil(try saved(m).clips[0].stabilization?.gyro)
        XCTAssertEqual(try stab(m).motion, old.stabilization?.motion)
        try await go(m, .auto)
        XCTAssertGreaterThan(try stab(m).helped, 4)
        XCTAssertEqual(try stab(m).steady.power, 0.9)
    }

    /// A Stack goes by its composed picture, also with such a clip in it.
    func testAStack() async throws {
        let c = clip(try await film(60), 2)
        var d = c
        d.id = UUID()
        var p = Project(name: "Stack")
        p.clips = [c, d]
        p.canvas = Bombocut.Canvas(ratioW: 16, ratioH: 9)
        p.stacks = [ClipStack(clipIDs: [c.id, d.id])]
        let m = editor(p)
        m.selectedClipID = nil
        m.selectedStackID = p.stacks[0].id
        m.setSteadyBy(.gyro)
        XCTAssertTrue(m.steadyWants.isEmpty)
        try await measure(m)
        let st = try XCTUnwrap(m.project.stacks[0].stabilization, m.buildError ?? "no error")
        XCTAssertNil(st.gyro)
        XCTAssertFalse(try XCTUnwrap(st.motion).isGyro)
        m.setSteadyBy(.gyro)
        XCTAssertTrue(m.gyroReads.isEmpty)
    }

    // MARK: On the screen

    /// How high the gyro's part of the panel is, in points.
    private func height(_ m: EditorModel, held: Bool = false) async throws -> CGFloat {
        final class Seen { var height: CGFloat = -1 }
        let seen = Seen(), scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let w = UIWindow(windowScene: scene)
        w.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        w.rootViewController = UIHostingController(rootView: VStack { GyroPart(model: m, held: held).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { seen.height = $0 }; Spacer() })
        w.isHidden = false
        defer { w.isHidden = true }
        try await Task.sleep(for: .seconds(0.8))
        return seen.height
    }

    /// A clip from a phone has nothing about a gyro in the panel, not even a gap.
    func testOnlyClipsWithAGyroShowIt() async throws {
        let c = clip(try await film(60), 2), silent = clip(try await film(60, silent: true), 2), bare = try await copied(c)
        for held in [false, true] {
            let nothing = try await height(editor([bare]), held: held)
            XCTAssertLessThanOrEqual(nothing, 0, "held \(held)")
        }
        let all = try await height(editor([c])), some = try await height(editor([silent])), note = try await height(editor([c]), held: true)
        XCTAssertGreaterThan(all, 120)
        XCTAssertGreaterThan(some, 50)
        XCTAssertLessThan(some, all, "nothing to choose, only why")
        XCTAssertGreaterThan(note, 30)
        for (one, shows) in [(c, true), (silent, false), (bare, false)] {
            var other = one
            other.id = UUID()
            var p = Project(name: "Stack")
            p.clips = [one, other]
            p.stacks = [ClipStack(clipIDs: p.clips.map(\.id))]
            let m = editor(p)
            m.selectedClipID = nil
            m.selectedStackID = p.stacks[0].id
            let h = try await height(m)
            XCTAssertEqual(h > 30, shows, "\(h)")
        }
    }

    // MARK: Export

    /// The exported file is as calm as what the editor shows, by the gyro and by the picture.
    func testExport() async throws {
        let m = editor([clip(try await film(90), 3)])
        let shaky = try await exported(m.project)
        XCTAssertGreaterThan(shaky, 5)
        try await measure(m)
        m.liveEditBegan(); m.editStabilization { $0.steady.calm = 0.5 }; m.liveEditEnded()
        for by in [SteadyGyro.By.gyro, .picture, .auto] {
            try await go(m, by)
            XCTAssertEqual(m.steadyBy(of: m.project.clips[0]), by)
            let calm = try await exported(try saved(m))
            XCTAssertLessThan(calm, shaky * 0.3, "\(by)")
        }
    }
    /// How much an exported video shakes, in pixels of 1080 from frame to frame.
    private func exported(_ p: Project) async throws -> Double {
        let settings = ExportSettings(width: 640, height: 360, fps: 30, bitrateMbps: 8, hevc: false)
        let file = try await Exporter().export(project: p, settings: settings) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        let length = try await AVURLAsset(url: file).load(.duration).seconds
        let name = "gyro-test-\(UUID().uuidString).mp4"
        made.append(name)
        try FileManager.default.copyItem(at: file, to: Paths.mediaURL(name))
        let st = try await Analyzer.cameraMotion(.file(name), from: 0, to: length, progress: { _ in }, isCancelled: { false })
        let moves = try XCTUnwrap(st.frames).moves
        XCTAssertGreaterThan(moves.count, 50)
        var sum = 0.0
        for i in 3..<moves.count - 2 { sum += pow(moves[i].minus(moves[i - 1]).first(3).size, 2) }
        return (sum / Double(moves.count)).squareRoot() * 1080
    }
}
