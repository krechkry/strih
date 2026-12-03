package cz.krechler.bombocut

import cz.krechler.bombocut.editor.SpeedLength
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.SpeedCurve
import cz.krechler.bombocut.model.SpeedPoint
import org.junit.Assert.assertEquals
import org.junit.Test

/** Typing a clip's length in Speed (iOS setLength). */
class SpeedLengthTest {
    @Test fun constant() {
        assertEquals(2.0, SpeedLength.constant(4.0, 1.0, 2.0), 1e-9)
        assertEquals(1.0, SpeedLength.constant(4.0, 2.0, 2.0), 1e-9)   // a Stack's 2x on top
        assertEquals(100.0, SpeedLength.constant(4.0, 1.0, 0.001), 1e-9)
    }

    @Test fun curve() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, inPoint = 0.0, outPoint = 4.0)
        val pts = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(0.5, 2.0), SpeedPoint(1.0, 1.0))
        val out = SpeedLength.curve(c, pts, 2.0)
        assertEquals(2.0, c.copy(speedCurve = out).duration, 0.01)
        // its shape stays (middle twice the ends)
        assertEquals(2.0, out[1].v / out[0].v, 1e-6)
        assertEquals(SpeedCurve.maxV, SpeedLength.curve(c, pts, 0.01).maxOf { it.v }, 1e-9)
    }
}
