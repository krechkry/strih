// What feeds the Stage: the end of every clip's and video layer's own effects. The frame is put aside at its own size
// (Taps) and only a tiny blank picture goes on through Media3, which then has nothing to scale, blend or place.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Matrix
import android.opengl.GLES20
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import androidx.media3.effect.MatrixTransformation
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.Place
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/** The footage's own size, noted by the first effect of a chain that may shrink it. */
class SourceSize { @Volatile var w = 0; @Volatile var h = 0 }

/** How many canvas pixels one of a picture's (w x h) covers at most: how many of them are worth keeping. */
typealias Shown = (Int, Int) -> Double

/** The preview reads big footage at half its size from the start when it shows no more of it (once; TapEffect goes on). */
class EarlyShrink(private val note: SourceSize, private val shown: Shown) : MatrixTransformation {
    private val same = Matrix()
    override fun getMatrix(presentationTimeUs: Long): Matrix = same
    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        note.w = inputWidth; note.h = inputHeight
        return if (halvings(inputWidth, inputHeight, shown) > 0) half(inputWidth, inputHeight, 1) else Size(inputWidth, inputHeight)
    }

    companion object {
        /** How many times the footage is halved before it is put aside: while no more than half of it shows. The rest of
         *  the way down is the placement's, in one step like on iOS (StageShaders.ONE), so nothing is softened twice. */
        fun halvings(w: Int, h: Int, shown: Shown): Int {
            var k = shown(w, h) / MARGIN
            if (!k.isFinite() || k <= 0) return 0
            var n = 0
            while (k <= 0.5005 && n < 6 && min(w, h) shr (n + 1) >= 8) { k *= 2; n++ }
            return n
        }
        fun half(w: Int, h: Int, times: Int): Size = Size(max(2, (w + (1 shl times) - 1) shr times), max(2, (h + (1 shl times) - 1) shr times))

        /** The size worth keeping. */
        fun need(w: Int, h: Int, shown: Shown): Size = half(w, h, halvings(w, h, shown))

        private const val MARGIN = 1.1   // the shake's and an anamorphic bit

        private fun zoom(looks: List<Look>, z: AutoZoom?): Double =
            looks.maxOf { l -> l.transform.let { t -> abs(t.scale) * max(abs(t.sx), abs(t.sy)) * (if (t.has3D) 1.5 else 1.0) } } *
                (z?.let { max(1.0, max(it.start.zoom, it.end.zoom)) } ?: 1.0)

        /** In steps, so a growing picture asks for more pixels only now and then. */
        private fun stepped(k: Double): Double = if (k <= 0.01) 0.01 else 2.0.pow(ceil(log2(k) * 2 - 1e-6) / 2)

        /** The biggest a clip ever shows, times its fitted size (its own and its Stack's zoom counted). */
        fun zoom(c: Clip, stack: ClipStack?, canvas: Double): Double {
            val d = max(c.desqueeze ?: 1.0, 0.01)
            val k = zoom(c.keyframes.map { it.look } + c.look(c.inPoint), c.autoZoom) * (stack?.let { s -> max(1.0, zoom(s.keyframes.map { it.look } + s.look(0.0), s.autoZoom)) } ?: 1.0)
            val r = (c.aspect ?: canvas) / canvas
            return stepped(k) * (if (c.fill) max(r, 1 / r) else 1.0) * max(d, 1.0)
        }

        /** The same for a video layer in its own box. */
        fun zoom(o: Overlay, stack: ClipStack?): Double {
            val ts = o.keys.map { it.transform } + o.transform
            return stepped(ts.maxOf { t -> abs(t.scale) * max(abs(t.sx), abs(t.sy)) * (if (t.has3D) 1.5 else 1.0) } * (o.autoZoom?.let { max(1.0, max(it.start.zoom, it.end.zoom)) } ?: 1.0) *
                (stack?.let { s -> max(1.0, zoom(s.keyframes.map { it.look } + s.look(0.0), s.autoZoom)) } ?: 1.0))
        }

        /** A clip on a canvas W x H. */
        fun clip(c: Clip, stack: ClipStack?, W: Int, H: Int): Shown {
            val d = c.desqueeze ?: 1.0
            val k = zoom(c, stack, W.toDouble() / H)
            // (`zoom` counts Fill against the clip's shape; the fitted size here is the one that leaves bars)
            return { w, h -> Place.fit(w.toDouble(), h.toDouble(), W.toDouble(), H.toDouble(), false, d) * k * MARGIN }
        }

        /** A video layer in its own box. */
        fun layer(o: Overlay, stack: ClipStack?, W: Int, H: Int): Shown {
            val k = zoom(o, stack)
            val (bw, bh) = o.baseFraction(W.toDouble() / H)
            val d = max(o.desqueeze ?: 1.0, 0.01)
            return { w, h -> min(bw * W / (w * d), bh * H / h) * max(d, 1.0) * k * MARGIN }
        }
    }
}

/**
 * The preview's picture rows only: a clip almost never starts on a key frame, and Media3's player then ends the whole row
 * before it goes on with the next clip. With several rows that never comes (as soon as playback is a little late): the
 * compositor holds the row's last frames until the next clip's first one, and the picture stood still from the first
 * transition on. So the player is told every clip starts on a key frame, and the frames before the cut end here.
 */
class LeadIn(start: Double) : GlEffect {
    private val from = CompositionBuilder.us(start) - 1_000

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = object : androidx.media3.effect.PassthroughShaderProgram() {
        override fun queueInputFrame(glObjectsProvider: androidx.media3.common.GlObjectsProvider, inputTexture: androidx.media3.common.GlTextureInfo, presentationTimeUs: Long) {
            if (presentationTimeUs >= from) return super.queueInputFrame(glObjectsProvider, inputTexture, presentationTimeUs)
            inputListener.onInputFrameProcessed(inputTexture)
            inputListener.onReadyToAcceptInputFrame()
        }
    }
}

/** Puts the finished source frame aside under `key`. `footage`: the file the frames come from (a video). */
class TapEffect(private val store: StageStore, private val key: Any, private val note: SourceSize?, private val shown: Shown,
                private val footage: java.io.File? = null) : GlEffect {
    /** How big the footage's frames are as they are shown upright, null when it isn't a video or can't be read. */
    fun frameSize(): Size? = footage?.let(::sizeOf)?.takeIf { it.width > 0 }

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr)

    private inner class Program(private val hdr: Boolean) : BaseGlShaderProgram(hdr, 1) {
        private val gl = GlPasses(hdr)
        private var w = 0; private var h = 0
        private var size = Size(0, 0)
        // Media3 hands over light in an HDR export; the Stage works with the video's numbers
        private val numbers = if (hdr) Ink.fromLight(footage?.let { HdrExport.transferOf(it) }) else GlPasses.COPY
        private val deep = Media3Hooks.deep && footage != null && CameraVideo.deep(footage)

        init { store.enter() }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            size = EarlyShrink.need(w, h, shown)
            return Size(SIDE, SIDE)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val out = gl.bound()
            val sw = note?.w?.takeIf { it > 0 } ?: w; val sh = note?.h?.takeIf { it > 0 } ?: h
            val t = store.taps.write(key, presentationTimeUs, size.width, size.height, sw, sh, hdr || deep)
            val src = if (size.width == w && size.height == h) inputTexId else gl.shrink(inputTexId, w, h, size.width, size.height, "tap").tex
            gl.pass(numbers, src, t)
            blank(gl, out)
        }

        override fun release() { super.release(); gl.release(); store.leave() }
    }

    companion object {
        private val sizes = java.util.concurrent.ConcurrentHashMap<String, Size>()
        /** The size of a video's frames upright (0 x 0: it can't be read). */
        fun sizeOf(f: java.io.File): Size = sizes.getOrPut(f.path) { read(f) }
        private fun read(f: java.io.File): Size = runCatching {
            val r = android.media.MediaMetadataRetriever()
            try {
                r.setDataSource(f.path)
                fun n(k: Int) = r.extractMetadata(k)?.toIntOrNull() ?: 0
                val w = n(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH); val h = n(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                if (n(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0) Size(h, w) else Size(w, h)
            } finally { r.release() }
        }.getOrDefault(Size(0, 0))

        /** The blank picture's side: every input has it, all the time (a change of size rebuilds Media3's textures). */
        const val SIDE = 64

        internal fun blank(gl: GlPasses, out: Int) {
            gl.focus(out, SIDE, SIDE)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        }
    }
}
