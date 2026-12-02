// Ported from Bombocut/Model/SafeZone.swift (iOS b0b0c78): where each app's buttons and texts cover a vertical video.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

enum class SafeZone(val title: String, val short: String) {
    off("No safe zone", "Off"), reels("Instagram Reels", "Reels"), tiktok("TikTok", "TikTok"),
    shorts("YouTube Shorts", "Shorts"), stories("Stories", "Stories");

    /** Covered margins on a 1080 x 1920 frame: top, bottom, left, right (pixels). */
    private val margins: DoubleArray?
        get() = when (this) {
            off -> null
            reels -> doubleArrayOf(220.0, 420.0, 35.0, 150.0)
            tiktok -> doubleArrayOf(250.0, 480.0, 60.0, 170.0)
            shorts -> doubleArrayOf(250.0, 470.0, 50.0, 190.0)
            stories -> doubleArrayOf(230.0, 300.0, 40.0, 40.0)
        }

    /** The area free of the app's buttons and texts on a canvas of w x h: left, top, right, bottom (null = off, or
     *  not a vertical video). The app's 9:16 screen is as wide as the canvas, centered. */
    fun rect(w: Double, h: Double): DoubleArray? {
        val m = margins ?: return null
        if (!fits(w, h)) return null
        val sh = w * 16 / 9
        val sy = (h - sh) / 2
        val k = w / 1080
        val l = m[2] * k; val t = sy + m[0] * k; val r = w - m[3] * k; val b = sy + sh - m[1] * k
        return doubleArrayOf(maxOf(0.0, l), maxOf(0.0, t), minOf(w, r), minOf(h, b))
    }

    companion object {
        /** The apps' layouts are for vertical videos only (9:16, 4:5, 3:4). */
        fun fits(w: Double, h: Double) = h > w * 1.01
        fun fits(aspect: Double) = aspect < 0.99
    }
}
