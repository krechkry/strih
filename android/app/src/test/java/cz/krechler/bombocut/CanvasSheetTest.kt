package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.canvasPresets
import cz.krechler.bombocut.editor.setCanvas
import cz.krechler.bombocut.model.Canvas
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Test

/** Aspect (iOS CanvasSheet): the six shapes, one undo step, export sizes follow. */
class CanvasSheetTest {
    @Test fun shapesAndUndo() {
        assertEquals(listOf("9:16", "4:5", "1:1", "4:3", "16:9", "2.39:1"), canvasPresets.map { (w, h) -> Canvas(w, h).label })
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 2.0))), null)
        m.setCanvas(Canvas(16.0, 9.0))
        assertEquals(1920 to 1080, m.project.canvas.size(1080))
        m.undo()
        assertEquals(1080 to 1920, m.project.canvas.size(1080))
    }
}
