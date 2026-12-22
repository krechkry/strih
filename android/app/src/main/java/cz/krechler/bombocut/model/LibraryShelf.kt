// Ported from Bombocut/Model/LibraryShelf.swift (iOS 1.4 31): categories and favorites for the Effects and Transitions
// libraries. The row on top is Favorites, All, then the categories that have something in them. Favorites live on the
// phone (the same keys iOS uses in UserDefaults), the same in every project.
package cz.krechler.bombocut.model

data class LibraryCategory(val id: String, val title: String)

object LibraryShelf {
    const val FAVORITES = "favorites"
    const val ALL = "all"

    enum class Library(val raw: String) {
        effects("fx"), transitions("cut"), gifs("gif");
        val favoritesKey: String get() = "favorites.$raw"
        val shelfKey: String get() = "libraryShelf.$raw"
    }

    /** 1.4's one Subject Slide In is four transitions in 1.4.1: a heart on it stays on all four. */
    private val renamed = mapOf("style.subjectSlide" to listOf("subjectSlideUp", "subjectSlideDown", "subjectSlideLeft", "subjectSlideRight").map { "style.$it" })

    fun decode(raw: String): List<String> {
        val out = ArrayList<String>()
        for (id in raw.split(",").filter { it.isNotEmpty() }) for (n in renamed[id] ?: listOf(id)) if (n !in out) out.add(n)
        return out
    }

    fun encode(ids: List<String>): String = ids.joinToString(",")

    fun toggling(id: String, ids: List<String>): List<String> = if (id in ids) ids.filter { it != id } else ids + id

    /** The categories worth a chip: only the ones something is in, in their own order. */
    fun used(all: List<LibraryCategory>, itemCategories: List<List<String>>): List<LibraryCategory> {
        val inUse = itemCategories.flatten().toSet()
        return all.filter { it.id in inUse }
    }

    /** The shelf when the library opens: the one used last; else Favorites when there are some, else All. A library
     *  without All (GIFs, iOS 1.5.2 34) gives its own `fallback` (a category), which also stands in for All. */
    fun opening(last: String, favorites: List<String>, categories: List<String>, fallback: String = ALL): String {
        if (last in categories || (last == ALL && fallback == ALL)) return last
        if (last == FAVORITES && favorites.isNotEmpty()) return last
        return if (favorites.isEmpty()) fallback else FAVORITES
    }

    fun <T> filter(items: List<T>, shelf: String, favorites: List<String>, id: (T) -> String, categories: (T) -> List<String>): List<T> = when (shelf) {
        ALL -> items
        FAVORITES -> { val fav = favorites.toSet(); items.filter { id(it) in fav } }
        else -> items.filter { shelf in categories(it) }
    }

    // MARK: Effects

    /** The library's order (Dadcam among the first ones, Krystof 2026-12-07). */
    val fxLibrary = listOf(FXKind.cameraShake, FXKind.dadcam, FXKind.lowQuality, FXKind.lensBlur, FXKind.helios, FXKind.gaussianBlur,
                           FXKind.invertColor, FXKind.wiggle, FXKind.censor, FXKind.censorBar, FXKind.vhs, FXKind.dropShadow, FXKind.contactShadow, FXKind.stopMotion, FXKind.slowShutter)

    val fxCategories = listOf(LibraryCategory("retro", "Retro"), LibraryCategory("camera", "Camera"),
                              LibraryCategory("time", "Time"), LibraryCategory("stylize", "Stylize"))

    fun categories(k: FXKind): List<String> = when (k) {
        FXKind.vhs -> listOf("retro")
        FXKind.dadcam, FXKind.lowQuality -> listOf("retro", "camera")
        FXKind.cameraShake, FXKind.lensBlur -> listOf("camera")
        FXKind.helios -> listOf("camera", "retro")
        FXKind.gaussianBlur -> listOf("camera", "stylize")
        FXKind.invertColor, FXKind.wiggle -> listOf("stylize")
        FXKind.slowShutter -> listOf("camera", "time")
        FXKind.stopMotion -> listOf("time")
        FXKind.censor, FXKind.censorBar, FXKind.dropShadow, FXKind.contactShadow -> listOf("stylize")
    }

    /** The id kept in favorites (iOS rawValue). */
    fun favoriteID(k: FXKind): String = k.raw

    // MARK: Transitions (a MotionAnim or a CutStyleKind tile)

    val transitionCategories = listOf(LibraryCategory("basic", "Basic"), LibraryCategory("motion", "Motion"),
                                      LibraryCategory("light", "Light & glow"), LibraryCategory("stylized", "Stylized"), LibraryCategory("mask", "Mask"))

    fun transitionID(t: Any): String = when (t) { is MotionAnim -> "anim.${t.name}"; is CutStyleKind -> "style.${t.name}"; else -> "" }

    fun transitionCategories(t: Any): List<String> = when (t) {
        is MotionAnim -> when (t) {
            MotionAnim.none, MotionAnim.fade, MotionAnim.smooth -> listOf("basic")
            else -> listOf("motion")
        }
        is CutStyleKind -> when (t) {
            CutStyleKind.flash, CutStyleKind.lightLeak -> listOf("light")
            CutStyleKind.shake -> listOf("motion", "stylized")
            CutStyleKind.glitch, CutStyleKind.invertFrame -> listOf("stylized")
            CutStyleKind.flashMask -> listOf("mask", "light")
            else -> listOf("mask", "motion")
        }
        else -> emptyList()
    }
}
