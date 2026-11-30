// The pure edits behind the layer, sound, clip-sound and transition tools, ported from
// Bombocut/Editor/EditorModel.swift (iOS 1.3.2): copyClipAsOverlay (overlay(from:at:)), extractClipAudio,
// setOverlaySpeed (static setSpeed), setAudioSpeed, slip (canSlip / slipDrag), setCutTransition, maxCutDuration,
// Disable / Enable, Fades to all sounds; Project.placeNewOverlay (Overlay.swift) and BeatGrid (Engine/Beats.swift).
package cz.krechler.bombocut.model

import java.util.UUID
import kotlin.math.abs

/** The marks for a note value from the found beats (in 4/4: a beat is a 1/4 note, 4 beats a bar). */
object BeatGrid {
    /** 1/1, 1/2, 1/4, 1/8, 1/16. */
    val notes = listOf(1, 2, 4, 8, 16)

    /** Source seconds of every mark and how strong it is (2 = bar, 1 = beat, 0 = between beats). */
    fun marks(beats: List<Double>, note: Int): List<Pair<Double, Int>> {
        val out = ArrayList<Pair<Double, Int>>()
        val per = maxOf(1, note / 4)                          // marks per beat
        val skip = if (note >= 4) 1 else 4 / maxOf(note, 1)   // beats per mark
        for ((k, b) in beats.withIndex()) {
            if (k % skip == 0) out.add(b to if (k % 4 == 0) 2 else 1)
            if (per <= 1 || k + 1 >= beats.size) continue
            val step = (beats[k + 1] - b) / per
            for (j in 1 until per) out.add(b + step * j to 0)
        }
        return out
    }

    /** Where a sound's marks are on the timeline, from the beats found in its file (iOS AudioItem.timelineBeats). */
    fun timeline(a: AudioItem, found: List<Double>): List<Double> {
        if (a.beatsOn != true) return emptyList()
        val sp = maxOf(a.speed, 0.01)
        return marks(found, a.beatNote ?: 4).mapNotNull { (s, _) ->
            val t = a.start + (s - a.inPoint) / sp
            if (t >= a.start - 1e-6 && t <= a.end + 1e-6) t else null
        }
    }
}

object LayerEdits {
    // MARK: Slip

    /** A sound with more of its file before or after the part that plays. */
    fun canSlip(a: AudioItem): Boolean = a.sourceDuration - a.duration * a.speed > 0.05

    /** A video layer with more of its file before or after the part that plays (not on a speed curve). */
    fun canSlip(o: Overlay): Boolean {
        val v = o.kind as? OverlayKind.Video ?: return false
        if (o.curveRetime != null) return false
        return v.sourceDuration - o.duration * o.speed > 0.05
    }

    fun canSlip(c: Clip): Boolean = !c.still && c.stack == null && c.sourceDuration - (c.outPoint - c.inPoint) > 0.05

    /** The new in point and whether the finger pulled past the footage's end (iOS shows a red edge then). */
    data class Slipped(val inPoint: Double, val atLimit: Boolean)

    /**
     * The finger moved `dt` timeline seconds since the drag began at in point `dragFrom`: dragging left brings later
     * footage in, like pulling the film through. `perSecond`: source seconds per timeline second.
     */
    fun slipIn(dragFrom: Double, dt: Double, perSecond: Double, most: Double): Slipped {
        val want = dragFrom - dt * perSecond
        val m = maxOf(0.0, most)
        return Slipped(want.coerceIn(0.0, m), want < 0 || want > m)
    }

    /** A clip with its footage slid to `newIn` (same place, same length; keyframes stay on their frames' place in the clip). */
    fun slipped(c0: Clip, newIn: Double): Clip {
        val len = c0.outPoint - c0.inPoint
        val shift = newIn - c0.inPoint
        var c = c0.copy(inPoint = newIn, outPoint = newIn + len, keyframes = c0.keyframes.map { it.copy(t = it.t + shift) })
        if (c0.hasCurve && c0.sticksCurve) c = c.copy(speedCurve = c.stuckCurve(c0))
        return c
    }

    fun slipClip(c0: Clip, dragFrom: Double, dt: Double): Pair<Clip, Boolean> {
        val len = c0.outPoint - c0.inPoint
        val s = slipIn(dragFrom, dt, len / maxOf(c0.duration, 1e-6), c0.sourceDuration - len)
        return slipped(c0, s.inPoint) to s.atLimit
    }

    fun slipAudio(a0: AudioItem, dragFrom: Double, dt: Double): Pair<AudioItem, Boolean> {
        val s = slipIn(dragFrom, dt, a0.speed, a0.sourceDuration - a0.duration * a0.speed)
        return a0.copy(inPoint = s.inPoint) to s.atLimit
    }

    fun slipLayer(o0: Overlay, dragFrom: Double, dt: Double): Pair<Overlay, Boolean> {
        val v = o0.kind as? OverlayKind.Video ?: return o0 to false
        val s = slipIn(dragFrom, dt, o0.speed, v.sourceDuration - o0.duration * o0.speed)
        return o0.copy(kind = v.copy(inPoint = s.inPoint)) to s.atLimit
    }

    // MARK: Speed

    /** A video layer at a new speed: the same footage plays, so its length (and its keyframes) follow. */
    fun withSpeed(o0: Overlay, v0: Double, timeline: Double): Overlay {
        if (o0.kind !is OverlayKind.Video) return o0
        val v = v0.coerceIn(0.1, 10.0)
        var o = o0
        if (o.isCurved) {
            // a constant speed replaces the curve: the footage it plays now stays, at the new speed
            val k = o.kind as OverlayKind.Video
            val full = o.sourceTime(o.end) - k.inPoint
            o = o.copy(speedCurve = null, curveIn = null, curveSpan = null, speed = maxOf(full / maxOf(o.duration, 0.01), 0.05))
        }
        if (abs(o.speed - v) <= 1e-6) return o
        val ratio = o.speed / v
        o = o.copy(speed = v)
        val len = minOf(o.duration * ratio, o.maxDuration ?: Double.POSITIVE_INFINITY, maxOf(0.2, timeline - o.start))
        val d = maxOf(0.2, len)
        return o.copy(duration = d, keys = o.keys.map { it.copy(t = minOf(it.t * ratio, d)) })
    }

    /** A sound faster or slower (pitch kept): the same stretch of the file, never past the video's or the file's end. */
    fun withSpeed(a: AudioItem, v: Double, timeline: Double): AudioItem {
        if (abs(a.speed - v) <= 0.001) return a
        val span = a.duration * a.speed
        val fileLeft = (a.sourceDuration - a.inPoint) / v
        val room = maxOf(0.2, timeline - a.start)
        return a.copy(speed = v, duration = minOf(span / v, fileLeft, room))
    }

    // MARK: Transitions between clips

    /**
     * The transition a cut gets when a kind is picked: none takes it away; a smooth cut is a few frames, the others
     * start at the default length (Settings), and a kept length stays.
     */
    fun cutWithKind(old: CutTransition?, kind: MotionAnim, defaultLength: Double,
                    lastSnap: Double? = null, lastShutter: Double? = null): CutTransition? {
        if (kind == MotionAnim.none) return null
        var d = old?.duration ?: defaultLength
        if (kind == MotionAnim.smooth && old?.kind != MotionAnim.smooth) d = 0.2
        if (kind != MotionAnim.smooth && old?.kind == MotionAnim.smooth) d = defaultLength
        val c = CutTransition(kind = kind, duration = d)
        // the moves start with the snappiness and blur used last
        return if (c.moves && (lastSnap != null || lastShutter != null))
            c.copy(snap = old?.snap ?: lastSnap, shutter = old?.shutter ?: lastShutter) else c
    }

    /**
     * A transition look (Flash, Shake, Light Leak, Glitch) on a cut, with `style`'s settings. Underneath it stays a
     * crossfade (what apps that don't know the look play). Null when the cut already has this look.
     */
    fun cutWithStyle(old: CutTransition?, style: CutStyle, defaultLength: Double): CutTransition? {
        if (old?.style?.kind == style.kind) return null
        var d = old?.duration ?: defaultLength
        if (old?.kind == MotionAnim.smooth) d = defaultLength
        return CutTransition(kind = MotionAnim.fade, duration = d, style = style)
    }

    /** The longest the transition at cut k can be: 45 % of the shorter clip plus what their footage past the cut adds. */
    fun maxCutDuration(p: Project, k: Int): Double {
        if (k < 0 || k + 1 >= p.clips.size) return 0.5
        val a = p.clips[k]; val b = p.clips[k + 1]
        val capA = a.duration * 0.45; val capB = b.duration * 0.45
        val most = minOf(capB + minOf(b.headHandle, capA), capA + minOf(a.tailHandle, capB))
        return maxOf(0.1, maxOf(minOf(capA, capB), most))
    }

    /** The middle of the transition into clip k (where the playhead goes to show it). */
    fun cutMiddle(p: Project, k: Int): Double {
        val s = p.cutShape(k)
        return p.clipStarts[k] - s.head + (s.head + s.shrink + s.tail) / 2
    }

    /** The same transition (kind and length) on every cut, from the one at cut k (iOS applyCutToAll). */
    fun cutToAll(p: Project, k: Int): Project {
        val src = p.clips.getOrNull(k + 1)?.cut
        return p.copy(clips = p.clips.mapIndexed { j, c -> if (j == 0) c else c.copy(cut = src?.copy(handles = true)) })
    }

    // MARK: Clip sound and copy as overlay

    /**
     * The clip's sound as a sound item where the clip plays: the same file and the same part of it (on Android the
     * sound reads the video file itself, iOS writes its own m4a; both open the other's), its speed, volume and
     * speech settings. Null for stills, clips in a Stack and clips with a speed curve (a sound has one speed).
     */
    fun soundFromClip(c: Clip, start: Double, name: String): AudioItem? {
        if (c.still || c.stack != null || c.hasCurve || c.duration <= 0.05) return null
        return AudioItem(file = c.mediaFile, name = name, sourceDuration = c.sourceDuration, inPoint = c.inPoint,
                         start = start, duration = c.duration, speed = c.rate, volume = c.volume, speech = c.speech)
    }

    /** Sound from video: the new sound added, the clip itself muted (one undo step). */
    fun withClipSound(p: Project, clipID: UUID, a: AudioItem): Project =
        p.copy(audio = p.audio + a, clips = p.clips.map { if (it.id == clipID) it.copy(volume = 0.0) else it })

    /**
     * The clip as a video overlay: same file and part (not rendered), placement and opacity (with their keyframes),
     * the Adjust effects, speed (a curve comes along), volume, in / out animation, the mask (as a cut-out), framing.
     */
    fun overlayFromClip(c: Clip, start: Double, canvasAspect: Double): Overlay? {
        val len = c.duration
        if (len <= 0.05) return null
        val a = canvasAspect
        var o = Overlay(kind = OverlayKind.Video(c.mediaFile, c.sourceDuration, c.inPoint), start = start, duration = len,
                        aspect = c.aspect ?: a,
                        // the same file as the Photos item (not a reversed copy, not a held picture made into video)
                        asset = if (c.reversed == null && !c.still) c.asset else null,
                        speed = ((c.outPoint - c.inPoint) / len).coerceIn(0.1, 10.0))
        if (c.hasCurve) o = o.copy(speedCurve = c.speedCurve, curveIn = c.inPoint, curveSpan = c.outPoint - c.inPoint)
        // the same size on the canvas: a clip fits (or fills) the canvas, an overlay starts at 70 % of it
        val clipW = c.baseFraction(a).first
        val overW = maxOf(o.baseFraction(a).first, 1e-6)
        val k = clipW / overW
        fun placed(t: ClipTransform) = t.copy(scale = t.scale * k)
        val first = c.keyframes.firstOrNull()?.look ?: c.staticLook
        o = o.copy(transform = placed(first.transform), opacity = first.opacity, effects = first.effects)
        if (c.keyframes.isNotEmpty()) {
            val rt = c.retime
            o = o.copy(keys = c.keyframes.map { kf ->
                OverlayKey(t = rt.local(kf.t).coerceIn(0.0, len), transform = placed(kf.look.transform),
                           opacity = kf.look.opacity, ease = kf.ease, easeDir = kf.easeDir, effects = kf.look.effects)
            })
        }
        return o.copy(volume = c.volume, anim = c.anim,
                      // an overlay's mask is a cut-out: no background to treat
                      mask = c.mask?.copy(blur = 0.0, dim = 0.0, desaturate = 0.0),
                      stabilization = c.stabilization, tracking = c.tracking, crop = c.crop, filter = c.filter, fx = c.fx,
                      autoZoom = c.autoZoom, key = c.key, desqueeze = c.desqueeze,
                      // iOS 1.4: a video is a video wherever it lies
                      reversed = c.reversed, speech = c.speech,
                      fadeIn = c.fadeIn.takeIf { it > 0.001 }, fadeOut = c.fadeOut.takeIf { it > 0.001 },
                      pitchCorrect = if (c.pitchCorrect) null else false)
    }

    /**
     * A video layer as a main track clip (iOS clip(from:), the other way of overlayFromClip): same file and part,
     * speed (a curve when it still covers the whole part), placement and opacity with their keyframes, Adjust,
     * filter, crop, chroma key, AutoZoom, stabilization, tracking, sound, in / out animation. Blend mode, pin and
     * "behind the subject" have no meaning in the main track and stay behind.
     */
    fun clipFromOverlay(o: Overlay, canvasAspect: Double): Clip? {
        val v = o.kind as? OverlayKind.Video ?: return null
        if (o.duration <= 0.05) return null
        val a = canvasAspect
        val out = o.sourceTime(o.end).coerceIn(v.inPoint + 0.05, v.sourceDuration)
        var c = Clip(mediaFile = v.file, sourceDuration = v.sourceDuration, inPoint = v.inPoint, outPoint = out,
                     aspect = o.aspect ?: a, desqueeze = o.desqueeze)
        val pts = o.speedCurve; val ci = o.curveIn; val cs = o.curveSpan
        c = if (o.isCurved && pts != null && ci != null && cs != null && kotlin.math.abs(ci - v.inPoint) < 0.01 && kotlin.math.abs(ci + cs - out) < 0.02)
            c.copy(speedCurve = pts)      // the curve still covers exactly this part: it comes along as it is
        else c.copy(speed = ((out - v.inPoint) / o.duration).coerceIn(0.1, 10.0))
        // the same size on the canvas: a layer starts at 70 % of the canvas, a clip fits it
        val k = o.baseFraction(a).first / maxOf(c.baseFraction(a).first, 1e-6)
        fun placed(t: ClipTransform) = t.copy(scale = t.scale * k)
        c = c.copy(transform = placed(o.transform), opacity = o.opacity, effects = o.effects)
        if (o.keys.isNotEmpty()) {
            val kfs = o.keys.map { key ->
                Keyframe(t = o.sourceTime(o.start + key.t),
                         look = Look(placed(key.transform), key.opacity, key.effects ?: o.effects), ease = key.ease, easeDir = key.easeDir)
            }
            c = c.copy(keyframes = kfs, transform = kfs[0].look.transform, opacity = kfs[0].look.opacity)
        }
        return c.copy(volume = o.volume, anim = o.anim, mask = o.mask, stabilization = o.stabilization, tracking = o.tracking,
                      crop = o.crop, filter = o.filter, fx = o.fx, key = o.key, autoZoom = o.autoZoom, reversed = o.reversed,
                      speech = o.speech, fadeIn = o.fadeIn ?: 0.0, fadeOut = o.fadeOut ?: 0.0, pitchCorrect = o.keepsPitch,
                      asset = o.asset, disabled = o.disabled)
    }

    /**
     * iOS moveOverlayToMainTrack: the video layer goes down into the main track, at the cut nearest to where it
     * starts (the clips after it move on). Returns the project and the new clip's id (null: it can't).
     */
    fun toMainTrack(p: Project, id: UUID): Pair<Project, UUID>? {
        val oi = p.overlays.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return null
        val o = p.overlays[oi]
        if (p.stackOfLayer(o.id) != null) return null
        val c = clipFromOverlay(o, p.canvas.aspect) ?: return null
        val cuts = p.clipStarts + p.duration
        val at = cuts.indices.minByOrNull { kotlin.math.abs(cuts[it] - o.start) } ?: p.clips.size
        val clips = p.clips.toMutableList().also { it.add(minOf(at, it.size), c) }
        return p.copy(overlays = p.overlays.filter { it.id != id }, clips = clips) to c.id
    }

    /**
     * iOS moveClipToLayer (lift and let go where it is): the clip goes up into a layer right where it starts, the
     * clips after it close the gap. Returns the project and the new layer's id.
     */
    fun toLayer(p: Project, clipID: UUID): Pair<Project, UUID>? {
        if (p.clips.size < 2) return null
        val i = p.clips.indexOfFirst { it.id == clipID }.takeIf { it >= 0 } ?: return null
        val o = overlayFromClip(p.clips[i], p.clipStarts[i], p.canvas.aspect) ?: return null
        val shorter = p.copy(clips = p.clips.filter { it.id != clipID },
                             stacks = p.stacks.map { it.copy(clipIDs = it.clipIDs.filter { c -> c != clipID }) }).cleanStacks()
        val (q, n) = shorter.placeNewOverlay(o.copy(start = minOf(o.start, maxOf(0.0, shorter.duration - 0.2))))
        return q.copy(overlays = q.overlays + n) to n.id
    }

    /** iOS fitOverlay: a picture or video fills (or fits whole in) the frame, centered, upright, at its starting size. */
    fun fitTransform(o: Overlay, fill: Boolean, canvasAspect: Double): ClipTransform {
        val base = o.baseFraction(canvasAspect)
        val goal = Clip.baseFraction(o.aspect ?: canvasAspect, fill, canvasAspect)
        return ClipTransform(scale = goal.first / maxOf(base.first, 1e-6))
    }

    // MARK: Fades to every sound

    /** The same fade seconds on every sound (a short sound gets at most half its length each, as always). */
    fun fadesToAll(p: Project, from: UUID): Project {
        val s = p.audio.firstOrNull { it.id == from } ?: return p
        return p.copy(audio = p.audio.map { if (it.id == from) it else it.copy(fadeIn = s.fadeIn, fadeOut = s.fadeOut) })
    }
}

/**
 * A new overlay gets the top free row over its time (iOS Project.placeNewOverlay): the nearest row above the ones it
 * would cover, or a new row on top. Returns the project (rows maybe pushed down) and the overlay with its row.
 */
fun Project.placeNewOverlay(o: Overlay): Pair<Project, Overlay> {
    var p = normalizeOverlays()
    val rows = p.overlayRows()
    val s0 = o.start; val e0 = o.end
    fun free(r: Int) = rows[r].all { it.end <= s0 + 0.001 || it.start >= e0 - 0.001 }
    // after normalizeOverlays the rows are tracks 0, 1, 2 ... (0 = the top row), so a row's index is its track
    val covering = rows.indices.filter { !free(it) }
    var track = 0
    covering.minOrNull()?.let { top -> track = (0 until top).reversed().firstOrNull { free(it) } ?: -1 }
    if (track == -1) {
        p = p.copy(overlays = p.overlays.map { it.copy(track = (it.track ?: 0) + 1) })
        track = 0
    }
    return p to o.copy(track = track)
}

// MARK: Freeze frame of a video layer (iOS 1.4 freezeOverlay)

object LayerFreeze {
    /** How long the held frame shows (iOS StillVideo.defaultDuration). */
    const val held = 2.0

    /** The held frame as a picture layer that looks just like the video at `t` (placement, Adjust, filter, crop, blend). */
    fun still(cur: Overlay, t: Double, cut: Double, file: String): Overlay {
        val (tr0, op) = cur.pose(t)
        var tr = tr0
        cur.autoZoom?.let { z -> if (cur.duration > 0.01) tr = z.apply(tr, ((t - cur.start) / cur.duration).coerceIn(0.0, 1.0)) }
        return Overlay(kind = OverlayKind.Image(file), start = cut, duration = held, transform = tr, opacity = op,
                       aspect = cur.aspect, desqueeze = cur.desqueeze, effects = cur.effectsAt(t), filter = cur.filter,
                       crop = cur.crop, key = cur.key, mask = cur.mask, blend = cur.blend, behindSubject = cur.behindSubject,
                       pin = cur.pin, track = cur.track)
    }

    /**
     * The held frame between the two halves of the video (or before / after it at its very ends); the rest of
     * that row moves on by the held time, the other rows and the main track stay. `halves`: the video cut at `cut`.
     */
    fun place(p: Project, id: UUID, cut: Double, still: Overlay, halves: Pair<Overlay, Overlay>?): Project {
        val cur = p.overlays.firstOrNull { it.id == id } ?: return p
        val row = cur.track
        var list = p.overlays.map {
            if (it.id != cur.id && it.track == row && it.start >= cut - 0.001) it.copy(start = it.start + held) else it
        }.toMutableList()
        val j = list.indexOfFirst { it.id == cur.id }
        val atEnd = halves == null && cut > cur.start + 0.05
        when {
            halves != null -> {
                list[j] = halves.first
                list.add(j + 1, halves.second.copy(start = halves.second.start + held))
                list.add(j + 1, still)
            }
            atEnd -> list.add(j + 1, still.copy(start = cur.end))
            else -> {
                // at its very start: the held frame comes first, the video after it
                list[j] = list[j].copy(start = list[j].start + held)
                list.add(j, still.copy(start = cur.start))
            }
        }
        return p.copy(overlays = list)
    }
}
