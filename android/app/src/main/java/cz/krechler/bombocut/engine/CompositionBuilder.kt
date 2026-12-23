// Ported from Bombocut/Engine/CompositionBuilder.swift (iOS ad3827a), on Media3 instead of AVFoundation.
// iOS inserts one time-scaled piece per Retime segment; Media3 takes the same pieces as a SpeedProvider.
// What this builds: the clips on one or two rolls (transitions blend), video layers as their own inputs, trims, speed
// and speed curves (pitch kept or not), volumes, fades and the sounds. Every input only hands its frames over at the
// footage's own size (TapEffect); the Stage, the last effect, puts the whole frame together (Stage.kt).
@file:OptIn(androidx.media3.common.util.UnstableApi::class, androidx.media3.common.util.ExperimentalApi::class)
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.steps
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.first
import cz.krechler.bombocut.model.stack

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
import androidx.media3.transformer.onWholeMs
import androidx.media3.transformer.Effects
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Fade
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.Retime
import kotlin.math.abs
import kotlin.math.roundToLong

object CompositionBuilder {
    /** Real transition blends (two rolls and the compositor); see build(). */
    private const val BLENDS = true

    fun us(seconds: Double): Long = (seconds * 1_000_000).roundToLong()

    /** The preview's cuts are on whole milliseconds (onWholeMs): a clip's first frame comes up to this much before the
     *  clip starts (seconds, a bit more for what the lengths were rounded by). */
    const val EARLY = 0.0015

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
    /** Past 0 dB (iOS GainTap): the boost goes first and cuts samples off at full scale, then the plain volume
     *  (at most 1) and the fades. GainProcessor alone would wrap loud 16-bit samples round to the other side. */
    fun gain(volume: Double, fades: Pair<Double, Double>, length: Double,
             duck: cz.krechler.bombocut.model.AutoMixDuck? = null, start: Double = 0.0): List<AudioProcessor> {
        val boost = BoostProcessor.make(volume)
        val mix = minOf(volume, 1.0)
        if (abs(mix - 1) < 1e-4 && fades.first < 0.01 && fades.second < 0.01 && duck == null) return listOfNotNull(boost)
        return listOfNotNull(boost, GainProcessor(gainProvider(mix, fades, length, duck, start)))
    }

    /** A sound on its way into the mix: in two channels (Stereo), with its volume and fades. */
    private fun sound(volume: Double, fades: Pair<Double, Double>, length: Double,
                      duck: cz.krechler.bombocut.model.AutoMixDuck? = null, start: Double = 0.0): List<AudioProcessor> =
        listOf(Stereo()) + gain(volume, fades, length, duck, start)

    /** `duck`: Auto Mix turning this sound down under speech (timeline spans; `start` = where the sound starts). */
    fun gainProvider(volume: Double, fades: Pair<Double, Double>, length: Double,
                     duck: cz.krechler.bombocut.model.AutoMixDuck? = null, start: Double = 0.0): GainProcessor.GainProvider {
        val spans = duck?.spans?.map { cz.krechler.bombocut.model.TimeSpan(it.start - start, it.end - start) } ?: emptyList()
        return (object : GainProcessor.GainProvider {
            override fun getGainFactorAtSamplePosition(samplePosition: Long, sampleRate: Int): Float {
                val t = samplePosition.toDouble() / sampleRate
                val d = if (spans.isEmpty()) 1.0 else cz.krechler.bombocut.model.VolumeEnvelope.duck(t, spans, duck!!.depthDB)
                return (volume * Fade.gain(t, length, fades) * d).toFloat().coerceIn(0f, 1f)
            }
            /**
             * GainProcessor asks only where the gain is exactly 1 and copies up to the answer: answering the same
             * position there made it loop forever (the first sample of a fade-out, or a volume over 100 % clamped
             * to 1), freezing the preview and the export. A unity sample always moves on by at least one.
             */
            override fun isUnityUntil(samplePosition: Long, sampleRate: Int): Long {
                if (getGainFactorAtSamplePosition(samplePosition, sampleRate) != 1f) return samplePosition
                val t = samplePosition.toDouble() / sampleRate
                // unity until the next duck starts going down, or the fade-out
                var until = if (fades.second < 0.01) Double.MAX_VALUE else length - fades.second
                for (sp in spans) { val a = sp.start - cz.krechler.bombocut.model.VolumeEnvelope.attack; if (a > t && a < until) until = a }
                if (until == Double.MAX_VALUE) return C.TIME_END_OF_SOURCE
                return maxOf(samplePosition + 1, (until * sampleRate).toLong())
            }
        })
    }

    /**
     * One clip. `head` / `tail`: output seconds left off its start / end. Until transitions blend on Android, a
     * transition is a cut in its middle: each clip gives up half the overlap, so every clip, text, caption and
     * sound still sits where the timeline (and the iPhone) has it.
     */
    fun item(c: Clip, width: Int, height: Int, head: Double = 0.0, tail: Double = 0.0, fades: Pair<Double, Double>? = null,
             removeVideo: Boolean = false, start: Double = 0.0, stack: cz.krechler.bombocut.model.ClipStack? = null,
             audioFile: java.io.File? = null, store: StageStore? = null, picture: Boolean = false): EditedMediaItem {
        val rt = c.retime
        val h = head.coerceIn(0.0, maxOf(0.0, rt.outDuration - 0.05))
        val t = tail.coerceIn(0.0, maxOf(0.0, rt.outDuration - h - 0.05))
        // where it starts in its footage (`start` is where it starts on the timeline: the effects go by that)
        val from = if (h > 0) rt.source(h) else c.inPoint
        val end = if (t > 0) rt.source(rt.outDuration - t) else c.outPoint
        val length = rt.outDuration - h - t
        // (a clip saved with its end past the end of its file: Media3 throws on it)
        android.util.Log.i("Bombocut", "clip ${c.id}: source ${from}..${end}, plays ${length} s (head $h, tail $t)")
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(audioFile ?: Proxies.file(c.mediaFile, live && !removeVideo)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionUs(us(from))
                    .setEndPositionUs(us(end))
                    .setStartsAtKeyFrame(picture)
                    .build()
            )
            .build()
        // Speech: the cleaned sound plays in its own row (speechSequence), the clip's own sound is silent
        val volume = if (c.isOff || audioFile == null && SpeechCleanup.ready(c) != null) 0.0 else c.volume * (stack?.volume ?: 1.0)
        val audio = sound(volume, fades ?: stack?.fades(c) ?: c.fades, length)
        if (audioFile != null) {
            val b = EditedMediaItem.Builder(media).setRemoveVideo(true).setEffects(Effects(audio, emptyList()))
                .setDurationUs(us(maxOf(c.sourceDuration, end)))
            speedProvider(rt, from)?.let { b.setSpeed(SpeedParameters(it, c.pitchCorrect)) }
            return b.build()
        }
        // only its sound is wanted
        val at = if (live) start - EARLY else start
        val video = (if (picture) listOf(LeadIn(at)) else emptyList()) + (if (store == null) emptyList() else clipEffects(c, width, height, at, stack, store))
        // CompositionPlayer needs the whole file's length up front (Swift: the asset's time range)
        val b = EditedMediaItem.Builder(media).setEffects(Effects(audio, video)).setDurationUs(us(maxOf(c.sourceDuration, end)))
        speedProvider(rt, from)?.let { b.setSpeed(SpeedParameters(it, c.pitchCorrect)) }
        if (removeVideo) b.setRemoveVideo(true)
        if (picture) b.setRemoveAudio(true)
        return b.build()
    }

    /**
     * What needs more than one frame of a clip's footage (iOS FrameCompositor.source): new or held frames, its Motion
     * Blur. All the rest is the Stage's, so changing it needs no new composition.
     */
    private fun clipEffects(c: Clip, width: Int, height: Int, start: Double, stack: cz.krechler.bombocut.model.ClipStack?, store: StageStore): List<androidx.media3.common.Effect> {
        // Disable: the clip keeps its time, the Stage shows the background instead
        if (c.isOff) return listOf(blank)
        val shown = EarlyShrink.clip(c, stack, width, height)
        val size = if (live) SourceSize() else null
        return listOfNotNull(
            size?.let { EarlyShrink(it, shown) },
            // Smooth slow motion: new frames between the slowed source frames (iOS FrameCompositor smoothSlowMo)
            if (SmoothSlowMo.wanted(c)) SmoothSlowMo(SmoothSlowMo.step(c, SmoothSlowMo.sourceFps(c))) else null,
            // Stop Motion / Slow Shutter: the footage held for 1 / fps (iOS FrameSteps)
            c.fxs.steps?.let { FrameHold(it, start) },
            // Motion blur on the clip's own footage, before anything moves it on the canvas
            c.blurAmount.takeIf { it > 0.001 }?.let { MotionBlur(it) },
            TapEffect(store, c.id, size, shown, Proxies.file(c.mediaFile, live)),
        )
    }

    /** The size every input has on its way through Media3 (the picture itself goes through the Stage). */
    private val blank get() = Presentation.createForWidthAndHeight(TapEffect.SIDE, TapEffect.SIDE, Presentation.LAYOUT_STRETCH_TO_FIT)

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
    private fun fill(b: EditedMediaItemSequence.Builder, seconds: Double) {
        val f = Paths.filler
        if (f == null || seconds < 0.05) { if (seconds > 0.001) b.addGap(us(seconds)); return }
        var left = seconds
        while (left > 0.001) {
            // pieces of the 2 s filler, never a sliver at the end
            val len = if (left <= 2.0) left else if (left < 2.1) left / 2 else 2.0
            val media = MediaItem.Builder().setUri(Uri.fromFile(f))
                .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setStartPositionUs(0).setEndPositionUs(us(len)).setStartsAtKeyFrame(live).build())
                .build()
            b.addItem(EditedMediaItem.Builder(media).setEffects(Effects(emptyList(), listOf(blank))).setDurationUs(us(2.0)).build())
            left -= len
        }
    }

    /** One sound item (music, a voice-over, sound from a video), its own volume and fades, pitch kept. */
    fun soundItem(a: AudioItem, length: Double, duck: cz.krechler.bombocut.model.AutoMixDuck? = null, at: Double = a.start): EditedMediaItem {
        val media = MediaItem.Builder()
            // Speech: the cleaned copy (same timing as the file)
            .setUri(Uri.fromFile(SpeechCleanup.ready(a) ?: Paths.mediaFile(a.file)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionUs(us(minOf(a.inPoint, a.sourceDuration)))
                    .setEndPositionUs(us(minOf(a.sourceDuration, a.inPoint + length * a.speed)))
                    .build()
            )
            .build()
        val audio = sound(a.volume, a.fades, length, duck, at)
        val b = EditedMediaItem.Builder(media).setRemoveVideo(true).setEffects(Effects(audio, emptyList()))
            .setDurationUs(us(a.sourceDuration))
        if (abs(a.speed - 1) > 1e-4) b.setSpeed(SpeedParameters(constantSpeed(a.speed.toFloat()), true))
        return b.build()
    }

    /**
     * The sounds as audio-only sequences: overlapping sounds go on separate rows (Media3 plays a sequence one item
     * after another), gaps fill the time between them. Nothing plays past the end of the video.
     */
    fun soundSequences(project: Project, range: ClosedFloatingPointRange<Double>? = null): List<EditedMediaItemSequence> {
        val total = minOf(project.duration, range?.endInclusive ?: Double.MAX_VALUE)
        val from = range?.start ?: 0.0
        val rows = mutableListOf<MutableList<AudioItem>>()
        for (a in project.audio.filter { !it.isOff && it.start < total - 0.01 && it.end > from + 0.01 && it.duration > 0.01 }.sortedBy { it.start }) {
            val row = rows.firstOrNull { it.last().end <= a.start + 1e-6 }
            if (row != null) row.add(a) else rows.add(mutableListOf(a))
        }
        return rows.map { row ->
            val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
            var t = from
            for (a0 in row) {
                // a stretch of the timeline only: a sound that began before it starts inside its file
                val cut = maxOf(0.0, from - a0.start)
                val a = if (cut < 1e-6) a0 else a0.copy(start = from, inPoint = a0.inPoint + cut * a0.speed, duration = a0.duration - cut, fadeIn = null)
                if (a.start - t > 0.001) b.addGap(us(a.start - t))
                val length = minOf(a.duration, total - a.start)
                b.addItem(soundItem(a, length, project.autoMix?.duck(a.id)))
                t = a.start + length
            }
            // every row to the very end: a player built again with the playhead past a row's last sound stood still on Play
            if (total - t > 0.001) b.addGap(us(total - t))
            b.build()
        }
    }

    /**
     * Speech: the cleaned sound of the clips that have one, in a row of its own at the clips' places (a transition is
     * a cut in its middle, like the sound of `buildAudio`), nothing where a clip has none. Null: no clip has one.
     */
    fun speechSequence(project: Project, range: ClosedFloatingPointRange<Double>? = null): EditedMediaItemSequence? {
        val n = project.clips.size
        if (project.clips.none { SpeechCleanup.ready(it) != null }) return null
        val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
        for ((k, c) in project.clips.withIndex()) {
            val (head, tail) = audioTrims(project, k, range) ?: continue
            val clean = SpeechCleanup.ready(c)
            if (clean != null) b.addItem(item(c, 16, 16, head = head, tail = tail, audioFile = clean, stack = project.stack(c.id)))
            else {
                val rt = c.retime
                val h = head.coerceIn(0.0, maxOf(0.0, rt.outDuration - 0.05))
                val t = tail.coerceIn(0.0, maxOf(0.0, rt.outDuration - h - 0.05))
                b.addGap(us(rt.outDuration - h - t))
            }
        }
        return b.build()
    }

    /**
     * Where a clip plays when transitions blend (Swift: `Placed` in CompositionBuilder.build): its roll, its
     * timeline start and the clip itself with the handles a transition uses (footage past its ends). `window`:
     * length of the transition it comes in with (0: none). `fades`: the sound's ramps, the transition's window
     * in place of the clip's own fade on a side that blends (iOS: volume ramps across the overlap).
     */
    data class Placed(val k: Int, val clip: Clip, val start: Double, val roll: Int, val window: Double, val fades: Pair<Double, Double>,
                      /** Seconds of footage past the clip's own ends (the handles of its transitions). */
                      val head: Double = 0.0, val tail: Double = 0.0) {
        val end: Double get() = start + clip.duration
    }

    /**
     * The clips on two rolls like an editor's A and B tracks: a transition always moves to the other roll (iOS
     * `lane = 1 - lane`). The Stage decides what is on top. Every chain starts on roll A, so roll B always begins with
     * the filler: Media3 needs a sound track from the first item of every row, and a clip without sound at the start of
     * row B stopped the export ("Asset loader error").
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
            for (j in k..e) roll[j] = (j - k) % 2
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
            val faded = project.stack(c.id)?.fades(c) ?: c.fades
            val fadeIn = if (blended[j]) windows[j] else faded.first
            val fadeOut = if (j + 1 < n && blended[j + 1]) windows[j + 1] else faded.second
            // (a clip on a speed curve has no handles)
            val own = clip === c
            out.add(Placed(j, clip, start, roll[j], if (blended[j]) windows[j] else 0.0, fadeIn to fadeOut, if (own) 0.0 else head, if (own) 0.0 else tail))
        }
        return out
    }

    /**
     * Each roll as one sequence: its clips at their timeline starts with the filler between, both rolls to the very
     * end (a roll ending early made the compositor fail when a last frame of it still came in). The filler is video,
     * so every roll also starts with video, which Transformer needs to composite.
     */
    private fun rolls(project: Project, placed: List<Placed>, width: Int, height: Int, store: StageStore): List<EditedMediaItemSequence> {
        val total = placed.last().end
        return (0..1).filter { r -> placed.any { it.roll == r } }.map { r ->
            val b = EditedMediaItemSequence.Builder(if (live) setOf(C.TRACK_TYPE_VIDEO) else setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO))
            var t = 0.0
            for (q in placed) {
                if (q.roll != r) continue
                fill(b, q.start - t)
                b.addItem(item(q.clip, width, height, fades = q.fades, start = q.start, stack = project.stack(q.clip.id), store = store, picture = live))
                t = q.end
            }
            fill(b, total - t)
            b.build()
        }
    }

    /** Video layers that play over the clips, top first (the last in the project's list is drawn on top). */
    fun videoLayers(project: Project): List<Overlay> {
        val total = project.duration
        return project.overlays.filter { it.kind is OverlayKind.Video && !it.isOff && it.start < total - 0.01 && it.duration > 0.01 }.asReversed()
    }

    /**
     * The preview's sound of what the compositor plays, away from its pictures: every clip and video layer that has a
     * sound, on as many rows as overlap. The picture rows then hold only pictures (see LeadIn), and a late picture
     * never holds the sound up.
     */
    private fun livePictureSound(project: Project, placed: List<Placed>): List<EditedMediaItemSequence> {
        class Piece(val start: Double, val end: Double, val item: EditedMediaItem)
        val total = placed.last().end
        val pieces = placed.filter { q -> !q.clip.isOff && SpeechCleanup.ready(q.clip) == null && hasAudio(q.clip.mediaFile) }
            .map { q -> Piece(q.start, q.end, item(q.clip, 16, 16, fades = q.fades, removeVideo = true, start = q.start, stack = project.stack(q.clip.id))) } +
            videoLayers(project).filter { hasAudio((it.kind as OverlayKind.Video).file) }
                .map { o -> layerSpan(o, total).let { Piece(it.at, it.at + it.length, layerItem(o, it, emptyList(), sound = true)) } }
        val rows = mutableListOf<MutableList<Piece>>()
        for (q in pieces.sortedBy { it.start }) (rows.firstOrNull { it.last().end <= q.start + 1e-6 } ?: mutableListOf<Piece>().also { rows.add(it) }).add(q)
        return rows.map { row ->
            val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
            var t = 0.0
            for (q in row) {
                if (q.start - t > 0.001) b.addGap(us(q.start - t))
                b.addItem(q.item)
                t = q.end
            }
            if (total - t > 0.001) b.addGap(us(total - t))
            b.build()
        }
    }

    /** Where a video layer plays (`at`, `length` on the timeline) and from what of its footage. */
    private class LayerSpan(val at: Double, val length: Double, val from: Double, val to: Double, val speed: SpeedProvider?)

    /** A layer starting in the first 50 ms starts that much earlier in its footage instead (no sliver of the filler). */
    private fun layerSpan(o: Overlay, total: Double): LayerSpan {
        val v = o.kind as OverlayKind.Video
        val length = minOf(o.duration, total - o.start)
        val lead = if (o.start >= 0.05) 0.0 else o.start
        val rt = o.curveRetime
        if (rt != null) return LayerSpan(o.start - lead, length, v.inPoint, rt.source(rt.local(v.inPoint) + length), speedProvider(rt, v.inPoint))
        return LayerSpan(o.start - lead, length + lead, maxOf(0.0, v.inPoint - lead * o.speed), minOf(v.sourceDuration, v.inPoint + length * o.speed),
                         if (abs(o.speed - 1) > 1e-4) constantSpeed(o.speed.toFloat()) else null)
    }

    /** `sound`: only its sound (livePictureSound); the preview's pictures are only pictures. */
    private fun layerItem(o: Overlay, s: LayerSpan, video: List<androidx.media3.common.Effect>, sound: Boolean = false): EditedMediaItem {
        val v = o.kind as OverlayKind.Video
        val picture = live && !sound
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(Proxies.file(v.file, live && !sound)))
            .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setStartPositionUs(us(s.from)).setEndPositionUs(us(s.to)).setStartsAtKeyFrame(picture).build())
            .build()
        val b = EditedMediaItem.Builder(media).setDurationUs(us(maxOf(v.sourceDuration, s.to)))
            .setEffects(Effects(sound(o.volume, 0.0 to 0.0, s.length), if (picture) listOf(LeadIn(s.at - EARLY)) + video else video))
        s.speed?.let { b.setSpeed(SpeedParameters(it, true)) }
        if (sound) b.setRemoveVideo(true) else if (picture) b.setRemoveAudio(true)
        return b.build()
    }

    /**
     * One video layer as its own compositor input: the filler until it starts (Transformer also wants every input
     * to start with video), the layer at its time with its speed (or speed curve) and volume, then the filler to the
     * end.
     */
    private fun layerSequence(o: Overlay, total: Double, width: Int, height: Int, stack: cz.krechler.bombocut.model.ClipStack?, store: StageStore): EditedMediaItemSequence {
        val v = o.kind as OverlayKind.Video
        // a video without sound is a picture-only row: Transformer asks every row with sound for an audio track
        // from its first item and stopped the export ("Asset loader error") on a silent video
        val types = if (!live && hasAudio(v.file)) setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO) else setOf(C.TRACK_TYPE_VIDEO)
        val b = EditedMediaItemSequence.Builder(types)
        // only its frames: the Stage does everything else, so moving or changing the layer needs no new composition
        val shown = EarlyShrink.layer(o, stack, width, height)
        val size = if (live) SourceSize() else null
        val video = listOfNotNull(size?.let { EarlyShrink(it, shown) }, o.shownFXs.steps?.let { FrameHold(it, if (live) o.start - EARLY else o.start) }, TapEffect(store, o.id, size, shown, Proxies.file(v.file, live)))
        val s = layerSpan(o, total)
        fill(b, s.at)
        b.addItem(layerItem(o, s, video))
        fill(b, total - s.at - s.length)
        return b.build()
    }

    private val audioKnown = java.util.concurrent.ConcurrentHashMap<String, Boolean>()

    /** Whether a media file has a sound track (asked once per file). */
    fun hasAudio(file: String): Boolean = audioKnown.getOrPut(file) {
        val ex = android.media.MediaExtractor()
        try {
            ex.setDataSource(Paths.mediaFile(file).path)
            (0 until ex.trackCount).any { ex.getTrackFormat(it).getString(android.media.MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
        } catch (e: Exception) { true } finally { ex.release() }
    }

    /** Media3's own compositor only keeps the inputs in step (tiny blank pictures); the Stage after it draws the frame. */
    private object Steps : VideoCompositorSettings {
        override fun getOutputSize(inputSizes: List<Size>): Size = Size(TapEffect.SIDE, TapEffect.SIDE)
        override fun getOverlaySettings(inputId: Int, presentationTimeUs: Long): OverlaySettings = object : OverlaySettings {
            override fun getAlphaScale(): Float = if (inputId == 0) 1f else 0f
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
     * Seconds of clip k left off its start and end in the sound-only mix: half of each transition it is in, and with a
     * `range` what lies outside that stretch of the timeline (a clip for captions is read on its own, iOS 1.4.1).
     * Null: the clip is not in the stretch.
     */
    fun audioTrims(project: Project, k: Int, range: ClosedFloatingPointRange<Double>? = null): Pair<Double, Double>? {
        val c = project.clips[k]
        val head = project.overlap(k) / 2
        val tail = if (k + 1 < project.clips.size) project.overlap(k + 1) / 2 else 0.0
        if (range == null) return head to tail
        val start = project.clipStarts[k]
        val h = maxOf(head, range.start - start)
        val t = maxOf(tail, start + c.duration - range.endInclusive)
        return if (c.duration - h - t < 0.02) null else h to t
    }

    /**
     * Only the timeline's sound (Swift Transcriber.exportAudio builds the composition and exports an m4a): clips with
     * trims, speed, volume, fades, transitions as a cut in the middle (the same spot the picture switches halfway),
     * and the sounds; `processors` go over the whole mix (mono and 16 kHz for the speech model).
     */
    fun buildAudio(whole: Project, processors: List<AudioProcessor>, range: ClosedFloatingPointRange<Double>? = null): Composition? {
        val project = MissingClip.fill(whole)
        if (project.clips.indices.none { audioTrims(project, it, range) != null }) return null
        // a clip without a sound track (a picture, a frozen frame, a silent video) is a silent gap: with its picture
        // taken away it would have no track at all and the whole read failed ("Could not read the audio.")
        val seq = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
        project.clips.forEachIndexed { k, c ->
            val (head, tail) = audioTrims(project, k, range) ?: return@forEachIndexed
            if (c.still || !hasAudio(c.mediaFile)) {
                val d = c.duration - head - tail
                if (d > 0.001) seq.addGap(us(d))
            } else seq.addItem(item(c, 16, 16, head = head, tail = tail, removeVideo = true, stack = project.stack(c.id)))
        }
        val clips = seq.build()
        return Composition.Builder(listOf(clips) + listOfNotNull(speechSequence(project, range)) + soundSequences(project, range))
            .setEffects(Effects(processors, emptyList()))
            .build()
    }

    /** The build going on is the preview's (keys: the eyedropper and Show matte only change the preview). */
    @Volatile private var live = false

    /** What is really built: a clip whose file is gone plays a stand-in (MissingClip), Battery saver leaves the heavy things
     *  out of the preview. */
    fun prepared(p: Project, livePreview: Boolean): Project = MissingClip.fill(p).let { if (livePreview) PowerSaver.light(it) else it }

    /** What of a project the preview's composition holds: footage, timing, sound (`what`), and how big the pictures were
     *  kept (`sizes`). Everything else the Stage reads as it draws: the paused frame only has to be drawn again. */
    class Built(private val what: List<Any?>, private val sizes: List<Double>) {
        /** Good for `n` too. `rough`: a finger is still moving something, a picture bigger than it was kept may stay soft. */
        fun holds(n: Built, rough: Boolean): Boolean = what == n.what && (rough || sizes.indices.all { sizes[it] >= n.sizes[it] })
    }

    fun built(asked: Project, width: Int, height: Int): Built {
        val p = prepared(asked, true)
        val aspect = width.toDouble() / height
        fun file(f: String) = Proxies.file(f, true).path
        val clips = if (p.clips.isEmpty()) emptyList() else placeRolls(p).map { q ->
            val c = q.clip
            listOf(q.k, c.id, q.start, q.roll, q.window, q.fades, c.mediaFile, file(c.mediaFile), c.inPoint, c.outPoint, c.retime.segs, c.pitchCorrect, c.isOff,
                   c.volume * (p.stack(c.id)?.volume ?: 1.0), SpeechCleanup.ready(c)?.path, c.fxs.steps, c.blurAmount, SmoothSlowMo.wanted(c))
        }
        val layers = videoLayers(p)
        return Built(
            listOf(width, height, blends(p), clips, p.audio, p.audio.map { SpeechCleanup.ready(it)?.path }, p.autoMix,
                   layers.map { o -> listOf(o.id, o.kind, file((o.kind as OverlayKind.Video).file), o.start, o.duration, o.speed, o.curveRetime?.segs, o.volume, o.shownFXs.steps) }),
            p.clips.map { EarlyShrink.zoom(it, p.stack(it.id), aspect) } + layers.map { EarlyShrink.zoom(it, p.stack(ofLayer = it.id)) })
    }

    /** The project as one Media3 Composition, `width` x `height` (preview and export use the same one). `mask`: a clip's
     *  cut-out or matte instead of the finished picture (MaskExporter). */
    fun build(asked: Project, width: Int, height: Int, fps: Double? = null, livePreview: Boolean = false,
              mask: MaskOut = MaskOut.none, hdrMode: Int = Composition.HDR_MODE_KEEP_HDR): Composition? {
        if (asked.clips.isEmpty()) return null
        val project = prepared(asked, livePreview)
        live = livePreview
        // 10-bit S-Log3 is worked on in full precision: in the preview only small footage (or its light copy), like iOS
        val footage = (project.clips.filter { !it.still }.map { it.mediaFile } + videoLayers(project).map { (it.kind as OverlayKind.Video).file }).distinct()
        Media3Hooks.deep = (!livePreview || !PowerSaver.on) && footage.map { Proxies.file(it, livePreview) }.any { f ->
            CameraVideo.deep(f) && TapEffect.sizeOf(f).let { maxOf(it.width, it.height) }.let { it <= 2000 || !livePreview && PowerSaver.memory > 7_000_000_000 }
        }
        val store = StageStore()
        val placed = placeRolls(project)
        val video: List<EditedMediaItemSequence>
        val blends = blends(project)
        if (blends || livePreview) {
            // transitions: A / B rolls, then the video layers; the first input gives the video its frame rate (the
            // preview plays one roll the same way, PreviewGraph)
            video = rolls(project, placed, width, height, store) +
                videoLayers(project).map { o -> layerSequence(o, placed.last().end, width, height, project.stack(ofLayer = o.id), store) }
        } else {
            val items = placed.map { q -> item(q.clip, width, height, start = q.start, stack = project.stack(q.clip.id), store = store) }
            // a picture or frozen frame has no sound: the sequence keeps an audio track anyway (Media3 needs it when
            // an item without sound comes before one with sound)
            video = listOf(EditedMediaItemSequence.Builder(items).experimentalSetForceAudioTrack(true).build())
        }
        val own = if (livePreview) livePictureSound(project, placed) else emptyList()
        val all = video + own + listOfNotNull(speechSequence(project)) + soundSequences(project)
        val b = Composition.Builder(if (livePreview) all.map { r -> r.onWholeMs { m -> m.localConfiguration?.uri == Paths.filler?.let(Uri::fromFile) } } else all)
        if (blends) b.setVideoCompositorSettings(Steps)
        val whole = listOf(Stage(project, placed, width, height, livePreview, mask, store, fps, blends))
        // export with Auto Mix: the master stage brings the mix to the platform's loudness (not in the preview, like iOS)
        val master = if (livePreview) null else MasterStage.of(project)
        b.setEffects(Effects(listOfNotNull(master), whole))
        // HDR footage: kept HDR (HDR export) or turned into standard color (HdrExport.mode)
        b.setHdrMode(hdrMode)
        return b.build()
    }
}
