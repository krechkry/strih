import CoreGraphics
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
    }

    /// Paused, the editor as before 1.5 (`full` rings: 6, Battery saver 5).
    static func paused(_ full: Int) -> Quality { Quality(rings: full, maskDetail: 512, fastMask: false, fastShrink: false) }
    /// The steps while playing, lightest last.
    static let playSteps = [Quality(rings: 4, maskDetail: 384, fastMask: false),
                            Quality(rings: 3, maskDetail: 320, fastMask: true),
                            Quality(rings: 2, maskDetail: 256, fastMask: true)]
    /// Battery saver starts one step lighter.
    static let savingPlaySteps = [Quality(rings: 3, maskDetail: 320, fastMask: true),
                                  Quality(rings: 2, maskDetail: 256, fastMask: true),
                                  Quality(rings: 2, maskDetail: 256, fastMask: true)]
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

    private let lock = NSLock()
    private var playing = false
    private var step = 0
    private var avgMs = 0.0
    private var samples = 0
    private var lastHeavy: CFAbsoluteTime = 0
    private var tightUntil: CFAbsoluteTime = 0

    /// Playback started or stopped. True when it stopped right after drawing heavy effects at a lighter step:
    /// the frame on screen should be drawn again at full quality.
    @discardableResult
    func setPlaying(_ on: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard on != playing else { return false }
        playing = on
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
    }

    // MARK: The rules (no state, tested)

    static func quality(full: Int, saving: Bool, playing: Bool, step: Int, memoryTight: Bool) -> Quality {
        guard playing || memoryTight else { return paused(full) }
        let list = saving ? savingPlaySteps : playSteps
        var q = list[memoryTight ? list.count - 1 : min(max(step, 0), list.count - 1)]
        q.rings = min(q.rings, full)
        return q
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
