// Port of Bombocut/Engine/MissingClip.swift: what plays where a clip's video isn't on this phone (a light project from
// an iPhone, or a file that's gone): a dark picture saying so, as long as the clip. The rest of the project still plays
// and exports. Missing sounds and video layers are left out.
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

object MissingClip {
    private const val prefix = "missing-v1-"
    private val lock = Mutex()

    /** The app's own helper videos among the media files (this one, the export's blank): never "unused videos". */
    fun isHelper(file: String) = file.startsWith(prefix) || file == Blank.file

    /** The stand-in's file name, one per app language (its text is in the picture). */
    fun name(text: String = loc("Clip missing")): String = prefix + text.map { it.code.toString(16) }.joinToString("").take(48) + ".mp4"

    fun isMissing(file: String): Boolean = !Paths.mediaFile(file).exists()

    /** Makes the stand-in video when the project needs it and it isn't there yet (once). */
    suspend fun prepare(context: Context, project: Project) {
        if (project.clips.none { isMissing(it.mediaFile) }) return
        lock.withLock {
            val out = Paths.mediaFile(name())
            if (out.exists() && out.length() > 0) return
            StillVideo.make(context, picture(loc("Clip missing")))?.renameTo(out)
        }
    }

    /** The project as it can play here: stand-ins for missing clips, no missing sounds or video layers. */
    fun fill(p: Project): Project {
        val stand = name()
        val known = HashMap<String, Boolean>()
        fun gone(f: String) = known.getOrPut(f) { isMissing(f) }
        val clips = if (p.clips.any { gone(it.mediaFile) }) p.clips.map { if (gone(it.mediaFile)) standIn(it, stand) else it } else p.clips
        val audio = if (p.audio.any { gone(it.file) }) p.audio.filterNot { gone(it.file) } else p.audio
        fun lost(k: OverlayKind) = k is OverlayKind.Video && gone(k.file)
        val overlays = if (p.overlays.any { lost(it.kind) }) p.overlays.filterNot { lost(it.kind) } else p.overlays
        return if (clips === p.clips && audio === p.audio && overlays === p.overlays) p else p.copy(clips = clips, audio = audio, overlays = overlays)
    }

    /**
     * The clip, playing the stand-in for as long as it lasts on the timeline (its look and transition stay). It has the
     * same spare footage around it as the clip had, so a transition takes the same time and nothing after it moves.
     */
    fun standIn(clip: Clip, file: String): Clip {
        val length = maxOf(0.1, clip.duration)
        val head = minOf(clip.headHandle, 5.0); val tail = minOf(clip.tailHandle, 5.0)
        val speed = minOf(1.0, StillVideo.length / (head + length + tail))
        return clip.copy(
            mediaFile = file, inPoint = head * speed, outPoint = (head + length) * speed, sourceDuration = (head + length + tail) * speed,
            speed = speed, outerSpeed = 1.0,   // its length is already counted in
            speedCurve = null, reversed = null, stack = null, still = false, aspect = 1.0, loop = null,
            keyframes = emptyList(), stabilization = null, tracking = null, mask = null, speech = null,
            smoothSlowMo = false, motionBlurOn = false,
        )
    }

    private fun picture(text: String): Bitmap {
        val side = 1080f
        val b = Bitmap.createBitmap(side.toInt(), side.toInt(), Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        c.drawColor(Color.rgb(23, 24, 27))
        val grey = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(140, 255, 255, 255) }
        // a film frame with a line through it, over the words
        val line = Paint(grey).apply { style = Paint.Style.STROKE; strokeWidth = 14f; strokeCap = Paint.Cap.ROUND }
        c.drawRoundRect(RectF(440f, 370f, 640f, 510f), 24f, 24f, line)
        c.drawLine(420f, 540f, 660f, 340f, line)
        val words = Paint(grey).apply { textSize = 64f; textAlign = Paint.Align.CENTER; typeface = Typeface.create("sans-serif", Typeface.BOLD) }
        while (words.measureText(text) > side - 120) words.textSize -= 2
        c.drawText(text, side / 2, side / 2 + 74, words)
        return b
    }
}

/** How many of the project's files aren't on this phone (Home says so; they play as a stand-in). */
val Project.missingFiles: Int get() = mediaFiles.count { MissingClip.isMissing(it) }
