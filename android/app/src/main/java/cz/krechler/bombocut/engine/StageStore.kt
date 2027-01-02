// What the Stage (the renderer of the whole picture) keeps on the graphics chip between frames: the frames the clips and
// video layers handed over (Taps), textures of texts and pictures, work textures and the effects' programs. All of it
// belongs to one built composition and lives on Media3's one GL thread.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.opengl.EGL14
import android.opengl.EGLContext
import android.opengl.GLES20
import android.opengl.GLUtils
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect

/** Work textures taken for a step and given back; what nobody takes for a while is let go. */
class GlPool(private val hdr: Boolean) {
    private class Entry(val t: GlPasses.Target, var last: Long)
    private val free = ArrayList<Entry>()
    private val used = ArrayList<GlPasses.Target>()
    private var frame = 0L

    fun get(w: Int, h: Int): GlPasses.Target {
        val i = free.indexOfLast { it.t.w == maxOf(1, w) && it.t.h == maxOf(1, h) }
        val t = if (i >= 0) free.removeAt(i).t else GlPasses.make(maxOf(1, w), maxOf(1, h), hdr)
        used.add(t)
        return t
    }

    /** Given back before the frame is done (another step may draw into it). */
    fun put(t: GlPasses.Target) { if (used.remove(t)) free.add(Entry(t, frame)) }

    /** Taken out of the pool for good (the caller lets it go itself). */
    fun keep(t: GlPasses.Target): GlPasses.Target { used.remove(t); return t }
    fun owns(t: GlPasses.Target): Boolean = used.any { it === t }
    fun giveBack(t: GlPasses.Target) { free.add(Entry(t, frame)) }

    fun frameDone() {
        frame++
        for (t in used) free.add(Entry(t, frame))
        used.clear()
        val old = free.filter { frame - it.last > 20 }
        for (e in old) { GlPasses.drop(e.t); free.remove(e) }
    }

    fun release() {
        for (e in free) GlPasses.drop(e.t)
        for (t in used) GlPasses.drop(t)
        free.clear(); used.clear()
    }
}

/**
 * The frames of the clips and video layers at their own size, as they come out of their own effects (TapEffect), until
 * the Stage has drawn the moment they belong to. Media3's compositor hands on its own picture only; the Stage draws from
 * these like the iPhone's compositor draws from its source frames.
 */
class Taps {
    class Slot(val key: Any, val target: GlPasses.Target, val us: Long, /** The footage's own size (the picture may be kept smaller). */ val srcW: Int, val srcH: Int)
    private val slots = ArrayList<Slot>()
    private val idle = ArrayList<GlPasses.Target>()
    private var lastDrawn = Long.MIN_VALUE

    /** A texture for the frame of `key` at `us`. */
    fun write(key: Any, us: Long, w: Int, h: Int, srcW: Int, srcH: Int, hdr: Boolean): GlPasses.Target {
        slots.filter { it.key == key && it.us == us }.forEach(::free)
        // back in time (a seek): what was ready for later moments would only take memory
        if (us < lastDrawn - 1_000_000) { slots.filter { it.us > us + 1_000_000 }.forEach(::free); lastDrawn = us }
        val mine = slots.filter { it.key == key }
        if (mine.size >= CAP) free(mine.maxBy { kotlin.math.abs(it.us - us) })
        val i = idle.indexOfLast { it.w == w && it.h == h }
        val t = if (i >= 0) idle.removeAt(i) else GlPasses.make(w, h, hdr)
        while (idle.size > 3) GlPasses.drop(idle.removeAt(0))
        slots.add(Slot(key, t, us, srcW, srcH))
        return t
    }

    /** The frame of `key` that shows at `us`: the last one that began by then. */
    fun at(key: Any, us: Long): Slot? = pick(slots.filter { it.key == key }, us) { it.us }

    /** The moment `us` is drawn: frames before the ones that show then aren't needed any more. */
    fun drawn(us: Long) {
        lastDrawn = us
        for ((_, mine) in slots.groupBy { it.key }) {
            val now = pick(mine, us) { it.us } ?: continue
            // a key whose frames ended a while ago is over (a photo or slow footage may hold one frame long)
            mine.filter { it.us < now.us }.forEach(::free)
        }
    }

    /** Only what the moment on the screen (`shown`, it may be drawn again) and the moments from `next` on can use stays. */
    fun trim(shown: Long?, next: Long?) {
        if (next == null) return
        for ((_, mine) in slots.groupBy { it.key }) {
            val now = shown?.let { pick(mine, it) { s -> s.us } }
            val from = pick(mine, next) { it.us } ?: continue
            mine.filter { it.us < from.us && it !== now }.forEach(::free)
        }
    }

    /** A jump in time: nothing kept is of any use. */
    fun clear() { slots.toList().forEach(::free); lastDrawn = Long.MIN_VALUE }

    /** Lets go of everything but `keys` (what still plays at or after the moment drawn). */
    fun keepOnly(keys: (Any) -> Boolean) { slots.filter { !keys(it.key) }.forEach(::free) }

    private fun free(s: Slot) { slots.remove(s); idle.add(s.target) }

    fun release() { for (s in slots) GlPasses.drop(s.target); for (t in idle) GlPasses.drop(t); forget() }
    fun forget() { slots.clear(); idle.clear(); lastDrawn = Long.MIN_VALUE }

    companion object {
        const val CAP = PreviewSteps.AHEAD + 3
        /** Two rolls round the same moment a little differently: a frame up to this much later still counts as begun. */
        const val SLACK = 6_000L

        fun <T> pick(all: List<T>, us: Long, at: (T) -> Long): T? =
            all.filter { at(it) <= us + SLACK }.maxByOrNull(at) ?: all.minByOrNull(at)
    }
}

/** Effects made for Media3's chain run by the Stage on its own textures; kept while used, made again when they change. */
class GlHost(private val context: Context, private val hdr: Boolean) {
    private class Entry(val desc: Any?, val program: BaseGlShaderProgram, var w: Int, var h: Int, var last: Long)
    private val entries = HashMap<Any, Entry>()
    private var frame = 0L

    /** Draws `src` (w x h) through the effect `make` gives into `to`. `key`: whose it is, `desc`: what it is made of. */
    fun run(gl: GlPasses, key: Any, desc: Any?, src: Int, w: Int, h: Int, us: Long, to: GlPasses.Target, make: () -> GlEffect) {
        var e = entries[key]
        if (e == null || e.desc != desc) {
            e?.program?.release()
            e = Entry(desc, make().toGlShaderProgram(context, hdr) as BaseGlShaderProgram, 0, 0, frame).also { entries[key] = it }
        }
        e.last = frame
        if (e.w != w || e.h != h) { e.program.configure(w, h); e.w = w; e.h = h }
        gl.focus(to.fbo, to.w, to.h)
        e.program.drawFrame(src, us)
        GlTidy.others()
    }

    fun frameDone() {
        frame++
        if (frame % 30 != 0L) return
        val old = entries.filterValues { frame - it.last > 90 }.keys
        for (k in old) entries.remove(k)?.program?.release()
    }

    fun release() { for (e in entries.values) e.program.release(); entries.clear() }
}

/** Bitmaps (texts, pictures, stickers, captions) and masks as textures, the bottom row first like every frame here. */
class GlBitmaps(private val gl: GlPasses, private val deep: Boolean, private val hdr: Boolean) {
    private class Entry(val t: GlPasses.Target, var last: Long)
    private val map = HashMap<Any, Entry>()
    private var frame = 0L
    /** Where pictures [0] and masks [1] go up. Never one for both: a graphics driver (the emulator's does) can go on reading
     *  a texture that held a mask as grey and solid, and texts and GIFs came out grey on a black box. */
    private val ups = intArrayOf(-1, -1)

    private fun upload(mask: Boolean = false, set: () -> Unit): Int {
        val k = if (mask) 1 else 0
        if (ups[k] < 0) {
            GLES20.glGenTextures(1, ups, k)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, ups[k])
            for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        }
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, ups[k])
        set()
        return ups[k]
    }

    /** The texture of the bitmap `make` gives, kept under `key` (the bitmap isn't asked for again while it is kept). */
    fun of(key: Any, make: () -> Bitmap?): GlPasses.Target? {
        map[key]?.let { it.last = frame; return it.t }
        val b = make() ?: return null
        val soft = if (b.config == Bitmap.Config.HARDWARE) b.copy(Bitmap.Config.ARGB_8888, false) else b
        val src = upload { GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, soft, 0) }
        return put(key, src, b.width, b.height, if (hdr) Ink.BITMAP_HDR else Ink.BITMAP, deep = hdr && deep)
    }

    /** A mask 0...1 (row 0 at the top) as red, green, blue and alpha alike. */
    fun mask(key: Any, w: Int, h: Int, make: () -> FloatArray): GlPasses.Target {
        map[key]?.let { it.last = frame; return it.t }
        val m = make()
        val b = java.nio.ByteBuffer.allocateDirect(w * h)
        for (v in m) b.put((v.coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte())
        b.position(0)
        val src = upload(mask = true) {
            GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, w, h, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, b)
        }
        return put(key, src, w, h, StageShaders.FLIP_MASK)
    }

    private fun put(key: Any, src: Int, w: Int, h: Int, fragment: String, deep: Boolean = false): GlPasses.Target {
        val t = GlPasses.make(w, h, deep)
        gl.pass(fragment, src, t)
        map[key] = Entry(t, frame)
        return t
    }

    fun frameDone() {
        frame++
        // what changes every frame (typing, a GIF, a mask) shouldn't pile up; a still layer keeps its texture
        val old = map.filterValues { frame - it.last > 12 }.keys
        for (k in old) map.remove(k)?.let { GlPasses.drop(it.t) }
    }

    fun release() {
        for (e in map.values) GlPasses.drop(e.t)
        map.clear()
        for (k in ups.indices) { if (ups[k] >= 0) GLES20.glDeleteTextures(1, ups, k); ups[k] = -1 }
    }
}

/**
 * Everything of one built composition on its GL context. The programs of the chain come and go (a one-roll project makes
 * them again at every cut), this stays; it is let go when the next composition starts on the same context (Media3 has no
 * callback for that), a context that is gone took its textures with it.
 */
class StageStore {
    val taps = Taps()
    private var context: EGLContext? = null
    private var users = 0
    private var tools: Tools? = null
    private var ticks: FrameTicks? = null

    /** The export's row of frames, one for all the clips. */
    fun ticks(fps: Double): FrameTicks = ticks ?: FrameTicks(fps).also { ticks = it }

    /** `deep`: work textures of half floats, like Core Image's: whiter than white survives until the last step (a
     *  vignette or a darker layer brings it back) and dark gradients stay smooth. `hdr`: the picture is in HLG (Ink). */
    class Tools(ctx: Context, val asked: Boolean, val hdr: Boolean) {
        val deep = asked && GlPasses.canBeDeep()
        val gl = GlPasses(deep)
        val pool = GlPool(deep)
        val host = GlHost(ctx, deep)
        val bitmaps = GlBitmaps(gl, deep, hdr)
        private var renderer: StageRenderer? = null
        /** The one that draws frames of this size (kept over the cuts of a one-roll project). */
        fun renderer(w: Int, h: Int, live: Boolean, make: () -> StageRenderer): StageRenderer =
            renderer?.takeIf { it.W == w && it.H == h && it.live == live } ?: make().also { renderer?.release(); renderer = it }

        fun release() { renderer?.release(); renderer = null; host.release(); bitmaps.release(); pool.release(); gl.release() }
    }

    /** On the GL thread: this context is the one to work on. */
    fun enter() {
        val now = EGL14.eglGetCurrentContext()
        if (context != now) { taps.forget(); tools = null; context = now }
        synchronized(waiting) {
            waiting.remove(this)
            val old = waiting.filter { it.context == now }
            waiting.removeAll(old.toSet())
            old.forEach { it.letGo() }
        }
        users++
    }

    fun leave() {
        users--
        if (users <= 0) synchronized(waiting) { if (this !in waiting) waiting.add(this); while (waiting.size > 4) waiting.removeAt(0) }
    }

    fun tools(ctx: Context, deep: Boolean, hdr: Boolean): Tools = tools?.takeIf { it.asked == deep && it.hdr == hdr } ?: Tools(ctx, deep, hdr).also { tools?.release(); tools = it }

    private fun letGo() { taps.release(); tools?.release(); tools = null; context = null }

    private companion object {
        /** Stores nobody draws from now, to be let go by the next one on their context. */
        val waiting = ArrayList<StageStore>()
    }
}
