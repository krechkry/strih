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
        // (the copies of reversed clips don't travel, see reversedTravelsAsRecipe)
        val used = rich.mediaFiles.toList() - ProjectFile.reversedClips(rich) { File(src, it).apply { writeBytes(ByteArray(1)) } }.map { it.file }.toSet()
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
        assertEquals(rich, r.project)
        for (n in used) assertTrue("video $n", File(src, n).readBytes().contentEquals(File(dest, n).readBytes()))
    }

    @Test fun refusesWhatIsNotAProject() {
        val zip = ByteArrayOutputStream().also { out ->
            java.util.zip.ZipOutputStream(out).use { z -> z.putNextEntry(java.util.zip.ZipEntry("hello.txt")); z.write("hi".toByteArray()); z.closeEntry() }
        }.toByteArray()
        assertTrue(failure(zip) is ProjectFile.Failure.NotAProject)
        assertTrue(failure("not a zip at all".toByteArray()) is ProjectFile.Failure.NotAProject)
    }

    /** What opening `zip` says; nothing may be left behind. */
    private fun failure(zip: ByteArray, free: Long? = null, cancel: Boolean = false): Throwable {
        val temp = Files.createTempDirectory("t").toFile(); val dest = Files.createTempDirectory("d").toFile()
        val p = cz.krechler.bombocut.model.FileProgress()
        if (cancel) p.cancel()
        val e = org.junit.Assert.assertThrows(Throwable::class.java) {
            ProjectFile.unpack(ByteArrayInputStream(zip), temp, dest, dest, p, { free }) { File(dest, it) }
        }
        assertEquals("nothing left", 0, dest.listFiles()!!.size)
        assertTrue("no temporary files left", !temp.exists())
        return e
    }

    private fun packed(clips: List<cz.krechler.bombocut.model.Clip>, files: Map<String, ByteArray>, format: Int? = null): ByteArray {
        val src = Files.createTempDirectory("media").toFile()
        for ((n, b) in files) File(src, n).writeBytes(b)
        val zip = ByteArrayOutputStream().also { ProjectFile.pack(Project(name = "Parta / skatepark: edit", clips = clips), it) { n -> File(src, n) } }.toByteArray()
        if (format == null) return zip
        return ByteArrayOutputStream().also { out ->
            java.util.zip.ZipOutputStream(out).use { z ->
                z.putNextEntry(java.util.zip.ZipEntry("bombocut.json")); z.write("{\"format\":$format}".toByteArray()); z.closeEntry()
            }
        }.toByteArray()
    }

    @Test fun damagedFullOrNewerFilesAreToldApart() {
        val c = cz.krechler.bombocut.model.Clip(mediaFile = "a.mov", sourceDuration = 2.0)
        val zip = packed(listOf(c), mapOf("a.mov" to ByteArray(300_000) { (it % 251).toByte() }))
        // cut short in the middle of the video, and right before it
        assertTrue(failure(zip.copyOf(zip.size / 2)) is ProjectFile.Failure.NotAProject)
        val media = String(zip, Charsets.ISO_8859_1).indexOf("Media/a.mov") - 30
        assertTrue(failure(zip.copyOf(media)) is ProjectFile.Failure.NotAProject)
        // a byte of the video changed: the checksum says so
        assertTrue(failure(zip.copyOf().also { it[media + 100_000] = (it[media + 100_000] + 1).toByte() }) is ProjectFile.Failure.NotAProject)
        val full = failure(zip, free = 10_000_000)
        assertTrue(full is ProjectFile.Failure.NoSpace && full.bytes in 40_000_000..41_000_000)
        assertTrue(failure(packed(emptyList(), emptyMap(), format = 3)) is ProjectFile.Failure.NewerFormat)
        assertTrue(failure(zip, cancel = true) is cz.krechler.bombocut.model.FileProgress.Cancelled)
    }

    @Test fun aFullDiskWhileReadingSaysSo() {
        val c = cz.krechler.bombocut.model.Clip(mediaFile = "a.mov", sourceDuration = 2.0)
        val zip = packed(listOf(c), mapOf("a.mov" to ByteArray(1000)))
        val temp = Files.createTempDirectory("t").toFile()
        val e = org.junit.Assert.assertThrows(ProjectFile.Failure.NoSpace::class.java) {
            ProjectFile.unpack(ByteArrayInputStream(zip), temp) { throw java.io.IOException("write failed", Exception("ENOSPC (No space left on device)")) }
        }
        assertTrue(e.message!!.contains("50 MB"))
    }

    /** A reversed clip doesn't travel when its original does: it's listed to be made again instead (iOS test of the same name). */
    @Test fun reversedTravelsAsRecipe() {
        val c = cz.krechler.bombocut.model.Clip(mediaFile = "a.mov", sourceDuration = 4.0).reversing("reversed-a.mov", 4.0)
        val ref = ProjectFile.ReverseRef("reversed-a.mov", "a.mov", 0.0, 4.0)
        val zip = packed(listOf(c), mapOf("a.mov" to ByteArray(1000), "reversed-a.mov" to ByteArray(2000)))
        val dest = Files.createTempDirectory("dest").toFile()
        val r = ProjectFile.unpack(ByteArrayInputStream(zip), Files.createTempDirectory("t").toFile()) { File(dest, it) }
        assertEquals(listOf(ref), r.reversed)
        assertEquals(listOf("a.mov"), dest.list()!!.toList())
        // inside a Stack too; without its original the copy goes in whole
        val inStack = cz.krechler.bombocut.model.Clip(mediaFile = "b.mov", sourceDuration = 1.0, stack = listOf(c))
        assertEquals(listOf(ref), ProjectFile.reversedClips(Project(name = "x", clips = listOf(inStack))) { File(dest, "a.mov") })
        assertEquals(emptyList<ProjectFile.ReverseRef>(), ProjectFile.reversedClips(Project(name = "x", clips = listOf(c))) { File("nowhere") })
    }

    /** What an iPhone left in iCloud Photos is remembered, and goes back to it. */
    @Test fun lightFilesKeepTheirPhotos() {
        val ref = ProjectFile.PhotosRef("c.mov", "cloud-id", 123)
        val raw = ProjectFile.rememberPhotos("{\"name\":\"x\",\"cloudPhotos\":[{\"file\":\"d.mov\",\"cloud\":\"e\",\"size\":5}]}", listOf(ref))
        val list = Json.parseToJsonElement(raw).jsonObject["cloudPhotos"].toString()
        assertEquals("[{\"file\":\"c.mov\",\"cloud\":\"cloud-id\",\"size\":123},{\"file\":\"d.mov\",\"cloud\":\"e\",\"size\":5}]", list)
        assertEquals("same", ProjectFile.rememberPhotos("same", emptyList()))
    }

    @Test fun names() {
        assertTrue(ProjectFile.safeName("A1B2.mov"))
        for (n in listOf("..", "", "a/b.mov", ".hidden", "a:b")) assertTrue(n, !ProjectFile.safeName(n))
        assertEquals("a b c", ProjectFile.fileName("a/b:c"))
        assertEquals("BOMBOCUT project", ProjectFile.fileName("  ...  "))
        assertTrue(ProjectFile.isProjectFile("Parta.BBC") && ProjectFile.isProjectFile("x.bombocut") && !ProjectFile.isProjectFile("x.zip"))
        val dir = Files.createTempDirectory("names").toFile()
        File(dir, "Edit.bbc").writeText("x")
        assertEquals("Edit 2.bbc", ProjectFile.freeName(dir, "Edit").name)
    }

    @Test fun oneBarOverSeveralFiles() {
        assertEquals(0.75, cz.krechler.bombocut.home.ProjectTransfer.overall(1, 2, 0.5), 1e-9)
        assertEquals(1.0, cz.krechler.bombocut.home.ProjectTransfer.overall(0, 1, 3.0), 1e-9)
    }

    @Test fun carriesTheImportedFontsAndLutsItUses() {
        val anton = File("../../Bombocut/Fonts/Anton-400.ttf")
        assumeTrue("fonts here", anton.exists())
        val dir = Files.createTempDirectory("extras").toFile()
        val font = File(dir, "Anton-400.ttf").also { anton.copyTo(it) }
        val other = File(dir, "Other.ttf").also { File("../../Bombocut/Fonts").listFiles()!!.first { f -> f.name.endsWith(".ttf") && f.name != "Anton-400.ttf" }.copyTo(it) }
        val lut = File(dir, "Warm.cube").also { it.writeText("LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n") }
        val unused = File(dir, "Cold.cube").also { it.writeText("x") }
        val ps = cz.krechler.bombocut.model.FontFileInfo.read(font.readBytes()).first().ps
        val json = "{\"fontName\":\"$ps\",\"filter\":{\"id\":\"lut:Warm.cube\"}}"
        val (fonts, luts) = ProjectFile.extras(json, listOf(font, other), listOf(lut, unused))
        assertEquals(listOf(font), fonts)
        assertEquals(listOf(lut), luts)

        val p = Project(name = "x")
        val zip = ByteArrayOutputStream().also { ProjectFile.pack(p, it, fonts, luts) { n -> File(dir, n) } }.toByteArray()
        val fontsDir = Files.createTempDirectory("fonts").toFile(); val lutsDir = Files.createTempDirectory("luts").toFile()
        ProjectFile.unpack(ByteArrayInputStream(zip), Files.createTempDirectory("t").toFile(), fontsDir, lutsDir) { File(dir, it) }
        assertTrue(File(fontsDir, "Anton-400.ttf").readBytes().contentEquals(font.readBytes()))
        assertEquals(lut.readText(), File(lutsDir, "Warm.cube").readText())
    }
}
