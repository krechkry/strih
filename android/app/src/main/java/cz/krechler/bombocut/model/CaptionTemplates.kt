// Ported from Bombocut/Model/Captions.swift TemplateStore (iOS 1.4): your caption presets. The starting eight are
// copied in once, so they can be updated and deleted like your own (same ids, so captions made with them stay
// linked). Kept in the settings as JSON (iOS: caption-templates.json in Documents).
package cz.krechler.bombocut.model

import kotlinx.serialization.builtins.ListSerializer

object TemplateStore {
    const val key = "captionTemplates"
    private const val seededKey = "presetsSeeded14"
    /** Which version of the starting looks the copies have (iOS presetsLooks14b / 14c, 3. 12. 2026). */
    private const val looksKey = "presetsLooks"
    /** Bumped when a starting preset gets a new look: copies that still carry its name take it once
     *  (2: Brainrot, Box highlight, Mixed font, Cinematic 2 and Popping of 3. 12. 2026). */
    const val looksVersion = 2.0

    fun load(store: SettingsStore = Defaults.store): List<CaptionTemplate> {
        var list = store.string(key)?.let { raw ->
            runCatching { BomboJson.decodeFromString(ListSerializer(CaptionTemplate.serializer()), raw) }.getOrNull()
        } ?: emptyList()
        if (store.bool(seededKey) != true) {
            list = seed(list)
            save(list, store)
            store.set(seededKey, true)
            store.set(looksKey, looksVersion)
        } else if ((store.double(looksKey) ?: 0.0) < looksVersion) {
            list = refreshLooks(list)
            save(list, store)
            store.set(looksKey, looksVersion)
        }
        // presets that came after the first 1.4 set, added once to a list seeded before them (a deleted one stays gone)
        for ((k, names) in laterPresets) if (store.bool(k) != true) {
            list = addMissing(list, CaptionTemplate.builtIns.filter { it.name in names }.map { it.id })
            save(list, store)
            store.set(k, true)
        }
        return list
    }

    /** iOS laterPresets and presetsSubs02to04: Yellow Box (SUBS-01), Stacked emphasis, Box karaoke, VHS retro. */
    val laterPresets: List<Pair<String, List<String>>> = listOf(
        "presetsYellowBox" to listOf("Yellow Box"),
        "presetsSubs02to04" to listOf("Stacked emphasis", "Box karaoke", "VHS retro"),
    )

    /** Presets that came later, put in after the last starting preset you still have (at the end without one). */
    fun addMissing(list: List<CaptionTemplate>, ids: List<java.util.UUID>): List<CaptionTemplate> {
        val adds = ids.filter { id -> list.none { it.id == id } }.mapNotNull { id -> CaptionTemplate.builtIns.firstOrNull { it.id == id }?.copy(builtIn = false) }
        if (adds.isEmpty()) return list
        val starting = CaptionTemplate.builtIns.map { it.id }.toSet()
        val at = list.indexOfLast { it.id in starting } + 1
        val pos = if (at <= 0) list.size else at
        return list.subList(0, pos) + adds + list.subList(pos, list.size)
    }

    fun save(list: List<CaptionTemplate>, store: SettingsStore = Defaults.store) =
        store.set(key, BomboJson.encodeToString(ListSerializer(CaptionTemplate.serializer()), list))

    /** The starting presets in front of what you have (any you already have by id stay as they are). */
    fun seed(list: List<CaptionTemplate>): List<CaptionTemplate> =
        CaptionTemplate.builtIns.map { it.copy(builtIn = false) }.filter { s -> list.none { it.id == s.id } } + list

    /** Copies that still carry a starting preset's own name take its new look; renamed ones and Clean keep theirs. */
    fun refreshLooks(list: List<CaptionTemplate>): List<CaptionTemplate> = list.map { t ->
        val fresh = CaptionTemplate.builtIns.firstOrNull { it.id == t.id }
        if (t.id == CaptionTemplate.cleanID || fresh == null || fresh.name != t.name) t else t.copy(style = fresh.style)
    }

    /** Your own preset made from how captions look now ("Mine 3" without a name). */
    fun made(list: List<CaptionTemplate>, name: String, style: CaptionStyle): CaptionTemplate =
        CaptionTemplate(name = name.trim().ifEmpty { "Mine ${list.size + 1}" }, style = style)
}

/**
 * A preset put on captions (iOS templateCard): its whole look, but your text settings (commas, natural breaks)
 * and Behind subject stay; its lines and length cut the lines again (your edits kept).
 */
fun Captions.withTemplate(t: CaptionTemplate): Captions {
    val keep = style
    val applied: (CaptionStyle) -> CaptionStyle = { t.style.copy(punctuation = keep.punctuation, naturalBreaks = keep.naturalBreaks) }
    val recut = keep.lines != t.style.lines || keep.maxChars != t.style.maxChars
    val c = if (recut) restyled(applied) else copy(style = applied(keep))
    return c.copy(style = c.style.copy(behindSubject = keep.behindSubject), templateID = t.id)
}
