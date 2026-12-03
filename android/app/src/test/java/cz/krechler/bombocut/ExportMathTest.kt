package cz.krechler.bombocut

import cz.krechler.bombocut.engine.ExportMath
import cz.krechler.bombocut.model.Canvas
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The export page's sums, like iOS ExportSheet and Exporter.autoBitrate. */
class ExportMathTest {
    @Test fun sizes() {
        assertEquals(1080 to 1920, ExportMath.outSize(Canvas(), 1080, 0, 0))
        assertEquals(3840 to 2160, ExportMath.outSize(Canvas(16.0, 9.0), 2160, 0, 0))
        // typed by hand: even, between 16 and 8192
        assertEquals(1000 to 16, ExportMath.outSize(Canvas(), 0, 999, 3))
        assertEquals(8192 to 8192, ExportMath.outSize(Canvas(), 0, 9999, 9999))
    }

    @Test fun bitrate() {
        // 1080 x 1920 x 30 x 0.15 = 9.3 Mbps, HEVC 0.09 = 5.6
        assertEquals(9.3, ExportMath.autoBitrate(1080, 1920, 30.0, false), 1e-9)
        assertEquals(5.6, ExportMath.autoBitrate(1080, 1920, 30.0, true), 1e-9)
        assertEquals(0.2, ExportMath.autoBitrate(144, 256, 12.0, false), 1e-9)
        // the slider: 0.1 to 200 Mbps, there and back
        assertEquals(0.1, ExportMath.sliderToMbps(0.0), 1e-9)
        assertEquals(200.0, ExportMath.sliderToMbps(1.0), 1e-9)
        assertEquals(12.0, ExportMath.sliderToMbps(ExportMath.mbpsToSlider(12.0)), 0.1)
    }

    @Test fun codecAndSize() {
        assertFalse(ExportMath.tooBigForH264(2160, 3840))
        assertTrue(ExportMath.tooBigForH264(4320, 7680))
        // 16 Mbps and 192 kbps of sound for 10 s: about 20 MB
        assertEquals(20.24, ExportMath.estimatedMB(16.0, 10.0), 1e-9)
    }
}
