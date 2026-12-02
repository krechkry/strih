// Ported from Bombocut/Model/FrameGuides.swift (iOS b0b0c78): composition guides over the preview (never exported).
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlin.math.abs

enum class FrameGuide(val title: String) {
    centerMark("Center mark"), centerCross("Center lines"), thirds("Thirds"), quarters("Quarters"),
    golden("Golden ratio"), diagonals("Diagonals"), safeAreas("Safe areas");

    /** The guide's lines inside a w x h box (y down), as x0, y0, x1, y1. */
    fun lines(w: Float, h: Float): List<FloatArray> {
        val out = mutableListOf<FloatArray>()
        fun v(f: Float) = out.add(floatArrayOf(w * f, 0f, w * f, h))
        fun hz(f: Float) = out.add(floatArrayOf(0f, h * f, w, h * f))
        fun rect(k: Float) {
            val dx = w * (1 - k) / 2; val dy = h * (1 - k) / 2
            out.add(floatArrayOf(dx, dy, w - dx, dy)); out.add(floatArrayOf(w - dx, dy, w - dx, h - dy))
            out.add(floatArrayOf(w - dx, h - dy, dx, h - dy)); out.add(floatArrayOf(dx, h - dy, dx, dy))
        }
        when (this) {
            centerMark -> {
                val arm = minOf(14f, minOf(w, h) * 0.06f)
                out.add(floatArrayOf(w / 2 - arm, h / 2, w / 2 + arm, h / 2)); out.add(floatArrayOf(w / 2, h / 2 - arm, w / 2, h / 2 + arm))
            }
            centerCross -> { v(0.5f); hz(0.5f) }
            thirds -> { v(1 / 3f); v(2 / 3f); hz(1 / 3f); hz(2 / 3f) }
            quarters -> for (f in listOf(0.25f, 0.5f, 0.75f)) { v(f); hz(f) }
            golden -> { val g = 0.381966f; v(g); v(1 - g); hz(g); hz(1 - g) }
            diagonals -> { out.add(floatArrayOf(0f, 0f, w, h)); out.add(floatArrayOf(w, 0f, 0f, h)) }
            safeAreas -> { rect(actionSafe); rect(titleSafe) }
        }
        return out
    }

    companion object {
        /** Broadcast safe areas: action safe keeps 90 % of the frame, title safe 80 %. */
        const val actionSafe = 0.9f
        const val titleSafe = 0.8f
    }
}

/** "Frame for": the shape of another delivery; what a crop to it would cut off is dimmed. */
enum class GuideFrame(val ratio: Double?, val title: String) {
    off(null, "Off"), scope(2.39, "2.39:1"), flat(1.85, "1.85:1"), wide(16.0 / 9, "16:9"), classic(4.0 / 3, "4:3"),
    square(1.0, "1:1"), portrait(4.0 / 5, "4:5"), vertical(9.0 / 16, "9:16");

    /** The biggest rectangle of this shape in the middle of w x h: left, top, width, height (null: off, or the
     *  canvas already has this shape). */
    fun rect(w: Double, h: Double): DoubleArray? {
        val a = ratio ?: return null
        if (w <= 0 || h <= 0) return null
        val canvas = w / h
        if (abs(canvas / a - 1) <= 0.01) return null
        val rw = if (canvas > a) h * a else w
        val rh = rw / a
        return doubleArrayOf((w - rw) / 2, (h - rh) / 2, rw, rh)
    }
}
