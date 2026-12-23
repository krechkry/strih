// Ported from Bombocut/Model/Storage.swift (iOS ad3827a): Paths, ProjectStore, Media.
// Same folder layout as iOS (Media/, Projects/<UUID>.json), same JSON.
package cz.krechler.bombocut.model

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.webkit.MimeTypeMap
import cz.krechler.bombocut.app.loc
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

object Paths {
    lateinit var docs: File
        internal set   // tests point it at a temporary folder
    val media: File get() = File(docs, "Media")
    val projects: File get() = File(docs, "Projects")

    /** A 2 s black 64 x 64 clip with silence (assets): what a video input shows where it has nothing (CompositionBuilder). */
    var filler: File? = null
        private set

    fun init(context: Context) {
        docs = context.filesDir
        ensure()
        filler = runCatching {
            File(context.noBackupFilesDir, "filler-1.mp4").also { f ->
                if (!f.exists() || f.length() == 0L) context.assets.open("filler.mp4").use { i -> f.outputStream().use { i.copyTo(it) } }
            }
        }.getOrNull()
    }

    fun ensure() { media.mkdirs(); projects.mkdirs() }
    fun mediaFile(name: String) = File(media, name)
}

/** Keeps every project as a JSON file in Projects/ (the same files iOS writes). `persist` false: the projects live only
 *  in memory, nothing on the phone changes (Bombo's practice project). */
class ProjectStore(private val persist: Boolean = true) {
    private val _projects = MutableStateFlow<List<Project>>(emptyList())
    val projects: StateFlow<List<Project>> = _projects
    /** A project file this version can't open at all (damaged, or from a much newer version): shown on Home, it and
     *  everything it mentions stay until you delete it. */
    data class Unreadable(val file: File, val name: String?)
    private val _unreadable = MutableStateFlow<List<Unreadable>>(emptyList())
    val unreadable: StateFlow<List<Unreadable>> = _unreadable
    /** The last save didn't fit on the phone (SaveTrouble tells the user once). */
    val unsaved = MutableStateFlow(false)

    init { if (persist) { Paths.ensure(); load() } }

    private fun file(id: UUID) = File(Paths.projects, id.toString().uppercase() + ".json")
    private val projectFiles: List<File> get() = Paths.projects.listFiles { f -> f.extension == "json" }?.toList() ?: emptyList()

    fun load() {
        val good = mutableListOf<Project>()
        val bad = mutableListOf<Unreadable>()
        for (f in projectFiles) {
            val text = runCatching { f.readText() }.getOrNull()
            val p = text?.let { runCatching { ProjectCoder.decode(it) }.getOrNull() }
            if (p != null) good += p
            else bad += Unreadable(f, runCatching { ((BomboJson.parseToJsonElement(text!!) as JsonObject)["name"] as JsonPrimitive).takeIf { it.isString }?.content }.getOrNull())
        }
        _projects.value = good.sortedByDescending { it.modified }
        _unreadable.value = bad.sortedBy { it.file.name }
    }

    fun save(p: Project) {
        if (persist) write(p)
        val list = _projects.value.toMutableList()
        val i = list.indexOfFirst { it.id == p.id }
        if (i >= 0) list[i] = p else list.add(0, p)
        _projects.value = list.sortedByDescending { it.modified }
    }

    private fun write(p: Project) {
        val file = file(p.id)
        val tmp = File(file.path + ".tmp")
        // a full disk: the file as it was stays, the change lives on in memory and is written with the next save
        try {
            Paths.ensure()
            tmp.writeText(ProjectCoder.encode(p))
            keepUnreadable(file)
            if (!tmp.renameTo(file)) throw java.io.IOException("rename failed")
            unsaved.value = false
        } catch (e: java.io.IOException) {
            tmp.delete()
            android.util.Log.w("Bombocut", "project not saved", e)
            unsaved.value = true
        }
    }

    /** A project about to be saved where a file this version can't read is: that file steps aside first, under another
     *  name, and stays. */
    private fun keepUnreadable(file: File) {
        val u = _unreadable.value.firstOrNull { it.file.name == file.name } ?: return
        val aside = File(file.parentFile, file.nameWithoutExtension + "-" + UUID.randomUUID().toString().take(8).uppercase() + ".json")
        if (!u.file.renameTo(aside)) throw java.io.IOException("the unreadable file didn't move")
        _unreadable.value = _unreadable.value.map { if (it == u) it.copy(file = aside) else it }
    }

    /** You said it can go. */
    fun deleteUnreadable(u: Unreadable) {
        if (!persist) return
        u.file.delete()
        _unreadable.value = _unreadable.value - u
        cleanupMedia()
    }

    fun delete(p: Project) {
        if (persist) file(p.id).delete()
        _projects.value = _projects.value.filter { it.id != p.id }
        cleanupMedia()
    }

    fun rename(p: Project, name: String) = save(p.copy(name = name, modified = AppleDate.now()))

    /**
     * A separate copy of the project ("<name> copy"), on top of the list (iOS 1.4.1). The media files are shared:
     * cleanupMedia keeps a file as long as any project uses it. What this version doesn't know comes along.
     */
    fun duplicate(p: Project): Project {
        val now = AppleDate.now()
        val c = p.copy(id = UUID.randomUUID(), name = cz.krechler.bombocut.app.locf("%@ copy", p.name), created = now, modified = now)
        save(c)
        return c
    }

    /**
     * Which of the media files are needed: by the app itself, by a project's clips, layers and sounds, or because its
     * file mentions them in a part this version doesn't know. A project file that isn't even JSON could need any of
     * them, so then it's all (iOS mediaInUse).
     */
    fun usedMedia(): (File) -> Boolean {
        val used = _projects.value.flatMap { it.mediaFiles }.toHashSet()
        val loose = (_projects.value.filter { it.isSealed }.map { file(it.id).name } + _unreadable.value.map { it.file.name }).toSet()
        val texts = mutableListOf<Pair<Set<String>, Boolean>>()
        if (persist) for (f in projectFiles) {
            val t = runCatching { Mentions.texts(BomboJson.parseToJsonElement(f.readText())) }.getOrNull() ?: return { true }
            texts += t to (f.name in loose)
        }
        return { f -> f.name in used || f.name.startsWith(cz.krechler.bombocut.helper.HelperPractice.prefix) || cz.krechler.bombocut.engine.MissingClip.isHelper(f.name) ||
            texts.any { (t, loosely) -> Mentions.names(f.name, t, loosely) } }
    }

    /** Removes imported media no project uses any more (files from the last 10 minutes stay; Storage asks for all but the last 30 s). */
    fun cleanupMedia(keepRecent: Boolean = true) {
        if (!persist) return
        val used = usedMedia()
        val recent = System.currentTimeMillis() - if (keepRecent) 600_000 else 30_000
        Paths.media.listFiles()?.forEach { f -> if (!used(f) && f.lastModified() < recent) f.delete() }
    }

    fun nextName(): String = loc("Project") + " " + SimpleDateFormat("d. M. HH:mm", Locale.ROOT).format(Date())

    fun project(id: UUID): Project? = _projects.value.firstOrNull { it.id == id }
}

/** Which files a project's JSON talks about, also in parts this version doesn't know (iOS Mentions). */
object Mentions {
    /** Every text and key in it. */
    fun texts(json: JsonElement): Set<String> {
        val out = HashSet<String>()
        fun walk(e: JsonElement) {
            when (e) {
                is JsonPrimitive -> if (e.isString) out += e.content
                is JsonArray -> e.forEach(::walk)
                is JsonObject -> e.forEach { (k, v) -> out += k; walk(v) }
            }
        }
        walk(json)
        return out
    }

    /** `loosely`: also when a text only contains the file's name without its extension (a newer version may name files in
     *  a way of its own). */
    fun names(file: String, texts: Set<String>, loosely: Boolean): Boolean {
        if (file in texts) return true
        val stem = file.substringBeforeLast('.')
        return loosely && stem.isNotEmpty() && texts.any { stem in it }
    }
}

/** What a video file is: its length and its upright size. */
data class Probe(val duration: Double, val width: Int, val height: Int)

object Media {
    /** Copies a picked file into Media/ under a unique name; returns the new file. */
    suspend fun copyIn(context: Context, uri: Uri): File? = withContext(Dispatchers.IO) {
        Paths.ensure()
        val type = context.contentResolver.getType(uri)
        val ext = (type?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) } ?: "mp4").lowercase()
        val dest = Paths.mediaFile(UUID.randomUUID().toString().uppercase() + "." + ext)
        runCatching {
            context.contentResolver.openInputStream(uri)!!.use { input -> dest.outputStream().use { input.copyTo(it) } }
            dest
        }.getOrElse { dest.delete(); null }
    }

    /** Length of the video and its displayed (rotated) size; null when it isn't a video we can read. */
    fun probe(file: File): Probe? = runCatching {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(file.path)
            if (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") return null
            val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull() ?: return null
            var w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            var h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            // anamorphic footage that says its pixels aren't square: as wide as it is shown (the player and the export
            // stretch it themselves), so the canvas, the crop and layers fit it (iOS naturalSize has it in)
            if (w > 0 && h > 0) w = shownWidth(w, pixelAspect(file))
            if (rot == 90 || rot == 270) { val t = w; w = h; h = t }
            Probe(ms / 1000.0, w, h)
        } finally { r.release() }
    }.getOrNull()

    /** How wide a picture of `w` pixels shows when each pixel is `par` times wider than tall. */
    fun shownWidth(w: Int, par: Double): Int = if (par in 0.25..4.0) Math.round(w * par).toInt() else w

    /** The file's own pixel shape (1: square, or it doesn't say). */
    private fun pixelAspect(file: File): Double = runCatching {
        val ex = android.media.MediaExtractor()
        try {
            ex.setDataSource(file.path)
            val f = (0 until ex.trackCount).map { ex.getTrackFormat(it) }.firstOrNull { it.getString(android.media.MediaFormat.KEY_MIME)?.startsWith("video/") == true }
            if (f != null && f.containsKey("sar-width") && f.containsKey("sar-height")) f.getInteger("sar-width").toDouble() / f.getInteger("sar-height") else 1.0
        } finally { ex.release() }
    }.getOrDefault(1.0)

    /** A video already in Media/ as a clip (Swift's `videoClip`). */
    fun videoClip(file: File): Pair<Clip, Probe>? {
        val info = probe(file) ?: return null
        if (info.duration <= 0.05) return null
        val c = Clip.new(file.name, info.duration).copy(
            aspect = if (info.height > 0) info.width.toDouble() / info.height else null,
            fill = Defaults.fillNewClips,
        )
        return c to info
    }

    /** The canvas a first clip of this size suggests (near-standard shapes snap: 1080x1920 is 9:16). */
    fun canvas(w: Int?, h: Int?): Canvas {
        if (w == null || h == null || w <= 0 || h <= 0) return Canvas()
        val g = gcd(w, h)
        var c = Canvas(w.toDouble() / g, h.toDouble() / g)
        for ((cw, ch) in listOf(9.0 to 16.0, 16.0 to 9.0, 1.0 to 1.0, 4.0 to 5.0, 4.0 to 3.0, 3.0 to 4.0)) {
            if (kotlin.math.abs(cw / ch - c.aspect) < 0.01) c = Canvas(cw, ch)
        }
        return c
    }

    private tailrec fun gcd(a: Int, b: Int): Int = if (b == 0) maxOf(a, 1) else gcd(b, a % b)
}
