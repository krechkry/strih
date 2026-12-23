// Port of Bombocut/Model/ProjectFile.swift (iOS 1.5.2): a project packed into one .bbc file (a plain zip: bombocut.json,
// project.json, Media/, Fonts/, LUTs/) and read back. The project lands in the list (a copy when it is already there),
// its videos in the media folder, its imported fonts and LUTs into the app. Reversed clips travel as a recipe (their
// original and the part that was turned) and are made again here. Only an iPhone can fetch the videos a light file left
// in iCloud Photos: here those clips come in missing, and the list of them stays in the project for the way back.
package cz.krechler.bombocut.model

import android.content.Context
import android.net.Uri
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.util.UUID
import java.util.zip.ZipInputStream

object ProjectFile {
    /** The newest format this app reads (iOS: 1 = everything inside, 2 = something is left out and made again). */
    const val format = 2
    const val ext = "bbc"
    /** What opens as a project: .bbc, and .bombocut from the first test builds. */
    val exts = setOf("bbc", "bombocut")

    fun isProjectFile(name: String): Boolean = name.substringAfterLast('.', "").lowercase() in exts

    /** Why a file could not be written or read, in words for the screen. */
    sealed class Failure(message: String) : Exception(message) {
        class NotAProject : Failure(loc("This file isn't a BOMBOCUT project."))
        class NewerFormat : Failure(loc("This project comes from a newer BOMBOCUT. Update the app and open it again."))
        class NoSpace(val bytes: Long) : Failure(locf("Not enough free space. Free up %@ and try again.", size(bytes)))
        companion object {
            /** "120 MB": rounded up, never 0. */
            fun size(bytes: Long): String {
                val mb = maxOf(1L, (bytes + 999_999) / 1_000_000)
                return if (mb >= 1000) cz.krechler.bombocut.app.Fmt.cFixed(mb / 1000.0, 1) + " GB" else "$mb MB"
            }
        }
    }

    /** A reversed copy of a clip (`file`), made again from `source` between `from` and `to` (the clip's ReverseOrigin). */
    @Serializable
    data class ReverseRef(val file: String, val source: String, val from: Double, val to: Double)

    /** A video an iPhone left out of a light file: it comes back from iCloud Photos, on an iPhone only. */
    @Serializable
    data class PhotosRef(val file: String, val cloud: String, val size: Long)

    @Serializable
    data class Manifest(val format: Int, val app: String, val name: String, val made: Double,
                        val media: List<String>, val fonts: List<String>, val luts: List<String>, val bytes: Long,
                        val photos: List<PhotosRef>? = null, val reversed: List<ReverseRef>? = null)

    private val lenient = Json { ignoreUnknownKeys = true; explicitNulls = false }

    /** The project's name as a file name (iOS fileName). */
    fun fileName(name: String): String {
        val clean = name.map { if (it in "/\\:?%*|\"<>" || it.isISOControl()) ' ' else it }.joinToString("").trim { it.isWhitespace() || it == '.' }
        return if (clean.isEmpty()) "BOMBOCUT project" else clean.take(80)
    }

    /** `base`.bbc in `folder`, or "`base` 2.bbc" when that one is taken. */
    fun freeName(folder: File, base: String): File {
        var f = File(folder, "$base.$ext")
        var k = 2
        while (f.exists()) f = File(folder, "$base ${k++}.$ext")
        return f
    }

    /**
     * The project's reversed clips whose original is here (so it travels): those copies are made again instead of
     * packed (they are as big as that part of the original).
     */
    fun reversedClips(p: Project, media: (String) -> File): List<ReverseRef> {
        val out = mutableListOf<ReverseRef>()
        fun walk(c: Clip) {
            val o = c.reversed
            if (o != null && o.mediaFile != c.mediaFile && media(o.mediaFile).exists())
                out += ReverseRef(c.mediaFile, o.mediaFile, o.inPoint, o.outPoint)
            c.stack?.forEach(::walk)
        }
        p.clips.forEach(::walk)
        return out.distinctBy { it.file }
    }

    /** What goes into a project's file: its videos, and the reversed copies left out (iOS contents). */
    fun contents(p: Project, media: (String) -> File): Pair<List<String>, List<ReverseRef>> {
        val remade = reversedClips(p, media)
        return (p.mediaFiles - remade.map { it.file }.toSet()).filter { media(it).exists() }.sorted() to remade
    }

    /**
     * The project with every video it uses, as a .bbc in `folder` (an iPhone opens it in BOMBOCUT). Videos go in
     * uncompressed (they are compressed already). Throws Failure.NoSpace, or FileProgress.Cancelled; nothing stays behind.
     */
    suspend fun write(p: Project, folder: File, progress: FileProgress = FileProgress()): File = withContext(Dispatchers.IO) {
        folder.mkdirs()
        val json = BomboJson.encodeToString(Project.serializer(), p)
        val (fonts, luts) = extras(json, FontLibrary.storedFiles(), LUTLibrary.files().map { File(LUTLibrary.folder, it) })
        val bytes = contents(p) { Paths.mediaFile(it) }.first.sumOf { Paths.mediaFile(it).length() } + (fonts + luts).sumOf { it.length() }
        val need = bytes + DiskSpace.margin
        DiskSpace.short(need, DiskSpace.free(folder))?.let { throw Failure.NoSpace(it) }
        val out = freeName(folder, fileName(p.name))
        try {
            out.outputStream().buffered().use { pack(p, it, fonts, luts, progress) { name -> Paths.mediaFile(name) } }
            out
        } catch (e: Exception) {
            out.delete()
            throw if (DiskSpace.isFull(e)) Failure.NoSpace(DiskSpace.short(need, DiskSpace.free(folder)) ?: DiskSpace.margin) else e
        }
    }

    /**
     * The imported fonts and LUTs a project uses (iOS contents): found by name in its JSON, so every place that
     * names one counts (texts, captions, filters on clips, layers and Stacks).
     */
    fun extras(json: String, fonts: List<File>, luts: List<File>): Pair<List<File>, List<File>> =
        fonts.filter { f -> runCatching { FontFileInfo.read(f.readBytes()) }.getOrDefault(emptyList()).any { json.contains("\"" + it.ps + "\"") } } to
            luts.filter { json.contains("\"" + LUTLibrary.lutID(it.name) + "\"") }

    /** The zip itself, `media` finding each video by its name (testable without a phone). */
    fun pack(p: Project, to: java.io.OutputStream, fonts: List<File> = emptyList(), luts: List<File> = emptyList(),
             progress: FileProgress = FileProgress(), media: (String) -> File) {
        val (files, remade) = contents(p, media)
        val bytes = files.sumOf { media(it).length() } + (fonts + luts).sumOf { it.length() }
        progress.total = maxOf(1, bytes)
        // with what iOS stored that Android has no field for yet (from the project's file here, JsonKeep)
        val fresh = BomboJson.encodeToJsonElement(Project.serializer(), p)
        val saved = runCatching {
            File(Paths.projects, p.id.toString().uppercase() + ".json").takeIf { it.exists() }
                ?.let { BomboJson.parseToJsonElement(it.readText()) }
        }.getOrNull()
        val body = if (saved != null) JsonKeep.merge(fresh, saved, Project.serializer().descriptor) else fresh
        // videos still waiting in somebody's iCloud Photos: passed on, so the file stays complete for an iPhone
        val photos = cloudPhotos(body).filter { it.file in p.mediaFiles && !media(it.file).exists() }
        val plain = photos.isEmpty() && remade.isEmpty()
        val manifest = Manifest(if (plain) 1 else 2, "BOMBOCUT Android", p.name, AppleDate.now(), files, fonts.map { it.name }, luts.map { it.name },
                                bytes, photos.ifEmpty { null }, remade.ifEmpty { null })
        java.util.zip.ZipOutputStream(to).use { zip ->
            zip.setLevel(java.util.zip.Deflater.DEFAULT_COMPRESSION)
            zip.putNextEntry(java.util.zip.ZipEntry("bombocut.json"))
            zip.write(Json.encodeToString(Manifest.serializer(), manifest).encodeToByteArray())
            zip.closeEntry()
            zip.putNextEntry(java.util.zip.ZipEntry("project.json"))
            zip.write(BomboJson.encodeToString(JsonElement.serializer(), body).encodeToByteArray())
            zip.closeEntry()
            // fonts and LUTs compress well
            for ((dir, list) in listOf("Fonts" to fonts, "LUTs" to luts)) for (f in list) {
                zip.putNextEntry(java.util.zip.ZipEntry("$dir/${f.name}"))
                f.inputStream().use { progress.copy(it, zip) }
                zip.closeEntry()
            }
            zip.setLevel(java.util.zip.Deflater.NO_COMPRESSION)
            for (m in files) {
                zip.putNextEntry(java.util.zip.ZipEntry("Media/$m"))
                media(m).inputStream().use { progress.copy(it, zip) }
                zip.closeEntry()
            }
        }
    }

    /** The iPhone's list of videos waiting in iCloud Photos (Project.cloudPhotos), kept as it is. */
    private fun cloudPhotos(project: JsonElement): List<PhotosRef> = runCatching {
        ((project as JsonObject)["cloudPhotos"] as JsonArray).map { lenient.decodeFromJsonElement(PhotosRef.serializer(), it) }
    }.getOrDefault(emptyList())

    /** `raw` with the videos a light file left out remembered (iOS settle), so sending it back to an iPhone keeps them. */
    fun rememberPhotos(raw: String, refs: List<PhotosRef>): String {
        if (refs.isEmpty()) return raw
        val o = BomboJson.parseToJsonElement(raw).jsonObject
        val all = (cloudPhotos(o) + refs).associateBy { it.file }.values.sortedBy { it.file }
        val list = JsonArray(all.map { lenient.encodeToJsonElement(PhotosRef.serializer(), it) })
        return JsonObject(o + ("cloudPhotos" to list)).toString()
    }

    /** Names the zip may put files under: no folders, no tricks (iOS safeName). */
    fun safeName(n: String) = n.isNotEmpty() && !n.startsWith(".") && '/' !in n && '\\' !in n && ':' !in n && n.length < 200

    /** A file read back: the project (not saved yet), as the file had it (`raw`: what Android has no field for yet is
     *  kept from it), the reversed clips to make again and the videos left in iCloud Photos. */
    data class Unpacked(val project: Project, val raw: String, val reversed: List<ReverseRef> = emptyList(), val photos: List<PhotosRef> = emptyList())

    /**
     * Reads a .bbc: the project, and each video it uses that `dest` says isn't there yet is copied to it. Everything
     * waits in `temp` until the whole file was read, so a damaged one, a full disk or Cancel leaves nothing behind.
     * Files that are here already are kept. Throws Failure or FileProgress.Cancelled.
     */
    fun unpack(input: java.io.InputStream, temp: File, fontsDir: File? = null, lutsDir: File? = null,
               progress: FileProgress = FileProgress(), free: () -> Long? = { null }, dest: (String) -> File): Unpacked {
        temp.mkdirs()
        var head: Manifest? = null
        var raw: String? = null
        var project: Project? = null
        val got = mutableListOf<Pair<File, File>>()   // waiting in temp, where it goes
        val made = mutableListOf<File>()
        var need = 0L
        try {
            ZipInputStream(input.buffered()).use { zip ->
                while (true) {
                    progress.check()
                    val e = zip.nextEntry ?: break
                    if (e.isDirectory) continue
                    val parts = e.name.split('/')
                    when {
                        e.name == "bombocut.json" -> {
                            val m = manifest(zip.readBytes().decodeToString()) ?: throw Failure.NotAProject()
                            if (m.format > format) throw Failure.NewerFormat()
                            head = m
                            need = m.bytes - m.media.filter { safeName(it) && dest(it).exists() }.sumOf { dest(it).length() } + DiskSpace.margin
                            DiskSpace.short(need, free())?.let { throw Failure.NoSpace(it) }
                            progress.total = maxOf(1, m.bytes)
                        }
                        e.name == "project.json" -> {
                            raw = zip.readBytes().decodeToString()
                            project = runCatching { BomboJson.decodeFromString(Project.serializer(), raw!!) }.getOrNull() ?: throw Failure.NotAProject()
                        }
                        parts.size == 2 && safeName(parts[1]) -> {
                            val n = parts[1]
                            val to = when (parts[0]) {
                                "Media" -> if (project?.mediaFiles?.contains(n) != false) dest(n) else null
                                "Fonts" -> fontsDir?.takeIf { n.substringAfterLast('.', "").lowercase() in setOf("ttf", "otf") }?.let { File(it, n) }
                                "LUTs" -> lutsDir?.takeIf { n.substringAfterLast('.', "").lowercase() == "cube" }?.let { File(it, n) }
                                else -> null
                            } ?: continue
                            if (to.exists()) continue
                            val part = File(File(temp, parts[0]).apply { mkdirs() }, n)
                            part.outputStream().use { progress.copy(zip, it) }
                            got += part to to
                        }
                    }
                }
            }
            val m = head ?: throw Failure.NotAProject()
            val p = project ?: throw Failure.NotAProject()
            // a file cut short: a video it says it has isn't in it
            val here = got.map { it.second.name }.toSet()
            if (m.media.any { it in p.mediaFiles && it !in here && !dest(it).exists() }) throw Failure.NotAProject()
            for ((from, to) in got) {
                if (from.parentFile?.name == "Media" && to.name !in p.mediaFiles) continue
                if (to.exists()) continue
                to.parentFile?.mkdirs()
                made += to
                if (!from.renameTo(to)) from.copyTo(to)
            }
            val used = p.mediaFiles
            return Unpacked(p, raw!!, (m.reversed ?: emptyList()).filter { it.file in used && safeName(it.file) && safeName(it.source) },
                            (m.photos ?: emptyList()).filter { it.file in used && !dest(it.file).exists() })
        } catch (e: Exception) {
            made.forEach { it.delete() }
            throw when {
                e is Failure || e is FileProgress.Cancelled -> e
                DiskSpace.isFull(e) -> Failure.NoSpace(DiskSpace.short(need, free()) ?: DiskSpace.margin)
                // cut short, a wrong checksum, not a zip at all
                e is java.util.zip.ZipException || e is java.io.EOFException || e is IllegalArgumentException -> Failure.NotAProject()
                else -> e
            }
        } finally {
            temp.deleteRecursively()
        }
    }

    /** bombocut.json, read as far as it makes sense (a later format may have changed the rest). */
    private fun manifest(json: String): Manifest? {
        val f = runCatching { Json.parseToJsonElement(json).jsonObject["format"]?.jsonPrimitive?.intOrNull }.getOrNull() ?: return null
        return runCatching { lenient.decodeFromString(Manifest.serializer(), json) }.getOrNull()
            ?: Manifest(f, "", "", 0.0, emptyList(), emptyList(), emptyList(), 0)
    }

    /** What came of opening a file: videos that aren't here, and reversed clips that couldn't be made again. */
    data class Opened(val project: Project, val missing: Int, val unmade: Int)

    /** Reads the file at `uri` and adds the project to the list. `phase`: reversed clips are being made again now. */
    suspend fun open(context: Context, uri: Uri, store: ProjectStore, progress: FileProgress = FileProgress(), phase: (reversing: Boolean) -> Unit = {}): Opened =
        withContext(Dispatchers.IO) {
            Paths.ensure()
            val temp = File(context.cacheDir, "Unpack-" + UUID.randomUUID())
            val got = (try { context.contentResolver.openInputStream(uri) } catch (e: java.io.IOException) { null } catch (e: SecurityException) { null }
                ?: throw Failure.NotAProject()).use {
                unpack(it, temp, FontLibrary.folder, LUTLibrary.folder, progress, { DiskSpace.free(Paths.docs) }) { n -> Paths.mediaFile(n) }
            }
            // reversed clips travel as a recipe: made again from their original, now that it's here
            val unmade = if (got.reversed.isEmpty()) emptyList() else { phase(true); try { remake(got.reversed, progress) } finally { phase(false) } }
            progress.check()
            // fonts that came with it show in the font picker
            FontLibrary.reload()
            var p = got.project
            // already in the list: it comes in as a copy (iOS does the same)
            if (store.project(p.id) != null) p = p.copy(id = UUID.randomUUID())
            p = p.copy(modified = AppleDate.now())
            store.save(p, original = rememberPhotos(got.raw, got.photos))
            val lost = unmade.map { it.file }.toSet()
            Opened(p, p.mediaFiles.count { it !in lost && !Paths.mediaFile(it).exists() }, lost.size)
        }

    /** Makes the reversed clips a file left out, under their old names; returns the ones that couldn't be made (iOS remakeReversed). */
    private suspend fun remake(refs: List<ReverseRef>, progress: FileProgress): List<ReverseRef> {
        val todo = refs.filter { !Paths.mediaFile(it.file).exists() }
        val failed = mutableListOf<ReverseRef>()
        for ((i, r) in todo.withIndex()) {
            progress.set(i.toDouble() / todo.size)
            val source = Paths.mediaFile(r.source)
            val made = if (!source.exists()) null
                       else cz.krechler.bombocut.engine.Reverser.reverse(source, r.from, r.to) { f -> progress.check(); progress.set((i + f) / todo.size) }
            progress.check()
            if (made == null || !made.renameTo(Paths.mediaFile(r.file))) failed += r
        }
        return failed
    }

    fun share(context: Context, file: File) = share(context, listOf(file))

    /** Hands the files to the share sheet (Nearby Share, Drive, mail, ...). */
    fun share(context: Context, files: List<File>) {
        if (files.isEmpty()) return
        val uris = files.map { androidx.core.content.FileProvider.getUriForFile(context, context.packageName + ".files", it) }
        val send = if (uris.size == 1) android.content.Intent(android.content.Intent.ACTION_SEND).putExtra(android.content.Intent.EXTRA_STREAM, uris[0])
                   else android.content.Intent(android.content.Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(android.content.Intent.EXTRA_STREAM, ArrayList(uris))
        send.type = "application/octet-stream"
        send.clipData = android.content.ClipData.newRawUri(null, uris[0]).apply { uris.drop(1).forEach { addItem(android.content.ClipData.Item(it)) } }
        send.addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(android.content.Intent.createChooser(send, files[0].name).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
