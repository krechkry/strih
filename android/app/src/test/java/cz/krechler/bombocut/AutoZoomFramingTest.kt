package cz.krechler.bombocut

import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.AutoZoomFraming
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Guide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AutoZoomFramingTest {
    private val t = ClipTransform(x = 0.1, y = -0.05)

    @Test fun windowAndFramingGoBothWays() {
        val f = AutoZoom.Framing(1.5, 0.08, -0.03)
        val w = AutoZoomFraming.window(f, t, 1080.0, 1920.0)
        assertEquals(720.0, w.w, 1e-9)
        val back = AutoZoomFraming.framing(w.midX, w.midY, 1.5, t, 1080.0, 1920.0)
        assertEquals(f.x, back.x, 1e-9); assertEquals(f.y, back.y, 1e-9)
    }

    @Test fun theWindowIsWhatTheZoomShows() {
        // the window's middle lands on the canvas middle once zoomed (AutoZoom.apply)
        val f = AutoZoom.Framing(2.0, 0.1, 0.05)
        val w = AutoZoomFraming.window(f, ClipTransform(), 1000.0, 1000.0)
        val z = AutoZoom(f, f).apply(ClipTransform(), 0.0)
        // a canvas point p maps to (p - mid) * zoom + mid + offset
        val mx = (w.midX - 500) * z.scale + 500 + z.x * 1000
        assertEquals(500.0, mx, 1e-9)
    }

    @Test fun snapsToTheMiddleAndEdges() {
        val (f, g) = AutoZoomFraming.snapMove(AutoZoom.Framing(2.0, 0.004, 0.0), ClipTransform(), 1000.0, 1000.0, 8.0)
        assertEquals(0.0, f.x, 1e-9)
        assertTrue(Guide.centerX in g)
        // the left edge lands on the canvas edge
        val (zoom, g2) = AutoZoomFraming.snapSize(1.92, 260.0, 500.0, 1000.0, 1000.0, 8.0)
        assertEquals(1000.0 / 520, zoom, 1e-9)
        assertEquals(setOf(Guide.left), g2)
    }
}
