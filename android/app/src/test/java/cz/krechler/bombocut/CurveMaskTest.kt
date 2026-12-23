// Crop > Curve (iOS 1.5.2 30, CurveMaskTests): tapped points carry the line on from the last one and a tap on the first
// point closes the mask; one finger stroke around something makes the mask. (The preview's zoom: PreviewFingersTest.)
package cz.krechler.bombocut

import androidx.compose.ui.geometry.Offset
import cz.krechler.bombocut.editor.CropGrab
import cz.krechler.bombocut.editor.CurveTool
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.cropHandles
import cz.krechler.bombocut.editor.editedCrop
import cz.krechler.bombocut.editor.insideCurve
import cz.krechler.bombocut.editor.setCrop
import cz.krechler.bombocut.editor.startedOver
import cz.krechler.bombocut.editor.tapped
import cz.krechler.bombocut.editor.without
import cz.krechler.bombocut.model.CropCurve
import cz.krechler.bombocut.model.CropEllipse
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropPoint
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.CurveMask
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CurveMaskTest {
    private val square = listOf(100.0 to 100.0, 200.0 to 100.0, 200.0 to 200.0, 100.0 to 200.0)

    @Test fun anOpenOutlineCarriesOnFromTheLastPoint() {
        assertEquals(CurveMask.Tap.Append, CurveMask.tap(150.0 to 102.0, square, false))
        assertEquals(CurveMask.Tap.Append, CurveMask.tap(10.0 to 10.0, emptyList(), false))
        assertEquals(CurveMask.Tap.Append, CurveMask.tap(10.0 to 10.0, square.take(2), false))
    }

    @Test fun theFirstPointClosesTheOutline() {
        assertEquals(CurveMask.Tap.Close, CurveMask.tap(104.0 to 97.0, square, false))
        // under three points there is nothing to close yet: the tap adds a point
        assertEquals(CurveMask.Tap.Append, CurveMask.tap(101.0 to 101.0, square.take(2), false))
    }

    @Test fun aClosedOutlineTakesAPointOnItsLine() {
        assertEquals(CurveMask.Tap.Insert(2), CurveMask.tap(205.0 to 150.0, square, true))
        assertEquals(CurveMask.Tap.Insert(4), CurveMask.tap(95.0 to 150.0, square, true))
        assertEquals(CurveMask.Tap.None, CurveMask.tap(150.0 to 150.0, square, true))
        assertEquals(CurveMask.Tap.None, CurveMask.tap(400.0 to 400.0, square, true))
    }

    @Test fun oldCurvesOpenClosedAndNewOnesOpen() {
        assertTrue(Json.decodeFromString<CropRect>("""{"kind":"curve","points":[{"x":0.1,"y":0.1},{"x":0.9,"y":0.1},{"x":0.5,"y":0.9}]}""").closed)
        assertFalse(Json.decodeFromString<CropRect>("""{"kind":"curve","points":[]}""").closed)
        assertFalse(CropRect().closed)
        val c = CropRect(kind = CropKind.curve, points = listOf(CropPoint(0.1, 0.1), CropPoint(0.9, 0.1), CropPoint(0.5, 0.9)), closed = false)
        assertEquals(c, Json.decodeFromString<CropRect>(Json.encodeToString(CropRect.serializer(), c)))
    }

    @Test fun anOpenLineStopsAtTheLastPoint() {
        for (choppy in listOf(true, false)) assertEquals(100.0 to 200.0, CropCurve.outline(square, choppy = choppy, open = true).last())
        // its ends are held: it leaves the first point toward the second, not from the last one
        val open = CropCurve.outline(square, open = true)
        assertEquals(100.0 to 100.0, open[0]); assertTrue(open.none { it.first < 99.999 && it.second < 150 })
        assertEquals(4 * 12, CropCurve.outline(square).size); assertEquals(3 * 12 + 1, open.size)
    }

    /** What the taps do to the crop: points, the first closes, the line takes one, under three it opens again. */
    @Test fun tapsOnTheCrop() {
        var c = CropRect(kind = CropKind.curve)
        for ((x, y) in listOf(0.2 to 0.2, 0.8 to 0.2, 0.5 to 0.8)) c = c.tapped(CurveMask.Tap.Append, CropPoint(x, y))
        assertEquals(3, c.points.size); assertFalse(c.closed)
        c = c.tapped(CurveMask.Tap.Close, CropPoint(0.2, 0.2)); assertTrue(c.closed); assertEquals(3, c.points.size)
        c = c.tapped(CurveMask.Tap.Insert(1), CropPoint(0.5, 0.2)); assertEquals(CropPoint(0.5, 0.2), c.points[1]); assertTrue(c.closed)
        c = c.without(1); assertTrue(c.closed)
        c = c.without(0); assertEquals(2, c.points.size); assertFalse(c.closed)
    }

    @Test fun insideTheOutline() {
        assertTrue(insideCurve(150.0 to 150.0, square)); assertFalse(insideCurve(250.0 to 150.0, square)); assertFalse(insideCurve(150.0 to 90.0, square))
    }

    // Drawing with one finger

    private fun circle(r: Double, n: Int, wobble: Double = 1.5, around: Double = 1.0) = (0 until n).map { i ->
        val a = i.toDouble() / n * 2 * Math.PI * around; val w = if (i % 2 == 0) wobble else -wobble
        200 + (r + w) * cos(a) to 300 + (r + w) * sin(a)
    }

    @Test fun aStrokeBecomesAFewPoints() {
        assertTrue(CurveMask.outline(circle(50.0, 300))!!.size in CurveMask.fewest..CurveMask.most)
        val big = CurveMask.outline(circle(160.0, 600))!!
        assertTrue(big.size in CurveMask.fewest..CurveMask.most)
        for (p in big) assertEquals(160.0, hypot(p.first - 200, p.second - 300), 8.0)
    }

    @Test fun aJaggedStrokeKeepsMorePointsButNotTooMany() {
        val spikes = 14
        fun at(i: Int, r: Double) = (i.toDouble() / (spikes * 2) * 2 * Math.PI).let { 200 + r * cos(it) to 300 + r * sin(it) }
        val star = (0 until spikes * 2).flatMap { i ->
            val p0 = at(i, if (i % 2 == 0) 180.0 else 90.0); val p1 = at(i + 1, if (i % 2 == 0) 90.0 else 180.0)
            (0 until 12).map { k -> val t = k / 12.0; p0.first + (p1.first - p0.first) * t to p0.second + (p1.second - p0.second) * t }
        }
        val out = CurveMask.outline(star)!!
        assertTrue(out.size > CurveMask.outline(circle(135.0, star.size))!!.size); assertTrue(out.size <= CurveMask.most)
        val near = (0 until spikes).count { i -> val t = at(i * 2, 180.0); out.any { hypot(it.first - t.first, it.second - t.second) < 25 } }
        assertTrue(near >= spikes - 2)
    }

    @Test fun aShapeWithStraightSidesNeedsFewPoints() {
        val corners = listOf(100.0 to 100.0, 300.0 to 100.0, 300.0 to 250.0, 100.0 to 250.0)
        val rect = (0 until 4).flatMap { i -> val a = corners[i]; val b = corners[(i + 1) % 4]; (0 until 60).map { k -> val t = k / 60.0; a.first + (b.first - a.first) * t to a.second + (b.second - a.second) * t } }
        val out = CurveMask.outline(rect)!!
        assertTrue(out.size in CurveMask.fewest..18)
        for (p in out) assertTrue("$p", p.first in 95.0..305.0 && p.second in 95.0..255.0)
    }

    @Test fun aTapOrAScribbleIsNoOutline() {
        assertNull(CurveMask.outline(listOf(10.0 to 10.0, 12.0 to 11.0)))
        assertNull(CurveMask.outline((0 until 20).map { 10 + it * 0.5 to 10.0 }))
        assertNull(CurveMask.outline((0 until 50).map { 10 + it * 4.0 to 10.0 }))
    }

    @Test fun theStrokeEndIsNotDoubled() {
        val out = CurveMask.outline(circle(100.0, 400, around = 1.05))!!
        for (i in out.indices) { val a = out[i]; val b = out[(i + 1) % out.size]; assertTrue(hypot(b.first - a.first, b.second - a.second) > 3) }
    }

    // The panel

    @Test fun resetStartsTheShapeOver() {
        val c = CropRect(left = 0.2, softness = 0.4, flipX = true, ellipse = CropEllipse(0.4, 0.4, 0.2, 0.2), points = listOf(CropPoint(0.1, 0.1), CropPoint(0.9, 0.1), CropPoint(0.5, 0.9)), closed = true, feather = 0.3, invert = true)
        assertEquals(CropRect(flipX = true), c.startedOver())
        c.copy(kind = CropKind.ellipse).startedOver().let { assertNull(it.ellipse); assertEquals(3, it.points.size); assertEquals(0.0, it.feather, 0.0); assertFalse(it.invert); assertTrue(it.flipX) }
        c.copy(kind = CropKind.curve).startedOver().let { assertTrue(it.points.isEmpty()); assertFalse(it.closed); assertEquals(0.2, it.ellipse!!.rx, 0.0) }
    }

    @Test fun theHintSaysWhatIsNext() {
        val three = listOf(CropPoint(0.1, 0.1), CropPoint(0.9, 0.1), CropPoint(0.5, 0.9))
        CurveTool.draws = true
        assertTrue(CurveTool.hint(CropRect()).startsWith("Draw around")); assertTrue(CurveTool.hint(CropRect(points = three)).startsWith("Tap the next"))
        assertTrue(CurveTool.hint(CropRect(points = three, closed = true)).startsWith("Draw again"))
        CurveTool.draws = false
        assertTrue(CurveTool.hint(CropRect()).startsWith("Tap the video")); assertTrue(CurveTool.hint(CropRect(points = three, closed = true)).startsWith("Drag a point"))
        CurveTool.draws = true
    }

    /** A curve with its first points cuts nothing yet, but the panel stays on it (keyframes or not). */
    @Test fun aCurveBeingTappedTogetherStays() {
        val c = cz.krechler.bombocut.model.Clip(mediaFile = "a.mp4", sourceDuration = 4.0, aspect = 9.0 / 16)
        val still = c.copy(id = java.util.UUID.randomUUID(), keyframes = listOf(cz.krechler.bombocut.model.Keyframe(t = 1.0, look = c.look(1.0), crop = CropRect(left = 0.1))))
        for (clip in listOf(c, still)) {
            val m = EditorModel(cz.krechler.bombocut.model.Project(name = "t", clips = listOf(clip)), null)
            m.tapClip(clip.id); m.currentTime = 1.0
            m.setCrop { it.copy(kind = CropKind.curve) }
            assertEquals(CropKind.curve, m.editedCrop?.kind)
            m.setCrop { it.tapped(CurveMask.Tap.Append, CropPoint(0.3, 0.3)) }
            assertEquals(1, m.editedCrop!!.points.size); assertEquals(CropKind.curve, m.editedCrop?.kind)
            assertNull("nothing is cut yet", m.project.clips[0].cropAt(1.0)?.takeIf { !it.keepsAll })
            m.undo(); m.undo()
            assertEquals(clip, m.project.clips[0])
        }
    }

    /** A clip zoomed past the canvas: the handles stay where a finger reaches them, a side's in the middle of its visible part. */
    @Test fun handlesStayInReach() {
        // twice as big as the canvas, moved right by half of it: the left part shows
        val m = doubleArrayOf(2.0, 0.0, -0.5, 0.0, 2.0, -1.0)
        val h = cropHandles(CropRect(), 1.0, m, 400.0, 400.0, 12.0).associate { (g, p) -> (g as CropGrab.Edge).let { it.x to it.y } to p }
        assertEquals(8, h.size)
        assertEquals(Offset(12f, 12f), h[-1 to -1])
        assertEquals(Offset(388f, 388f), h[1 to 1])
        assertTrue(h.values.all { it.x in 12f..388f && it.y in 12f..388f })
        // the left side runs along the canvas' left border: its handle in the middle of what shows
        assertEquals(200f, h[-1 to 0]!!.y, 0.5f)
    }
}
