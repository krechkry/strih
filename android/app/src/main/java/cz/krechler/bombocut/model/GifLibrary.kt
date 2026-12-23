// Ported from Bombocut/Model/GifLibrary.swift (iOS 1.5.2 34): the GIFs library in categories. The row on top is Mine,
// Favorites, then the categories (Bombo, Basic). A new category is one line in `categories` and the GIFs saying they
// are in it. Favorites live on the phone (`favorites.gif`, the same ids as iOS), the same in every project.
package cz.krechler.bombocut.model

import cz.krechler.bombocut.engine.BomboDance

/** One tile in the GIFs library. */
sealed class GifItem {
    /** One of your own GIFs (MyGifs), by its file name. */
    data class Mine(val file: String) : GifItem()
    /** The green guy dancing on the beat. */
    data class Dance(val dance: BomboDance.Dance) : GifItem()
    /** One of our own drawings (Stickers.kt, BasicGifs.kt), by its saved id. */
    data class Sticker(val sticker: String) : GifItem()

    /** Kept in favorites. */
    val id: String get() = when (this) {
        is Mine -> "mine.$file"
        is Dance -> "dance.${dance.id}"
        is Sticker -> "sticker.$sticker"
    }

    /** The chip it shows under. */
    val categories: List<String> get() = when (this) {
        is Mine -> listOf(GifLibrary.mine.id)
        is Dance -> listOf(GifLibrary.BOMBO)
        is Sticker -> listOf(if (sticker.startsWith("basic.")) GifLibrary.BASICS else GifLibrary.BOMBO)
    }
}

object GifLibrary {
    /** First, before Favorites. */
    val mine = LibraryCategory("mine", "Mine")
    const val BOMBO = "bombo"
    const val BASICS = "basics"
    /** After Favorites, in this order. */
    val categories = listOf(LibraryCategory(BOMBO, "Bombo"), LibraryCategory(BASICS, "Basic"))
    /** Where the library opens when nothing was picked before and there are no favorites. */
    const val FALLBACK = BOMBO

    /** Every tile in library order: your own (newest first), the dances, our drawings. */
    fun items(mine: List<String>): List<GifItem> =
        mine.map { GifItem.Mine(it) } + BomboDance.all.map { GifItem.Dance(it) } + cz.krechler.bombocut.engine.Stickers.all.map { GifItem.Sticker(it) }

    /** The line under the chips. */
    fun note(shelf: String): String? = when (shelf) {
        mine.id -> "Your own GIFs, in every project: import one, or make one from a video with its subject cut out. Hold one to delete it."
        BOMBO -> "Dancing on the beat: 132 BPM, or your project's BPM when it has one."
        BASICS -> "Circles, arrows, rays, underlines and marks that draw themselves on, then wiggle. Any color, turn a layer to point it."
        else -> null
    }
}
