// Ported from Bombocut/Engine/HeavyFX.swift (iOS 1.5 25, 5c4bc33e): a budget for heavy effects in the editor's
// preview. Lens Blur and Helios can take longer than a 30 fps frame has. While playing they use fewer sample rings,
// stepping down further when frames keep coming late; paused, the preview is the full editor quality again (the
// frame is drawn again on pause) and the export never comes here (10 rings).
// Android differences: the masks are worked out before playing (no live people finding to make lighter), and the
// GPU time of a frame can't be read without stalling, so a frame counts as late when the time since the one before
// is well over a 30 fps frame. Steps only go down while playing and start again at the first one each play.
package cz.krechler.bombocut.engine

object HeavyFX {
    /** Sample rings while playing, lightest last (iOS playSteps). */
    val playSteps = intArrayOf(4, 3, 2)
    /** Battery saver starts one step lighter. */
    val savingPlaySteps = intArrayOf(3, 2, 2)
    /** A frame later than this after the one before counts against the budget (30 fps is 33 ms). */
    const val lateMs = 45.0
    /** How many frames are averaged before a step down (iOS window). */
    const val window = 8
    /** How long the lightest step stays after the system said memory is low (iOS memoryHold, seconds). */
    const val memoryHold = 20.0

    @Volatile var playing = false
        private set
    private var step = 0
    private var avgMs = 0.0
    private var samples = 0
    private var lastFrameNs = 0L
    private var lastHeavyNs = 0L
    private var tightUntilNs = 0L

    /** Playback started or stopped. True when it stopped right after a heavy effect drew: the paused frame should be
     *  drawn again at full quality. */
    @Synchronized fun setPlaying(on: Boolean): Boolean {
        if (on == playing) return false
        playing = on
        step = 0; avgMs = 0.0; samples = 0; lastFrameNs = 0L
        return !on && System.nanoTime() - lastHeavyNs < 1_000_000_000L
    }

    /** The rings a heavy effect uses for a preview frame now (`full`: the paused editor's), and the frame counted. */
    @Synchronized fun previewRings(full: Int): Int {
        val now = System.nanoTime()
        lastHeavyNs = now
        if (playing) {
            if (lastFrameNs != 0L) frameGap((now - lastFrameNs) / 1e6)
            lastFrameNs = now
        }
        // (Battery saver, iOS: 5 rings paused)
        val saving = PowerSaver.on
        return rings(if (saving) minOf(full, 5) else full, playing, step, now < tightUntilNs, saving)
    }

    /** The system is short of memory (onTrimMemory): the lightest step for a while. */
    @Synchronized fun memoryWarning() { tightUntilNs = System.nanoTime() + (memoryHold * 1e9).toLong() }

    private fun frameGap(ms: Double) {
        // a gap of a second or more is a seek or a stall, not the effect's cost
        if (ms > 1000) return
        avgMs = if (samples == 0) ms else avgMs * 0.75 + ms * 0.25
        samples++
        if (samples < window) return
        val next = nextStep(step, avgMs, playSteps.size)
        if (next != step) { step = next; avgMs = 0.0; samples = 0 }
    }

    // MARK: The rules (no state, tested)

    /** Rings for a frame: the paused editor's `full`, or while playing (or short of memory) a lighter step. */
    fun rings(full: Int, playing: Boolean, step: Int, memoryTight: Boolean, saving: Boolean = false): Int {
        if (!playing && !memoryTight) return full
        val steps = if (saving) savingPlaySteps else playSteps
        val r = steps[if (memoryTight) steps.size - 1 else step.coerceIn(0, steps.size - 1)]
        return minOf(r, full)
    }

    /** One step lighter while frames come late; never back up while playing (a frame can't come early to show room). */
    fun nextStep(step: Int, avgMs: Double, steps: Int): Int = if (avgMs > lateMs) minOf(step + 1, steps - 1) else step
}
