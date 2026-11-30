package cz.krechler.bombocut

import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.BeatGrid
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeedPoint
import cz.krechler.bombocut.model.placeNewOverlay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LayerEditsTest {
    private val e = 1e-9

    @Test fun beatGridNotes() {
        val beats = (0 until 8).map { it * 0.5 }
        // every beat, bars strong
        val quarter = BeatGrid.marks(beats, 4)
        assertEquals(8, quarter.size)
        assertEquals(listOf(2, 1, 1, 1, 2, 1, 1, 1), quarter.map { it.second })
        // every bar
        assertEquals(listOf(0.0, 2.0), BeatGrid.marks(beats, 1).map { it.first })
        // every other beat
        assertEquals(listOf(0.0, 1.0, 2.0, 3.0), BeatGrid.marks(beats, 2).map { it.first })
        // halves: one mark between beats (none after the last beat)
        val eighth = BeatGrid.marks(beats, 8)
        assertEquals(15, eighth.size)
        assertEquals(0.25, eighth[1].first, e)
        assertEquals(0, eighth[1].second)
        // quarters of a beat
        assertEquals(8 + 7 * 3, BeatGrid.marks(beats, 16).size)
    }

    @Test fun beatGridOnTheTimeline() {
        val a = AudioItem(file = "s.m4a", name = "s", sourceDuration = 10.0, inPoint = 1.0, start = 2.0, duration = 2.0,
                          speed = 2.0, beatsOn = true)
        // file seconds 1...5 play over timeline 2...4
        val t = BeatGrid.timeline(a, listOf(0.0, 1.0, 2.0, 3.0, 5.0, 6.0))
        assertEquals(listOf(2.0, 2.5, 3.0, 4.0), t)
        assertTrue(BeatGrid.timeline(a.copy(beatsOn = null), listOf(1.0)).isEmpty())
    }

    @Test fun slipClipKeepsPlaceAndLength() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 4.0, speed = 2.0)
        assertTrue(LayerEdits.canSlip(c))
        // the clip is 1 s on the timeline; dragging 0.5 s to the left brings 1 s of later footage in
        val (s, limit) = LayerEdits.slipClip(c, c.inPoint, -0.5)
        assertEquals(3.0, s.inPoint, e)
        assertEquals(5.0, s.outPoint, e)
        assertEquals(c.duration, s.duration, e)
        assertFalse(limit)
        // past the start of the file: held at 0, at the limit
        val (s2, limit2) = LayerEdits.slipClip(c, c.inPoint, 5.0)
        assertEquals(0.0, s2.inPoint, e)
        assertTrue(limit2)
        // past the end
        val (s3, limit3) = LayerEdits.slipClip(c, c.inPoint, -50.0)
        assertEquals(8.0, s3.inPoint, e)
        assertEquals(10.0, s3.outPoint, e)
        assertTrue(limit3)
        assertFalse(LayerEdits.canSlip(c.copy(inPoint = 0.0, outPoint = 10.0)))
        assertFalse(LayerEdits.canSlip(c.copy(still = true)))
    }

    @Test fun slipSoundAndLayer() {
        val a = AudioItem(file = "s.m4a", name = "s", sourceDuration = 10.0, inPoint = 1.0, start = 0.0, duration = 3.0, speed = 2.0)
        assertTrue(LayerEdits.canSlip(a))
        val (n, lim) = LayerEdits.slipAudio(a, a.inPoint, -1.0)
        assertEquals(3.0, n.inPoint, e)
        assertEquals(a.duration, n.duration, e)
        assertFalse(lim)
        assertEquals(4.0, LayerEdits.slipAudio(a, a.inPoint, -10.0).first.inPoint, e)

        val o = Overlay(kind = OverlayKind.Video("v.mp4", 6.0, 1.0), start = 1.0, duration = 2.0)
        assertTrue(LayerEdits.canSlip(o))
        val (m, _) = LayerEdits.slipLayer(o, 1.0, 0.5)
        assertEquals(0.5, (m.kind as OverlayKind.Video).inPoint, e)
        assertEquals(o.start, m.start, e)
        // a layer on a speed curve doesn't slip; a text never
        assertFalse(LayerEdits.canSlip(o.copy(speedCurve = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(1.0, 2.0)), curveIn = 1.0, curveSpan = 2.0)))
        assertFalse(LayerEdits.canSlip(Overlay(kind = OverlayKind.Text("Hi"))))
    }

    @Test fun layerSpeedKeepsFootage() {
        val o = Overlay(kind = OverlayKind.Video("v.mp4", 20.0, 0.0), start = 1.0, duration = 4.0,
                        keys = listOf(OverlayKey(t = 2.0, transform = ClipTransform(), opacity = 1.0)))
        val f = LayerEdits.withSpeed(o, 2.0, timeline = 30.0)
        assertEquals(2.0, f.speed, e)
        assertEquals(2.0, f.duration, e)
        assertEquals(1.0, f.keys[0].t, e)
        // slower, but never past the end of the video
        val s = LayerEdits.withSpeed(o, 0.5, timeline = 6.0)
        assertEquals(5.0, s.duration, e)
        // pictures don't change
        val pic = Overlay(kind = OverlayKind.Image("p.png"))
        assertEquals(pic, LayerEdits.withSpeed(pic, 2.0, 30.0))
    }

    @Test fun soundSpeed() {
        val a = AudioItem(file = "s.m4a", name = "s", sourceDuration = 10.0, start = 0.0, duration = 4.0)
        val f = LayerEdits.withSpeed(a, 2.0, timeline = 20.0)
        assertEquals(2.0, f.duration, e)
        // slower: longer, held by the file's end and the video's end
        assertEquals(8.0, LayerEdits.withSpeed(a, 0.5, timeline = 20.0).duration, e)
        assertEquals(5.0, LayerEdits.withSpeed(a, 0.5, timeline = 5.0).duration, e)
        assertEquals(a, LayerEdits.withSpeed(a, 1.0, 20.0))
    }

    @Test fun cutKinds() {
        assertNull(LayerEdits.cutWithKind(CutTransition(), MotionAnim.none, 0.5))
        assertEquals(CutTransition(MotionAnim.fade, 0.7), LayerEdits.cutWithKind(null, MotionAnim.fade, 0.7))
        // a kept length stays; a smooth cut is short, and leaving it goes back to the default
        assertEquals(1.2, LayerEdits.cutWithKind(CutTransition(MotionAnim.fade, 1.2), MotionAnim.slideLeft, 0.5)!!.duration, e)
        assertEquals(0.2, LayerEdits.cutWithKind(CutTransition(MotionAnim.fade, 1.2), MotionAnim.smooth, 0.5)!!.duration, e)
        assertEquals(0.5, LayerEdits.cutWithKind(CutTransition(MotionAnim.smooth, 0.2), MotionAnim.pop, 0.5)!!.duration, e)
        assertEquals(true, LayerEdits.cutWithKind(null, MotionAnim.fade, 0.5)!!.handles)
    }

    @Test fun maxCutLength() {
        // no handles: 45 % of the shorter clip
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 2.0)
        val p = Project(name = "t", clips = listOf(a, b))
        assertEquals(0.9, LayerEdits.maxCutDuration(p, 0), e)
        // footage past the cut adds to it
        val p2 = Project(name = "t", clips = listOf(a.copy(outPoint = 3.0), b.copy(inPoint = 0.5)))
        assertEquals(minOf(0.675 + 0.5, 1.35 + 0.675), LayerEdits.maxCutDuration(p2, 0), e)
        assertEquals(0.5, LayerEdits.maxCutDuration(p, 3), e)
    }

    @Test fun cutToEveryCut() {
        val c = (0 until 3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 3.0) }
        val p = Project(name = "t", clips = listOf(c[0], c[1].copy(cut = CutTransition(MotionAnim.pop, 0.8)), c[2]))
        val q = LayerEdits.cutToAll(p, 0)
        assertNull(q.clips[0].cut)
        assertEquals(MotionAnim.pop, q.clips[2].cut!!.kind)
        assertEquals(0.8, q.clips[2].cut!!.duration, e)
    }

    @Test fun soundFromVideo() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 6.0, speed = 2.0, volume = 0.7)
        val a = LayerEdits.soundFromClip(c, 3.0, "Clip sound")!!
        assertEquals("a.mp4", a.file)
        assertEquals(2.0, a.inPoint, e)
        assertEquals(3.0, a.start, e)
        assertEquals(2.0, a.duration, e)
        assertEquals(2.0, a.speed, e)
        assertEquals(0.7, a.volume, e)
        // the same stretch of the file plays
        assertEquals(c.outPoint, a.inPoint + a.duration * a.speed, e)
        assertNull(LayerEdits.soundFromClip(c.copy(still = true), 0.0, "x"))
        assertNull(LayerEdits.soundFromClip(c.copy(speedCurve = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(1.0, 2.0))), 0.0, "x"))
        val p = LayerEdits.withClipSound(Project(name = "t", clips = listOf(c)), c.id, a)
        assertEquals(0.0, p.clips[0].volume, e)
        assertEquals(1, p.audio.size)
    }

    @Test fun copyAsOverlay() {
        // a 16:9 clip fitted in a 9:16 canvas: full width; an overlay starts at 70 % of the fit, so it's scaled up
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 1.0, outPoint = 5.0, speed = 2.0, aspect = 16.0 / 9,
                     volume = 0.5, transform = ClipTransform(x = 0.1, scale = 1.5))
        val o = LayerEdits.overlayFromClip(c, 4.0, 9.0 / 16)!!
        val v = o.kind as OverlayKind.Video
        assertEquals("a.mp4", v.file)
        assertEquals(1.0, v.inPoint, e)
        assertEquals(2.0, o.duration, e)
        assertEquals(2.0, o.speed, e)
        assertEquals(4.0, o.start, e)
        assertEquals(0.5, o.volume, e)
        assertEquals(0.1, o.transform.x, e)
        assertEquals(1.5 / 0.7, o.transform.scale, 1e-6)
        // the same footage plays
        assertEquals(c.outPoint, o.sourceTime(o.end), e)
    }

    @Test fun newOverlayRow() {
        val t = Overlay(kind = OverlayKind.Text("a"), start = 0.0, duration = 3.0, track = 0)
        val p = Project(name = "t", overlays = listOf(t))
        // over the text: a new row on top, the text moves down a row
        val (q, o) = p.placeNewOverlay(Overlay(kind = OverlayKind.Text("b"), start = 1.0, duration = 1.0))
        assertEquals(0, o.track)
        assertEquals(1, q.overlays.first { it.id == t.id }.track)
        // somewhere free: the top row
        val (_, o2) = p.placeNewOverlay(Overlay(kind = OverlayKind.Text("c"), start = 5.0, duration = 1.0))
        assertEquals(0, o2.track)
    }

    @Test fun disabledSurvivesJson() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, disabled = true)
        val a = AudioItem(file = "s", name = "s", sourceDuration = 1.0, start = 0.0, duration = 1.0, disabled = true, beatNote = 8)
        val o = Overlay(kind = OverlayKind.Text("x"), disabled = true)
        val p = Project(name = "t", clips = listOf(c), audio = listOf(a), overlays = listOf(o))
        val s = BomboJson.encodeToString(Project.serializer(), p)
        val back = BomboJson.decodeFromString(Project.serializer(), s)
        assertTrue(back.clips[0].isOff)
        assertTrue(back.audio[0].isOff)
        assertEquals(8, back.audio[0].beatNote)
        assertTrue(back.overlays[0].isOff)
        // enabled things leave the key out, like Swift's nil
        val on = BomboJson.encodeToString(Project.serializer(), p.copy(clips = listOf(c.copy(disabled = null))))
        assertFalse(on.substringAfter("\"clips\"").substringBefore("\"overlays\"").contains("disabled"))
        assertNotNull(back)
    }

    @Test fun fadesToEverySound() {
        val a = AudioItem(file = "a", name = "a", sourceDuration = 5.0, start = 0.0, duration = 5.0, fadeIn = 1.0, fadeOut = 2.0)
        val b = AudioItem(file = "b", name = "b", sourceDuration = 5.0, start = 6.0, duration = 1.0)
        val p = LayerEdits.fadesToAll(Project(name = "t", audio = listOf(a, b)), a.id)
        assertEquals(1.0, p.audio[1].fadeIn!!, e)
        assertEquals(2.0, p.audio[1].fadeOut!!, e)
        // played: each at most half the sound
        assertEquals(0.5, p.audio[1].fades.second, e)
    }
}
