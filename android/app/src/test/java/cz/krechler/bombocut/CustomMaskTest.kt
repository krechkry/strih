package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.addStroke
import cz.krechler.bombocut.editor.clearStrokes
import cz.krechler.bombocut.editor.editedMask
import cz.krechler.bombocut.editor.maskMoves
import cz.krechler.bombocut.editor.setClipMask
import cz.krechler.bombocut.editor.strokePoints
import cz.krechler.bombocut.editor.withStroke
import cz.krechler.bombocut.engine.SubjectMasks
import cz.krechler.bombocut.engine.maskSource
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.MaskPicks
import cz.krechler.bombocut.model.MaskStroke
import cz.krechler.bombocut.model.PickMath
import cz.krechler.bombocut.model.PickSample
import cz.krechler.bombocut.model.PickTrail
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SubjectMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mask > Custom: painted objects (iOS maskPaint, MaskPicks, InstanceMap.pick, PickFollower), the model faked. */
class CustomMaskTest {
    private val W = 40
    private val H = 20

    /** Two objects: a block on the left (x 4..13) and one on the right (x 24..33), rows 5..14. */
    private fun block(x0: Int, x1: Int) = FloatArray(W * H) { i -> val x = i % W; val y = i / W; if (x in x0..x1 && y in 5..14) 1f else 0f }
    private val left = block(4, 13)
    private val right = block(24, 33)
    private var asked = 0

    /** A fake model: the object under the point (nothing on the background). */
    private fun obj(p: Pair<Double, Double>, not: List<Pair<Double, Double>>): FloatArray? {
        asked++
        return listOf(left, right).firstOrNull { PickMath.at(it, W, H, p) >= 0.5f }
    }

    @Test fun eachTouchedObjectIsPickedWholeAndAskedForOnce() {
        // a stroke across the left object, a dot on the right one
        val keep = (0..9).map { (0.12 + it * 0.02) to 0.5 } + listOf(0.7 to 0.5)
        val m = PickMath.mask(keep, emptyList(), W, H, ::obj)
        assertEquals(left.sum() + right.sum(), m.sum(), 1e-3f)
        // the points inside the left object after the first are not asked again
        assertEquals(2, asked)
    }

    @Test fun backgroundAndWholeFrameAreLeftOut() {
        assertEquals(0f, PickMath.mask(listOf(0.5 to 0.05), emptyList(), W, H, ::obj).sum())
        val all = FloatArray(W * H) { 1f }
        assertEquals(0f, PickMath.mask(listOf(0.5 to 0.5), emptyList(), W, H) { _, _ -> all }.sum())
    }

    @Test fun thinSpreadsAlongTheStroke() {
        val pts = (0 until 100).map { it / 100.0 to 0.0 }
        val t = PickMath.thin(pts, 5)
        assertEquals(5, t.size)
        assertEquals(pts.first(), t.first()); assertEquals(pts.last(), t.last())
        assertEquals(pts, PickMath.thin(pts, 200))
    }

    @Test fun pointsAreWellInsideTheObject() {
        val f = PickMath.points(left, W, H)
        assertTrue(f.size in 2..10)
        for ((x, y) in PickMath.pts(f)) assertTrue(PickMath.at(left, W, H, x to y) >= 0.5f)
    }

    @Test fun trailFollowsAndHoldsTheLastPlacesWhenLost() {
        val start = PickTrail(PickMath.points(left, W, H), emptyList())
        // next frame: the object moved right
        val moved = block(8, 17)
        start.step(W, H) { _, _ -> listOf(moved) to emptyList() }
        val now = PickMath.pts(start.keep)
        assertTrue(now.all { PickMath.at(moved, W, H, it) >= 0.5f })
        // lost: nothing found, the points stay
        val before = start.keep
        val m = start.step(W, H) { _, _ -> emptyList<FloatArray>() to emptyList() }
        assertEquals(before, start.keep)
        assertEquals(0f, m.sum())
        assertEquals(PickSample(1.235, before, emptyList()), start.sample(1.2345))
    }

    @Test fun strokeLikeIos() {
        // canvas = picture; points closer than 0.012 thinned, off the picture left out, rounded to 4 places
        val f = strokePoints(listOf(0.1 to 0.1, 0.105 to 0.1, 0.2 to 0.123456, 1.5 to 0.5)) { x, y -> x to y }!!
        assertEquals(listOf(0.1, 0.1, 0.2, 0.1235), f)
        assertNull(strokePoints(listOf(2.0 to 2.0)) { x, y -> x to y })
        // a long scribble is halved
        val long = strokePoints((0 until 100).map { it * 0.0099 to 0.5 }) { x, y -> x to y }!!
        assertTrue(long.size <= 100)
    }

    @Test fun anotherFrameStartsOverAndPaintingDropsTheFollowing() {
        val s1 = MaskStroke(true, listOf(0.1, 0.1))
        val p = withStroke(null, 1.0, s1).copy(samples = listOf(PickSample(1.0, listOf(0.1, 0.1), emptyList())))
        val same = withStroke(p, 1.01, MaskStroke(false, listOf(0.2, 0.2)))
        assertEquals(2, same.strokes.size); assertFalse(same.followed); assertEquals(1.0, same.anchor, 0.0)
        val other = withStroke(p, 2.0, s1)
        assertEquals(1, other.strokes.size); assertEquals(2.0, other.anchor, 0.0)
    }

    @Test fun sourcesOfCustomMasks() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, inPoint = 0.5, outPoint = 3.5)
        // nothing painted to keep: no mask yet
        assertNull(c.copy(mask = SubjectMask(kind = SubjectMask.Kind.custom)).maskSource)
        assertNull(c.copy(mask = SubjectMask(kind = SubjectMask.Kind.custom, picks = MaskPicks(1.0, listOf(MaskStroke(false, listOf(0.5, 0.5)))))).maskSource)
        // painted, not followed: only the painted frame
        val picks = MaskPicks(1.0, listOf(MaskStroke(true, listOf(0.5, 0.5))))
        val a = c.copy(mask = SubjectMask(kind = SubjectMask.Kind.custom, picks = picks)).maskSource!!
        assertEquals(1.0, a.t0, 0.0); assertEquals(1.0, a.t1, 0.0)
        // followed (from the iPhone, or here): the whole clip, its own cache entry
        val followed = picks.copy(samples = listOf(PickSample(0.5, listOf(0.5, 0.5), emptyList()), PickSample(3.5, listOf(0.6, 0.5), emptyList())))
        val b = c.copy(mask = SubjectMask(kind = SubjectMask.Kind.custom, picks = followed)).maskSource!!
        assertEquals(0.5, b.t0, 0.0); assertEquals(3.5, b.t1, 0.0)
        assertNotEquals(SubjectMasks.key(a), SubjectMasks.key(b))
        // People keeps its old cache entry (masks found before stay)
        val ppl = c.copy(mask = SubjectMask(kind = SubjectMask.Kind.person)).maskSource!!
        assertNull(ppl.picks)
        // a Stack has no custom mask (iOS skips it)
        assertNull(c.maskSource(SubjectMask(kind = SubjectMask.Kind.custom, picks = followed)))
        // a picture: its one frame with the strokes
        val pic = SubjectMasks.pictureSource("p.jpg", SubjectMask(kind = SubjectMask.Kind.custom, picks = MaskPicks(0.0, picks.strokes)))!!
        assertTrue(pic.still)
    }

    @Test fun samplesFromTheIphoneAreRead() {
        val p = MaskPicks(1.0, listOf(MaskStroke(true, listOf(0.5, 0.5))),
            listOf(PickSample(1.0, listOf(0.5, 0.5), emptyList()), PickSample(2.0, listOf(0.7, 0.5), listOf(0.1, 0.1))))
        assertEquals(listOf(0.5 to 0.5, 0.7 to 0.5), p.points(1.5).first)
        assertEquals(listOf(0.7 to 0.5), p.points(3.0).first)
    }

    @Test fun paintingFromThePanel() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.selectedClipID = c.id
        assertTrue(m.maskMoves)
        m.setClipMask(SubjectMask.Kind.custom)
        assertTrue(m.maskPaint)
        m.currentTime = 1.0
        m.addStroke(listOf(0.5 to 0.5, 0.6 to 0.5))
        val picks = m.editedMask!!.picks!!
        assertEquals(1, picks.strokes.size); assertTrue(picks.strokes[0].add)
        m.paintAdds = false
        m.addStroke(listOf(0.2 to 0.2))
        assertFalse(m.editedMask!!.picks!!.strokes[1].add)
        m.clearStrokes()
        assertNull(m.editedMask!!.picks)
        m.setClipMask(null)
        assertFalse(m.maskPaint)
    }

    @Test fun aStackDoesNotPaint() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 2.0); val b = Clip(mediaFile = "b.mp4", sourceDuration = 2.0)
        val st = ClipStack(clipIDs = listOf(a.id, b.id))
        val m = EditorModel(Project(name = "t", clips = listOf(a, b), stacks = listOf(st)), null)
        m.selectedStackID = st.id
        m.setClipMask(SubjectMask.Kind.custom)
        assertFalse(m.maskPaint)
    }

    @Test fun theWholeObjectIsTaken() {
        // whole person (least sure), the dress, a part of it: the whole one, like Vision's objects
        assertEquals(0, PickMath.choose(doubleArrayOf(0.2, 0.08, 0.09), floatArrayOf(0.62f, 0.68f, 0.79f)))
        // on the background the whole guess is most of the frame: the surest smaller one
        assertEquals(2, PickMath.choose(doubleArrayOf(0.8, 0.05, 0.1), floatArrayOf(0.9f, 0.5f, 0.7f)))
        assertEquals(-1, PickMath.choose(doubleArrayOf(0.8, 0.0, 0.95), floatArrayOf(0.9f, 0.5f, 0.7f)))
    }

    @Test fun unsureInsideStillCounts() {
        assertTrue(PickMath.edge(0.4f) > 0.95f)
        assertTrue(PickMath.edge(-0.4f) < 0.05f)
        assertEquals(0.5f, PickMath.edge(0f), 1e-6f)
    }

    @Test fun aRemovePointOnAKeptObjectLeavesItKept() {
        val kept = PickMath.objects(listOf(0.2 to 0.5), emptyList(), W, H, PickMath.MAX_KEEP, ::obj)
        // one remove point on the kept object, one on the other object
        val d = PickMath.dropped(listOf(0.25 to 0.5, 0.7 to 0.5), listOf(0.2 to 0.5), kept, W, H, ::obj)
        assertEquals(1, d.size)
        assertEquals(right.sum(), d[0].sum(), 1e-3f)
    }
}

/** Android 16: following a still shot leaves every other frame out, a moving one keeps every frame. */
class PickPaceTest {
    private fun box(x0: Int) = FloatArray(400) { i -> if (i % 20 in x0..x0 + 5 && i / 20 in 5..14) 1f else 0f }

    @Test fun stillShotEveryOtherFrame() {
        val p = cz.krechler.bombocut.model.PickPace()
        p.done(box(5))
        var worked = 0
        repeat(10) { if (!p.skip()) { worked++; p.done(box(5)) } }
        assertEquals(5, worked)
    }

    @Test fun movingShotEveryFrame() {
        val p = cz.krechler.bombocut.model.PickPace()
        p.done(box(0))
        var worked = 0
        for (k in 1..10) if (!p.skip()) { worked++; p.done(box(k)) }
        assertEquals(10, worked)
        assertEquals(1.0, cz.krechler.bombocut.model.PickPace.iou(FloatArray(4), FloatArray(4)), 0.0)
    }
}
