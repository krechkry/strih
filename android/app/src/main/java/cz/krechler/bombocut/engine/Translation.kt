// Ported from Bombocut/Engine/Translator.swift (iOS 1.4): TranslationPacks and BergamotEngine. Caption translation
// with Firefox's translation models (about 35 MB per direction, through English), run offline by Mozilla's
// bergamot-translator (WebAssembly, the same engine files as the iPhone, Bombocut/Resources/Bergamot) in a hidden
// web view. The packs are downloaded once from Mozilla's model service when you ask, like Firefox does; translating
// itself never goes online.
package cz.krechler.bombocut.engine

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.loc
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.GZIPInputStream
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.coroutineContext

object TranslationPacks {
    @Serializable data class PackFile(val name: String, val location: String, val size: Long, val type: String)
    @Serializable data class Pack(val direction: String, val version: String, val files: List<PackFile>) {
        val size: Long get() = files.sumOf { it.size }
    }
    @Serializable private data class Catalog(val packs: Map<String, Pack>, val cdn: String)

    var catalog by mutableStateOf<Map<String, Pack>?>(null); private set
    var catalogError by mutableStateOf<String?>(null); private set
    var installed by mutableStateOf<Set<String>>(emptySet()); private set
    var progress by mutableStateOf<Double?>(null); private set
    var downloadError by mutableStateOf<String?>(null); private set
    private var cdn: String? = null
    private var job: Job? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val json = Json { ignoreUnknownKeys = true }

    var folder: File? = null; private set
    private const val SERVER = "https://firefox.settings.services.mozilla.com/v1"

    fun init(c: Context) {
        folder = File(c.filesDir, "TranslationPacks").also { it.mkdirs() }
        refreshInstalled()
        // the last known list, so the panel knows the sizes right away (refreshed when it opens)
        try {
            val f = File(folder, "catalog.json")
            if (f.exists()) json.decodeFromString(Catalog.serializer(), f.readText()).let { catalog = it.packs; cdn = it.cdn }
        } catch (_: Exception) {}
    }

    private fun refreshInstalled() {
        installed = folder?.listFiles()?.filter { File(it, "meta.json").exists() }?.map { it.name }?.toSet() ?: emptySet()
    }

    /** Codes as the model service spells them. */
    fun code(c: String): String = when (c) { "zh" -> "zh-Hans"; "no" -> "nb"; else -> c }

    /** The directions a translation needs (through English), or null when there is no pack for one of them. */
    fun directions(from: String, to: String): List<String>? = directions(from, to, catalog)

    fun directions(from: String, to: String, catalog: Map<String, Pack>?): List<String>? {
        val a = code(from); val b = code(to)
        if (a == b) return null
        val dirs = if (a == "en") listOf("en$b") else if (b == "en") listOf("${a}en") else listOf("${a}en", "en$b")
        if (catalog == null || !dirs.all { it in catalog }) return null
        return dirs
    }

    fun isInstalled(dirs: List<String>) = dirs.all { it in installed }
    fun downloadSize(dirs: List<String>): Long = dirs.filter { it !in installed }.sumOf { catalog?.get(it)?.size ?: 0 }
    val installedSize: Long get() = installed.sumOf { catalog?.get(it)?.size ?: 0 }

    fun sizeLabel(bytes: Long): String =
        if (bytes >= 1_000_000) cz.krechler.bombocut.app.fmt("%.0f MB", bytes / 1e6) else cz.krechler.bombocut.app.fmt("%.0f kB", bytes / 1e3)

    // MARK: The list of packs

    suspend fun loadCatalog() {
        catalogError = null
        try {
            val (packs, base) = withContext(Dispatchers.IO) {
                val root = json.parseToJsonElement(URL("$SERVER/").readText()).jsonObject
                val list = json.parseToJsonElement(URL("$SERVER/buckets/main/collections/translations-models/records").readText()).jsonObject
                val base = root["capabilities"]?.jsonObject?.get("attachments")?.jsonObject?.get("base_url")?.jsonPrimitive?.content
                    ?: throw IllegalStateException("no attachments")
                parse(list["data"]?.jsonArray ?: JsonArray(emptyList())) to base
            }
            catalog = packs
            cdn = base
            folder?.let { File(it, "catalog.json").writeText(json.encodeToString(Catalog.serializer(), Catalog(packs, base))) }
        } catch (e: Exception) {
            if (catalog == null) catalogError = loc("Can't reach the download server. Check your connection.")
        }
    }

    /** The newest pack per direction that Firefox release uses (iOS loadCatalog). */
    fun parse(records: JsonArray): Map<String, Pack> {
        val byKey = LinkedHashMap<String, Pack>()
        for (e in records) {
            val r = e as? JsonObject ?: continue
            fun str(k: String) = (r[k] as? JsonPrimitive)?.takeIf { it.isString }?.content
            val from = str("fromLang") ?: continue; val to = str("toLang") ?: continue
            val type = str("fileType") ?: continue; val version = str("version") ?: continue
            val att = r["attachment"] as? JsonObject ?: continue
            val name = (att["filename"] as? JsonPrimitive)?.content ?: continue
            val location = (att["location"] as? JsonPrimitive)?.content ?: continue
            val filter = str("filter_expression") ?: ""
            if (!(filter.isEmpty() || filter.contains("'default'") || filter.contains("\"default\""))) continue
            val size = (att["size"] as? JsonPrimitive)?.longOrNull ?: 0
            val dir = from + to
            val key = "$dir@$version"
            val p = byKey[key] ?: Pack(dir, version, emptyList())
            byKey[key] = p.copy(files = p.files + PackFile(name.removeSuffix(".gz"), location, size, type))
        }
        val best = HashMap<String, Pack>()
        for (p in byKey.values) {
            if (p.files.none { it.type == "model" } || p.files.none { it.type == "lex" }) continue
            val b = best[p.direction]
            if (b != null && compare(version(b.version), version(p.version)) >= 0) continue
            best[p.direction] = p
        }
        return best
    }

    /** "2.1" > "2.0" > "1.0a1" */
    private fun version(v: String) = v.split(Regex("[^0-9]+")).filter { it.isNotEmpty() }.map { it.toInt() }
    private fun compare(a: List<Int>, b: List<Int>): Int {
        for (i in 0 until minOf(a.size, b.size)) if (a[i] != b[i]) return a[i].compareTo(b[i])
        return a.size.compareTo(b.size)
    }

    // MARK: Downloads

    fun download(dirs: List<String>) {
        if (job != null) return
        val catalog = catalog ?: return; val cdn = cdn ?: return; val root = folder ?: return
        val todo = dirs.filter { it !in installed }.mapNotNull { catalog[it] }
        val total = maxOf(1L, todo.sumOf { it.size })
        progress = 0.0
        downloadError = null
        job = scope.launch {
            try {
                var done = 0L
                for (p in todo) {
                    val dir = File(root, p.direction)
                    withContext(Dispatchers.IO) {
                        dir.deleteRecursively(); dir.mkdirs()
                        val vocabs = mutableListOf<String>()
                        for (f in p.files) {
                            val base = done
                            fetch(URL(cdn + f.location), File(dir, f.name)) { got ->
                                scope.launch { progress = (base + got).toDouble() / total }
                            }
                            if (f.type.endsWith("vocab") && f.name !in vocabs) vocabs.add(f.name)
                            done += f.size
                        }
                        // srcvocab before trgvocab, as the engine expects
                        val ordered = vocabs.sortedBy { n -> if (p.files.first { it.name == n }.type.startsWith("src")) 0 else 1 }
                        val meta = JsonObject(mapOf(
                            "model" to JsonPrimitive(p.files.first { it.type == "model" }.name),
                            "lex" to JsonPrimitive(p.files.first { it.type == "lex" }.name),
                            "vocabs" to buildJsonArray { ordered.forEach { add(JsonPrimitive(it)) } },
                            "version" to JsonPrimitive(p.version)))
                        File(dir, "meta.json").writeText(meta.toString())
                    }
                    refreshInstalled()
                }
            } catch (e: kotlinx.coroutines.CancellationException) {
            } catch (e: Exception) {
                android.util.Log.w("Bombocut", "translation download failed", e)
                downloadError = loc("The download didn't finish. Try again.")
            } finally {
                job = null; progress = null
                refreshInstalled()
            }
        }
    }

    /** One file, unpacked when it comes gzipped. */
    private suspend fun fetch(url: URL, to: File, got: (Long) -> Unit) {
        val c = url.openConnection() as HttpURLConnection
        c.connectTimeout = 20_000; c.readTimeout = 30_000
        try {
            if (c.responseCode != 200) throw java.io.IOException("HTTP ${c.responseCode}")
            val tmp = File(to.path + ".part")
            c.inputStream.use { i ->
                tmp.outputStream().use { o ->
                    val b = ByteArray(1 shl 16); var n = 0L
                    while (true) {
                        coroutineContext.ensureActive()
                        val k = i.read(b); if (k < 0) break
                        o.write(b, 0, k); n += k; got(n)
                    }
                }
            }
            val gz = tmp.inputStream().use { val h = ByteArray(2); it.read(h) == 2 && h[0] == 0x1f.toByte() && h[1] == 0x8b.toByte() }
            if (gz) { GZIPInputStream(tmp.inputStream()).use { i -> to.outputStream().use { i.copyTo(it) } }; tmp.delete() }
            else tmp.renameTo(to)
        } finally { c.disconnect() }
    }

    fun cancel() { job?.cancel() }

    /** One downloaded direction ("csen") off the phone. */
    fun delete(direction: String) {
        folder?.let { File(it, direction).deleteRecursively() }
        BergamotEngine.unload()
        refreshInstalled()
    }

    fun deleteAll() { job?.cancel(); for (d in installed) delete(d) }

    /** "Czech → English" for "csen". */
    fun title(direction: String, appLanguage: String): String {
        val (a, b) = when {
            direction.startsWith("en") -> "en" to direction.drop(2)
            direction.endsWith("en") -> direction.dropLast(2) to "en"
            else -> return direction
        }
        fun name(c: String) = cz.krechler.bombocut.model.TranslateLanguage.localName(if (c == "zh-Hans") "zh" else if (c == "nb") "no" else c, appLanguage)
        return "${name(a)} → ${name(b)}"
    }
}

/**
 * Mozilla's bergamot-translator (WebAssembly) in a hidden web view: the engine (from the app's assets) and the packs
 * are served to it by the app on a reserved local address, nothing goes online while translating.
 */
@SuppressLint("SetJavaScriptEnabled")
object BergamotEngine {
    private const val BASE = "https://appassets.androidplatform.net/"
    private var web: WebView? = null
    private var ready = false
    private var calls = 0
    private val waiting = HashMap<Int, kotlinx.coroutines.CancellableContinuation<String>>()

    private suspend fun engine(context: Context): WebView {
        web?.takeIf { ready }?.let { return it }
        val w = WebView(context.applicationContext)
        w.settings.javaScriptEnabled = true
        w.settings.blockNetworkLoads = false
        w.addJavascriptInterface(Bridge(), "BmtBridge")
        web = w
        suspendCancellableCoroutine<Unit> { c ->
            w.webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                    serve(context, request.url.toString())
                override fun onPageFinished(view: WebView, url: String) { if (c.isActive) c.resume(Unit) }
            }
            w.loadUrl(BASE + "engine/bergamot-engine.html")
        }
        call(w, "bmt.ready.then(() => 'ok')")
        ready = true
        return w
    }

    /** The engine and pack files for the web view (anything else is refused: no network). */
    private fun serve(context: Context, url: String): WebResourceResponse? {
        if (!url.startsWith(BASE)) return WebResourceResponse("text/plain", null, 404, "Not here", null, null)
        val parts = url.removePrefix(BASE).substringBefore('?').split("/")
        val type = when (parts.last().substringAfterLast('.', "")) {
            "html" -> "text/html"; "js" -> "text/javascript"; "wasm" -> "application/wasm"; "json" -> "application/json"
            else -> "application/octet-stream"
        }
        val stream = try {
            when {
                parts.size == 2 && parts[0] == "engine" -> {
                    if (parts[1].endsWith(".html")) {
                        // the iPhone page asks for bmt://app/...; here the same files come from this address
                        val html = context.assets.open("bergamot/${parts[1]}").bufferedReader().readText().replace("bmt://app/", BASE)
                        html.byteInputStream()
                    } else context.assets.open("bergamot/${parts[1]}")
                }
                parts.size == 3 && parts[0] == "packs" && ".." !in parts[1] && ".." !in parts[2] ->
                    File(File(TranslationPacks.folder, parts[1]), parts[2]).inputStream()
                else -> null
            }
        } catch (e: Exception) { null } ?: return WebResourceResponse("text/plain", null, 404, "Missing", null, null)
        return WebResourceResponse(type, if (type.startsWith("text") || type.endsWith("json")) "utf-8" else null, 200, "OK",
                                   mapOf("Access-Control-Allow-Origin" to "*"), stream)
    }

    private class Bridge {
        @JavascriptInterface fun done(id: Int, result: String) { synchronized(waiting) { waiting.remove(id) }?.resume(result) }
        @JavascriptInterface fun fail(id: Int, message: String) { synchronized(waiting) { waiting.remove(id) }?.resumeWithException(IllegalStateException(message)) }
    }

    /** Runs a JS expression that gives a promise of a string, and waits for it. */
    private suspend fun call(w: WebView, expr: String): String = suspendCancellableCoroutine { c ->
        val id = ++calls
        synchronized(waiting) { waiting[id] = c }
        c.invokeOnCancellation { synchronized(waiting) { waiting.remove(id) } }
        w.evaluateJavascript("Promise.resolve().then(() => $expr).then(r => BmtBridge.done($id, String(r)), e => BmtBridge.fail($id, String(e)))", null)
    }

    /** Translates the texts through the given directions (one, or two through English). */
    suspend fun translate(context: Context, texts: List<String>, directions: List<String>): List<String> = withContext(Dispatchers.Main) {
        if (texts.isEmpty()) return@withContext emptyList()
        val w = engine(context)
        val args = Json.encodeToString(JsonArray.serializer(), JsonArray(listOf(
            JsonArray(directions.map { JsonPrimitive(it) }), JsonArray(texts.map { JsonPrimitive(it) }))))
        val r = call(w, "bmt.translate(...$args).then(JSON.stringify)")
        val out = Json.parseToJsonElement(r).jsonArray.map { it.jsonPrimitive.content }
        if (out.size != texts.size) throw IllegalStateException("translation count")
        out
    }

    /** Lets go of the engine and the loaded packs (their memory). */
    fun unload() {
        web?.destroy(); web = null; ready = false
    }
}
