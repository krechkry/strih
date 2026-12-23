// Ported 1:1 from Bombocut/Model/Spin.swift (iOS 1.5.2): the Spin-That-Shit trigger. Wherever the sound says "spin
// that shit" the picture spins for a second on all three axes, whole turns, and lands where it was. The spins are
// worked out while drawing, their turns come from the seed, so preview, export and the iPhone show the same ones.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.PI

/** When each spin starts, in the owner's own time (a clip's source seconds, a layer's or Stack's seconds from its start). */
@KeepGeneratedSerializer @Serializable(with = SpinTriggerKeep::class)
data class SpinTrigger(val times: List<Double> = emptyList(), val seed: ULong = newSeed(), override val extra: Extra? = null) : Keeps {
    companion object {
        const val length = 1.0
        fun newSeed(): ULong = kotlin.random.Random.nextLong().toULong().coerceAtLeast(1uL)
    }
}

/** A trigger ready to draw: the spins' starts in seconds from the owner's start on the timeline. */
class SpinPlan(trigger: SpinTrigger, local: (Double) -> Double = { it }) {
    val starts: List<Double> = trigger.times.map(local).sorted()
    val seed: ULong = trigger.seed

    /** The placement at `local` seconds with any spin that is going on then. */
    fun apply(t: ClipTransform, local: Double): ClipTransform {
        val i = starts.indexOfLast { it <= local }
        if (i < 0) return t
        val s = starts[i]
        if (local >= s + SpinTrigger.length) return t
        val f = (local - s) / SpinTrigger.length
        val e = f * f * (3 - 2 * f)
        val k = turns(seed, i)
        return t.copy(tiltX = (t.tiltX ?: 0.0) + k[0] * 2 * PI * e, tiltY = (t.tiltY ?: 0.0) + k[1] * 2 * PI * e,
                      roll = (t.roll ?: 0.0) + k[2] * 2 * PI * e)
    }

    /** Some spin is going on at `local`. */
    fun spinning(local: Double): Boolean = starts.any { local >= it && local < it + SpinTrigger.length }

    companion object {
        /** Whole turns for spin `i` (each axis 1 or 2 turns, either way; never zero, so all three axes move). */
        fun turns(seed: ULong, i: Int): DoubleArray {
            val g = SplitMix(seed + i.toLong().toULong() * 0x9E3779B97F4A7C15uL)
            fun pick(): Double {
                val n = g.next()
                val size = if (n and 1uL == 0uL) 1.0 else 2.0
                return if ((n shr 1) and 1uL == 0uL) size else -size
            }
            return doubleArrayOf(pick(), pick(), pick())
        }
    }
}

/** A tiny seeded random generator (the same numbers on every device and in export). */
class SplitMix(private var state: ULong) {
    fun next(): ULong {
        state += 0x9E3779B97F4A7C15uL
        var z = state
        z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9uL
        z = (z xor (z shr 27)) * 0x94D049BB133111EBuL
        return z xor (z shr 31)
    }
}

/**
 * Finds "spin that shit" in timed words by how it sounds, not how it is spelled: each run of 1 to 4 words starting with
 * a "spin"-like word is boiled down to its consonant sounds and compared with "spin that shit" = s p n t s t. The spin
 * starts on the last word of the run.
 */
object SpinPhrase {
    const val target = "spntst"

    fun starts(words: List<CaptionWord>): List<Double> {
        val keyed = words.map { sound(it.text) to it.start }.filter { it.first.isNotEmpty() }
        val out = mutableListOf<Double>()
        var i = 0
        while (i < keyed.size) {
            if (!keyed[i].first.startsWith("spn")) { i += 1; continue }   // a "spin"-like word first
            var end = -1; var bestD = Int.MAX_VALUE
            var joined = ""
            for (j in i until minOf(i + 4, keyed.size)) {
                // the phrase takes about a second: words further on belong to something else
                if (keyed[j].second - keyed[i].second > 1.6) break
                joined = merge(joined + keyed[j].first)
                val d = distance(joined, target)
                // a near miss only counts when it really ends on a "...st"
                val ok = d == 0 || (d == 1 && joined.length >= 5 && joined.endsWith("t"))
                if (ok && d < bestD) { end = j; bestD = d }
                if (joined.length > target.length + 2) break
            }
            if (end >= 0) { out.add(keyed[end].second); i = end + 1 } else i += 1
        }
        // two hits closer than one spin are one
        val kept = mutableListOf<Double>()
        for (t in out.sorted()) if (kept.isEmpty() || t - kept.last() >= SpinTrigger.length) kept.add(t)
        return kept
    }

    /** The consonant sounds of a word, folded so look-alike sounds match. */
    fun sound(word: String): String {
        val w = java.text.Normalizer.normalize(word.lowercase(), java.text.Normalizer.Form.NFD).filter { it.isLetter() || it == '*' }
        val out = StringBuilder()
        for (ch in w) when (ch) {
            'a', 'e', 'i', 'o', 'u', 'y', 'h', '*' -> {}
            'd', 't' -> out.append('t')
            's', 'z', 'c', 'x', 'j' -> out.append('s')
            'g', 'k', 'q' -> out.append('k')
            'b', 'p' -> out.append('p')
            'v', 'w', 'f' -> out.append('f')
            'm', 'n' -> out.append('n')
            else -> out.append(ch)
        }
        return merge(out.toString())
    }

    /** Doubled sounds merged ("tt" -> "t"). */
    fun merge(s: String): String = buildString { for (ch in s) if (isEmpty() || last() != ch) append(ch) }

    fun distance(a: String, b: String): Int {
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length
        var prev = IntArray(b.length + 1) { it }
        for (i in 1..a.length) {
            val cur = IntArray(b.length + 1); cur[0] = i
            for (j in 1..b.length) cur[j] = minOf(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + if (a[i - 1] == b[j - 1]) 0 else 1)
            prev = cur
        }
        return prev[b.length]
    }
}
