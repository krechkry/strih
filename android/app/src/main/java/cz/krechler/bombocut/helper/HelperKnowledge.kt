// Ported from Bombocut/Helper/HelperKnowledge.swift. Knowledge.json itself is the iPhone app's own file, packaged into
// the assets by Gradle (copyKnowledge in build.gradle.kts), so there is one source for both apps.
package cz.krechler.bombocut.helper

import cz.krechler.bombocut.app.AppLanguage
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.text.Normalizer
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/** One thing the Helper knows: a tool, a tip or a switch. Made by `tools/helper-kb.py` from the app's own code
 *  and texts (plus a hand-written line per tool, checked in CI), so the Helper can't say anything that isn't true.
 *  English and Czech. */
@Serializable
data class HelperEntry(
    val id: String,
    /** "tool", "tip" or "switch". */
    val kind: String,
    val title: Words? = null,
    val text: Words,
    /** Where it is, in words ("Select a clip, then find it in the tools at the bottom."). */
    val where: Words? = null,
    /** What the Helper outlines for "Show me" (a tool, or the Export button). */
    val anchor: String? = null,
    /** Which bottom bar the tool is in: "none", "clip", "layer"... ("editor": just the editor open). */
    val context: String? = null,
    /** The tool that shows the user got to that bar. */
    val until: String? = null,
    val pro: Boolean = false,
    /** Another name people know it by (a group was a Stack until 1.6): searched like the title, never shown. */
    val also: String? = null,
) {
    @Serializable
    data class Words(val en: String, val cs: String) {
        val current: String get() = if (AppLanguage.current == "cs") cs else en
    }

    val icon: String
        get() = when (kind) {
            "tool" -> "wrench.and.screwdriver"
            "switch" -> "switch.2"
            else -> "lightbulb"
        }

    /** A guide to it: open a project, select the right thing, then the tool (or the panel the switch is in). */
    val guide: HelperGuide?
        get() {
            val anchor = anchor ?: return null
            val steps = mutableListOf(HelperStep.openProject)
            context?.let { c -> HelperStep.select(c, until)?.let(steps::add) }
            val label = HelperAnchor.label(anchor) ?: "Export"
            steps += if (kind == "switch") HelperStep(anchor, "Tap %@. The switch is in there.", icon = "switch.2", arg = label)
                     else HelperStep(anchor, "Here it is: %@.", icon = "hand.point.up.left", arg = label)
            return HelperGuide("kb.$id", title?.en ?: label, icon, steps = steps)
        }

    /** About something only Apple devices have (iCloud, a keyboard on an iPad): not said on Android. */
    val appleOnly: Boolean get() = listOfNotNull(title?.en, text.en, where?.en).any { t -> listOf("iCloud", "iPad", "Apple ID").any { it in t } }
}

object HelperKnowledge {
    @Serializable private data class File(val entries: List<HelperEntry>)
    private val json = Json { ignoreUnknownKeys = true }

    /** Reads the file's text: MainActivity gives it the asset, tests the file in the repo. */
    @Volatile var source: () -> String? = { null }

    fun parse(text: String): List<HelperEntry> = json.decodeFromString<File>(text).entries

    /** Everything Bombo knows on Android. */
    val entries: List<HelperEntry> by lazy {
        runCatching { source()?.let(::parse) }.getOrNull().orEmpty().filterNot { it.appleOnly }.let(::beforeAudioFX).let(::beforeColorLayer).map(::beforeLenses).map(::beforeMoreShapes).map(::beforeGifColors).map(::beforeWordLimit).map(::beforeTextMotion).map(::beforeSilenceModes).map(::beforeWheels)
            .filterNot(::ownKeyframes).filterNot(::addsCaption).filterNot(::findsFonts)
    }

    /** Replace on a GIF and the color layer (iPhone 1.6) aren't on Android yet: Bombo doesn't offer them. Goes away with
     *  the port (docs/android.md, barevná vrstva a Nahradit u GIFu). */
    internal fun beforeColorLayer(all: List<HelperEntry>): List<HelperEntry> = all.mapNotNull { e ->
        when (e.id) {
            "tool.Replace" -> null
            // (nor are the blurred video and Ambient, docs/android.md, rozmazané video a záře v Pozadí)
            "tool.Background" -> e.copy(text = HelperEntry.Words("The color behind and around your clips.", "Barva za klipy a kolem nich."), also = null)
            "tool.Color" -> e.copy(text = HelperEntry.Words("The GIF's color: lime, or any color you pick.", "Barva GIFu: limetková nebo jakákoli, kterou vybereš."))
            else -> e
        }
    }

    /** Fisheye and Lens distortion (iPhone 1.6) aren't on Android yet: the words about them are left out of Effects. Goes away
     *  with the port (docs/android.md, Rybí oko a Zkreslení objektivu). */
    internal fun beforeLenses(e: HelperEntry): HelperEntry {
        if (e.id != "tool.Effects") return e
        fun cut(text: String, from: String, to: String): String {
            val a = text.indexOf(from)
            val b = text.indexOf(to, maxOf(a, 0))
            return if (a < 0 || b < 0) text else text.removeRange(a, b + to.length)
        }
        return e.copy(text = HelperEntry.Words(cut(e.text.en, "Fisheye is ", "whatever the order. "),
                                               cut(e.text.cs, "Rybí oko je ", "ať je pořadí jakékoli. ")))
    }

    /** More shapes in a drawn mask, the picked point and Shrink / grow (iPhone 1.6) aren't on Android yet: Crop doesn't mention them. Goes
     *  away with the port (docs/android.md, kreslená maska z víc tvarů). */
    internal fun beforeMoreShapes(e: HelperEntry): HelperEntry {
        if (e.id != "tool.Crop") return e
        fun cut(text: String, from: String, last: String): String {
            val a = text.indexOf(from)
            val b = text.indexOf(last, maxOf(a, 0))
            return if (a < 0 || b < 0) text else text.removeRange(a, b + last.length)
        }
        return e.copy(text = HelperEntry.Words(cut(e.text.en, " In Curve > Draw", "start past the line."),
                                               cut(e.text.cs, " V Křivka > Kreslit", "začít až za čárou.")))
    }

    /** Words at once (iPhone 1.6) isn't on Android yet: Style of the captions doesn't mention it. Goes away with the port
     *  (docs/android.md, nejvyšší počet slov). */
    internal fun beforeWordLimit(e: HelperEntry): HelperEntry {
        if (e.id != "tool.Style") return e
        return e.copy(text = HelperEntry.Words(e.text.en.substringBefore(" Words at once in Layout"),
                                               e.text.cs.substringBefore(" Slov najednou v Layoutu")))
    }

    /** Texts with the captions' panel and animations (iPhone 1.6) aren't on Android yet: Edit doesn't mention them. Goes away
     *  with the port (docs/android.md, Text jako Titulky). */
    internal fun beforeTextMotion(e: HelperEntry): HelperEntry {
        if (e.id != "tool.Edit") return e
        return e.copy(text = HelperEntry.Words(e.text.en.substringBefore(" Style has the same sections as captions"),
                                               e.text.cs.substringBefore(" Styl má stejné sekce jako titulky")))
    }

    /** A default color for every drawn GIF (iPhone 1.6) isn't on Android yet: GIFs doesn't mention it. Goes away with the
     *  port (docs/android.md, barvy GIFů). */
    internal fun beforeGifColors(e: HelperEntry): HelperEntry {
        if (e.id != "tool.GIFs") return e
        return e.copy(text = HelperEntry.Words(e.text.en.substringBefore(" The first tap on a drawn GIF"),
                                               e.text.cs.substringBefore(" První ťuknutí na kreslený GIF")))
    }

    /** Auto and Manual in Remove silence (iPhone 1.6) aren't on Android yet: it doesn't mention them. Goes away with the port
     *  (docs/android.md, Odstranit ticho). */
    internal fun beforeSilenceModes(e: HelperEntry): HelperEntry {
        if (e.id != "tool.Remove silence") return e
        return e.copy(text = HelperEntry.Words(e.text.en.replace(" Auto needs no settings, Manual shows the settings to fine-tune it.", ""),
                                               e.text.cs.replace(" Auto nic nenastavuješ, Ručně ukáže nastavení na doladění.", "")))
    }

    /** Color wheels (iPhone 1.6) aren't on Android yet: Adjust doesn't mention them. Goes away with the port
     *  (docs/android.md, barevná kolečka). */
    internal fun beforeWheels(e: HelperEntry): HelperEntry {
        if (e.id != "tool.Adjust") return e
        fun cut(text: String, from: String, last: String): String {
            val a = text.indexOf(from)
            val b = text.indexOf(last, maxOf(a, 0))
            return if (a < 0 || b < 0) text else text.removeRange(a, b + last.length)
        }
        return e.copy(text = HelperEntry.Words(cut(e.text.en, " Advanced has curves", "to reset it."),
                                               cut(e.text.cs, " V záložce Pokročilý", "kolečko vrátí.")), also = null)
    }

    /** Keyframes of their own for Transform, Adjust and Crop (iPhone 1.6): here one keyframe still holds all of it. Goes away
     *  with the port (docs/android.md, keyframy podle funkcí). */
    internal fun ownKeyframes(e: HelperEntry) = "have their own keyframes" in e.text.en

    /** Add, an empty caption line at the playhead (iPhone 1.6), isn't on Android yet: Bombo doesn't offer it. Goes away with
     *  the port (docs/android.md, Přidat u titulků). */
    internal fun addsCaption(e: HelperEntry) = e.id == "tool.Add"

    /** The search in Fonts and pulling the window up (iPhone 1.6) aren't on Android yet: Bombo doesn't offer them. Goes away
     *  with the port (docs/android.md, hledání písem). */
    internal fun findsFonts(e: HelperEntry) = "looking for a font" in e.text.en.lowercase()

    /** Audio FX (iPhone 1.6) isn't on Android yet, its button here is still Autotune: Bombo knows that one and none of
     *  the other effects. Goes away with the port (docs/android.md, Audio FX). */
    internal fun beforeAudioFX(all: List<HelperEntry>): List<HelperEntry> {
        val panel = all.firstOrNull { it.id == "tool.Audio FX" } ?: return all
        return all.mapNotNull { e ->
            when {
                e.id == "effect.autotune" -> e.copy(id = "tool.Autotune", kind = "tool", where = panel.where, anchor = "tool.Autotune")
                e.anchor == panel.anchor -> null
                else -> e
            }
        }
    }

    private val order = mapOf("tool" to 0, "switch" to 1, "tip" to 2)

    /** What the help knows about these words, best first. Nothing when it doesn't know (no guessing).
     *  `loose`: one matching word is enough. */
    fun search(query: String, limit: Int = 8, loose: Boolean = false): List<HelperEntry> {
        val q = HelperSearch.words(query)
        if (q.isEmpty()) return emptyList()
        return entries.mapNotNull { e ->
            val title = listOfNotNull(e.title?.en, e.title?.cs, e.also).joinToString(" ")
            val body = listOf(e.text.en, e.text.cs, e.where?.current ?: "").joinToString(" ")
            HelperSearch.score(q, title = title, body = body, loose = loose)?.let { e to it }
        }.sortedWith(compareByDescending<Pair<HelperEntry, Double>> { it.second }.thenBy { order[it.first.kind] ?: 9 })
            .take(limit).map { it.first }
    }
}

/** Plain word search, the same for guides and the knowledge: no accents, no case, small words left out, and
 *  Czech endings forgiven ("zpomalit" finds "zpomalení"). */
object HelperSearch {
    private val skip = setOf(
        // English
        "a", "an", "the", "how", "do", "does", "i", "to", "can", "you", "my", "in", "on", "of", "for", "with", "is",
        "it", "what", "where", "me", "please", "want", "make", "get", "and", "or", "this", "that", "there",
        // almost every question is about the video
        "video", "videos", "videa", "videu", "videem",
        // Czech (without accents)
        "jak", "se", "si", "to", "je", "na", "v", "ve", "do", "a", "i", "chci", "chtel", "chtela", "muzu", "mohu",
        "kde", "co", "mi", "me", "prosim", "bych", "by", "s", "z", "ze", "u", "o", "k", "jde", "udelat", "nejak",
        "tam", "tady", "nebo", "aby", "jsem", "mam", "ma", "nejde",
    )

    private val marks = Regex("\\p{Mn}+")

    /** Without accents and case. */
    fun fold(s: String): String = Normalizer.normalize(s, Normalizer.Form.NFD).replace(marks, "").lowercase(Locale.ROOT)

    fun tokens(s: String): List<String> {
        val out = ArrayList<String>()
        val b = StringBuilder()
        for (c in fold(s)) if (c.isLetterOrDigit()) b.append(c) else if (b.isNotEmpty()) { out += b.toString(); b.clear() }
        if (b.isNotEmpty()) out += b.toString()
        return out
    }

    /** The words that count in a query. */
    fun words(s: String): List<String> = tokens(s).filter { it.length > 1 && it !in skip }

    /** How well a word matches: 3 the same, 2 one starts the other, 1 the same stem (Czech endings), 0 no. */
    fun match(w: String, h: String): Double {
        if (w == h) return 3.0
        val shorter = min(w.length, h.length)
        if (shorter >= 3 && (h.startsWith(w) || (shorter >= 4 && w.startsWith(h)))) return 2.0
        if (shorter >= 4) {
            val common = w.zip(h).takeWhile { it.first == it.second }.size
            if (common >= max(4, shorter - 2)) return 1.0
        }
        return 0.0
    }

    /** null when not even half of the words are there (`loose`: not even one); title words count double. */
    fun score(query: List<String>, title: String, body: String, loose: Boolean = false): Double? {
        val t = tokens(title).toSet(); val b = tokens(body).toSet()
        var total = 0.0; var found = 0
        for (w in query) {
            val inTitle = t.maxOfOrNull { match(w, it) } ?: 0.0
            val inBody = b.maxOfOrNull { match(w, it) } ?: 0.0
            val best = max(inTitle * 2, inBody)
            if (best > 0) { found += 1; total += best }
        }
        val needed = if (loose) 1 else max(1, (query.size + 1) / 2)
        return if (found >= needed) total + found * 2 else null
    }
}
