package cz.krechler.bombocut

import cz.krechler.bombocut.editor.*
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Crop keyframes, Crop > Apply to and crop snapping (iOS Tests/CropRectKeyframeTests.swift, Preview cropSnap, 1.4.1). */
class CropKeysTest {
    private fun clip(n: String = "a") = Clip(mediaFile = "$n.mp4", sourceDuration = 4.0, aspect = 1.0)
    private fun model(p: Project) = EditorModel(p, null)

    @Test fun clipRectangleKeepsEachKeyframe() {
        val m = model(Project(name = "t", clips = listOf(clip())))
        m.selectedClipID = m.project.clips[0].id
        m.currentTime = 0.5; m.toggleKeyframe()
        m.setCrop { it.copy(left = 0.1, top = 0.2) }
        m.currentTime = 3.5
        m.setCrop { it.copy(left = 0.5, right = 0.1, bottom = 0.3) }
        assertEquals(2, m.project.clips[0].keyframes.size)
        assertEquals(0.5, m.editedCrop!!.left, 1e-6)
        m.currentTime = 0.5
        assertEquals(0.1, m.editedCrop!!.left, 1e-6); assertEquals(0.2, m.editedCrop!!.top, 1e-6)
        val mid = m.project.clips[0].cropAt(2.0)!!.left
        assertTrue(mid > 0.1 && mid < 0.5)
        // back on the first one, a change stays there; a split keeps the crop on both halves
        m.setCrop { it.copy(left = 0.3) }
        m.currentTime = 3.5
        assertEquals(0.5, m.editedCrop!!.left, 1e-6)
        // the last keyframe gone: the crop stays as it was there
        m.toggleKeyframe(); m.currentTime = 0.5; m.toggleKeyframe()
        assertTrue(m.project.clips[0].keyframes.isEmpty())
        assertEquals(0.3, m.project.clips[0].crop!!.left, 1e-6)
    }

    @Test fun layerAndStackKeepEachKeyframe() {
        val o = Overlay(kind = OverlayKind.Image("p.png"), start = 0.0, duration = 4.0, aspect = 1.0)
        val m = model(Project(name = "t", clips = listOf(clip(), clip("b")), overlays = listOf(o)))
        m.selectOverlay(o.id)
        m.currentTime = 0.5; m.toggleKeyframe(); m.setCrop { it.copy(left = 0.1) }
        m.currentTime = 3.5; m.setCrop { it.copy(left = 0.5, bottom = 0.3) }
        val l = m.project.overlays[0]
        assertEquals(0.1, l.cropAt(0.5)!!.left, 1e-6); assertEquals(0.5, l.cropAt(3.5)!!.left, 1e-6); assertEquals(0.3, l.cropAt(3.5)!!.bottom, 1e-6)
        val cut = l.cropAt(2.0)
        assertEquals(cut, l.trimmed(2.0, 0.0)!!.cropAt(2.0)); assertEquals(cut, l.trimmed(0.0, 2.0)!!.cropAt(2.0))
        val (a, b) = overlayHalves(l, 2.0)!!
        assertEquals(cut, a.cropAt(2.0)); assertEquals(cut, b.cropAt(2.0))
        // a Stack in its own time
        m.selectOverlay(null)
        m.stackClips(m.project.clips.map { it.id }.toSet())
        m.currentTime = 1.0; m.toggleKeyframe(); m.setCrop { it.copy(top = 0.2) }
        m.currentTime = 7.0; m.setCrop { it.copy(top = 0.4) }
        val st = m.project.stacks[0]
        assertEquals(0.2, st.cropAt(1.0)!!.top, 1e-6); assertEquals(0.4, st.cropAt(7.0)!!.top, 1e-6); assertTrue(st.crops)
    }

    @Test fun savedAndReadLikeOnTheIPhone() {
        val r = CropRect(left = 0.2)
        val p = Project(name = "t", clips = listOf(clip().copy(keyframes = listOf(Keyframe(t = 1.0, look = Look(), crop = r)))),
                        overlays = listOf(Overlay(kind = OverlayKind.Image("p.png"), keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(), opacity = 1.0, crop = r)))))
        val json = BomboJson.encodeToString(Project.serializer(), p)
        assertEquals(p.clips, BomboJson.decodeFromString(Project.serializer(), json).clips)
        assertEquals(p.overlays, BomboJson.decodeFromString(Project.serializer(), json).overlays)
    }

    @Test fun applyCropCopiesTheKeyframedRectangle() {
        val a = CropRect(left = 0.1); val b = CropRect(left = 0.5, radius = 0.4)
        val src = clip().copy(keyframes = listOf(Keyframe(t = 1.0, look = Look(), ease = Ease.linear, crop = a), Keyframe(t = 3.0, look = Look(), ease = Ease.linear, crop = b)))
        val own = clip("c").copy(keyframes = listOf(Keyframe(t = 2.0, look = Look(), crop = CropRect(top = 0.4))))
        val m = model(Project(name = "t", clips = listOf(src, clip("b").copy(outPoint = 2.0), own)))
        m.selectedClipID = src.id
        assertEquals(2, m.applyToAll(ApplyKind.crop)?.changed)
        for (c in m.project.clips.drop(1)) for (f in listOf(0.0, 0.25, 0.75, 1.0)) {
            val mine = c.cropAt(c.retime.source(f * c.duration)); val theirs = src.cropAt(src.retime.source(f * src.duration))
            assertEquals("$f", theirs!!.left, mine!!.left, 1e-6); assertEquals(0.0, mine.top, 1e-9); assertEquals(theirs.radius, mine.radius, 1e-6)
        }
        // layers: pictures and videos only
        val l = Overlay(kind = OverlayKind.Image("1.png"), duration = 4.0, keys = listOf(OverlayKey(t = 1.0, transform = ClipTransform(), opacity = 1.0, crop = a), OverlayKey(t = 3.0, transform = ClipTransform(), opacity = 1.0, crop = b)))
        val l2 = Overlay(kind = OverlayKind.Image("2.png"), duration = 2.0); val t = Overlay(kind = OverlayKind.Text("x"))
        val n = model(Project(name = "t", clips = listOf(src), overlays = listOf(l, l2, t)))
        n.selectOverlay(l.id)
        assertEquals(ApplyOutcome(1, 1), n.applyLayerAll(LayerApply.crop))
        val got = n.project.overlays.first { it.id == l2.id }
        assertEquals(0.1, got.cropAt(0.5)!!.left, 1e-6); assertEquals(0.5, got.cropAt(1.5)!!.left, 1e-6)
    }

    @Test fun snapsToEdgesAndMiddle() {
        val g = CropRect(left = 0.2, right = 0.2, top = 0.1, bottom = 0.3)
        fun drag(part: CropGrab, dx: Double, dy: Double) = CropDrag.moved(g, part, dx, dy, 0.02, 0.02, 1.0)
        // an edge near the picture's middle sticks to it, a free one stays where the finger is
        drag(CropGrab.Edge(-1, 0), 0.29, 0.0).let { (c, l) -> assertEquals(0.5, c.left, 1e-9); assertEquals(listOf(CropSnapLine(true, 0.5)), l) }
        drag(CropGrab.Edge(-1, 0), 0.1, 0.0).let { (c, l) -> assertEquals(0.3, c.left, 1e-9); assertTrue(l.isEmpty()) }
        // moved: the crop's middle sticks to the picture's, its size stays
        drag(CropGrab.Move, 0.0, 0.09).let { (c, l) -> assertEquals(0.2, c.top, 1e-9); assertEquals(0.2, c.bottom, 1e-9); assertTrue(CropSnapLine(false, 0.5) in l) }
        // never past the picture
        drag(CropGrab.Move, -0.9, 0.0).let { (c, _) -> assertEquals(0.0, c.left, 1e-9); assertEquals(0.4, c.right, 1e-9) }
        val e = CropRect(kind = CropKind.ellipse, ellipse = CropEllipse(0.4, 0.5, 0.2, 0.2))
        assertEquals(0.5, CropDrag.moved(e, CropGrab.Move, 0.09, 0.0, 0.02, 0.02, 1.0).first.ellipse!!.cx, 1e-9)
        assertEquals(0.6, CropDrag.moved(e, CropGrab.Edge(1, 0), 0.39, 0.0, 0.02, 0.02, 1.0).first.ellipse!!.rx, 1e-9)
        val c = CropRect(kind = CropKind.curve, points = listOf(CropPoint(0.1, 0.1), CropPoint(0.3, 0.1), CropPoint(0.2, 0.3)))
        assertEquals(0.0, CropDrag.moved(c, CropGrab.Move, -0.09, 0.0, 0.02, 0.02, 1.0).first.points.minOf { it.x }, 1e-9)
    }

    @Test fun theMapGoesBothWays() {
        val o = Overlay(kind = OverlayKind.Image("p.png"), duration = 4.0, aspect = 2.0, transform = ClipTransform(x = 0.1, y = -0.2, scale = 1.5, rotation = 0.4))
        val m = model(Project(name = "t", clips = listOf(clip()), overlays = listOf(o)))
        m.selectOverlay(o.id)
        val (cx, cy) = ClipMap.apply(m.cropMap!!, 0.25, 0.7)
        val (x, y) = m.layerPoint(o, cx + 0.5, cy + 0.5)
        assertEquals(0.25, x, 1e-6); assertEquals(0.7, y, 1e-6)
        // off the layer: no crop to drag
        m.selectOverlay(null); m.selectedClipID = m.project.clips[0].id
        assertNotNull(m.cropMap)
        m.selectedClipID = null
        assertNull(m.cropMap)
        assertEquals(1.0, stuckToKey(1.04, listOf(1.0, 2.0), 0.05), 0.0); assertEquals(1.5, stuckToKey(1.5, listOf(1.0, 2.0), 0.05), 0.0)
    }
}
