// Ported from Bombocut/Model/SoundLibrary.swift (iOS 1.5 04): the Bombo Library, free music and sound effects (CC0 or
// public domain only, so they can stay in the export). The starter set is inside the app (BomboLibrary/, copied into
// assets/BomboLibrary at build time), the full list (manifest version 2: categories, subtypes, the curator's order,
// titles) comes from our GitHub Pages and is kept for offline, a downloaded file is kept too. Only plain file requests
// to our own site: no account, no cookies, nothing about the user is sent.
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.SettingsStore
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
    /** Manifest version 2: the subtype inside the category (e.g. "fast" in Whooshes), the curator's order (best
     *  first), titles in other languages, extra search words. */
    val subtype: String? = null,
    val order: Int? = null,
    val titles: Map<String, String>? = null,
    val tags: List<String>? = null,
) {
    /** The title in the app's language when the library has one. */
    val displayTitle: String get() = titles?.get(AppLanguage.current) ?: title
    val mayGetFlagged: Boolean get() = flagged == true
    val isMusic: Boolean get() = kind == "music"

    /** Has the record every file needs: a license we allow, where it came from, who made it. */
    val isValid: Boolean get() =
        license in allowedLicenses && id.isNotEmpty() && title.isNotEmpty() && author.isNotEmpty() &&
            source.startsWith("http") && file.isNotEmpty() && !file.contains("..") && duration > 0 &&
            (kind == "music" || kind == "sfx")

    val licenseName: String get() = if (license == "CC0-1.0") "CC0" else loc("Public domain")

    companion object {
        /** The only licenses that get in: nothing in the library ever asks for a credit or limits the export. */
        val allowedLicenses = setOf("CC0-1.0", "Public domain")
    }
}

/** A category of the curated library, in the order the curator chose (iOS SoundCategory). Names come with the library
 *  (English and Czech), so a category can be renamed without an app update. */
@Serializable
data class SoundCategory(val id: String, val kind: String, val name: Map<String, String>, val icon: String? = null,
                         val subtypes: List<Subtype>? = null) {
    /** `icon`: an SF Symbol name (SymbolIcons has its Material picture). */
    @Serializable
    data class Subtype(val id: String, val name: Map<String, String>, val icon: String? = null) {
        val displayName: String get() = name[AppLanguage.current] ?: name["en"] ?: id
    }
    val displayName: String get() = name[AppLanguage.current] ?: name["en"] ?: id
}

/** The library's manifest file (iOS LibraryManifest). */
data class LibraryManifest(val items: List<LibraryItem>, val categories: List<SoundCategory>) {
    companion object {
        private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

        /** Keeps only the items with a valid license record. Items and categories it can't read are skipped one by one,
         *  never the whole list. Throws when it isn't a manifest at all. */
        fun read(text: String): LibraryManifest {
            val root = json.parseToJsonElement(text).jsonObject
            require(root.containsKey("version"))
            val items = root["items"] as? JsonArray ?: throw IllegalArgumentException("no items")
            val seen = HashSet<String>(); val seenCat = HashSet<String>()
            return LibraryManifest(
                items.mapNotNull { e -> (e as? JsonObject)?.let { runCatching { json.decodeFromJsonElement<LibraryItem>(it) }.getOrNull() } }
                    .filter { it.isValid && seen.add(it.id) },
                (root["categories"] as? JsonArray ?: JsonArray(emptyList()))
                    .mapNotNull { e -> (e as? JsonObject)?.let { runCatching { json.decodeFromJsonElement<SoundCategory>(it) }.getOrNull() } }
                    .filter { (it.kind == "music" || it.kind == "sfx") && seenCat.add(it.id) },
            )
        }
    }
}

/**
 * The library's lists and hearts, without the network (iOS SoundLibrary, tested on the JVM). `folder`: downloaded files
 * and the last full list. `starter`: the manifest of the set inside the app.
 */
class LibraryBook(private val folder: File, private val starter: String?, private val settings: SettingsStore) {
    var items by mutableStateOf<List<LibraryItem>>(emptyList()); private set
    var categoryList by mutableStateOf<List<SoundCategory>>(emptyList()); private set
    var liked by mutableStateOf<List<String>>(emptyList()); private set
    /** True once we have the full list (now or from an earlier visit): only then can a liked sound that is not in the
     *  list be called gone. */
    var haveFullList by mutableStateOf(false); private set

    private val cached = File(folder, "manifest-v2.json")

    init {
        File(folder, "audio").mkdirs()
        // the list of the first library (before 1.5): not read any more, its sounds are gone or have new ids
        File(folder, "manifest.json").delete()
        liked = settings.string(LIKED)?.split('\n')?.filter { it.isNotEmpty() } ?: emptyList()
        loadLocal()
    }

    /** The starter set plus the last full list we got (offline). The full list's order and categories win. */
    fun loadLocal() {
        val own = starter?.let { runCatching { LibraryManifest.read(it) }.getOrNull() }
        val full = if (cached.exists()) runCatching { LibraryManifest.read(cached.readText()) }.getOrNull() else null
        items = merge(full?.items ?: emptyList(), own?.items ?: emptyList())
        categoryList = full?.categories?.takeIf { it.isNotEmpty() } ?: own?.categories ?: emptyList()
        haveFullList = full != null
    }

    /** A new full list: only a good one replaces the cached one (throws otherwise). */
    fun keep(text: String) {
        LibraryManifest.read(text)
        val tmp = File(cached.path + ".part")
        tmp.writeText(text)
        if (!tmp.renameTo(cached)) { cached.writeText(text); tmp.delete() }
    }

    // MARK: Hearts

    fun isLiked(item: LibraryItem) = item.id in liked

    fun toggleLike(item: LibraryItem) {
        val on = item.id in liked
        liked = if (on) liked - item.id else listOf(item.id) + liked
        saveLiked(if (on) likedTitles - item.id else likedTitles + (item.id to item.displayTitle))
    }

    /** Titles of liked sounds, so a sound that left the library can still be named in Liked. */
    private val likedTitles: Map<String, String>
        get() = settings.string(LIKED_TITLES)?.let { runCatching { Json.decodeFromString<Map<String, String>>(it) }.getOrNull() } ?: emptyMap()

    private fun saveLiked(titles: Map<String, String>) {
        settings.set(LIKED, liked.joinToString("\n"))
        settings.set(LIKED_TITLES, Json.encodeToString(kotlinx.serialization.serializer<Map<String, String>>(), titles))
    }

    /** Liked sounds that are no longer in the library: shown in Liked as gone, never played or added. Empty until we
     *  have the full list. (id, title) */
    val goneLiked: List<Pair<String, String?>>
        get() {
            if (!haveFullList) return emptyList()
            val ids = items.map { it.id }.toHashSet()
            val titles = likedTitles
            return liked.filter { it !in ids }.map { it to titles[it] }
        }

    /** Takes the heart off a sound that left the library. */
    fun forget(id: String) { liked = liked - id; saveLiked(likedTitles - id) }

    // MARK: Lists for the screen

    enum class Tab(val title: String) { music("Music"), sfx("Sound effects"), liked("Liked") }

    /** What a tab shows; `likedOnly`: only the hearted ones of that tab, in the order they were liked. Category and
     *  search (any case, any accents) narrow it. */
    fun list(tab: Tab, category: String?, search: String, likedOnly: Boolean = false): List<LibraryItem> {
        var l = when (tab) {
            Tab.music -> sorted(items.filter { it.isMusic })
            Tab.sfx -> sorted(items.filter { !it.isMusic })
            Tab.liked -> liked.mapNotNull { id -> items.firstOrNull { it.id == id } }
        }
        if (likedOnly && tab != Tab.liked) { val by = l.associateBy { it.id }; l = liked.mapNotNull { by[it] } }
        if (category != null) l = l.filter { it.category == category }
        val q = plain(search.trim())
        if (q.isNotEmpty()) l = l.filter { i ->
            (listOf(i.title, i.displayTitle, i.category, categoryName(i.category), subtypeName(i) ?: "", i.pack ?: "", i.author) + (i.tags ?: emptyList()))
                .any { plain(it).contains(q) }
        }
        return l
    }

    /** The curator's order: categories as the library lists them, inside a category best first. Items without an order
     *  (an older list) keep the list's order, after the ordered ones. */
    private fun sorted(l: List<LibraryItem>): List<LibraryItem> {
        val at = categoryList.withIndex().associate { it.value.id to it.index }
        return l.sortedWith(compareBy({ at[it.category] ?: Int.MAX_VALUE }, { it.order ?: Int.MAX_VALUE }))
    }

    /** Categories of a tab: the library's order, then any category it doesn't describe, by name. */
    fun categories(tab: Tab): List<String> {
        val present = list(tab, null, "").map { it.category }.toSet()
        val known = categoryList.map { it.id }.filter { it in present }
        return known + (present - known.toSet()).sorted()
    }

    fun category(id: String): SoundCategory? = categoryList.firstOrNull { it.id == id }

    /** The category's name in the app's language (an unknown one goes through the app's strings). */
    fun categoryName(id: String): String = category(id)?.displayName ?: loc(id)

    fun subtypeName(item: LibraryItem): String? =
        item.subtype?.let { s -> category(item.category)?.subtypes?.firstOrNull { it.id == s }?.displayName }

    /** The icon of a sound: its subtype's, else its category's, else a note or a wave. `has`: the app has a picture for
     *  this symbol. */
    fun icon(item: LibraryItem, has: (String) -> Boolean): String {
        val c = category(item.category)
        return listOfNotNull(c?.subtypes?.firstOrNull { it.id == item.subtype }?.icon, c?.icon).firstOrNull(has)
            ?: if (item.isMusic) "music.note" else "waveform"
    }

    fun icon(category: String, has: (String) -> Boolean): String {
        val c = category(category)
        return c?.icon?.takeIf(has) ?: if (c?.kind == "music") "music.note" else "waveform"
    }

    fun icon(category: String, subtype: String, has: (String) -> Boolean): String? =
        category(category)?.subtypes?.firstOrNull { it.id == subtype }?.icon?.takeIf(has)

    /** The list cut into sections for the screen: by subtype inside one category, by category otherwise. */
    data class Section(val key: String, val title: String?, val items: List<LibraryItem>)

    fun sections(l: List<LibraryItem>, category: String?): List<Section> {
        val out = ArrayList<Section>()
        for (i in l) {
            val key = if (category != null) i.subtype ?: "" else i.category
            val last = out.lastOrNull()
            if (last != null && last.key == key) out[out.size - 1] = last.copy(items = last.items + i)
            else out.add(Section(key, if (category != null) subtypeName(i) else categoryName(i.category), listOf(i)))
        }
        return out
    }

    companion object {
        const val LIKED = "libraryLiked"
        const val LIKED_TITLES = "libraryLikedTitles"

        /** The first list wins, the second adds what the first doesn't have (same id = same file). */
        fun merge(a: List<LibraryItem>, b: List<LibraryItem>): List<LibraryItem> {
            val ids = a.map { it.id }.toHashSet()
            return a + b.filter { ids.add(it.id) }
        }

        private fun plain(s: String): String =
            Normalizer.normalize(s, Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase()

        /** "2.5 s" under 10 s, else "1:05" (iOS SoundLibrarySheet.length). */
        fun length(s: Double): String =
            if (s < 10) String.format(java.util.Locale.US, "%.1f s", s)
            else String.format(java.util.Locale.US, "%d:%02d", s.toInt() / 60, s.toInt() % 60)
    }
}

/** The library on this phone (iOS SoundLibrary.shared): the list from our site and the files. */
object SoundLibrary {
    /** Where the full library is published (repo krechkry/bombo-library, built by its GitHub Action). Version 2 is the
     *  curated library in its own folder; the old list at the site's root stays for older app builds. */
    const val BASE = "https://krechkry.github.io/bombo-library/v2/"
    private const val ASSETS = "BomboLibrary"

    private var kept: LibraryBook? = null
    var downloading by mutableStateOf<Set<String>>(emptySet()); private set
    var online by mutableStateOf(false); private set
    private var refreshing = false

    private fun folder(c: Context) = File(c.filesDir, "BomboLibrary")

    fun book(context: Context): LibraryBook = kept ?: LibraryBook(folder(context),
        runCatching { context.assets.open("$ASSETS/manifest.json").bufferedReader().use { it.readText() } }.getOrNull(),
        Defaults.store).also { kept = it }

    /** (No Accept-Encoding of our own: the system asks for gzip itself, and without it our site answers with nothing.) */
    private fun get(url: String): HttpURLConnection = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = 20_000; readTimeout = 20_000; useCaches = false
        instanceFollowRedirects = true
    }

    /** The full list from our site. No internet: the starter set and the last list stay. */
    suspend fun refresh(context: Context) {
        if (refreshing) return
        refreshing = true
        try {
            val book = book(context)
            withContext(Dispatchers.IO) {
                val conn = get(BASE + "manifest.json")
                val text = try { if (conn.responseCode >= 400) throw LibraryOffline() else conn.inputStream.bufferedReader().readText() }
                           finally { conn.disconnect() }
                book.keep(text)
            }
            online = true
            book.loadLocal()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            online = false
        } finally { refreshing = false }
    }

    private fun inApp(c: Context, item: LibraryItem): Boolean =
        runCatching { c.assets.open("$ASSETS/${item.file}").close(); true }.getOrDefault(false)

    private fun downloaded(c: Context, item: LibraryItem) = File(File(folder(c), "audio"), item.id + ".m4a")

    /** On this phone already: in the app (starter set) or downloaded before. */
    fun isLocal(context: Context, item: LibraryItem): Boolean = downloaded(context, item).exists() || inApp(context, item)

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
            // an empty answer is no sound
            if (tmp.length() == 0L || !tmp.renameTo(dst)) throw LibraryOffline()
            dst
        } catch (e: kotlinx.coroutines.CancellationException) {
            tmp.delete(); throw e
        } catch (e: Exception) {
            tmp.delete(); throw LibraryOffline()
        } finally {
            withContext(kotlinx.coroutines.NonCancellable + Dispatchers.Main) { downloading = downloading - item.id }
        }
    }
}

class LibraryOffline : Exception() {
    override val message: String get() = loc("This sound isn't downloaded yet. Connect to the internet and try again.")
}
