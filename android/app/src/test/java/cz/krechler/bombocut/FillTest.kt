package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.fitClip
import cz.krechler.bombocut.editor.resetTransform
import cz.krechler.bombocut.editor.setCrop
import cz.krechler.bombocut.editor.setTransform
import cz.krechler.bombocut.editor.toggleKeyframe
import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Fill and the clip transform on the canvas (iOS fitClip, the layer instruction). */
class FillTest {
    @Test fun fillScalesAWideClipToTheTallCanvas() {
        val wide = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, aspect = 16.0 / 9)
        val m = EditorModel(Project(name = "t", clips = listOf(wide)), null)
        m.tapClip(wide.id)
        m.fitClip(fill = true)
        // fitted it is 1 wide and 0.316 tall; filled it covers the height: (16/9) / (9/16) = 3.16 times
        assertEquals((16.0 / 9) / (9.0 / 16), m.project.clips[0].transform.scale, 1e-9)
        m.resetTransform()
        assertTrue(m.project.clips[0].transform.isIdentity)
        m.undo()
        assertEquals((16.0 / 9) / (9.0 / 16), m.project.clips[0].transform.scale, 1e-9)
    }

    @Test fun matrixMovesScalesAndTurns() {
        // moved a quarter of the width right and a tenth down: NDC +0.5 x, -0.2 y
        val v = ClipPlacement.values(ClipTransform(x = 0.25, y = 0.1), 1080, 1920)
        assertEquals(0.5f, v[2], 1e-6f); assertEquals(-0.2f, v[5], 1e-6f); assertEquals(1f, v[0], 1e-6f)
        // a quarter turn clockwise on a tall canvas: the top middle (0, 1) lands on the right edge at its own
        // pixel distance (960 px right = 960 / 540 in NDC)
        val r = ClipPlacement.values(ClipTransform(rotation = Math.PI / 2), 1080, 1920)
        val x = r[0] * 0 + r[1] * 1 + r[2]
        val y = r[3] * 0 + r[4] * 1 + r[5]
        assertEquals(1920f / 1080f, x, 1e-5f); assertEquals(0f, y, 1e-5f)
    }

    @Test fun iPhoneExtrasStayInTheProject() {
        val json = """{"x":0.1,"y":0,"scale":1,"rotation":0,"stretchX":1.5,"anchorY":0.2,"tiltX":0.3,"hideBack":true}"""
        val t = cz.krechler.bombocut.model.BomboJson.decodeFromString(ClipTransform.serializer(), json)
        assertEquals(1.5, t.sx, 0.0); assertEquals(0.3, t.tiltX!!, 0.0)
        val back = cz.krechler.bombocut.model.BomboJson.encodeToString(ClipTransform.serializer(), t)
        for (k in listOf("stretchX", "anchorY", "tiltX", "hideBack")) assertTrue(k, back.contains(k))
        // a plain transform writes only the four values, like iOS
        val plain = cz.krechler.bombocut.model.BomboJson.encodeToString(ClipTransform.serializer(), ClipTransform(scale = 2.0))
        assertEquals("""{"x":0.0,"y":0.0,"scale":2.0,"rotation":0.0}""", plain)
        assertTrue(!ClipTransform(stretchX = 1.2).isIdentity)
        assertEquals(1.2f * 1f, ClipPlacement.values(ClipTransform(stretchX = 1.2), 1080, 1920)[0], 1e-6f)
    }
}

class CropTest {
    @org.junit.Test fun cropOnTheClipAndBack() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a)), null)
        m.tapClip(a.id)
        m.setCrop { it.copy(left = 0.2, radius = 0.5) }
        assertEquals(0.2, m.project.clips[0].crop!!.left, 0.0)
        assertTrue(cz.krechler.bombocut.engine.CropMask.effect(m.project.clips[0].crop) != null)
        // back to keeping everything: no crop stored, no effect
        m.setCrop { it.copy(left = 0.0, radius = 0.0) }
        assertEquals(null, m.project.clips[0].crop)
        assertEquals(null, cz.krechler.bombocut.engine.CropMask.effect(null))
        // a mirror alone still needs the effect (it flips the picture)
        assertTrue(cz.krechler.bombocut.engine.CropMask.effect(cz.krechler.bombocut.model.CropRect(flipX = true)) != null)
    }
}

class KeyframeTest {
    @org.junit.Test fun diamondAndEditsAtThePlayhead() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a)), null)
        m.tapClip(a.id)
        m.currentTime = 1.0
        m.toggleKeyframe()
        assertEquals(1, m.project.clips[0].keyframes.size)
        m.currentTime = 3.0
        m.setTransform { it.copy(scale = 2.0) }      // with keyframes: a new one here
        val keys = m.project.clips[0].keyframes
        assertEquals(listOf(1.0, 3.0), keys.map { it.t })
        assertEquals(2.0, keys[1].look.transform.scale, 0.0)
        // in between it is on its way: the matrix follows the frame's time
        assertTrue(m.project.clips[0].look(2.0).transform.scale in 1.01..1.99)
        val e = ClipPlacement.effect(m.project.clips[0], 0.0, 1080, 1920)
        assertTrue(e != null)
        // the diamond on a keyframe takes it away
        m.currentTime = 3.0
        m.toggleKeyframe()
        assertEquals(listOf(1.0), m.project.clips[0].keyframes.map { it.t })
    }
}
