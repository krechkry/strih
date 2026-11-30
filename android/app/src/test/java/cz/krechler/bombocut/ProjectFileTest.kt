package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectFile
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipInputStream

/**
 * A .bbc written on Android has what the iPhone's ProjectFile.unpack reads (bombocut.json with every Manifest key,
 * project.json, Media/<name>), and reading it back gives the same project and the same videos.
 */
class ProjectFileTest {
    private val rich: Project by lazy {
        val f = File("../../shared/parity/projects.json")
        assumeTrue("fixtures not written yet", f.exists())
        val cases: List<ProjectParityTest.ProjectCase> = Json.decodeFromString(f.readText())
        BomboJson.decodeFromString(Project.serializer(), cases.first { it.name == "rich" }.input)
    }

    @Test fun roundTripsAndMatchesTheIPhoneLayout() {
        val src = Files.createTempDirectory("media").toFile()
        val used = rich.mediaFiles.toList()
        used.forEachIndexed { i, n -> File(src, n).writeBytes(ByteArray(1000 + i) { (it * 7 + i).toByte() }) }

        val zip = ByteArrayOutputStream().also { ProjectFile.pack(rich, it) { n -> File(src, n) } }.toByteArray()

        // the layout iOS reads
        val names = mutableListOf<String>()
        var manifest = ""
        ZipInputStream(ByteArrayInputStream(zip)).use { z ->
            while (true) {
                val e = z.nextEntry ?: break
                names += e.name
                if (e.name == "bombocut.json") manifest = z.readBytes().decodeToString()
            }
        }
        assertTrue("bombocut.json first", names.first() == "bombocut.json")
        assertTrue("project.json", "project.json" in names)
        assertEquals(used.map { "Media/$it" }.sorted(), names.filter { it.startsWith("Media/") }.sorted())
        val keys = Json.parseToJsonElement(manifest).jsonObject.keys
        for (k in listOf("format", "app", "name", "made", "media", "fonts", "luts", "bytes")) assertTrue("manifest has $k", k in keys)

        // and back
        val dest = Files.createTempDirectory("dest").toFile()
        val temp = Files.createTempDirectory("temp").toFile()
        val r = ProjectFile.unpack(ByteArrayInputStream(zip), temp) { n -> File(dest, n) }
        assertTrue(r is ProjectFile.Unpacked.Ok)
        assertEquals(rich, (r as ProjectFile.Unpacked.Ok).project)
        for (n in used) assertTrue("video $n", File(src, n).readBytes().contentEquals(File(dest, n).readBytes()))
    }

    @Test fun refusesWhatIsNotAProject() {
        val zip = ByteArrayOutputStream().also { out ->
            java.util.zip.ZipOutputStream(out).use { z -> z.putNextEntry(java.util.zip.ZipEntry("hello.txt")); z.write("hi".toByteArray()); z.closeEntry() }
        }.toByteArray()
        val r = ProjectFile.unpack(ByteArrayInputStream(zip), Files.createTempDirectory("t").toFile()) { File(it) }
        assertEquals(ProjectFile.Unpacked.NotAProject, r)
    }

    @Test fun fontsAndLutsTravelWithTheProject() {
        // a text in an imported font, a clip with an imported LUT (and one of each the project doesn't use)
        val font = cz.krechler.bombocut.model.FontFamily("imported.My", "My", emptyList(), 400.0,
            listOf(cz.krechler.bombocut.model.FontFace("My-Regular", 400.0, false, null, "My.ttf")), imported = true)
        val other = cz.krechler.bombocut.model.FontFamily("imported.No", "No", emptyList(), 400.0,
            listOf(cz.krechler.bombocut.model.FontFace("No-Regular", 400.0, false, null, "No.ttf")), imported = true)
        val text = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("hi"),
            style = cz.krechler.bombocut.model.Overlay.defaultTextStyle.copy(fontName = "My-Regular"))
        val clip = cz.krechler.bombocut.model.Clip(mediaFile = "c.mp4", sourceDuration = 3.0,
            filter = cz.krechler.bombocut.model.LookFilter(id = "lut:Warm.cube"))
        val p = Project(name = "f", clips = listOf(clip), overlays = listOf(text))
        val (fonts, luts) = ProjectFile.extras(p, listOf(font, other), listOf("Warm.cube", "Cold.cube"))
        assertEquals(listOf("My.ttf"), fonts)
        assertEquals(listOf("Warm.cube"), luts)

        val src = Files.createTempDirectory("src").toFile()
        File(src, "c.mp4").writeBytes(ByteArray(10))
        val ttf = File(src, "My.ttf").apply { writeBytes(ByteArray(20) { 1 }) }
        val cube = File(src, "Warm.cube").apply { writeText("LUT_3D_SIZE 2") }
        val zip = ByteArrayOutputStream().also { ProjectFile.pack(p, it, listOf(ttf), listOf(cube)) { n -> File(src, n) } }.toByteArray()
        val fontDir = Files.createTempDirectory("fonts").toFile()
        val lutDir = Files.createTempDirectory("luts").toFile()
        val r = ProjectFile.unpack(ByteArrayInputStream(zip), Files.createTempDirectory("t").toFile(), fontDir, lutDir) { n ->
            File(Files.createTempDirectory("d").toFile(), n) }
        assertTrue(r is ProjectFile.Unpacked.Ok)
        assertTrue(File(fontDir, "My.ttf").readBytes().contentEquals(ttf.readBytes()))
        assertEquals("LUT_3D_SIZE 2", File(lutDir, "Warm.cube").readText())
    }
}
