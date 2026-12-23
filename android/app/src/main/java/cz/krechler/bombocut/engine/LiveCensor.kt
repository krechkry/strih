// What an adjustment layer finds in the finished frame under it (iOS LiveCensor, SubjectMasker on a frame): the faces and
// eyes for the censors, the people or the main subject for its Area. The export looks at every frame before it draws it.
// The preview while playing looks in the background at one frame at a time and draws with what it found last (the
// phone's chip has no Vision), paused it waits for the frame's own answer.
package cz.krechler.bombocut.engine

import android.content.Context
import cz.krechler.bombocut.model.CensorSight
import cz.krechler.bombocut.model.SubjectMask
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.abs

/** One mask found: its size, its values (row 0 at the top) and a number that changes with every new one. */
class FoundMask(val w: Int, val h: Int, val m: FloatArray, val n: Int)

class LiveSights(private val context: Context, private val live: Boolean) {
    private class Eyes { val list = ArrayList<Pair<Double, CensorSight>>(); var job: Future<*>? = null }
    private class Subject { var at = -1.0; var found: FoundMask? = null; var job: Future<*>? = null; var matter: Matter? = null; var last = -1.0 }

    private val eyes = HashMap<String, Eyes>()
    private val subjects = HashMap<String, Subject>()
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "live-sights").apply { isDaemon = true; priority = Thread.NORM_PRIORITY - 1 } }
    private var count = 0

    /** The faces and eyes in a frame at `t` seconds into the layer, with the ones just seen before. `read`: the frame
     *  itself (only asked for when it has to be looked at). */
    fun sight(key: String, t: Double, read: () -> RgbImage): CensorSight {
        val e = eyes.getOrPut(key) { Eyes() }
        val hit = synchronized(e) { e.list.firstOrNull { abs(it.first - t) < 0.5 / 30 }?.second }
        fun look(img: RgbImage): CensorSight {
            val (f, p) = CensorAnalysis.find(context, img)
            val s = CensorSight(f, p)
            synchronized(e) {
                // a jump elsewhere: what was seen there doesn't count here
                e.list.removeAll { abs(it.first - t) > 2 }
                e.list += t to s
                while (e.list.size > 24) e.list.removeAt(0)
            }
            return s
        }
        val now = hit ?: if (waits) { e.job?.get(); look(read()) } else {
            if (e.job?.isDone != false) { val img = read(); e.job = worker.submit { runCatching { look(img) } } }
            CensorSight()
        }
        val recent = synchronized(e) { e.list.filter { abs(it.first - t) >= 0.5 / 30 } }
        return CensorSight.merged(now, t, recent)
    }

    /** The people or the main subject in the frame at `t`; null: not found out yet. */
    fun mask(key: String, kind: SubjectMask.Kind, t: Double, read: () -> RgbImage): FoundMask? {
        val s = subjects.getOrPut("$key|$kind") { Subject() }
        fun look(img: RgbImage) {
            // the people model remembers the frames before: start over after a jump
            if (s.matter == null || t < s.last - 1e-3 || t > s.last + 0.5) { s.matter?.close(); s.matter = Matter.open(context, kind) }
            s.last = t
            val m = s.matter!!.mask(img)
            synchronized(s) { s.found = FoundMask(img.w, img.h, m, ++count); s.at = t }
        }
        val same = synchronized(s) { s.found != null && abs(s.at - t) < 0.5 / 30 }
        if (!same) {
            if (waits) { s.job?.get(); if (synchronized(s) { abs(s.at - t) >= 0.5 / 30 || s.found == null }) runCatching { look(read()) } }
            else if (s.job?.isDone != false) { val img = read(); s.job = worker.submit { runCatching { look(img) } } }
        }
        return synchronized(s) { s.found }
    }

    private val waits: Boolean get() = !live || !HeavyFX.playing

    /** Something changed in the project: what was found before may be out of date. */
    fun reset() { eyes.clear(); subjects.values.forEach { it.at = -1.0; it.found = null } }

    fun release() {
        worker.shutdown()
        val open = subjects.values.mapNotNull { it.matter }
        subjects.clear(); eyes.clear()
        if (open.isNotEmpty()) Thread { runCatching { worker.awaitTermination(3, java.util.concurrent.TimeUnit.SECONDS) }; open.forEach { runCatching { it.close() } } }.start()
    }
}
