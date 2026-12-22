import Combine
import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// iOS 1.5 25, smoother playback: the playhead's time has its own object (`PlayheadClock`), so a playback tick no
/// longer redraws the whole editor, and heavy effects (Lens Blur, Helios) draw lighter while playing, within a
/// budget per frame (`HeavyFX`). Paused and in the export everything is as before.
@MainActor
final class PlaybackSmoothnessTests: XCTestCase {

    // MARK: Playhead

    func testEditorHearsTheTimeFourTimesASecondWhilePlaying() {
        // 2 s of 60 ticks a second: before 1.5 every tick redrew the editor (120)
        var told = 0.0, redraws = 0
        for k in 1...120 {
            let now = Double(k) / 60
            if EditorModel.editorRefresh(playing: true, told: told, now: now) { redraws += 1; told = now }
        }
        XCTAssertEqual(redraws, 8)
        // a jump back (looping a clip) is told at once
        XCTAssertTrue(EditorModel.editorRefresh(playing: true, told: 2, now: 0.5))
        // paused: every change, as before (scrubbing, edits, stepping a frame)
        XCTAssertTrue(EditorModel.editorRefresh(playing: false, told: 1, now: 1 + 1.0 / 30))
        XCTAssertTrue(EditorModel.editorRefresh(playing: false, told: 1, now: 1))
    }

    func testPausedTimeChangesStillRedrawTheEditor() {
        let model = EditorModel(project: Project(name: "Clock"), store: ProjectStore())
        defer { model.tearDown() }
        var editor = 0, clock = 0
        let a = model.objectWillChange.sink { _ in editor += 1 }
        let b = model.clock.$time.dropFirst().sink { _ in clock += 1 }
        for k in 1...30 { model.currentTime = Double(k) / 30 }
        XCTAssertEqual(clock, 30)
        XCTAssertGreaterThanOrEqual(editor, 30)
        XCTAssertEqual(model.currentTime, 1, accuracy: 1e-9)
        XCTAssertEqual(model.clock.time, 1, accuracy: 1e-9)
        _ = (a, b)
    }

    /// Real playback: how often the whole editor is told something while a clip plays, against the clock's ticks
    /// (before 1.5 every tick was also an editor redraw).
    func testPlaybackRedrawsTheEditorRarely() async throws {
        var p = Project(name: "Smooth")
        p.clips = [try await stillClip(seconds: 4)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        for _ in 0..<200 {
            if model.player.currentItem?.status == .readyToPlay { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.player.currentItem?.status, .readyToPlay, PlaybackLog.text)
        try await Task.sleep(for: .milliseconds(500))
        var editor = 0, ticks = 0
        let a = model.objectWillChange.sink { _ in editor += 1 }
        let b = model.clock.$time.dropFirst().sink { _ in ticks += 1 }
        model.togglePlay()
        try await Task.sleep(for: .milliseconds(2000))
        let playedTicks = ticks, playedEditor = editor
        model.pause()
        _ = (a, b)
        print("PLAYHEAD BENCH 2 s playing: \(playedTicks) clock ticks (= editor redraws before 1.5), \(playedEditor) editor redraws now")
        XCTAssertGreaterThan(playedTicks, 40, "playhead didn't move\n" + PlaybackLog.text)
        XCTAssertLessThan(playedEditor, playedTicks / 4)
    }

    // MARK: Heavy effects

    func testQualityPausedPlayingAndExport() {
        func q(_ full: Int, saving: Bool = false, playing: Bool, step: Int = 0, tight: Bool = false) -> HeavyFX.Quality {
            HeavyFX.quality(full: full, saving: saving, playing: playing, step: step, memoryTight: tight, mac: false)
        }
        // paused: the editor's quality as before 1.5
        XCTAssertEqual(q(6, playing: false), HeavyFX.paused(6))
        XCTAssertEqual(q(5, saving: true, playing: false, step: 2), HeavyFX.paused(5))
        XCTAssertFalse(HeavyFX.paused(6).fastShrink)
        // playing: lighter, lighter still as the budget is missed
        XCTAssertEqual(q(6, playing: true), HeavyFX.Quality(rings: 4, maskDetail: 384, fastMask: false, maskReuse: 1))
        XCTAssertEqual(q(6, playing: true, step: 1), HeavyFX.Quality(rings: 3, maskDetail: 320, fastMask: true, maskReuse: 2))
        XCTAssertEqual(q(6, playing: true, step: 9).rings, 2)
        XCTAssertEqual(q(5, saving: true, playing: true).rings, 3)
        // Mac: full quality first, the lighter steps only when frames take too long
        XCTAssertEqual(HeavyFX.quality(full: 6, saving: false, playing: true, step: 0, memoryTight: false, mac: true).rings, 6)
        XCTAssertEqual(HeavyFX.quality(full: 6, saving: false, playing: true, step: 1, memoryTight: false, mac: true).rings, 4)
        XCTAssertEqual(HeavyFX.budget(frameMs: 1000 / 30.0), HeavyFX.budgetMs, accuracy: 0.001)
        XCTAssertEqual(HeavyFX.budget(frameMs: 1000 / 60.0), HeavyFX.budgetMs / 2, accuracy: 0.001)
        // short of memory: the lightest, even paused (but paused, the subject mask of every frame)
        var lightest = HeavyFX.playSteps.last!
        lightest.maskReuse = 0
        XCTAssertEqual(q(6, playing: false, tight: true), lightest)
        // the export never comes here
        HeavyFX.shared.setPlaying(true)
        XCTAssertEqual(BokehRenderer.quality(preview: false, saving: false),
                       HeavyFX.Quality(rings: 10, maskDetail: 512, fastMask: false, fastShrink: false))
        XCTAssertEqual(BokehRenderer.rings(preview: false, saving: true), 10)
        HeavyFX.shared.setPlaying(false)
        XCTAssertEqual(BokehRenderer.rings(preview: true, saving: false), HeavyFX.memoryLow() ? 2 : 6)
    }

    /// While playing, the subject mask (Vision) of a frame serves the next one or two that follow on; a jump,
    /// a frame back, paused and export find it on every frame (iOS 1.5 25).
    func testMaskReuseRules() {
        let f = 1.0 / 30
        XCTAssertTrue(HeavyFX.reuses(from: 1, reused: 0, at: 1 + f, reuse: 1))
        XCTAssertFalse(HeavyFX.reuses(from: 1, reused: 1, at: 1 + 2 * f, reuse: 1))
        XCTAssertTrue(HeavyFX.reuses(from: 1, reused: 1, at: 1 + 2 * f, reuse: 2))
        XCTAssertFalse(HeavyFX.reuses(from: 1, reused: 2, at: 1 + 3 * f, reuse: 2))
        XCTAssertFalse(HeavyFX.reuses(from: 1, reused: 0, at: 1, reuse: 2), "the same time again")
        XCTAssertFalse(HeavyFX.reuses(from: 1, reused: 0, at: 1 - f, reuse: 2), "back")
        XCTAssertFalse(HeavyFX.reuses(from: 1, reused: 0, at: 1.5, reuse: 2), "a seek")
        XCTAssertTrue(HeavyFX.reuses(from: 1, reused: 0, at: 1 + 1.0 / 24, reuse: 1), "24 fps")
        // paused and export: never
        XCTAssertEqual(HeavyFX.paused(6).maskReuse, 0)
        XCTAssertEqual(BokehRenderer.quality(preview: false, saving: false).maskReuse, 0)
        XCTAssertEqual(HeavyFX.quality(full: 6, saving: false, playing: false, step: 2, memoryTight: true).maskReuse, 0)
        XCTAssertEqual(HeavyFX.quality(full: 6, saving: false, playing: true, step: 0, memoryTight: false).maskReuse, 1)
        XCTAssertEqual(HeavyFX.quality(full: 6, saving: false, playing: true, step: 2, memoryTight: false).maskReuse, 2)
    }

    func testMaskFoundEveryOtherFrameWhilePlaying() {
        let fx = HeavyFX()
        fx.setPlaying(true)
        var found = 0
        let mask = CIImage(color: .white)
        func frame(_ k: Int, key: String? = "clip A 0", reuse: Int = 1) -> CIImage? {
            fx.subjectMask(key, at: Double(k) / 30, reuse: reuse) { found += 1; return mask }
        }
        for k in 0..<10 { XCTAssertNotNil(frame(k)) }
        XCTAssertEqual(found, 5, "one in two frames")
        found = 0
        for k in 10..<19 { _ = frame(k, key: "clip B 0", reuse: 2) }
        XCTAssertEqual(found, 3, "one in three frames")
        // another layer never takes this one's mask
        found = 0
        _ = frame(19, key: "clip A 0"); _ = frame(19, key: "layer X 0")
        XCTAssertEqual(found, 2)
        // no key (export, paused preview) or no reuse: every frame
        found = 0
        for k in 20..<26 { _ = frame(k, key: nil); _ = frame(k, key: "clip A 0", reuse: 0) }
        XCTAssertEqual(found, 12)
        // stopping forgets the kept masks
        _ = frame(30)
        fx.setPlaying(false); fx.setPlaying(true)
        found = 0
        _ = frame(31)
        XCTAssertEqual(found, 1)
    }

    func testBudgetSteps() {
        XCTAssertEqual(HeavyFX.nextStep(0, avgMs: 40, steps: 3), 1)
        XCTAssertEqual(HeavyFX.nextStep(2, avgMs: 40, steps: 3), 2)
        XCTAssertEqual(HeavyFX.nextStep(1, avgMs: 18, steps: 3), 1)
        XCTAssertEqual(HeavyFX.nextStep(1, avgMs: 5, steps: 3), 0)
        XCTAssertEqual(HeavyFX.nextStep(0, avgMs: 5, steps: 3), 0)
    }

    func testSlowFramesStepDownWhilePlaying() {
        let h = HeavyFX()
        h.setPlaying(true)
        let first = h.previewQuality(full: 6, saving: false).rings
        for _ in 0..<HeavyFX.window { h.frameDrawn(ms: 50) }
        let slower = h.previewQuality(full: 6, saving: false).rings
        for _ in 0..<HeavyFX.window { h.frameDrawn(ms: 2) }
        let back = h.previewQuality(full: 6, saving: false).rings
        // stopped right after heavy frames: draw the paused frame again at full quality
        XCTAssertTrue(h.setPlaying(false))
        let paused = h.previewQuality(full: 6, saving: false).rings
        if HeavyFX.memoryLow() { return }
        // (the Mac starts one step better)
        XCTAssertEqual(first, HeavyFX.steps()[0].rings)
        XCTAssertEqual(slower, HeavyFX.steps()[1].rings)
        XCTAssertEqual(back, HeavyFX.steps()[0].rings)
        XCTAssertEqual(paused, 6)
    }

    /// Paused and export draw exactly as before 1.5; playing (halving instead of Lanczos) looks the same under the blur.
    func testPausedIsUnchangedAndPlayingLooksTheSame() {
        let size = CGSize(width: 270, height: 480), rect = CGRect(origin: .zero, size: size)
        var img = CIImage(color: CIColor(red: 0.2, green: 0.3, blue: 0.25)).cropped(to: rect)
        for k in 0..<25 {
            let x = CGFloat((k * 97) % 250) + 10, y = CGFloat((k * 181) % 460) + 10
            img = CIImage(color: CIColor(red: 1, green: 0.9, blue: 0.7)).cropped(to: CGRect(x: x, y: y, width: 3, height: 3))
                .composited(over: img)
        }
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
        func px(_ im: CIImage) -> [Double] {
            var b = [UInt8](repeating: 0, count: 270 * 480 * 4)
            ctx.render(im, toBitmap: &b, rowBytes: 270 * 4, bounds: rect, format: .RGBA8, colorSpace: nil)
            return b.map { Double($0) / 255 }
        }
        var l = LensBlurFX()
        l.amount = 0.8
        let p = l.params
        let before = px(BokehRenderer.render(img, p, size: size, rings: 6, mask: nil))
        XCTAssertEqual(px(BokehRenderer.render(img, p, size: size, quality: HeavyFX.paused(6), accurate: false)), before)
        let lanczos = px(BokehRenderer.render(img, p, size: size, rings: 4, mask: nil))
        let halved = px(BokehRenderer.render(img, p, size: size, rings: 4, mask: nil, fastShrink: true))
        let diff = zip(lanczos, halved).map { abs($0 - $1) }
        let mean = diff.reduce(0, +) / Double(diff.count)
        print("HEAVY BENCH halving vs Lanczos under the blur: mean \(String(format: "%.4f", mean)), most \(String(format: "%.3f", diff.max()!))")
        XCTAssertLessThan(mean, 0.01)
    }

    /// Lens Blur on a 1080p frame (lights on a dark picture, the worst case), editor paused (6 rings) against
    /// the playing steps and the export (10). Prints the times (never fails on them); the lighter steps must do less work.
    func testHeavyEffectBench() {
        let size = CGSize(width: 1080, height: 1920), rect = CGRect(origin: .zero, size: size)
        var img = CIImage(color: CIColor(red: 0.08, green: 0.08, blue: 0.1)).cropped(to: rect)
        for k in 0..<40 {
            let x = CGFloat((k * 263) % 1040) + 20, y = CGFloat((k * 547) % 1880) + 20
            img = CIImage(color: CIColor(red: 1, green: 0.9, blue: 0.7)).cropped(to: CGRect(x: x, y: y, width: 6, height: 6))
                .composited(over: img)
        }
        var l = LensBlurFX()
        l.amount = 0.6
        let helios = HeliosFX()   // finds people (Vision) on every frame
        // no cached pictures between frames (like the editor's compositor), and every frame a new picture
        let gpu = CIContext(options: [.cacheIntermediates: false])
        var buffer = [UInt8](repeating: 0, count: 1080 * 1920 * 4)
        var frame = 0
        func moved() -> CIImage {
            frame += 1
            return img.transformed(by: CGAffineTransform(translationX: CGFloat(frame % 7), y: 0)).cropped(to: rect)
        }
        func median(_ n: Int, _ f: () -> Void) -> Double {
            f()   // warm up
            return (0..<n).map { _ in
                let t0 = CFAbsoluteTimeGetCurrent()
                f()
                return (CFAbsoluteTimeGetCurrent() - t0) * 1000
            }.sorted()[n / 2]
        }
        func blur(_ p: BokehParams, _ q: HeavyFX.Quality?) -> Double {
            median(7) {
                let m = moved()
                let out = q.map { BokehRenderer.render(m, p, size: size, rings: $0.rings, mask: nil, fastShrink: $0.fastShrink) } ?? m
                gpu.render(out, toBitmap: &buffer, rowBytes: 1080 * 4, bounds: rect, format: .RGBA8, colorSpace: nil)
            }
        }
        let paused = HeavyFX.paused(6)
        let qualities = [HeavyFX.Quality(rings: 10, maskDetail: 512, fastMask: false, fastShrink: false), paused] + HeavyFX.playSteps
        let names = ["export", "paused", "play 1", "play 2", "play 3"]
        func row(_ v: [Double], _ f: String = "%.1f") -> String {
            zip(names, v).map { "\($0) \(String(format: f, $1))" }.joined(separator: ", ")
        }
        for (name, p) in [("Lens Blur", l.params), ("Helios", helios.params)] {
            // the kernel's work (samples read per frame), the same on every chip
            let r = p.radius * 1080
            let work = qualities.map { BokehRenderer.kernelSamples(size: size, radiusPx: r, rings: $0.rings) / 1e6 }
            // time on this Mac's GPU (the simulator; an iPhone's GPU is many times slower), over a plain frame
            let plain = blur(p, nil)
            let g = qualities.map { blur(p, $0) - plain }
            print("HEAVY BENCH \(name) 1080x1920, blur radius \(Int(r)) px. Kernel samples (millions): \(row(work)). " +
                  "Mac GPU ms over a plain frame: \(row(g))")
            // playing is a fraction of the paused preview's work, the lightest step a few percent
            XCTAssertLessThan(work[2], work[1] * 0.3, name)
            XCTAssertLessThan(work[4], work[1] * 0.05, name)
            XCTAssertEqual(work[0] * 1e6, BokehRenderer.kernelSamples(size: size, radiusPx: r, rings: 10), accuracy: 1)
            // the times are only printed: on a slow shared CI machine (software renderer) they jump around
            // (the halving step beats paused on a real GPU, see docs/decisions.md 2026-12-15)
            if g[4] >= g[1] { print("HEAVY BENCH note: \(name) lightest step not faster than paused on this machine") }
        }
        // finding people (Helios, Use subject): Vision on every frame
        let v = qualities.map { q in
            median(5) {
                _ = SubjectMasker.shared.mask(for: moved(), frame: rect, kind: .person, detail: q.maskDetail,
                                              accurate: q == qualities[0], fast: q.fastMask)
            }
        }
        print("HEAVY BENCH people mask (Vision) ms: \(row(v))")
    }

    private func stillClip(seconds: Double) async throws -> Clip {
        let size = CGSize(width: 640, height: 360)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("smooth-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: seconds)
    }
}
