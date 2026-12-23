// Ported from Bombocut/Model/FXFavoriteStacks.swift (iOS 1.5.2 37): saved stacks of effects, kept in the same file as on
// the iPhone (effect-stacks.json next to the projects), the same in every project.
package cz.krechler.bombocut.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.SerialName
import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import java.io.File
import java.util.UUID

/**
 * A saved stack of effects: the effects in their order with all their settings, under a name. Saved from the Order list,
 * shown first in the Effects library's Favorites, a tap puts the whole stack on what is picked (instead of its effects,
 * one undo step). What belongs to one clip only (Censor's tracking and found faces / eyes) is left out, like when an
 * effect remembers its settings (`CensorFX.remembered`).
 */
@KeepGeneratedSerializer @Serializable(with = SavedFXStackKeep::class)
data class SavedFXStack(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val name: String = "",
    // an effect this app doesn't know (saved by a newer one) is left out, the rest still opens
    @SerialName("effects") @Serializable(with = MoreFXSerializer::class) internal val saved: List<ClipFX>? = null,
    override val extra: Extra? = null,
) : Keeps {
    val effects: List<ClipFX> get() = saved ?: emptyList()

    /** Whether `fxs` are this stack's effects (the deck lights up when they are on). */
    fun matches(fxs: List<ClipFX>): Boolean = cleaned(fxs) == effects

    /** The effects that work on what is picked (`fits`), in order: a text doesn't take VHS, a Stack no Censor. */
    fun fitting(fits: (FXKind) -> Boolean): List<ClipFX> = effects.filter { fits(it.kind) }

    companion object {
        /** A stack of `effects` ready to keep. */
        fun of(name: String, effects: List<ClipFX>, id: UUID = UUID.randomUUID()) = SavedFXStack(id, name, cleaned(effects))

        /** One of each kind, in order, without what belongs to one clip (Censor's tracking and analyses). */
        fun cleaned(all: List<ClipFX>): List<ClipFX> =
            FXStack.joined(null, all).map { f -> if (f.isCensor) f.copy(censor = f.censorSettings.remembered) else f }

        /** The name it gets when saved: the effects' names in order, "VHS Overlay + Wiggle" (translated by `title`). */
        fun autoName(all: List<ClipFX>, title: (FXKind) -> String = { it.title }): String = all.joinToString(" + ") { title(it.kind) }
    }
}

/** The saved stacks. `file` null: kept in memory only (tests). */
class FXFavoriteStacks(private val file: File?) {
    /** The newest first. */
    var all: List<SavedFXStack> by mutableStateOf(file?.let { f -> runCatching { f.readText() }.getOrNull() }?.let { decode(it) } ?: emptyList())
        private set

    /** Saves `effects` under their automatic name; the new one goes first. null: nothing to save. */
    fun add(effects: List<ClipFX>, title: (FXKind) -> String = { it.title }): SavedFXStack? {
        val s = SavedFXStack.of(SavedFXStack.autoName(SavedFXStack.cleaned(effects), title), effects)
        if (s.effects.isEmpty()) return null
        store(listOf(s) + all)
        return s
    }

    fun rename(id: UUID, name: String) {
        val n = name.trim()
        if (n.isNotEmpty() && all.any { it.id == id }) store(all.map { if (it.id == id) it.copy(name = n) else it })
    }

    fun delete(id: UUID) = store(all.filter { it.id != id })

    private fun store(list: List<SavedFXStack>) {
        all = list
        val f = file ?: return
        // written beside and put in place, so a stop halfway can't lose the old ones
        runCatching {
            val part = File(f.path + ".part")
            part.writeText(encode(list))
            if (!part.renameTo(f)) { f.writeText(encode(list)); part.delete() }
        }
    }

    companion object {
        const val FILE_NAME = "effect-stacks.json"
        val shared by lazy { FXFavoriteStacks(File(Paths.docs, FILE_NAME)) }

        fun decode(text: String): List<SavedFXStack>? =
            runCatching { BomboJson.decodeFromString(ListSerializer(SavedFXStack.serializer()), text) }.getOrNull()
                ?.map { it.copy(saved = FXStack.joined(null, it.effects)) }?.filter { it.effects.isNotEmpty() }

        fun encode(list: List<SavedFXStack>): String = BomboJson.encodeToString(ListSerializer(SavedFXStack.serializer()), list)
    }
}
