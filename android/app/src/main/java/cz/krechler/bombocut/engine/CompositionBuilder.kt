// Ported from Bombocut/Engine/CompositionBuilder.swift (iOS ad3827a), on Media3 instead of AVFoundation.
// iOS inserts one time-scaled piece per Retime segment; Media3 takes the same pieces as a SpeedProvider.
// Covered so far: clips in order, trims, constant speed and speed curves (pitch kept or not), clip volume and
// sound fades, fit / fill on the canvas, the look (LookLut), text layers and captions (TextLayer), transitions
// (A / B rolls with every iOS shape: fade, slides, zooms, pop), video layers as their own compositor inputs
// (placement, keyframes, animations, speed, volume). Not yet: video layers' look / crop / mask / blend mode, motion blur in
// transitions, Speech / Reverse on sounds. Sound items: soundSequences.
@file:OptIn(androidx.media3.common.util.UnstableApi::class, androidx.media3.common.util.ExperimentalApi::class)
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.steps
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.first
import cz.krechler.bombocut.model.shownPose
import cz.krechler.bombocut.model.drawnPose
import cz.krechler.bombocut.model.stackFlip
import cz.krechler.bombocut.model.layerAnim
import cz.krechler.bombocut.model.stack
import cz.krechler.bombocut.model.withStackFXOnLayers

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
import cz.krechler.bombocut.model.Fade
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.stackCut
import cz.krechler.bombocut.model.Retime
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
    /** Past 0 dB (iOS GainTap): the boost goes first and cuts samples off at full scale, then the plain volume
     *  (at most 1) and the fades. GainProcessor alone would wrap loud 16-bit samples round to the other side. */
    fun gain(volume: Double, fades: Pair<Double, Double>, length: Double,
             duck: cz.krechler.bombocut.model.AutoMixDuck? = null, start: Double = 0.0): List<AudioProcessor> {
        val boost = BoostProcessor.make(volume)
        val mix = minOf(volume, 1.0)
        if (abs(mix - 1) < 1e-4 && fades.first < 0.01 && fades.second < 0.01 && duck == null) return listOfNotNull(boost)
        return listOfNotNull(boost, GainProcessor(gainProvider(mix, fades, length, duck, start)))
    }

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
             removeVideo: Boolean = false, background: List<Double>? = null, start: Double = 0.0,
             stack: cz.krechler.bombocut.model.ClipStack? = null, stackStart: Double = 0.0, stackLength: Double = 0.0,
             audioFile: java.io.File? = null): EditedMediaItem {
        val rt = c.retime
        val h = head.coerceIn(0.0, maxOf(0.0, rt.outDuration - 0.05))
        val t = tail.coerceIn(0.0, maxOf(0.0, rt.outDuration - h - 0.05))
        // where it starts in its footage (`start` is where it starts on the timeline: the effects go by that)
        val from = if (h > 0) rt.source(h) else c.inPoint
        val end = if (t > 0) rt.source(rt.outDuration - t) else c.outPoint
        val length = rt.outDuration - h - t
        android.util.Log.i("Bombocut", "clip ${c.id}: source ${from}..${end}, plays ${length} s (head $h, tail $t)")
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(audioFile ?: Paths.mediaFile(c.mediaFile)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionUs(us(from))
                    .setEndPositionUs(us(end))
                    .build()
            )
            .build()
        // Speech: the cleaned sound plays in its own row (speechSequence), the clip's own sound is silent
        val volume = if (c.isOff || audioFile == null && SpeechCleanup.ready(c) != null) 0.0 else c.volume * (stack?.volume ?: 1.0)
        val audio = gain(volume, fades ?: c.fades, length)
        if (audioFile != null) {
            val b = EditedMediaItem.Builder(media).setRemoveVideo(true).setEffects(Effects(audio, emptyList()))
                .setDurationUs(us(c.sourceDuration))
            speedProvider(rt, from)?.let { b.setSpeed(SpeedParameters(it, c.pitchCorrect)) }
            return b.build()
        }
        val layout = if (c.fill) Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP else Presentation.LAYOUT_SCALE_TO_FIT
        // the look first (on the clip's own picture, like iOS), then placed on the canvas
        // then its own move / zoom / turn (the look where the clip starts; keyframed moves not yet)
        val start0 = c.look(c.inPoint)
        val stackCrop = stack?.let { CropMask.stack(it, stackStart, KeyView.ghost(it.id, live)) }
        // Disable: the clip keeps its time, the background shows instead (iOS FrameCompositor info.off)
        val video = if (c.isOff) listOf(Presentation.createForWidthAndHeight(width, height, layout),
                                        BackgroundFill(background?.takeIf { it.size == 3 } ?: listOf(0.0, 0.0, 0.0), whole = true))
                    else listOfNotNull(
                                  // Chroma key on the untouched footage, before Adjust and filters (iOS KeyRenderer); then the Stack's
                                  KeyView.key(c.key, live)?.let { ChromaKeyEffect(it, KeyView.showMatte(c.id, live)) },
                                  stack?.let { st -> KeyView.key(st.key, live)?.let { ChromaKeyEffect(it, KeyView.showMatte(st.id, live)) } },
                                  // Smooth slow motion: new frames between the slowed source frames (iOS FrameCompositor smoothSlowMo)
                                  if (SmoothSlowMo.wanted(c)) SmoothSlowMo(SmoothSlowMo.step(c, SmoothSlowMo.sourceFps(c))) else null,
                                  // Stop Motion / Slow Shutter: the footage held for 1 / fps (iOS FrameSteps)
                                  c.fxs.steps?.let { FrameHold(it, start) },
                                  // Motion blur on the clip's own footage, before anything moves it on the canvas
                                  c.blurAmount.takeIf { it > 0.001 }?.let { MotionBlur(it) },
                                  // Stabilize: the shake undone on the upright footage, zoomed to hide the edges
                                  ClipPlacement.stabEffect(c, start),
                                  // the look; keyframed colors move with the keyframes (a LUT for each moment)
                                  AnimatedLook.effect(c, start, stack, stackStart)
                                      ?: LookLut.effect(start0.effects, c.filter, stack?.look(0.0)?.effects, stack?.filter),
                                  // Censor Blur / Censor Bar: on the upright footage, before it is placed (iOS censorSource)
                                  *FXChain.censors(c.fxs, c.mediaFile, FXChain.clipSource(c, start), FXChain.clipPeople(c)),
                                  // Dadcam, Low Quality, Lens Blur and Helios in their order: on the clip's own picture after its
                                  // look (iOS: on the finished picture; Android-obdoba, after the placement Dadcam went black under
                                  // a caption layer on the emulator)
                                  *FXChain.pictures(c.fxs, start, live, FXChain.clipSource(c, start), { FXChain.clipMask(c, it) }, c.id),
                                  // Mask: the subject found by the bundled model, the background blurred / darkened / drained
                                  SubjectMaskEffect.effect(c, start, maskOut),
                                  stack?.let { SubjectMaskEffect.stack(c, it, start) },
                                  CropMask.clip(c, start, KeyView.ghost(c.id, live)),
                                  Presentation.createForWidthAndHeight(width, height, layout),
                                  // a cropped Stack: the clip placed on the canvas, the Stack's crop on that picture, then
                                  // the Stack's own placement (iOS crops the Stack's picture before placing it)
                                  ClipPlacement.effect(c, start, width, height, stack.takeIf { stackCrop == null }, stackStart, stackLength,
                                                       framing = if (live) KeyView.framing else null),
                                  stackCrop,
                                  stackCrop?.let { ClipPlacement.stackEffect(stack!!, stackStart, stackLength, width, height,
                                                                             framing = if (live) KeyView.framing else null) },
                                  // Camera Shake's motion blur (iOS: the Motion blur slider), on the shaken, placed picture
                                  c.fxs.shake?.takeIf { it.shutter > 1 && it.intensity > 0.001 }?.let { ShakeBlur(it, start, live) },
                                  // lens and film effects of Adjust and the filter on the placed picture (iOS EffectsRenderer.canvas),
                                  // then the Stack's own
                                  CanvasFX.effect(cz.krechler.bombocut.model.FilterEffects.effects(start0.effects, c.filter)),
                                  stack?.let { CanvasFX.effect(cz.krechler.bombocut.model.FilterEffects.effects(it.look(0.0).effects, it.filter)) },
                                  // a Stack's effects (iOS 1.5 24) on its clips' placed picture: the shadows, the whole frame ones
                                  stack?.shownFXs?.first(cz.krechler.bombocut.model.FXKind.dropShadow)?.let { DropShadowEffect(it.shadowSettings, stack.transform.scale) },
                                  stack?.shownFXs?.first(cz.krechler.bombocut.model.FXKind.contactShadow)?.let { ContactShadowEffect(it.contactSettings) },
                                  *(stack?.let { st -> WholeFrame.effects(st.shownFXs, stackStart, live, width, height, withText = true).toTypedArray() } ?: emptyArray()),
                                  // Drop Shadow: from the placed picture's shape, before the clip's opacity (iOS 24)
                                  c.fxs.first(cz.krechler.bombocut.model.FXKind.dropShadow)?.let {
                                      DropShadowEffect(it.shadowSettings, c.look(c.inPoint).transform.scale)
                                  },
                                  // Contact Shadow (iOS 1.5 07): the picture standing on a floor, its shadow under it
                                  c.fxs.first(cz.krechler.bombocut.model.FXKind.contactShadow)?.let { cs ->
                                      // with a Mask: the subject's shape on the background (iOS FrameCompositor)
                                      val track = c.mask?.let { SubjectMasks.track(c) }
                                      if (track == null) ContactShadowEffect(cs.contactSettings) else {
                                          val k = 256.0 / maxOf(width, height)
                                          val mw = maxOf(8, (width * k).roundToInt()); val mh = maxOf(8, (height * k).roundToInt())
                                          val src = FXChain.clipSource(c, start)
                                          ContactShadowEffect(cs.contactSettings, { us -> val sTime = src(us)
                                              SubjectMasks.placed(c, sTime, width.toDouble() / height,
                                                  cz.krechler.bombocut.model.MaskMath.refine(track.at(sTime), track.w, track.h, c.mask!!), track.w, track.h, mw, mh) }, mw, mh)
                                      }
                                  },
                                  // its opacity and way in / out (and its Stack's): see-through over the background
                                  ClipAlpha.effect(c, start, stack, stackStart, stackLength),
                                  // the project's background color in the space the clip leaves free
                                  background?.takeIf { it.size == 3 }?.let { BackgroundFill(it) }) +
                    // VHS Overlay: on the clip's finished picture, so its lines and screen text sit on the frame (iOS)
                    (c.fxs.first(cz.krechler.bombocut.model.FXKind.vhs)?.let { listOf(VhsEffect(it.vhsSettings, start, clock = RecordedDate.clock(c, FXChain.clipSource(c, start)))) } ?: emptyList())
        // CompositionPlayer needs the whole file's length up front (Swift: the asset's time range)
        val b = EditedMediaItem.Builder(media).setEffects(Effects(audio, video)).setDurationUs(us(c.sourceDuration))
        speedProvider(rt, from)?.let { b.setSpeed(SpeedParameters(it, c.pitchCorrect)) }
        if (removeVideo) b.setRemoveVideo(true)
        return b.build()
    }

    /** How long the Stack holding clip `id` plays (0 when it isn't in one). */
    private fun stackLength(project: Project, id: java.util.UUID): Double =
        project.stack(id)?.let { project.stackTime(it) }?.let { it.second - it.first } ?: 0.0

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
    private fun fill(b: EditedMediaItemSequence.Builder, seconds: Double, w: Int, h: Int) {
        val f = Paths.filler
        if (f == null || seconds < 0.05) { if (seconds > 0.001) b.addGap(us(seconds)); return }
        var left = seconds
        while (left > 0.001) {
            // pieces of the 2 s filler, never a sliver at the end
            val len = if (left <= 2.0) left else if (left < 2.1) left / 2 else 2.0
            val media = MediaItem.Builder().setUri(Uri.fromFile(f))
                .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setStartPositionUs(0).setEndPositionUs(us(len)).build())
                .build()
            val video = listOf(Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP))
            b.addItem(EditedMediaItem.Builder(media).setEffects(Effects(emptyList(), video)).setDurationUs(us(2.0)).build())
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
                    .setStartPositionUs(us(a.inPoint))
                    .setEndPositionUs(us(minOf(a.sourceDuration, a.inPoint + length * a.speed)))
                    .build()
            )
            .build()
        val audio = gain(a.volume, a.fades, length, duck, at)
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
    data class Placed(val k: Int, val clip: Clip, val start: Double, val roll: Int, val window: Double, val fades: Pair<Double, Double>) {
        val end: Double get() = start + clip.duration
    }

    /**
     * The clips on two rolls like an editor's A and B tracks: a transition always moves to the other roll (iOS
     * `lane = 1 - lane`). Media3 draws roll A on top and can't change that per frame; only Pop and
     * Subject Slide In need the clip coming in on top, so each chain of transitions starts on the roll that puts most of
     * those on A.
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
            fun pops(p: Int) = (k + 1..e).count { j -> project.clips[j].cut.let { it?.kind == MotionAnim.pop || it?.style?.kind?.slideEdge != null } && (p + j - k) % 2 == 0 }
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
    private fun rolls(project: Project, placed: List<Placed>, width: Int, height: Int): List<Pair<Int, EditedMediaItemSequence>> {
        val total = placed.last().end
        return (0..1).filter { r -> placed.any { it.roll == r } }.map { r -> r to run {
            val b = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO))
            var t = 0.0
            for (q in placed) {
                if (q.roll != r) continue
                fill(b, q.start - t, width, height)
                b.addItem(item(q.clip, width, height, fades = q.fades, background = project.background, start = q.start,
                               stack = project.stack(q.clip.id), stackStart = project.stack(q.clip.id)?.let { project.stackTime(it)?.first } ?: 0.0,
                               stackLength = stackLength(project, q.clip.id)))
                t = q.end
            }
            fill(b, total - t, width, height)
            b.build()
        } }
    }

    /** How one roll shows at one moment: opacity, offset (canvas fractions, + = right / down) and scale. */
    data class RollPose(val alpha: Double, val dx: Double = 0.0, val dy: Double = 0.0, val scale: Double = 1.0, val rotation: Double = 0.0,
                        /** A video layer in a Stack whose crop mirrors: the frame flipped across / up and down. */
                        val flipX: Boolean = false, val flipY: Boolean = false)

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
            val (o, i) = cut.poses(t - q.start, q.window)
            val outRoll = placed[q.k - 1].roll
            val slide = cut.kind in setOf(MotionAnim.slideLeft, MotionAnim.slideRight, MotionAnim.slideUp, MotionAnim.slideDown)
            val incomingOnTop = q.roll == 0 || slide
            // Subject Slide In with the clip coming in underneath (every other cut of a chain): it pushes the other one
            // out instead of covering it, so both stay in the picture
            cut.style?.kind?.slideEdge?.takeIf { !incomingOnTop }?.let { e ->
                return when (roll) {
                    q.roll -> RollPose(1.0, i.dx, i.dy)
                    outRoll -> RollPose(1.0, i.dx - e.dx, i.dy - e.dy)
                    else -> RollPose(0.0)
                }
            }
            return when (roll) {
                q.roll -> RollPose(if (incomingOnTop) i.opacity else if (i.opacity > 0) 1.0 else 0.0, i.dx, i.dy, i.scale)
                outRoll -> RollPose(if (incomingOnTop) o.opacity else o.opacity * (1 - i.opacity), o.dx, o.dy, o.scale)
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

    private fun layerItem(file: String, sourceDuration: Double, from: Double, to: Double, lw: Int, lh: Int,
                          volume: Double, length: Double, speed: SpeedProvider?, look: Overlay? = null,
                          stack: cz.krechler.bombocut.model.ClipStack? = null, stackStart: Double = 0.0,
                          cut: ((Double) -> StackCutEffect.Cut?)? = null): EditedMediaItem {
        val media = MediaItem.Builder()
            .setUri(Uri.fromFile(Paths.mediaFile(file)))
            .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setStartPositionUs(us(from)).setEndPositionUs(us(to)).build())
            .build()
        val audio = gain(volume, 0.0 to 0.0, length)
        // the layer's own Adjust and filter on its footage, before it is fitted (like a clip's)
        val fxs = look?.shownFXs ?: emptyList()
        val video = listOfNotNull<androidx.media3.common.Effect>(
                                  // Stop Motion / Slow Shutter: its picture held for 1 / fps, from the layer's own start
                                  fxs.steps?.let { FrameHold(it, look!!.start) },
                                  look?.let { o -> KeyView.key(o.key, live)?.let { ChromaKeyEffect(it, KeyView.showMatte(o.id, live)) } },
                                  // then, for one of a Stack's layers, the Stack's look and filter (iOS draws the layers on
                                  // the Stack's picture before its look)
                                  // (keyframed Stack colors move on it like on the Stack's clips)
                                  look?.let { AnimatedLook.layer(it, stack, stackStart) ?: LookLut.effect(it.effects, it.filter, stack?.look(0.0)?.effects, stack?.filter) },
                                  // Cut-out: only the subject of the layer stays (found on the raw footage, iOS 21)
                                  look?.let { SubjectMaskEffect.layer(it) },
                                  // its stabilization and subject tracking reframe its own picture, then crop and mask
                                  // go on that (iOS 21); where the layer sits on the canvas stays its own
                                  look?.let { ClipPlacement.layerReframe(it) },
                                  // its own crop on its own picture (iOS OverlayRenderer)
                                  look?.let { CropMask.layer(it, KeyView.ghost(it.id, live)) },
                                  *layerLook(look, fxs, lw, lh),
                                  Presentation.createForWidthAndHeight(lw, lh, Presentation.LAYOUT_SCALE_TO_FIT),
                                  look?.let { o ->
                                      var fx = cz.krechler.bombocut.model.FilterEffects.effects(o.effects, o.filter)
                                      if (stack != null) fx = cz.krechler.bombocut.model.FilterEffects.merged(fx,
                                          cz.krechler.bombocut.model.FilterEffects.effects(stack.look(0.0).effects, stack.filter), 1.0)
                                      CanvasFX.effect(fx)
                                  },
                                  // Drop Shadow: the picture a bit smaller in its frame, so the shadow fits around it
                                  // (layerBase makes up for it); sized to the layer, falling the way it is set
                                  *(if (look == null || LayerFX.pad(look) >= 1.0) emptyArray() else {
                                      val pad = LayerFX.pad(look); val r = maxOf(look.aspect ?: 1.0, 0.0001) / (lw.toDouble() / lh)
                                      listOfNotNull<androidx.media3.common.Effect>(
                                          ClipPlacement.effect(cz.krechler.bombocut.model.ClipTransform(scale = pad), lw, lh)!!,
                                          fxs.first(cz.krechler.bombocut.model.FXKind.dropShadow)?.let { fx ->
                                              DropShadowEffect(fx.shadowSettings, pad * minOf(minOf(1.0, r) * lw, minOf(1.0, 1 / r) * lh) / minOf(lw, lh)) { us ->
                                                  look.pose(LayerFX.held(look, us / 1e6)).first.rotation } },
                                          // Contact Shadow (iOS 1.5 07): the picture standing on its own bottom edge in its frame
                                          fxs.first(cz.krechler.bombocut.model.FXKind.contactShadow)?.let { ContactShadowEffect(it.contactSettings) },
                                      ).toTypedArray()
                                  }),
                                  // a Stack's crop, worked out where the layer lands on the canvas
                                  cut?.let { StackCutEffect(it) })
        val b = EditedMediaItem.Builder(media).setEffects(Effects(audio, video)).setDurationUs(us(sourceDuration))
        speed?.let { b.setSpeed(SpeedParameters(it, true)) }
        return b.build()
    }

    /** A layer's effects on its own picture before it is placed (iOS 1.4.1, in their order): the censor, the tape,
     *  the camcorder, the toy camera, the lens blurs. */
    private fun layerLook(o: Overlay?, fxs: List<cz.krechler.bombocut.model.ClipFX>, w: Int, h: Int): Array<androidx.media3.common.Effect> {
        if (o == null || fxs.isEmpty()) return emptyArray()
        val out = ArrayList<androidx.media3.common.Effect>()
        val src = FXChain.layerSource(o)
        out.addAll(FXChain.censors(fxs, (o.kind as? cz.krechler.bombocut.model.OverlayKind.Video)?.file, src, FXChain.layerPeople(o)).filterNotNull())
        val r = maxOf(o.aspect ?: 1.0, 0.0001) / (w.toDouble() / h)
        for (fx in fxs) when (fx.kind) {
            cz.krechler.bombocut.model.FXKind.dadcam -> out.add(DadcamEffect(fx.dadcamSettings, o.start))
            cz.krechler.bombocut.model.FXKind.gaussianBlur -> out.add(GaussianBlurEffect(fx.gaussianSettings))
            cz.krechler.bombocut.model.FXKind.invertColor -> out.add(InvertColorEffect(fx.invertSettings))
            cz.krechler.bombocut.model.FXKind.wiggle -> out.add(WiggleEffect(fx.wiggleSettings, o.start, LayerLooks.wiggleKey(o), free = true))
            cz.krechler.bombocut.model.FXKind.lowQuality -> out.add(LowQualityEffect(fx.lowQualitySettings, o.start, layer = true))
            cz.krechler.bombocut.model.FXKind.lensBlur, cz.krechler.bombocut.model.FXKind.helios ->
                fx.bokeh?.let { b -> out.add(BokehEffect(b, live, b.subject?.let { k -> FXChain.layerMask(o, k.maskKind)?.let { it to src } })) }
            cz.krechler.bombocut.model.FXKind.vhs -> {
                // at the size it has on the canvas, so the screen text and the lines fit the picture
                val pw = maxOf(2, (minOf(1.0, r) * w).roundToInt() / 2 * 2); val ph = maxOf(2, (minOf(1.0, 1 / r) * h).roundToInt() / 2 * 2)
                out.add(Presentation.createForWidthAndHeight(pw, ph, Presentation.LAYOUT_STRETCH_TO_FIT))
                out.add(VhsEffect(fx.vhsSettings, o.start, whole = false, clock = RecordedDate.clock(o)))
            }
            else -> {}
        }
        return out.toTypedArray()
    }

    /**
     * One video layer as its own compositor input: the filler until it starts (Transformer also wants every input
     * to start with video), the layer at its time with its speed (or speed curve) and volume, then the filler to the
     * end. A layer starting in the first 50 ms starts that much earlier in its footage instead.
     */
    private fun layerSequence(o: Overlay, total: Double, width: Int, height: Int, stack: cz.krechler.bombocut.model.ClipStack? = null,
                              stackStart: Double = 0.0, cut: ((Double) -> StackCutEffect.Cut?)? = null): EditedMediaItemSequence {
        val v = o.kind as OverlayKind.Video
        val (lw, lh) = layerSize(o, width, height)
        // a video without sound is a picture-only row: Transformer asks every row with sound for an audio track
        // from its first item and stopped the export ("Asset loader error") on a silent video
        val types = if (hasAudio(v.file)) setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO) else setOf(C.TRACK_TYPE_VIDEO)
        val b = EditedMediaItemSequence.Builder(types)
        val length = minOf(o.duration, total - o.start)
        var t = 0.0
        var lead = 0.0
        if (o.start >= 0.05) {
            fill(b, o.start, lw, lh)
            t = o.start
        } else lead = o.start
        val rt = o.curveRetime
        if (rt != null) {
            val from = v.inPoint
            val to = rt.source(rt.local(v.inPoint) + length)
            b.addItem(layerItem(v.file, v.sourceDuration, from, to, lw, lh, o.volume, length, speedProvider(rt, from), o, stack, stackStart, cut))
        } else {
            val from = maxOf(0.0, v.inPoint - lead * o.speed)
            val to = minOf(v.sourceDuration, v.inPoint + length * o.speed)
            val sp = if (abs(o.speed - 1) > 1e-4) constantSpeed(o.speed.toFloat()) else null
            b.addItem(layerItem(v.file, v.sourceDuration, from, to, lw, lh, o.volume, length + lead, sp, o, stack, stackStart, cut))
        }
        t += length + lead
        fill(b, total - t, lw, lh)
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

    /** A Stack's crop on its video layer `o` at each moment (null: it isn't in a cropped Stack). */
    fun layerCut(project: Project, o: Overlay, width: Int, height: Int): ((Double) -> StackCutEffect.Cut?)? {
        val st = project.stack(ofLayer = o.id) ?: return null
        if (!st.crops) return null
        return { t -> project.stackCut(o, t)?.let { (c, s) -> StackCutEffect.Cut(c, s, layerPose(o, t, width.toDouble() / height, project)) } }
    }

    /** Where a video layer is at timeline time t (TextLayer's placement): offset from the center, scale, turn. */
    fun layerPose(o: Overlay, t: Double, canvasAspect: Double = 9.0 / 16, project: Project? = null): RollPose {
        if (t < o.start - 1e-4 || t >= o.end) return RollPose(0.0)
        // a pinned (Track) layer moves with its point
        // Stop Motion / Slow Shutter: its moves read at the held moment; Camera Shake on top, where it is
        val u = LayerFX.held(o, t)
        val (tr, opacity) = project?.drawnPose(o, u) ?: o.pose(u)
        val a = project?.layerAnim(o, u) ?: o.anim.pose(u - o.start, o.duration)
        val sh = LayerFX.shake(o, t)
        val (fx, fy) = project?.stackFlip(o, t) ?: (false to false)
        return RollPose(opacity * a.opacity, tr.x + a.dx + (sh?.x ?: 0.0), tr.y + a.dy + (sh?.y ?: 0.0), tr.scale * a.scale * layerBase(o, canvasAspect) / LayerFX.pad(o),
                        tr.rotation + (sh?.rotation ?: 0.0), fx, fy)
    }

    /**
     * The compositor's side: inputs are the video layers (top first), then the clip rolls. Media3 draws its inputs
     * top to bottom in that order. Each input's pose as overlay settings, implemented directly because the
     * builder only takes anchors inside the frame and a slide moves a whole frame.
     */
    private class Layout(private val project: Project, private val placed: List<Placed>, private val layers: List<Overlay>,
                         private val rollOf: List<Int>, private val w: Int, private val h: Int) : VideoCompositorSettings {
        override fun getOutputSize(inputSizes: List<Size>): Size = Size(w, h)

        private var logged = 0

        override fun getOverlaySettings(inputId: Int, presentationTimeUs: Long): OverlaySettings {
            val t = presentationTimeUs / 1_000_000.0
            val p = if (inputId < layers.size) layerPose(layers[inputId], t, w.toDouble() / h, project)
                    else rollPose(placed, project, rollOf.getOrElse(inputId - layers.size) { 0 }, t)
            if (p.alpha > 0.01 && p.alpha < 0.99 && logged < 12) { logged++; android.util.Log.i("Bombocut", "blend input $inputId at $presentationTimeUs us: alpha ${p.alpha}") }
            if (inputId < layers.size && p.alpha > 0.01 && logged < 16) { logged++; android.util.Log.i("Bombocut", "layer input $inputId at $presentationTimeUs us: $p") }
            return object : OverlaySettings {
                override fun getAlphaScale(): Float = p.alpha.toFloat().coerceAtLeast(0f)
                override fun getBackgroundFrameAnchor(): android.util.Pair<Float, Float> =
                    android.util.Pair((2 * p.dx).toFloat(), (-2 * p.dy).toFloat())
                // a mirrored Stack's layer: a negative scale; Media3 scales after it turns, so the turn goes back to
                // the layer's own (StackLayers.mirror turned it the other way for a picture flipped first)
                override fun getScale(): android.util.Pair<Float, Float> =
                    android.util.Pair((p.scale * (if (p.flipX) -1 else 1)).toFloat(), (p.scale * (if (p.flipY) -1 else 1)).toFloat())
                // ours turns clockwise in radians, Media3's counter-clockwise in degrees
                override fun getRotationDegrees(): Float = ((if (p.flipX != p.flipY) 1 else -1) * Math.toDegrees(p.rotation)).toFloat()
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
    fun buildAudio(project: Project, processors: List<AudioProcessor>, range: ClosedFloatingPointRange<Double>? = null): Composition? {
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
    /** Exporting a clip's cut-out or matte (MaskExporter): its mask draws that instead. */
    @Volatile private var maskOut = MaskOut.none

    /** The project as one Media3 Composition, `width` x `height` (preview and export use the same one). */
    fun build(whole: Project, width: Int, height: Int, fps: Double? = null, livePreview: Boolean = false,
              mask: MaskOut = MaskOut.none, hdrMode: Int = Composition.HDR_MODE_KEEP_HDR): Composition? {
        if (whole.clips.isEmpty()) return null
        // a layers-only Stack's effects go on its layers (iOS 1.5 24)
        val project = whole.withStackFXOnLayers()
        live = livePreview
        maskOut = mask
        val n = project.clips.size
        val video: List<EditedMediaItemSequence>
        var settings: VideoCompositorSettings? = null
        if (blends(project)) {
            // transitions: A / B rolls blended by the compositor (the preview needs MultipleInputVideoGraph)
            val placed = placeRolls(project)
            // video layers first (drawn on top), then the clip rolls (only those that hold clips)
            val layers = videoLayers(project)
            val rolls = rolls(project, placed, width, height)
            video = layers.map { o ->
                val st = project.stack(ofLayer = o.id)
                layerSequence(o, placed.last().end, width, height, st, st?.let { project.stackTime(it)?.first } ?: 0.0,
                              layerCut(project, o, width, height))
            } + rolls.map { it.second }
            settings = Layout(project, placed, layers, rolls.map { it.first }, width, height)
        } else {
            // no transitions, or blending off: one roll, a transition plays as a cut in its middle
            val items = project.clips.mapIndexed { k, c ->
                item(c, width, height, head = project.overlap(k) / 2, tail = if (k + 1 < n) project.overlap(k + 1) / 2 else 0.0,
                     background = project.background, start = project.clipStarts[k],
                     stack = project.stack(c.id), stackStart = project.stack(c.id)?.let { project.stackTime(it)?.first } ?: 0.0,
                     stackLength = stackLength(project, c.id))
            }
            // a picture or frozen frame has no sound: the sequence keeps an audio track anyway (Media3 needs it when
            // an item without sound comes before one with sound)
            video = listOf(EditedMediaItemSequence.Builder(items).experimentalSetForceAudioTrack(true).build())
        }
        val b = Composition.Builder(video + listOfNotNull(speechSequence(project)) + soundSequences(project))
        settings?.let { b.setVideoCompositorSettings(it) }
        // over the whole picture: texts and captions; export: the frame rate asked for (the preview plays the footage's own)
        val whole = listOfNotNull(
            // the 1.4 transition looks over the clips, under the texts
            CutStyles.effect(project),
        ) + AdjustmentLayer.effects(project) + WholeFrame.adjustment(project, livePreview, width, height) + BlendLayer.effects(project, width, height, livePreview) + listOfNotNull(
            TextLayer.effect(project, width, height, livePreview),
            fps?.let { androidx.media3.effect.FrameDropEffect.createDefaultFrameDropEffect(it.toFloat()) },
        )
        // export with Auto Mix: the master stage brings the mix to the platform's loudness (not in the preview, like iOS)
        val master = if (livePreview) null else MasterStage.of(project)
        if (whole.isNotEmpty() || master != null) b.setEffects(Effects(listOfNotNull(master), whole))
        // HDR footage: kept HDR (HDR export) or turned into standard color (HdrExport.mode)
        b.setHdrMode(hdrMode)
        return b.build()
    }
}
