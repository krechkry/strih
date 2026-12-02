package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.fitClip
import cz.krechler.bombocut.editor.resetTransform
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
}
