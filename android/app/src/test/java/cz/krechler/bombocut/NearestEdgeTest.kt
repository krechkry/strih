package cz.krechler.bombocut

import cz.krechler.bombocut.editor.nearestEdge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Picking something away from the playhead puts the playhead on its nearer edge (iOS nearestEdge, iOS bug CL:321). */
class NearestEdgeTest {
    @Test fun afterItGoesToItsLastFrame() = assertEquals(6.0 - 1.0 / 30, nearestEdge(10.0, 4.0, 6.0)!!, 1e-9)
    @Test fun beforeItGoesToItsStart() = assertEquals(4.05, nearestEdge(1.0, 4.0, 6.0, lead = 0.05)!!, 1e-9)
    @Test fun onItStays() = assertNull(nearestEdge(5.0, 4.0, 6.0))
    @Test fun aTinyOneKeepsItsLeadInside() = assertEquals(4.01, nearestEdge(1.0, 4.0, 4.02, lead = 0.05)!!, 1e-9)
}
