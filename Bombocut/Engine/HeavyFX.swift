import CoreGraphics
import CoreImage
import Foundation
import os

/// Safety guards for heavy effects in the editor's preview (1.5): a budget per frame and an eye on memory.
///
/// Lens Blur and Helios can take more than the 33 ms a 30 fps frame has on an iPhone. Most of it is finding the
/// people (Vision, on every frame, for Helios and Use subject), then the blur itself. While playing, they work
/// on a smaller copy with fewer rings (the blur's samples grow with the rings squared, on a picture whose size
/// grows with them too) and find the people on a smaller picture, later with Vision's fast mask. Paused, the
/// preview is the full editor quality again (the frame is drawn again on pause), and the export never comes
/// here (10 rings, Vision's accurate mask).
///
/// The budget: every preview frame tells how long drawing it took (`frameDrawn`). While frames with a heavy
/// effect keep taking longer than `budgetMs`, playback steps down to fewer rings; once they are well under
/// (`relaxMs`), it steps back up. Memory: a memory warning, or less than `memoryFloor` left for the app,
/// puts the lightest step on for a while (big blurs keep big intermediate pictures).
final class HeavyFX: @unchecked Sendable {
    static let shared = HeavyFX()

    /// What a heavy effect works with: sample rings across the disc, the size (long side) of the picture Vision
    /// looks for people in, and Vision's fast people mask instead of the balanced one.
    struct Quality: Equatable {
        var rings: Int
        var maskDetail: CGFloat
        var fastMask: Bool
        /// The small copy the blur works on made by halving instead of Lanczos (`BokehRenderer.halved`).
        var fastShrink: Bool = true
        /// While playing: how many following frames may use the subject mask Vision found (1.5 25), 0 = find it on
        /// every frame (paused, export).
        var maskReuse: Int = 0
    }

    /// Paused, the editor as before 1.5 (`full` rings: 6, Battery saver 5).
    static func paused(_ full: Int) -> Quality { Quality(rings: full, maskDetail: 512, fastMask: false, fastShrink: false) }
    /// The steps while playing, lightest last.
    static let playSteps = [Quality(rings: 4, maskDetail: 384, fastMask: false, maskReuse: 1),
                            Quality(rings: 3, maskDetail: 320, fastMask: true, maskReuse: 2),
                            Quality(rings: 2, maskDetail: 256, fastMask: true, maskReuse: 2)]
    /// Battery saver starts one step lighter.
    static let savingPlaySteps = [Quality(rings: 3, maskDetail: 320, fastMask: true, maskReuse: 2),
                                  Quality(rings: 2, maskDetail: 256, fastMask: true, maskReuse: 2),
                                  Quality(rings: 2, maskDetail: 256, fastMask: true, maskReuse: 2)]
    /// Drawing a frame may take this long (of the 33 ms at 30 fps; the rest is decoding, layers, the screen).
    static let budgetMs = 24.0
    /// Well under the budget: try one step better.
    static let relaxMs = 12.0
    /// Frames to average before changing the step.
    static let window = 8
    /// Memory left for the app under which the lightest step goes on.
    static let memoryFloor = 350 * 1024 * 1024
    /// After a memory warning: the lightest step for this long.
    static let memoryHold = 20.0
    /// A kept subject mask serves the next frames only while they follow on (a frame is 1/30 or 1/24 s); a seek,
    /// a jump back or dropped frames find it again.
    static let maskFrameGap = 0.045

    private let lock = NSLock()
    private var playing = false
    private var step = 0
    private var avgMs = 0.0
    private var samples = 0
    private var lastHeavy: CFAbsoluteTime = 0
    private var tightUntil: CFAbsoluteTime = 0
    /// The last subject mask found per effect (its layer and place in the effects, at a picture size), playing only.
    private var masks: [String: (mask: CIImage?, t: Double, reused: Int)] = [:]

    /// The preview moves: it plays, or somebody scrubs.
    var isPlaying: Bool { lock.lock(); defer { lock.unlock() }; return playing }

    /// Playback started or stopped. True when it stopped right after drawing heavy effects at a lighter step:
    /// the frame on screen should be drawn again at full quality.
    @discardableResult
    func setPlaying(_ on: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard on != playing else { return false }
        playing = on
        masks.removeAll()
        avgMs = 0
        samples = 0
        return !on && CFAbsoluteTimeGetCurrent() - lastHeavy < 1
    }

    /// How a heavy effect in the preview draws now; `full` is the rings a paused preview uses.
    func previewQuality(full: Int, saving: Bool) -> Quality {
        lock.lock(); defer { lock.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        lastHeavy = now
        let tight = now < tightUntil || Self.memoryLow()
        return Self.quality(full: full, saving: saving, playing: playing, step: step, memoryTight: tight)
    }

    /// A preview frame went out after `ms` of drawing.
    func frameDrawn(ms: Double) {
        lock.lock(); defer { lock.unlock() }
        guard playing, CFAbsoluteTimeGetCurrent() - lastHeavy < 0.5 else { return }
        avgMs = samples == 0 ? ms : avgMs * 0.75 + ms * 0.25
        samples += 1
        guard samples >= Self.window else { return }
        let next = Self.nextStep(step, avgMs: avgMs, steps: Self.playSteps.count)
        if next != step {
            step = next
            avgMs = 0
            samples = 0
        }
    }

    /// iOS is short of memory: the lightest step for a while.
    func memoryWarning() {
        lock.lock(); defer { lock.unlock() }
        tightUntil = CFAbsoluteTimeGetCurrent() + Self.memoryHold
        masks.removeAll()
    }

    /// The subject mask of the effect `key` at time `t`: while playing (`reuse` > 0) the one found a frame or two
    /// ago when the frames follow on, otherwise `find` (Vision) runs. Paused and export always find it (reuse 0).
    func subjectMask(_ key: String?, at t: Double, reuse: Int, find: () -> CIImage?) -> CIImage? {
        guard let key, reuse > 0 else { return find() }
        lock.lock()
        if let m = masks[key], Self.reuses(from: m.t, reused: m.reused, at: t, reuse: reuse) {
            masks[key] = (m.mask, m.t, m.reused + 1)
            lock.unlock()
            return m.mask
        }
        lock.unlock()
        let found = find()
        lock.lock()
        if masks.count > 32 { masks.removeAll() }
        masks[key] = (found, t, 0)
        lock.unlock()
        return found
    }

    /// How long finding the mask of `key` takes, on average (ms).
    private var finding: [String: Double] = [:]

    /// The mask of a clip, a Stack or an area in the preview. On a Mac that plays and doesn't find one in time for
    /// every frame, the frame or two that follow keep it (the iPhone still finds it on each).
    func playingMask(_ key: String, at t: Double, preview: Bool, find: () -> CIImage?) -> CIImage? {
        #if os(macOS)
        guard preview, isPlaying else { return find() }
        lock.lock()
        let usual = finding[key] ?? 0
        lock.unlock()
        func look() -> CIImage? {
            let began = CFAbsoluteTimeGetCurrent()
            defer {
                let ms = (CFAbsoluteTimeGetCurrent() - began) * 1000
                self.lock.lock()
                if self.finding.count > 64 { self.finding = [:] }
                self.finding[key] = self.finding[key].map { $0 * 0.8 + ms * 0.2 } ?? ms
                self.lock.unlock()
            }
            return find()
        }
        let reuse = Self.maskReuse(ms: usual)
        return reuse > 0 ? subjectMask(key, at: t, reuse: reuse, find: look) : look()
        #else
        return find()
        #endif
    }

    // MARK: The rules (no state, tested)

    /// How many frames keep a mask that takes this long to find (a frame has 33 to 40 ms for everything).
    static func maskReuse(ms: Double) -> Int { ms < 20 ? 0 : ms < 45 ? 1 : 2 }

    static func quality(full: Int, saving: Bool, playing: Bool, step: Int, memoryTight: Bool) -> Quality {
        guard playing || memoryTight else { return paused(full) }
        let list = saving ? savingPlaySteps : playSteps
        var q = list[memoryTight ? list.count - 1 : min(max(step, 0), list.count - 1)]
        q.rings = min(q.rings, full)
        if !playing { q.maskReuse = 0 }   // (paused but short of memory: light, but the mask of this very frame)
        return q
    }

    /// A mask found at `t0` and used `reused` more times may serve the frame at `t`.
    static func reuses(from t0: Double, reused: Int, at t: Double, reuse: Int) -> Bool {
        reused < reuse && t > t0 && t - t0 <= Double(reused + 1) * maskFrameGap
    }

    static func nextStep(_ step: Int, avgMs: Double, steps: Int) -> Int {
        if avgMs > budgetMs { return min(step + 1, steps - 1) }
        if avgMs < relaxMs { return max(step - 1, 0) }
        return step
    }

    static func memoryLow() -> Bool {
        let free = os_proc_available_memory()
        return free > 0 && free < memoryFloor
    }
}
