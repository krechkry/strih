// Ported from Bombocut/Model/Filter.swift (iOS ad3827a). Part 1: what a clip stores (LookFilter, MyFilter,
// FilterFX). The filter library (FilterDef, FilterLibrary, the LUT formulas) comes with the look engine.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue

/** A filter on a clip, a Stack or a layer: one look from the library and how strong it is. */
@KeepGeneratedSerializer @Serializable(with = LookFilterKeep::class)
data class LookFilter(
    /** A built-in id ("bw", "orangeTeal"...), "lut:<file>" for an imported LUT, "my:<uuid>" for your own. */
    val id: String,
    val strength: Double = 1.0,
    /** The film effects changed in the filter's Adjust menu (nil = the filter's own). */
    val fx: FilterFX? = null,
    /** A filter you saved from Adjust: a copy of its look travels with every clip that uses it. */
    val own: MyFilter? = null,
    /** Its sliders moved here (LookParam name → value), on top of the saved look. */
    val tweaks: Map<String, Double>? = null,
    override val extra: Extra? = null,
) : Keeps {
    /** A saved filter's look at full strength, with the sliders moved here (nil for library filters). */
    val ownEffects: Effects?
        get() {
            val o = own ?: return null
            if (tweaks.isNullOrEmpty()) return o.effects
            var l = Look(effects = o.effects)
            for ((k, v) in tweaks) LookParam.entries.firstOrNull { it.name == k }?.let { l = it.set(l, v) }
            return l.effects
        }

    /** The film effects shown in the filter's Adjust menu: yours, or the filter's own. */
    val shownFX: FilterFX? get() = fx ?: FilterLibrary.def(id)?.fx

    fun ownValue(p: LookParam): Double? {
        val o = own ?: return null
        tweaks?.get(p.name)?.let { return it }
        return p.get(Look(effects = o.effects))
    }
}

/** A look you saved from Adjust as a filter, and which of its sliders stay movable. */
@KeepGeneratedSerializer @Serializable(with = MyFilterKeep::class)
data class MyFilter(val id: String, val name: String, val effects: Effects, val sliders: List<String>, override val extra: Extra? = null) : Keeps {
    val params: List<LookParam> get() = sliders.mapNotNull { s -> LookParam.entries.firstOrNull { it.name == s } }

    companion object {
        val savable: List<LookParam> = LookParam.basic.filter { it != LookParam.opacity } + LookParam.effects
        fun changed(e: Effects): List<LookParam> { val l = Look(effects = e); return savable.filter { kotlin.math.abs(it.get(l) - it.neutral) > 0.005 } }
        fun look(e: Effects): Effects = e.copy(motionBlur = 0.0)
    }
}

/** The film effects a filter adds on top of its colors (at full strength). */
@KeepGeneratedSerializer @Serializable(with = FilterFXKeep::class)
data class FilterFX(val grain: Double = 0.0, val grainSize: Double = 0.4, val vignette: Double = 0.0, val halation: Double = 0.0, override val extra: Extra? = null) : Keeps {
    val isEmpty: Boolean get() = grain < 0.001 && vignette < 0.001 && halation < 0.001
    /** Which effects the filter comes with, so its Adjust menu shows a slider for each (and only those). */
    val usesGrain: Boolean get() = grain > 0.001
    val usesVignette: Boolean get() = vignette > 0.001
    val usesHalation: Boolean get() = halation > 0.001
}

/** Ported from Bombocut/Engine/FilterRenderer.swift effects / merged (iOS 1.4): the lens and film effects a clip
 *  shows, its own Adjust with its filter's on top (by the filter's strength). */
object FilterEffects {
    fun effects(e: Effects, f: LookFilter?): Effects {
        if (f == null || f.strength <= 0.001) return e
        val k = f.strength.coerceIn(0.0, 1.0)
        f.ownEffects?.let { return merged(e, it, k) }
        val fx = f.fx ?: FilterLibrary.def(f.id)?.fx ?: return e
        if (fx.isEmpty) return e
        var out = e
        if (fx.grain * k > out.grain) out = out.copy(grain = fx.grain * k, grainSize = fx.grainSize)
        return out.copy(vignette = maxOf(out.vignette, fx.vignette * k), halation = maxOf(out.halation, fx.halation * k))
    }

    /** A saved look's lens and film effects on top of the clip's own: for the 0...1 ones the stronger wins (with its
     *  size / threshold), clarity and texture add up. */
    fun merged(e: Effects, o: Effects, k: Double): Effects {
        var out = e
        if (o.grain * k > out.grain) out = out.copy(grain = o.grain * k, grainSize = o.grainSize)
        if (o.bloom * k > out.bloom) out = out.copy(bloom = o.bloom * k, bloomSize = o.bloomSize, bloomThreshold = o.bloomThreshold)
        out = out.copy(vignette = maxOf(out.vignette, o.vignette * k), aberration = maxOf(out.aberration, o.aberration * k))
        if (o.halation * k > out.halation) out = out.copy(halation = o.halation * k, halationSize = o.halationSize, halationThreshold = o.halationThreshold)
        return out.copy(clarity = (out.clarity + o.clarity * k).coerceIn(-1.0, 1.0), texture = (out.texture + o.texture * k).coerceIn(-1.0, 1.0))
    }
}

/** Your saved filters (Save as filter in Adjust), shared by all projects, newest first (iOS MyFilterStore). */
object MyFilterStore {
    const val FILE_NAME = "my-filters.json"
    private val file: java.io.File get() = java.io.File(Paths.docs, FILE_NAME)
    /** Goes up on every change (the Filters panel reads it). */
    var version by androidx.compose.runtime.mutableIntStateOf(0)

    fun load(): List<MyFilter> = runCatching {
        BomboJson.decodeFromString(kotlinx.serialization.builtins.ListSerializer(MyFilter.serializer()), file.readText())
    }.getOrDefault(emptyList())

    fun save(list: List<MyFilter>) {
        runCatching { file.writeText(BomboJson.encodeToString(kotlinx.serialization.builtins.ListSerializer(MyFilter.serializer()), list)) }
        version++
    }

    fun add(f: MyFilter) = save(listOf(f) + load().filter { it.id != f.id })
    fun remove(id: String) = save(load().filter { it.id != id })
    fun filter(id: String): MyFilter? = load().firstOrNull { it.id == id }
}
