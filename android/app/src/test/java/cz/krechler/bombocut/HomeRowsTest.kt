package cz.krechler.bombocut

import cz.krechler.bombocut.engine.SpeechModel
import cz.krechler.bombocut.home.ProjectSort
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeRowsTest {
    @Test fun theSortIsRememberedUnderTheIPhonesNames() {
        assertEquals("projectSort", ProjectSort.key)
        for (o in ProjectSort.entries) assertEquals(o, ProjectSort.of(o.raw))
        assertEquals(ProjectSort.modified, ProjectSort.of(null))
        assertEquals(ProjectSort.modified, ProjectSort.of("something newer"))
    }

    @Test fun aDownloadWaitsForTheNetwork() {
        var n = 0
        val said = mutableListOf<Boolean>()
        assertTrue(SpeechModel.waitForNetwork({ false }, { n >= 3 }, { said += it }) { n++ })
        assertEquals(listOf(true, false), said)
        // online: the error is the server's, not the network's
        assertFalse(SpeechModel.waitForNetwork({ false }, { true }, { said += it }) { error("no wait") })
        // cancelled while it waits
        n = 0
        assertFalse(SpeechModel.waitForNetwork({ n > 2 }, { false }, {}) { n++ })
    }
}
