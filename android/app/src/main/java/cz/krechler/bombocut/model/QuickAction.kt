// Ported from Bombocut/Model/Defaults.swift (iOS QuickAction): the clip toolbar's tools that can sit in the quick menu (a
// second tap on a picked clip), and which ones do. The choice is saved by name, like on iOS.
package cz.krechler.bombocut.model

/** One tool of the clip toolbar, for the quick menu (in the order of the list in Settings). */
enum class QuickAction(val title: String) {
    split("Split"), captions("Captions"), adjust("Adjust"), filters("Filters"), speed("Speed"), slip("Slip"),
    crop("Transform"), autoZoom("AutoZoom"), track("Track"), mask("Mask"), chromaKey("Chroma Key"),
    stabilize("Stabilize"), motionBlur("Motion blur"), transition("Transition"), freeze("Freeze"), reverse("Reverse"),
    fill("Fill"), duplicate("Duplicate"), copyAsOverlay("Copy as overlay"), soundFromVideo("Sound from video"),
    speech("Speech"), volume("Volume"), delete("Delete"), silence("Remove silence"), disable("Disable");

    /** Only in the Advanced interface, like on the toolbar. */
    val pro: Boolean get() = this in setOf(adjust, autoZoom, track, mask, chromaKey, stabilize, motionBlur, transition, copyAsOverlay, soundFromVideo)

    /** Works on held pictures (photos, freeze frames) too. */
    val forStills: Boolean get() = this !in setOf(captions, stabilize, motionBlur, freeze, reverse, soundFromVideo, speech, volume, slip, silence)

    companion object {
        val standard = listOf(transition, volume, duplicate, disable, delete)
        const val most = 5

        fun of(name: String): QuickAction? = entries.firstOrNull { it.name == name }

        /** The menu's tools for this clip. Slip stays even when there is nothing to slide (dimmed, it says why). */
        fun forClip(c: Clip, all: Boolean = true): List<QuickAction> = Defaults.quickActions.filter { (!c.still || it.forStills) && (all || !it.pro) }

        /** `a` dropped on menu spot `i`: a tool already in the menu swaps places with what is there (or goes to the end,
         *  on an empty spot); a new one takes the spot, or the next free one. null: no room. */
        fun placed(p: List<QuickAction>, a: QuickAction, i: Int): List<QuickAction>? {
            val from = p.indexOf(a)
            val q = p.toMutableList()
            when {
                from >= 0 && i >= p.size -> { q.removeAt(from); q.add(a) }
                from >= 0 -> { q[from] = p[i]; q[i] = a }
                i < p.size -> q[i] = a
                p.size < most -> q.add(a)
                else -> return null
            }
            return q
        }
    }
}

/** The clip quick menu's tools, in order. */
var Defaults.quickActions: List<QuickAction>
    get() = store.string("quickActions")?.split(",")?.mapNotNull { QuickAction.of(it) } ?: QuickAction.standard
    set(v) = store.set("quickActions", v.joinToString(",") { it.name })
