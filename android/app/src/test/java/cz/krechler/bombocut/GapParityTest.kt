package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.settleGaps
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/** shared/parity/gaps.json: what the iPhone makes of the empty places on the main track after a layer was moved, put in,
 *  taken out or a clip went past a title. Android must end up with the same project (a new gap's id is random on both
 *  sides: matched by its place). */
class GapParityTest {
    @Serializable data class GapCase(val name: String, val before: String, val edited: String, val settled: String, val shift: Double)

    private fun read(s: String) = BomboJson.decodeFromString(Project.serializer(), s)

    @Test fun settlesLikeTheIPhone() {
        val f = File("../../shared/parity/gaps.json").also { assumeTrue("fixtures not written yet", it.exists()) }
        val cases: List<GapCase> = Json.decodeFromString(f.readText())
        assertEquals(17, cases.size)
        for (c in cases) {
            val want = read(c.settled)
            val got = read(c.edited).settleGaps(read(c.before))
            assertEquals(c.name, c.shift, got.shift, 1e-9)
            assertEquals(c.name, want.clips.size, got.project.clips.size)
            val same = got.project.copy(clips = got.project.clips.zip(want.clips) { g, w -> g.copy(id = w.id) })
            ProjectParityTest().sameJson(Json.parseToJsonElement(c.settled), BomboJson.encodeToJsonElement(Project.serializer(), same), c.name)
        }
    }
}
