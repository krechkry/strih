// Ported from Bombocut/Engine/OverlayRenderer.swift (iOS 1.4): a picture layer's Mosaic and VHS on its own pixels,
// before it is placed (Camera Shake is in LayerPainter.paint). Mosaic: the picture scaled down to one pixel a block
// and back up without smoothing, made once per block size. VHS: the same GL pass as a clip's (ClipFXShader.VhsDraw)
// on the picture at most VHS_MAX pixels on its long side, read back into a bitmap every frame; it comes back upside
// down (GL's rows start at the bottom), so LayerPainter draws it flipped. Runs on the GL thread (LayerCompositor).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.opengl.GLES20
import android.opengl.GLUtils
import androidx.media3.common.util.GlUtil
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.FXKind
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

class PictureFX {
    private val mosaics = HashMap<String, Bitmap>()
    private var draw: ClipFXShader.VhsDraw? = null
    /** The picture VHS reads (uploaded once while it stays the same). */
    private var sourceOf: Bitmap? = null
    private var source: Bitmap? = null
    private var sourceTex = -1
    private var outTex = -1
    private var outFbo = -1
    private var outW = 0
    private var outH = 0
    private var out: Bitmap? = null
    private var buffer: ByteBuffer? = null
    private var failed = false

    /** The picture with its effect, and whether it is upside down. */
    fun apply(file: String, crop: CropRect?, b: Bitmap, fx: ClipFX, own: Double): Pair<Bitmap, Boolean> = when (fx.kind) {
        FXKind.mosaic -> mosaic(file, crop, b, fx) to false
        FXKind.vhs -> vhs(b, fx, own)?.let { it to true } ?: (b to false)
        FXKind.cameraShake -> b to false
    }

    private fun mosaic(file: String, crop: CropRect?, b: Bitmap, fx: ClipFX): Bitmap {
        val block = ClipPicture.mosaicBlock(fx, b.width.toDouble())
        if (block < 1.5) return b
        val key = "$file|${crop.hashCode()}|${b.width}x${b.height}|${(block * 10).roundToInt()}"
        mosaics[key]?.let { return it }
        if (mosaics.size > 4) { mosaics.values.forEach { it.recycle() }; mosaics.clear() }
        val sw = maxOf(1, (b.width / block).roundToInt())
        val sh = maxOf(1, (b.height / block).roundToInt())
        val small = Bitmap.createScaledBitmap(b, sw, sh, true)
        val big = Bitmap.createScaledBitmap(small, b.width, b.height, false)
        if (small !== b && small !== big) small.recycle()
        mosaics[key] = big
        return big
    }

    private fun vhs(b: Bitmap, fx: ClipFX, own: Double): Bitmap? {
        if (failed) return null
        return try {
            val src = if (sourceOf === b && source != null) source!! else {
                val long = maxOf(b.width, b.height)
                val s = if (long <= VHS_MAX) b else Bitmap.createScaledBitmap(b, maxOf(1, b.width * VHS_MAX / long),
                                                                              maxOf(1, b.height * VHS_MAX / long), true)
                if (sourceTex == -1) sourceTex = GlUtil.createTexture(s.width, s.height, false)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, sourceTex)
                GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, s, 0)
                GlUtil.checkGlError()
                if (source != null && source !== sourceOf) source?.recycle()
                sourceOf = b; source = s
                s
            }
            val w = src.width; val h = src.height
            if (outW != w || outH != h) {
                if (outFbo != -1) GlUtil.deleteFbo(outFbo)
                if (outTex != -1) GlUtil.deleteTexture(outTex)
                outTex = GlUtil.createTexture(w, h, false)
                outFbo = GlUtil.createFboForTexture(outTex)
                outW = w; outH = h
                out?.recycle()
                out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                buffer = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder())
            }
            val d = draw ?: ClipFXShader.VhsDraw().also { draw = it }
            GlUtil.focusFramebufferUsingCurrentContext(outFbo, w, h)
            d.draw(fx.vhsSettings, own, sourceTex, w, h, picture = true)
            val buf = buffer!!
            buf.clear()
            GLES20.glReadPixels(0, 0, w, h, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
            GlUtil.checkGlError()
            buf.position(0)
            out!!.copyPixelsFromBuffer(buf)
            out
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "picture VHS: ${e.message}")
            failed = true
            null
        }
    }

    /** On the GL thread, when the layers are let go. */
    fun release() {
        runCatching {
            draw?.release()
            if (sourceTex != -1) GlUtil.deleteTexture(sourceTex)
            if (outFbo != -1) GlUtil.deleteFbo(outFbo)
            if (outTex != -1) GlUtil.deleteTexture(outTex)
        }
        draw = null; sourceTex = -1; outTex = -1; outFbo = -1; outW = 0; outH = 0
        mosaics.values.forEach { it.recycle() }
        mosaics.clear()
        if (source !== sourceOf) source?.recycle()
        source = null; sourceOf = null
        out?.recycle(); out = null
    }

    companion object {
        /** VHS softens a picture anyway: it works on at most this many pixels on the long side (read back each frame). */
        const val VHS_MAX = 1280
    }
}
