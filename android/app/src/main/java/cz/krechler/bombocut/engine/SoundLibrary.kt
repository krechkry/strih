// Ported from Bombocut/Model/SoundLibrary.swift (iOS 3e9075e8, e8f79a09): the Bombo Library, free music and sound
// effects (CC0 or public domain only, so they can stay in the export). The starter set is inside the app
// (BomboLibrary/, copied into assets/BomboLibrary at build time), the full list comes from our GitHub Pages and is kept
// for offline, a downloaded file is kept too. Only plain file requests to our own site: no account, no cookies,
// nothing about the user is sent.
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.text.Normalizer

/** One sound of the library (iOS LibraryItem). */
@Serializable
data class LibraryItem(
    val id: String,
    val title: String,
    val kind: String,              // "music" or "sfx"
    val category: String,
    val pack: String? = null,
    val author: String,
    val license: String,
    val licenseURL: String? = null,
    val source: String,
    val sourceFile: String? = null,
    /** A famous classical piece: public domain, but platform bots sometimes flag it by mistake. */
    val flagged: Boolean? = null,
    val duration: Double,
    val bpm: Double? = null,
    /** Relative to the manifest (e.g. "audio/x.m4a"). */
    val file: String,
    val bytes: Int? = null,
    val checked: String? = null,
) {
    val mayGetFlagged: Boolean get() = flagged == true
    val isMusic: Boolean get() = kind == "music"

    /** Has the record every file needs: a license we allow, where it came from, who made it. */
    val isValid: Boolean get() =
        license in allowedLicenses && id.isNotEmpty() && title.isNotEmpty() && author.isNotEmpty() &&
            source.startsWith("http") && file.isNotEmpty() && !file.contains("..") && duration > 0 &&
            (kind == "music" || kind == "sfx")

    val licenseName: String get() = if (license == "CC0-1.0") "CC0" else cz.krechler.bombocut.app.loc("Public domain")

    companion object {
        /** The only licenses that get in: nothing in the library ever asks for a credit or limits the export. */
        val allowedLicenses = setOf("CC0-1.0", "Public domain")
    }
}

/** The library's lists without Android (iOS LibraryManifest.read, merge, list, categories): tested on the JVM. */
object LibraryLists {
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    /** Keeps only the items with a valid license record. Items it can't read are skipped one by one, never the whole
     *  list. Throws when it isn't a manifest at all. */
    fun read(text: String): List<LibraryItem> {
        val root = json.parseToJsonElement(text).jsonObject
        require(root.containsKey("version"))
        val items = root["items"] as? JsonArray ?: throw IllegalArgumentException("no items")
        val seen = HashSet<String>()
        return items.mapNotNull { e -> (e as? JsonObject)?.let { runCatching { json.decodeFromJsonElement<LibraryItem>(it) }.getOrNull() } }
            .filter { it.isValid && seen.add(it.id) }
    }

    /** Starter items first, the full list adds the rest (same id = same file). */
    fun merge(a: List<LibraryItem>, b: List<LibraryItem>): List<LibraryItem> {
        val ids = a.map { it.id }.toHashSet()
        return a + b.filter { ids.add(it.id) }
    }

    enum class Tab(val title: String) { music("Music"), sfx("Sound effects"), liked("Liked") }

    private fun plain(s: String): String =
        Normalizer.normalize(s, Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase()

    /** What a tab shows: Liked in the order they were liked; category and search (any case, any accents) narrow it. */
    fun list(items: List<LibraryItem>, liked: List<String>, tab: Tab, category: String?, search: String,
             translate: (String) -> String = { it }): List<LibraryItem> {
        var l = when (tab) {
            Tab.music -> items.filter { it.isMusic }
            Tab.sfx -> items.filter { !it.isMusic }
            Tab.liked -> liked.mapNotNull { id -> items.firstOrNull { it.id == id } }
        }
        if (category != null) l = l.filter { it.category == category }
        val q = plain(search.trim())
        if (q.isNotEmpty()) l = l.filter { i ->
            listOf(i.title, i.category, translate(i.category), i.pack ?: "", i.author).any { plain(it).contains(q) }
        }
        return l
    }

    private val order = listOf("Hits", "Whoosh", "UI", "Cinematic", "Funny", "Sci-fi", "Foley", "Jingles",
                               "Lo-fi", "Happy", "Chiptune", "Classical", "Ragtime", "Dark")

    /** Categories of a tab, in a fixed order (known ones first, then the rest by name). */
    fun categories(items: List<LibraryItem>, liked: List<String>, tab: Tab): List<String> {
        val present = list(items, liked, tab, null, "").map { it.category }.toSet()
        return order.filter { it in present } + (present - order.toSet()).sorted()
    }

    /** "2.5 s" under 10 s, else "1:05" (iOS SoundLibrarySheet.length). */
    fun length(s: Double): String =
        if (s < 10) String.format(java.util.Locale.US, "%.1f s", s)
        else String.format(java.util.Locale.US, "%d:%02d", s.toInt() / 60, s.toInt() % 60)
}

/** The library on this phone (iOS SoundLibrary): the list, hearts, files. */
object SoundLibrary {
    /** Where the full library is published (repo krechkry/bombo-library, built by its GitHub Action). */
    const val BASE = "https://krechkry.github.io/bombo-library/"
    private const val ASSETS = "BomboLibrary"
    private const val LIKED = "libraryLiked"

    var items by mutableStateOf<List<LibraryItem>>(emptyList()); private set
    var liked by mutableStateOf<List<String>>(emptyList()); private set
    var downloading by mutableStateOf<Set<String>>(emptySet()); private set
    var online by mutableStateOf(false); private set
    private var refreshing = false
    private var app: Context? = null

    private fun folder(c: Context) = File(c.filesDir, "BomboLibrary").also { File(it, "audio").mkdirs() }
    private fun prefs(c: Context) = c.getSharedPreferences("bombocut", Context.MODE_PRIVATE)

    fun load(context: Context) {
        val c = context.applicationContext
        app = c
        liked = prefs(c).getString(LIKED, null)?.split('\n')?.filter { it.isNotEmpty() } ?: emptyList()
        var all = runCatching { LibraryLists.read(c.assets.open("$ASSETS/manifest.json").bufferedReader().readText()) }.getOrDefault(emptyList())
        val cached = File(folder(c), "manifest.json")
        if (cached.exists()) runCatching { all = LibraryLists.merge(all, LibraryLists.read(cached.readText())) }
        items = all
    }

    private fun get(url: String): HttpURLConnection = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = 20_000; readTimeout = 20_000; useCaches = false
        instanceFollowRedirects = true
    }

    /** The full list from our site. No internet: the starter set and the last list stay. */
    suspend fun refresh(context: Context) {
        if (refreshing) return
        refreshing = true
        try {
            val text = withContext(Dispatchers.IO) {
                val conn = get(BASE + "manifest.json")
                try { if (conn.responseCode >= 400) null else conn.inputStream.bufferedReader().readText() } finally { conn.disconnect() }
            }
            if (text == null) { online = false; return }
            LibraryLists.read(text)   // only a good list replaces the cached one
            withContext(Dispatchers.IO) { File(folder(context), "manifest.json").writeText(text) }
            online = true
            load(context)
        } catch (e: Exception) {
            online = false
        } finally { refreshing = false }
    }

    fun isLiked(item: LibraryItem) = item.id in liked

    fun toggleLike(item: LibraryItem) {
        liked = if (item.id in liked) liked - item.id else listOf(item.id) + liked
        app?.let { prefs(it).edit().putString(LIKED, liked.joinToString("\n")).apply() }
    }

    private fun inApp(c: Context, item: LibraryItem): Boolean =
        runCatching { c.assets.open("$ASSETS/${item.file}").close(); true }.getOrDefault(false)

    private fun downloaded(c: Context, item: LibraryItem) = File(File(folder(c), "audio"), item.id + ".m4a")

    /** On this phone already: in the app (starter set) or downloaded before. */
    fun isLocal(context: Context, item: LibraryItem): Boolean = inApp(context, item) || downloaded(context, item).exists()

    /** The file, downloaded once and kept (works offline afterwards). A starter file is copied out of the app once. */
    suspend fun file(context: Context, item: LibraryItem): File = withContext(Dispatchers.IO) {
        val dst = downloaded(context, item)
        if (dst.exists()) return@withContext dst
        val tmp = File(dst.path + ".part")
        if (inApp(context, item)) {
            context.assets.open("$ASSETS/${item.file}").use { i -> tmp.outputStream().use { i.copyTo(it) } }
            tmp.renameTo(dst); return@withContext dst
        }
        withContext(Dispatchers.Main) { downloading = downloading + item.id }
        try {
            val conn = get(URL(URL(BASE), item.file).toString())
            try {
                if (conn.responseCode >= 400) throw LibraryOffline()
                conn.inputStream.use { i -> tmp.outputStream().use { i.copyTo(it) } }
            } finally { conn.disconnect() }
            if (!tmp.renameTo(dst)) throw LibraryOffline()
            dst
        } catch (e: kotlinx.coroutines.CancellationException) {
            tmp.delete(); throw e
        } catch (e: Exception) {
            tmp.delete(); throw LibraryOffline()
        } finally {
            withContext(Dispatchers.Main) { downloading = downloading - item.id }
        }
    }
}

class LibraryOffline : Exception() {
    override val message: String get() =
        cz.krechler.bombocut.app.loc("This sound isn't downloaded yet. Connect to the internet and try again.")
}
