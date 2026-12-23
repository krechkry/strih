package cz.krechler.bombocut

import cz.krechler.bombocut.engine.FaceVotes
import cz.krechler.bombocut.engine.FaceVotes.Eyes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Several looks at one frame with the phone's face finder: what counts as a face. */
class FaceVotesTest {
    @Test fun oneSightingIsNoFace() {
        assertTrue(FaceVotes.agreed(listOf(Eyes(100.0, 100.0, 40.0))).isEmpty())
        assertTrue(FaceVotes.agreed(listOf(Eyes(100.0, 100.0, 40.0), Eyes(200.0, 100.0, 40.0))).isEmpty())
        // the same place, but another size
        assertTrue(FaceVotes.agreed(listOf(Eyes(100.0, 100.0, 40.0), Eyes(100.0, 100.0, 15.0))).isEmpty())
    }

    @Test fun twoThatAgreeAreAveraged() {
        val f = FaceVotes.agreed(listOf(Eyes(100.0, 100.0, 40.0), Eyes(300.0, 50.0, 20.0), Eyes(110.0, 96.0, 44.0)))
        assertEquals(listOf(Eyes(105.0, 98.0, 42.0)), f)
    }

    @Test fun everyFaceOnItsOwn() {
        val f = FaceVotes.agreed(listOf(Eyes(100.0, 100.0, 40.0), Eyes(300.0, 50.0, 20.0), Eyes(100.0, 100.0, 40.0), Eyes(300.0, 50.0, 20.0), Eyes(300.0, 50.0, 20.0)))
        assertEquals(listOf(300.0, 100.0), f.map { it.x })
    }
}
