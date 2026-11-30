// Ported from Bombocut/Engine/CompositionBuilder.swift (iOS ad3827a), on Media3 instead of AVFoundation.
// iOS inserts one time-scaled piece per Retime segment; Media3 takes the same pieces as a SpeedProvider.
// Covered so far: clips in order, trims, constant speed and speed curves (pitch kept or not), clip volume and
// sound fades, the clip's placement (ClipPicture: crop, fit / fill, transform, keyframes, opacity, background), the look and filter (ClipColor, keyframed colors too), text layers and captions (TextLayer), transitions
// (A / B rolls with every iOS shape: fade, slides, zooms, pop), video layers as their own compositor inputs
// (placement, keyframes, animations, speed, volume), photos and freeze frames as pictures (StillClip.kt). Not yet:
// video layers' look / crop / mask / blend mode, motion blur in transitions. Sound items: soundSequences. Speech
// (Remove noise): a clip's cleaned sound plays on its own audio row (speechSequences) and the clip itself is silent,
// a sound item plays its cleaned file instead of its own (SpeechCleanup.kt). Stacks: their speed is in each clip's
// Retime (outerSpeed), their volume and fades go onto their clips (withStackSound), their own layer is drawn on each
// of their clips and their layers (StackLayer.kt).
@file:OptIn(androidx.media3.common.util.UnstableApi::class, androidx.media3.common.util.ExperimentalApi::class)
package cz.krechler.bombocut.engine

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.OverlaySettings
import androidx.media3.common.VideoCompositorSettings
import androidx.media3.common.util.Size
import androidx.media3.common.SpeedParameters
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.GainProcessor
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Fade
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.keepsPitch
import cz.krechler.bombocut.model.soundFades
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.Retime
import cz.krechler.bombocut.model.withStackSound
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong

object CompositionBuilder {
    /** Real transition blends (two rolls and the compositor); see build(). */
    private const val BLENDS = true

    fun us(seconds: Double): Long = (seconds * 1_000_000).roundToLong()

    /**
     * The clip's Retime as a Media3 SpeedProvider. Media3 asks with media time measured from the clip's in point
     * (SpeedChangingMediaSource subtracts the clipping start), which is exactly `src0 - inPoint` of our pieces.
     * Returns null at plain 1x (no speed stage at all, like iOS inserting without scaling).
     */
    fun speedProvider(rt: Retime, inPoint: Double): SpeedProvider? {
        if (rt.segs.size == 1 && abs(rt.speed(0.0) - 1) < 1e-6) return null
        val starts = rt.segs.map { us(it.src0 - inPoint) }
        val speeds = rt.segs.map { (it.srcLen / maxOf(it.outLen, 1e-12)).toFloat() }
        return object : SpeedProvider {
            private fun index(timeUs: Long): Int {
                var lo = 0; var hi = starts.size - 1
                while (lo < hi) { val mid = (lo + hi + 1) / 2; if (starts[mid] <= timeUs) lo = mid else hi = mid - 1 }
                return lo
            }
            override fun getSpeed(timeUs: Long): Float = speeds[index(maxOf(0, timeUs))]
            override fun getNextSpeedChangeTimeUs(timeUs: Long): Long {
                val i = index(maxOf(0, timeUs))
                return if (i + 1 < starts.size) starts[i + 1] else C.TIME_UNSET
            }
        }
    }

    /** Volume and the sound fades (Swift: volume ramps on the audio mix), on timeline time after the speed change. */
    fun gain(volume: Double, fades: Pair<Double, Double>, length: Double): AudioProcessor? {
        if (abs(volume - 1) < 1e-4 && fades.first < 0.01 && fades.second < 0.01) return null
        return GainProcessor(gainProvider(volume, fades, length))
    }

    fun gainProvider(volume: Double, fades: Pair<Double, Double>, length: Double): GainProcessor.GainProvider {
        return (object : GainProcessor.GainProvider {
            override fun getGainFactorAtSamplePosition(samplePosition: Long, sampleRate: Int): Float {
                val t = samplePosition.toDouble() / sampleRate
                return (volume * Fade.gain(t, length, fades)).toFloat().coerceIn(0f, 1f)
            }
            /**
             * GainProcessor asks only where the gain is exactly 1 and copies up to the answer: answering the same
             * position there made it loop forever (the first sample of a fade-out, or a volume over 100 % clamped
             * to 1), freezing the preview and the export. A unity sample always moves on by at least one.
             */
            override fun isUnityUntil(samplePosition: Long, sampleRate: Int): Long {
                if (getGainFactorAtSamplePosition(samplePosition, sampleRate) != 1f) return samplePosition
                if (fades.second < 0.01) return C.TIME_END_OF_SOURCE
                return maxOf(samplePosition + 1, ((length - fades.second) * sampleRate).toLong())
            }
        })
    }

    /**
     * One clip. `head` / `tail`: output seconds left off its start / end. Until transitions blend on Android, a
     * transition is a cut in its middle: each clip gives up half the overlap, so every clip, text, caption and
     * sound still sits where the timeline (and the iPhone) has it.
     */
    /**
     * `at`: where the item's first frame is in the composition (its sequence); `lead` / `trail`: how much of `c` is
     * a transition's handle (the roll path); `background`: the project's background behind the placed clip.
     */
    /**
     * `soundOnly`: the item is only the sound, read from this file (the clip's cleaned speech, same timing as its
     * video). Otherwise a clip whose cleaned speech is ready is silent: that sound plays on a row of its own.
     */
    fun item(c: Clip, width: Int, height: Int, head: Double = 0.0, tail: Double = 0.0, fades: Pair<Double, Double>? = null,
             removeVideo: Boolean = false, at: Double = 0.0, lead: Double = 0.0, trail: Double = 0.0,
             background: List<Double>? = null, stillFps: Int = 30, soundOnly: java.io.File? = null,
             roll: ((Double) -> RollPose)? = null, stack: StackSpan? = null, inStack: (Double) -> Boolean = { false },
             sides: List<CutStyleShader.Side> = emptyList(), preview: Boolean = true): EditedMediaItem {
        val rt = c.retime
        val h = head.coerceIn(0.0, maxOf(0.0, rt.outDuration - 0.05))
        val t = tail.coerceIn(0.0, maxOf(0.0, rt.outDuration - h - 0.05))
        val start = if (h > 0) rt.source(h) else c.inPoint
        val end = if (t > 0) rt.source(rt.outDuration - t) else c.outPoint
        val length = rt.outDuration - h - t
        android.util.Log.i("Bombocut", "clip ${c.id}: source ${start}..${end}, plays ${length} s (head $h, tail $t)")
        // the look first (on the clip's own picture, like iOS), then placed on the canvas (crop, fit / fill, transform,
        // keyframes, opacity, over the background: ClipPicture); a disabled clip is black (ClipOff)
        // a clip in a Stack: the Stack's colors after its own, the Stack's placement after its own (StackLayer.kt);
        // then the clip's effect on its finished picture (VHS; Camera Shake and Mosaic are in ClipPicture) and its
        // transitions' looks (CutStyleShader)
        val bg = background?.takeIf { it.size >= 3 } ?: listOf(0.0, 0.0, 0.0)
        val vhs = c.fx?.takeIf { it.kind == FXKind.vhs && !c.isOff }?.let { ClipFXShader.vhs(it.vhsSettings, at - h + lead) }
        val video = if (soundOnly != null) emptyList() else listOfNotNull(ClipOff.picture(c) ?: ClipColor.effect(c, at - h),
                                  if (ClipOff.picture(c) == null) stack?.let { ClipColor.stack(it) } else null,
                                  ClipPicture.effect(c, width, height, at = at, head = h, lead = lead, trail = trail, background = background,
                                                     roll = roll, stack = stack, inStack = inStack, preview = preview),
                                  // the subject mask on the placed picture (iOS: found on the canvas)
                                  SubjectMaskEffect.effect(c.id, c.mask).takeIf { ClipOff.picture(c) == null },
                                  vhs, CutStyleShader.effect(sides, bg, preview))
        // a photo or a freeze frame: its picture at the project's frame rate (StillClip.kt)
        if (!removeVideo && soundOnly == null) stillPicture(c)?.let { return stillItem(c, it, length, stillFps, video) }
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(soundOnly ?: Paths.mediaFile(c.mediaFile)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionUs(us(start))
                    .setEndPositionUs(us(end))
                    .build()
            )
            .build()
        // a disabled clip keeps its place but is silent (ClipOff)
        val cleanedElsewhere = soundOnly == null && cleanedSpeech(c) != null
        // a file without sound (a reversed copy) says so: its row then plays silence there (the export stopped on
        // it otherwise, SequenceAssetLoader finding no sound to go on with)
        val silent = soundOnly == null && !removeVideo && !hasSound(c.mediaFile)
        val audio = if (silent) emptyList() else listOfNotNull(gain(if (cleanedElsewhere) 0.0 else ClipOff.volume(c), fades ?: c.fades, length))
        // CompositionPlayer needs the whole file's length up front (Swift: the asset's time range)
        val b = EditedMediaItem.Builder(media).setEffects(Effects(audio, video))
            .setDurationUs(us(c.sourceDuration))
        speedProvider(rt, start)?.let { b.setSpeed(SpeedParameters(it, c.pitchCorrect)) }
        if (removeVideo || soundOnly != null) b.setRemoveVideo(true)
        if (silent) b.setRemoveAudio(true)
        return b.build()
    }

    /** The clip's cleaned speech file when it's made and the clip plays sound (not off, not a photo). */
    fun cleanedSpeech(c: Clip): java.io.File? = if (c.isOff || c.still) null else SpeechCleanup.readyFile(c)

    /** One clip's cleaned speech: where it starts on the timeline, and the sound-only item. */
    class SpeechPiece(val start: Double, val length: Double, val item: EditedMediaItem)

    /** The cleaned speech pieces as audio-only rows (pieces that overlap, in a transition, go on separate rows). */
    fun speechSequences(pieces: List<SpeechPiece>): List<EditedMediaItemSequence> {
        val rows = mutableListOf<MutableList<SpeechPiece>>()
        for (q in pieces.sortedBy { it.start }) {
            val row = rows.firstOrNull { it.last().let { l -> l.start + l.length } <= q.start + 1e-6 }
            if (row != null) row.add(q) else rows.add(mutableListOf(q))
        }
        return rows.map { row ->
            val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
            var t = 0.0
            for (q in row) {
                if (q.start - t > 0.001) b.addGap(us(q.start - t))
                b.addItem(q.item)
                t = q.start + q.length
            }
            b.build()
        }
    }

    /** A constant speed as a provider (sounds have one speed, no curves). */
    private fun constantSpeed(speed: Float) = object : SpeedProvider {
        override fun getSpeed(timeUs: Long): Float = speed
        override fun getNextSpeedChangeTimeUs(timeUs: Long): Long = C.TIME_UNSET
    }

    /**
     * `seconds` of nothing on a video input: the black filler clip, at the input's size, silent. Not Media3 gaps:
     * a gap switches the input to 16 x 16 blank frames, which rebuilds its texture pool while the compositor still
     * holds its frames, and another input's picture then showed up in them (a layer showing the clip under it,
     * transitions flickering between mixed and unmixed frames).
     */
    private fun fill(b: EditedMediaItemSequence.Builder, seconds: Double, w: Int, h: Int, clear: Boolean = false) {
        val f = Paths.filler
        if (f == null || seconds < 0.05) { if (seconds > 0.001) b.addGap(us(seconds)); return }
        var left = seconds
        while (left > 0.001) {
            // pieces of the 2 s filler, never a sliver at the end
            val len = if (left <= 2.0) left else if (left < 2.1) left / 2 else 2.0
            val media = MediaItem.Builder().setUri(Uri.fromFile(f))
                .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setStartPositionUs(0).setEndPositionUs(us(len)).build())
                .build()
            // a video layer's row: see-through where the layer isn't (its tile in the compositor stays empty)
            val video = listOfNotNull(Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP),
                                      if (clear) ClipPicture.clear() else null)
            b.addItem(EditedMediaItem.Builder(media).setEffects(Effects(emptyList(), video)).setDurationUs(us(2.0)).build())
            left -= len
        }
    }

    private val sound = HashMap<String, Boolean>()

    /** Whether the media file has a sound track (a reversed copy has none), asked once per file. */
    fun hasSound(file: String): Boolean = synchronized(sound) {
        sound.getOrPut(file) {
            runCatching {
                val x = android.media.MediaExtractor()
                try {
                    x.setDataSource(Paths.mediaFile(file).path)
                    (0 until x.trackCount).any { x.getTrackFormat(it).getString(android.media.MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                } finally { x.release() }
            }.getOrDefault(true)
        }
    }

    /** One sound item (music, a voice-over, sound from a video), its own volume and fades, pitch kept. */
    /**
     * Auto Mix ducked this sound under speech: one envelope of its volume, fades and ducks (iOS VolumeEnvelope as
     * volume ramps), read sample by sample. Positions count from the item's start on the timeline.
     */
    fun envelopeGain(points: List<Pair<Double, Double>>, start: Double): AudioProcessor = GainProcessor(object : GainProcessor.GainProvider {
        override fun getGainFactorAtSamplePosition(samplePosition: Long, sampleRate: Int): Float =
            cz.krechler.bombocut.model.VolumeEnvelope.at(points, start + samplePosition.toDouble() / sampleRate).toFloat().coerceIn(0f, 1f)
        override fun isUnityUntil(samplePosition: Long, sampleRate: Int): Long {
            if (getGainFactorAtSamplePosition(samplePosition, sampleRate) != 1f) return samplePosition
            // flat at 1 until the next breakpoint (always at least one sample on)
            val t = start + samplePosition.toDouble() / sampleRate
            val next = points.firstOrNull { it.first > t + 1e-9 } ?: return C.TIME_END_OF_SOURCE
            return maxOf(samplePosition + 1, ((next.first - start) * sampleRate).toLong())
        }
    })

    fun soundItem(a: AudioItem, length: Double, duck: cz.krechler.bombocut.model.AutoMixDuck? = null): EditedMediaItem {
        // Remove noise: the cleaned file once it's made (same timing as the file, reversed with it)
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(SpeechCleanup.readyFile(a) ?: Paths.mediaFile(a.file)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionUs(us(a.inPoint))
                    .setEndPositionUs(us(minOf(a.sourceDuration, a.inPoint + length * a.speed)))
                    .build()
            )
            .build()
        val audio = if (duck != null && duck.spans.isNotEmpty()) {
            val f = a.fades
            listOf(envelopeGain(cz.krechler.bombocut.model.VolumeEnvelope.points(a.start, a.start + length, a.volume,
                f.first, f.second, duck.spans, duck.depthDB), a.start))
        } else listOfNotNull(gain(a.volume, a.fades, length))
        val b = EditedMediaItem.Builder(media).setRemoveVideo(true).setEffects(Effects(audio, emptyList()))
            .setDurationUs(us(a.sourceDuration))
        if (abs(a.speed - 1) > 1e-4) b.setSpeed(SpeedParameters(constantSpeed(a.speed.toFloat()), true))
        return b.build()
    }

    /**
     * The sounds as audio-only sequences: overlapping sounds go on separate rows (Media3 plays a sequence one item
     * after another), gaps fill the time between them. Nothing plays past the end of the video.
     */
    fun soundSequences(project: Project): List<EditedMediaItemSequence> {
        val total = project.duration
        val rows = mutableListOf<MutableList<AudioItem>>()
        // a disabled sound keeps its place on the timeline but plays nothing (iOS skips it)
        for (a in project.audio.filter { !it.isOff && it.start < total - 0.01 && it.duration > 0.01 }.sortedBy { it.start }) {
            val row = rows.firstOrNull { it.last().end <= a.start + 1e-6 }
            if (row != null) row.add(a) else rows.add(mutableListOf(a))
        }
        return rows.map { row ->
            val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
            var t = 0.0
            for (a in row) {
                if (a.start - t > 0.001) b.addGap(us(a.start - t))
                val length = minOf(a.duration, total - a.start)
                b.addItem(soundItem(a, length, project.autoMix?.duck(a.id)))
                t = a.start + length
            }
            b.build()
        }
    }

    /**
     * Where a clip plays when transitions blend (Swift: `Placed` in CompositionBuilder.build): its roll, its
     * timeline start and the clip itself with the handles a transition uses (footage past its ends). `window`:
     * length of the transition it comes in with (0: none). `fades`: the sound's ramps, the transition's window
     * in place of the clip's own fade on a side that blends (iOS: volume ramps across the overlap).
     */
    data class Placed(val k: Int, val clip: Clip, val start: Double, val roll: Int, val window: Double, val fades: Pair<Double, Double>) {
        val end: Double get() = start + clip.duration
    }

    /**
     * The clips on two rolls like an editor's A and B tracks: a transition always moves to the other roll (iOS
     * `lane = 1 - lane`). Media3 draws roll A on top and can't change that per frame; only Pop needs the clip
     * coming in on top, so each chain of transitions starts on the roll that puts most Pops' incoming clip on A.
     */
    fun placeRolls(project: Project): List<Placed> {
        val n = project.clips.size
        val windows = (0 until n).map { k -> if (k == 0) 0.0 else project.cutShape(k).let { it.shrink + it.tail + it.head } }
        val blended = windows.map { it > 0.001 }
        val roll = IntArray(n)
        var k = 0
        while (k < n) {
            var e = k
            while (e + 1 < n && blended[e + 1]) e++
            fun pops(p: Int) = (k + 1..e).count { j -> project.clips[j].cut?.kind == MotionAnim.pop && (p + j - k) % 2 == 0 }
            val p = if (pops(1) > pops(0)) 1 else 0
            for (j in k..e) roll[j] = (p + j - k) % 2
            k = e + 1
        }
        val out = ArrayList<Placed>(n)
        for (j in 0 until n) {
            val c = project.clips[j]
            val head = if (blended[j]) project.cutShape(j).head else 0.0
            val tail = if (j + 1 < n && blended[j + 1]) project.cutShape(j + 1).tail else 0.0
            val clip = c.withHandles(head, tail)
            val before = out.lastOrNull()
            val start = when {
                before == null -> 0.0
                blended[j] -> maxOf(before.start, before.end - windows[j])
                else -> before.end
            }
            val fadeIn = if (blended[j]) windows[j] else c.fades.first
            val fadeOut = if (j + 1 < n && blended[j + 1]) windows[j + 1] else c.fades.second
            out.add(Placed(j, clip, start, roll[j], if (blended[j]) windows[j] else 0.0, fadeIn to fadeOut))
        }
        return out
    }

    /**
     * Each roll as one sequence: its clips at their timeline starts with the filler between, both rolls to the very
     * end (a roll ending early made the compositor fail when a last frame of it still came in). The filler is video,
     * so every roll also starts with video, which Transformer needs to composite.
     */
    /** The cleaned speech of the placed clips (their handles and transition ramps like their pictures' rolls). */
    private fun rollSpeech(project: Project, placed: List<Placed>): List<SpeechPiece> = placed.mapNotNull { q ->
        val f = cleanedSpeech(q.clip) ?: return@mapNotNull null
        SpeechPiece(q.start, q.clip.duration, item(q.clip, 16, 16, fades = q.fades, soundOnly = f))
    }

    private fun rolls(project: Project, placed: List<Placed>, width: Int, height: Int, stillFps: Int = 30,
                      stacks: Map<java.util.UUID, StackSpan> = emptyMap(), preview: Boolean = true): List<Pair<Int, EditedMediaItemSequence>> {
        val total = placed.last().end
        return (0..1).filter { r -> placed.any { it.roll == r } }.map { r -> r to run {
            val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO))
            var t = 0.0
            for (q in placed) {
                if (q.roll != r) continue
                // the transitions in and out of this clip whose other clip is in the same Stack (timeline seconds)
                val sid = stacks[project.clips[q.k].id]?.stack?.id
                val inside = if (sid == null) emptyList() else listOfNotNull(
                    q.takeIf { it.window > 0.001 && it.k > 0 && stacks[project.clips[it.k - 1].id]?.stack?.id == sid }?.let { it.start to it.start + it.window },
                    placed.getOrNull(q.k + 1)?.takeIf { it.window > 0.001 && stacks[project.clips[it.k].id]?.stack?.id == sid }?.let { it.start to it.start + it.window })
                fill(b, q.start - t, width, height)
                // the clip's own part inside the one with handles (its look and animation run on that)
                val own = project.clips[q.k]
                val lead = maxOf(0.0, q.clip.retime.local(own.inPoint))
                val trail = maxOf(0.0, q.clip.duration - q.clip.retime.local(own.outPoint))
                b.addItem(item(q.clip, width, height, fades = q.fades, at = q.start, lead = lead, trail = trail,
                               background = project.background, stillFps = stillFps,
                               roll = { t -> rollPose(placed, project, r, t) }, stack = stacks[own.id],
                               inStack = { t -> inside.any { (a, b) -> t >= a - 1e-4 && t < b } }, sides = sides(project, placed, q),
                               preview = preview))
                t = q.end
            }
            fill(b, total - t, width, height)
            b.build()
        } }
    }

    /** The transitions clip q takes part in: the one it comes in with and the one it goes out with. */
    fun sides(project: Project, placed: List<Placed>, q: Placed): List<CutStyleShader.Side> {
        val out = ArrayList<CutStyleShader.Side>(2)
        if (q.k > 0 && q.window > 0.001) project.clips[q.k].cut?.let { out.add(CutStyleShader.Side(q.start, q.window, it, true)) }
        placed.getOrNull(q.k + 1)?.takeIf { it.window > 0.001 }?.let { n ->
            project.clips[n.k].cut?.let { out.add(CutStyleShader.Side(n.start, n.window, it, false)) }
        }
        return out
    }

    /**
     * How one roll shows at one moment: opacity, offset (canvas fractions, + = right / down) and scale; `shutter`:
     * a zoom, slide or pop's motion blur (degrees, 0: none), drawn by ClipPicture.
     */
    data class RollPose(val alpha: Double, val dx: Double = 0.0, val dy: Double = 0.0, val scale: Double = 1.0, val rotation: Double = 0.0,
                        val shutter: Double = 0.0)

    /**
     * Roll `roll` at timeline time t. In a transition: the iOS poses (CutTransition.poses) of the clip going out
     * and the one coming in. Roll A is always drawn over B, so when the incoming clip is on B its opacity is
     * moved onto the outgoing clip above it (A at 1 - e over B at 1 shows the same mix as B at e over A); slides
     * don't overlap, so they keep their own. Outside transitions: the clip's roll shows, the other is hidden.
     */
    fun rollPose(placed: List<Placed>, project: Project, roll: Int, t: Double): RollPose {
        for (q in placed) {
            if (q.window <= 0.001 || q.k == 0 || t < q.start - 1e-6 || t >= q.start + q.window) continue
            val cut = project.clips[q.k].cut ?: continue
            val (o, i) = cut.rollPoses(t - q.start, q.window)
            val outRoll = placed[q.k - 1].roll
            val slide = cut.style == null &&
                cut.kind in setOf(MotionAnim.slideLeft, MotionAnim.slideRight, MotionAnim.slideUp, MotionAnim.slideDown)
            // a glitch: both clips show in full, each draws only its own rows (CutStyleShader)
            val incomingOnTop = q.roll == 0 || slide || cut.style?.kind == cz.krechler.bombocut.model.CutStyleKind.glitch
            val blur = if (cut.moves) cut.shutterAngle else 0.0
            return when (roll) {
                q.roll -> RollPose(if (incomingOnTop) i.opacity else if (i.opacity > 0) 1.0 else 0.0, i.dx, i.dy, i.scale, shutter = blur)
                outRoll -> RollPose(if (incomingOnTop) o.opacity else o.opacity * (1 - i.opacity), o.dx, o.dy, o.scale, shutter = blur)
                else -> RollPose(0.0)
            }
        }
        val q = placed.lastOrNull { t >= it.start - 1e-6 } ?: placed.first()
        return RollPose(if (q.roll == roll) 1.0 else 0.0)
    }

    /** Video layers that play over the clips, top first (the last in the project's list is drawn on top, like TextLayer). */
    fun videoLayers(project: Project): List<Overlay> {
        val total = project.duration
        return project.overlays.filter { it.kind is OverlayKind.Video && !it.isOff && it.start < total - 0.01 && it.duration > 0.01 }.asReversed()
    }

    /**
     * A video layer's frames are canvas-size, the video fitted in (Presentation): frames smaller than the output
     * came out empty in the compositor on the emulator. Its box at scale 1 (Overlay.baseFraction, 70 % of the fit)
     * is then this share of the canvas-size frame, applied as the compositor's scale.
     */
    private fun layerSize(o: Overlay, w: Int, h: Int): Pair<Int, Int> = w to h

    fun layerBase(o: Overlay, canvasAspect: Double): Double {
        val (bw, bh) = o.baseFraction(canvasAspect)
        val r = maxOf(o.aspect ?: 1.0, 0.0001) / maxOf(canvasAspect, 0.0001)
        return maxOf(bw / minOf(1.0, r), bh / minOf(1.0, 1 / r))
    }

    private fun layerItem(o: Overlay, file: String, sourceDuration: Double, from: Double, to: Double, lw: Int, lh: Int,
                          volume: Double, length: Double, speed: SpeedProvider?, color: androidx.media3.common.Effect?, live: Boolean,
                          stack: StackSpan? = null): EditedMediaItem {
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(Paths.mediaFile(file)))
            .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setStartPositionUs(us(from)).setEndPositionUs(us(to)).build())
            .build()
        // its volume and (iOS 1.4) its sound's fades
        val audio = listOfNotNull(gain(volume, o.soundFades, length))
        // the layer's Adjust and filter on its own picture first (ClipColor), then cropped and placed on a
        // see-through canvas (ClipPicture.layer); its opacity and blend mode: LayerCompositor
        // its effect: VHS on its own picture first (Camera Shake and Mosaic: ClipPicture.layer)
        val vhs = o.fx?.takeIf { it.kind == FXKind.vhs }?.let { ClipFXShader.vhs(it.vhsSettings, o.start) }
        val video = listOfNotNull(color, vhs, ClipPicture.layer(o, lw, lh, live, stack))
        val b = EditedMediaItem.Builder(media).setEffects(Effects(audio, video)).setDurationUs(us(sourceDuration))
        // Keep pitch off (iOS 1.4): the pitch follows the speed
        speed?.let { b.setSpeed(SpeedParameters(it, o.keepsPitch)) }
        return b.build()
    }

    /**
     * One video layer as its own compositor input: the filler until it starts (Transformer also wants every input
     * to start with video), the layer at its time with its speed (or speed curve) and volume, then the filler to the
     * end. A layer starting in the first 50 ms starts that much earlier in its footage instead.
     */
    private fun layerSequence(o: Overlay, total: Double, width: Int, height: Int, live: Boolean, stack: StackSpan? = null): EditedMediaItemSequence {
        val v = o.kind as OverlayKind.Video
        val (lw, lh) = layerSize(o, width, height)
        val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO))
        val length = minOf(o.duration, total - o.start)
        var t = 0.0
        var lead = 0.0
        if (o.start >= 0.05) {
            fill(b, o.start, lw, lh, clear = true)
            t = o.start
        } else lead = o.start
        val rt = o.curveRetime
        if (rt != null) {
            val from = v.inPoint
            val to = rt.source(rt.local(v.inPoint) + length)
            b.addItem(layerItem(o, v.file, v.sourceDuration, from, to, lw, lh, o.volume, length, speedProvider(rt, from), ClipColor.layer(o, width.toDouble() / height), live, stack))
        } else {
            val from = maxOf(0.0, v.inPoint - lead * o.speed)
            val to = minOf(v.sourceDuration, v.inPoint + length * o.speed)
            val sp = if (abs(o.speed - 1) > 1e-4) constantSpeed(o.speed.toFloat()) else null
            b.addItem(layerItem(o, v.file, v.sourceDuration, from, to, lw, lh, o.volume, length + lead, sp, ClipColor.layer(o, width.toDouble() / height), live, stack))
        }
        t += length + lead
        fill(b, total - t, lw, lh, clear = true)
        return b.build()
    }

    /** Where a video layer is at timeline time t (TextLayer's placement): offset from the center, scale, turn. */
    fun layerPose(o: Overlay, t: Double, canvasAspect: Double = 9.0 / 16): RollPose {
        if (t < o.start - 1e-4 || t >= o.end) return RollPose(0.0)
        val (tr, opacity) = o.pose(t)
        val a = o.anim.pose(t - o.start, o.duration)
        return RollPose(opacity * a.opacity, tr.x + a.dx, tr.y + a.dy, tr.scale * a.scale * layerBase(o, canvasAspect), tr.rotation)
    }

    /**
     * The compositor's side: inputs are the video layers (top first), then the clip rolls. The compositor only packs
     * them into tiles of one big frame (Tiles): both rolls in tile 0 (a roll's transition move is drawn by its own
     * shader, the compositor mixes their opacity), each video layer alone in its own tile, already placed. The
     * layers are then mixed onto the clips in the project's order, with their blend modes, by LayerCompositor.
     */
    private class Layout(private val project: Project, private val placed: List<Placed>, private val layers: List<Overlay>,
                         private val rollOf: List<Int>, private val tiles: Tiles) : VideoCompositorSettings {
        override fun getOutputSize(inputSizes: List<Size>): Size = Size(tiles.width, tiles.height)

        private var logged = 0

        override fun getOverlaySettings(inputId: Int, presentationTimeUs: Long): OverlaySettings {
            val t = presentationTimeUs / 1_000_000.0
            val layer = inputId < layers.size
            val alpha = if (layer) 1.0 else rollPose(placed, project, rollOf.getOrElse(inputId - layers.size) { 0 }, t).alpha
            val tile = if (layer) inputId + 1 else 0
            val (ax, ay) = tiles.anchor(tile)
            if (!layer && alpha > 0.01 && alpha < 0.99 && logged < 12) { logged++; android.util.Log.i("Bombocut", "blend input $inputId at $presentationTimeUs us: alpha $alpha") }
            return object : OverlaySettings {
                override fun getAlphaScale(): Float = alpha.toFloat().coerceAtLeast(0f)
                override fun getBackgroundFrameAnchor(): android.util.Pair<Float, Float> = android.util.Pair(ax, ay)
            }
        }
    }

    /**
     * Whether the project goes through the compositor (transitions blend, video layers play) or plays as one roll
     * (a transition as a cut in its middle).
     */
    fun blends(project: Project): Boolean = BLENDS && (
        (1 until project.clips.size).any { project.cutShape(it).let { s -> s.shrink + s.tail + s.head } > 0.01 } ||
        videoLayers(project).isNotEmpty())

    /**
     * Only the timeline's sound (Swift Transcriber.exportAudio builds the composition and exports an m4a): clips with
     * trims, speed, volume, fades, transitions as a cut in the middle (the same spot the picture switches halfway),
     * and the sounds; `processors` go over the whole mix (mono and 16 kHz for the speech model).
     */
    fun buildAudio(project0: Project, processors: List<AudioProcessor>): Composition? {
        // a Stack's volume and fades on its clips
        val project = project0.withStackSound()
        if (project.clips.isEmpty()) return null
        val n = project.clips.size
        val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
        val speech = mutableListOf<SpeechPiece>()
        var at = 0.0
        project.clips.forEachIndexed { k, c ->
            val head = project.overlap(k) / 2
            val tail = if (k + 1 < n) project.overlap(k + 1) / 2 else 0.0
            val length = playedLength(c, head, tail)
            // photos, freeze frames and files without sound (a reversed copy): silence for as long as they show
            if (c.still || !hasSound(c.mediaFile)) b.addGap(us(maxOf(0.01, c.duration - head - tail)))
            else b.addItem(item(c, 16, 16, head = head, tail = tail, removeVideo = true))
            cleanedSpeech(c)?.let { f -> speech.add(SpeechPiece(at, length, item(c, 16, 16, head = head, tail = tail, soundOnly = f))) }
            at += length
        }
        val clips = b.build()
        return Composition.Builder(listOf(clips) + speechSequences(speech) + soundSequences(project))
            .setEffects(Effects(processors, emptyList()))
            .build()
    }

    /** How long item() plays a clip with these head / tail cuts (clamped the same way). */
    private fun playedLength(c: Clip, head: Double, tail: Double): Double {
        val rt = c.retime
        val h = head.coerceIn(0.0, maxOf(0.0, rt.outDuration - 0.05))
        return rt.outDuration - h - tail.coerceIn(0.0, maxOf(0.0, rt.outDuration - h - 0.05))
    }

    /** The project as one Media3 Composition, `width` x `height` (preview and export use the same one). */
    /** `master`: the export's master stage over the whole mix (Auto Mix), null in the preview. */
    fun build(project0: Project, width: Int, height: Int, fps: Double? = null, livePreview: Boolean = false,
              master: AudioProcessor? = null): Composition? {
        // a Stack's volume and fades on its clips; its picture on each of its clips and its layers (StackLayer.kt)
        val project = project0.withStackSound()
        val stacks = StackSpan.forClips(project)
        val members = StackSpan.members(project)
        var tiles = Tiles(1, width, height)
        var tileOf = emptyMap<java.util.UUID, Int>()
        if (project.clips.isEmpty()) return null
        val n = project.clips.size
        val video: List<EditedMediaItemSequence>
        var settings: VideoCompositorSettings? = null
        var speech: List<SpeechPiece> = emptyList()
        // photos and freeze frames make frames at the export's rate (the preview: 30)
        val stillFps = (fps ?: 30.0).roundToInt().coerceIn(1, 240)
        if (blends(project)) {
            // transitions: A / B rolls blended by the compositor (the preview needs MultipleInputVideoGraph)
            val placed = placeRolls(project)
            // video layers first (drawn on top), then the clip rolls (only those that hold clips)
            val layers = videoLayers(project)
            val rolls = rolls(project, placed, width, height, stillFps, stacks, preview = livePreview)
            video = layers.map { layerSequence(it, placed.last().end, width, height, livePreview, members[it.id]) } + rolls.map { it.second }
            tiles = Tiles(1 + layers.size, width, height)
            tileOf = layers.withIndex().associate { (i, o) -> o.id to i + 1 }
            settings = Layout(project, placed, layers, rolls.map { it.first }, tiles)
            speech = rollSpeech(project, placed)
        } else {
            // no transitions, or blending off: one roll, a transition plays as a cut in its middle
            var at = 0.0
            val pieces = mutableListOf<SpeechPiece>()
            val items = project.clips.mapIndexed { k, c ->
                val head = project.overlap(k) / 2
                val tail = if (k + 1 < n) project.overlap(k + 1) / 2 else 0.0
                val one = item(c, width, height, head = head, tail = tail, at = at, background = project.background, stillFps = stillFps,
                               stack = stacks[c.id], preview = livePreview)
                // the same length item() plays (its head and tail clamped the same way)
                val length = playedLength(c, head, tail)
                cleanedSpeech(c)?.let { f -> pieces.add(SpeechPiece(at, length, item(c, 16, 16, head = head, tail = tail, soundOnly = f))) }
                at += length
                one
            }
            speech = pieces
            // the row always says it carries picture and sound: silence where a clip has none (a photo, a reversed
            // copy, footage without sound). Without it the export stopped at a silent first clip
            // (SequenceAssetLoader: the sound of a later clip had nowhere to go).
            video = listOf(EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO)).addItems(items).build())
        }
        val b = Composition.Builder(video + speechSequences(speech) + soundSequences(project))
        settings?.let { b.setVideoCompositorSettings(it) }
        // over the whole picture: texts and captions; export: the frame rate asked for (the preview plays the footage's own)
        val whole = listOfNotNull(
            LayerCompositor.effect(project, width, height, livePreview, tiles, tileOf),
            fps?.let { androidx.media3.effect.FrameDropEffect.createDefaultFrameDropEffect(it.toFloat()) },
        )
        if (whole.isNotEmpty() || master != null) b.setEffects(Effects(listOfNotNull(master), whole))
        return b.build()
    }
}
