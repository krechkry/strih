package cz.krechler.bombocut

import androidx.media3.common.Metadata
import androidx.media3.container.Mp4LocationData
import androidx.media3.container.Mp4TimestampData
import cz.krechler.bombocut.engine.Exporter
import org.junit.Assert.assertEquals
import org.junit.Test

/** The finished video doesn't tell where and when its footage was filmed. */
class ExportHeaderTest {
    @Test fun onlyTheDateOfTheExportIsWritten() {
        val entries = mutableSetOf<Metadata.Entry>(Mp4LocationData(12.3456f, 65.4321f), Mp4TimestampData(1_000, 1_000))
        Exporter.header(entries, 1_797_996_000_000)
        val t = 1_797_996_000L + 2_082_844_800L   // MP4 counts from 1904
        assertEquals(setOf<Metadata.Entry>(Mp4TimestampData(t, t)), entries)
    }
}
