package cz.krechler.bombocut

import cz.krechler.bombocut.editor.AreaDrag
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.changeArea
import cz.krechler.bombocut.editor.moveArea
import cz.krechler.bombocut.editor.resetAreaPlace
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectedAdjustment
import cz.krechler.bombocut.editor.setAreaShape
import cz.krechler.bombocut.editor.trackPickHint
import cz.krechler.bombocut.model.AdjustArea
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CensorArea
import cz.krechler.bombocut.model.CensorBox
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorFaces
import cz.krechler.bombocut.model.CensorSight
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.EyeSample
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.corners
import cz.krechler.bombocut.model.hasDrawnArea
import cz.krechler.bombocut.model.liveBars
import cz.krechler.bombocut.model.liveRegions
import cz.krechler.bombocut.model.looksForEyes
import cz.krechler.bombocut.model.looksForFaces
import cz.krechler.bombocut.model.startDrawnArea
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 1.5.2 28 (Tests/AdjustmentAreaTests.swift): an adjustment layer's Area, its keyframes, the effects it takes since
 *  then and old projects opening unchanged. The picture itself is drawn on the GPU: not here. */
class AdjustmentAreaTest {
    private val adj = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 2.0)
    private fun again(o: Overlay) = BomboJson.decodeFromString(Overlay.serializer(), BomboJson.encodeToString(Overlay.serializer(), o))

    // MARK: Saving

    @Test fun oldAdjustmentLayersOpenUnchanged() {
        val o = adj.copy(effects = Effects(saturation = -1.0))
        assertFalse(BomboJson.encodeToString(Overlay.serializer(), o).contains("\"area\""))   // no area: saved as before
        val back = again(o)
        assertNull(back.area); assertEquals(o, back); assertFalse(back.hasDrawnArea)
    }

    @Test fun areaIsSavedAndReadWithDefaults() {
        val o = adj.copy(area = AdjustArea(AdjustArea.Shape.ellipse, 0.4, true))
        assertEquals(o.area, again(o).area)
        assertTrue(again(o).hasDrawnArea)
        // a part missing (or one this build doesn't know) falls back to the defaults, the layer still opens
        fun read(json: String) = BomboJson.decodeFromString(AdjustArea.serializer(), json)
        assertEquals(AdjustArea(AdjustArea.Shape.people), read("""{"shape":"people"}"""))
        assertEquals(AdjustArea(AdjustArea.Shape.rect, invert = true), read("""{"shape":"star","invert":true}""").copy(extra = null))
    }

    @Test fun firstDrawnAreaStartsInTheMiddleAndKeepsAPlacedOne() {
        val o = adj.copy(keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(), opacity = 1.0), OverlayKey(t = 1.0, transform = ClipTransform(), opacity = 0.5))).startDrawnArea()
        assertEquals(AdjustArea.startScale, o.transform.scale, 0.0)
        assertEquals(listOf(AdjustArea.startScale, AdjustArea.startScale), o.keys.map { it.transform.scale })
        assertEquals(listOf(1.0, 0.5), o.keys.map { it.opacity })   // the opacity keyframes stay
        val moved = o.copy(keys = o.keys.mapIndexed { i, k -> if (i == 1) k.copy(transform = k.transform.copy(x = 0.2)) else k })
        assertEquals(moved, moved.startDrawnArea())                 // placed already: kept
    }

    // MARK: Which effects

    @Test fun adjustmentLayersTakeCensorAndTimeEffectsButNoShadows() {
        for (k in listOf(FXKind.censor, FXKind.censorBar, FXKind.stopMotion, FXKind.slowShutter)) {
            assertTrue("$k", k.fits(adj)); assertFalse("$k", k.fitsStack)   // a Stack still doesn't
        }
        assertFalse(FXKind.dropShadow.fits(adj)); assertFalse(FXKind.contactShadow.fits(adj))
        val o = adj.withFXs(listOf(FXKind.stopMotion, FXKind.censor, FXKind.dropShadow).map { ClipFX.factory(it) })
        assertEquals(listOf(FXKind.stopMotion, FXKind.censor), o.shownFXs.map { it.kind })
    }

    // MARK: Area

    /** Stretched and moved: the area follows the layer's placement (canvas fractions, + = right / down). */
    @Test fun areaFollowsThePlacement() {
        val b = AdjustArea.box(ClipTransform(x = 0.25, y = -0.25, scale = 0.5, stretchX = 0.6), 100.0, 100.0)
        assertEquals(listOf(75.0, 25.0, 30.0, 50.0), b.take(4).map { Math.round(it * 1e6) / 1e6 })   // y down: a quarter up from the middle
    }

    @Test fun keyframedAreaMoves() {
        val o = adj.copy(area = AdjustArea(), keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(x = -0.3, scale = 0.3), opacity = 1.0),
                                                            OverlayKey(t = 2.0, transform = ClipTransform(x = 0.3, scale = 0.3), opacity = 0.0)))
        fun middle(t: Double) = AdjustArea.box(o.pose(t).first, 100.0, 100.0)[0]
        assertEquals(20.0, middle(0.0), 1e-6); assertEquals(80.0, middle(2.0), 1e-6)
        assertEquals(50.0, middle(1.0), 1e-6); assertEquals(0.5, o.pose(1.0).second, 1e-6)
    }

    // MARK: Censor on the finished frame

    @Test fun liveRegionsAndBars() {
        val c = CensorFX(area = CensorArea.ellipse, box = CensorBox(0.1, 0.1, 0.2, 0.2), faces = true, eyeBlur = true, eyes = true)
        val sight = CensorSight(listOf(TrackSample(0.0, 0.6, 0.5, 0.2, 0.2)), listOf(EyeSample(0.0, 0.55, 0.45, 0.65, 0.45)))
        val r = c.liveRegions(sight, 100.0, 100.0)
        assertEquals(3, r.size)                      // the drawn area, the face, the eyes
        assertTrue(r[0].ellipse); assertEquals(0.1, r[0].rect.x, 1e-9)
        assertEquals(CensorFaces.cover(sight.faces[0]), r[1].rect)
        assertEquals(1, c.liveBars(sight, 100.0, 100.0).size)
        assertTrue(c.copy(eyes = false).liveBars(sight, 100.0, 100.0).isEmpty())
        assertTrue(c.looksForFaces); assertTrue(c.looksForEyes)
    }

    /** A face the detector misses for a frame stays covered from the frames just before; one seen too long ago doesn't,
     *  and one this frame sees again isn't doubled. */
    @Test fun sightingsAreHeldForAMoment() {
        val recent = listOf(0.9 to CensorSight(listOf(TrackSample(0.0, 0.5, 0.5, 0.2, 0.2))),
                            0.2 to CensorSight(listOf(TrackSample(0.0, 0.1, 0.1, 0.1, 0.1))))   // too long ago
        assertEquals(1, CensorSight.merged(CensorSight(), 1.0, recent).faces.size)
        assertEquals(1, CensorSight.merged(CensorSight(listOf(TrackSample(1.0, 0.52, 0.5, 0.2, 0.2))), 1.0, recent).faces.size)
    }

    // MARK: The Area tool (iOS AdjustAreaSheet.swift, Preview.swift areaFrame)

    private fun model(o: Overlay = adj) = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 5.0)), overlays = listOf(o)), null)
        .also { it.selectOverlay(o.id) }

    @Test fun shapesOneUndoStepEach() {
        val m = model()
        m.setAreaShape(AdjustArea.Shape.people)
        assertTrue(m.selectedAdjustment!!.transform.isIdentity)      // found, not drawn: nothing to place
        m.changeArea { it.copy(feather = 0.6, invert = true) }
        m.setAreaShape(AdjustArea.Shape.ellipse)
        val o = m.selectedAdjustment!!
        assertEquals(AdjustArea(AdjustArea.Shape.ellipse, 0.6, true), o.area)   // the settings stay
        assertEquals(AdjustArea.startScale, o.transform.scale, 0.0)
        m.setAreaShape(null)
        assertNull(m.selectedAdjustment!!.area)
        m.undo(); assertEquals(o, m.selectedAdjustment)
        m.undo(); m.undo(); m.undo()
        assertEquals(adj, m.selectedAdjustment?.copy(track = null))   // (the row number comes with the first edit)
    }

    @Test fun aCornerSizesTheAreaAndTheOppositeOneStays() {
        for (turn in listOf(0.0, 0.5)) {
            val was = ClipTransform(scale = 0.5, rotation = turn)
            val c = was.corners(100.0, 200.0, 100.0, 200.0)
            // the bottom right corner 10 right and 20 down
            val n = AreaDrag.corner(was, 2, c[2].first + 10, c[2].second + 20, 100.0, 200.0).corners(100.0, 200.0, 100.0, 200.0)
            assertEquals(c[0].first, n[0].first, 1e-6); assertEquals(c[0].second, n[0].second, 1e-6)
            assertEquals(c[2].first + 10, n[2].first, 1e-6); assertEquals(c[2].second + 20, n[2].second, 1e-6)
        }
        // never smaller than a finger can hold
        val tiny = AreaDrag.corner(ClipTransform(scale = 0.5), 2, 25.0, 50.0, 100.0, 200.0)
        assertEquals(AreaDrag.least, 100 * tiny.scale * tiny.sx, 1e-6)
    }

    @Test fun draggingWritesTheKeyframeAtThePlayhead() {
        val m = model(adj.copy(area = AdjustArea()).startDrawnArea())
        m.currentTime = 0.5
        m.moveArea(ClipTransform(x = 0.2, scale = 0.5))
        assertEquals(0.2, m.selectedAdjustment!!.transform.x, 0.0)   // no keyframes: just moved
        val keyed = m.selectedAdjustment!!.let { o -> o.copy(keys = listOf(OverlayKey(t = 0.5, transform = o.transform, opacity = 0.7))) }
        val k = model(keyed)
        k.currentTime = 0.5
        k.moveArea(ClipTransform(x = 0.3, scale = 0.5))
        assertEquals(listOf(0.3 to 0.7), k.selectedAdjustment!!.keys.map { it.transform.x to it.opacity })
        k.currentTime = 1.5
        k.moveArea(ClipTransform(x = -0.3, scale = 0.5))             // a new one where there is none
        assertEquals(listOf(0.3, -0.3), k.selectedAdjustment!!.keys.map { it.transform.x })
        k.resetAreaPlace()
        assertEquals(ClipTransform(scale = AdjustArea.startScale), k.selectedAdjustment!!.keys[1].transform)
    }

    /** Track on an adjustment layer moves its area: the hint says so, not "overlay" (iOS 1.5.2 40). */
    @Test fun pickHintNamesTheArea() {
        val text = Overlay(kind = OverlayKind.Text("hi"), start = 0.0, duration = 2.0)
        val m = EditorModel(Project(name = "hint", overlays = listOf(adj, text)), null)
        assertEquals("Tap or roughly box the subject", m.trackPickHint)
        m.pinPick = text.id
        assertTrue("overlay" in m.trackPickHint)
        m.pinPick = adj.id
        assertTrue("area" in m.trackPickHint)
    }
}
