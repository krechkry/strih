// Ported from Bombocut/Helper/HelperAsk.swift, the part without Apple Intelligence: a question gets the ready-made answer
// that fits best from the help. Answers in own words need a language model on the phone, Android has none we could use.
package cz.krechler.bombocut.helper

import cz.krechler.bombocut.app.loc
import java.util.UUID

/** One question and its answer in the Helper's chat. */
data class HelperAnswer(
    val question: String,
    val title: String? = null,
    val text: String = "",
    val guide: HelperGuide? = null,
    /** false: the help doesn't say (the Helper said it doesn't know). */
    val known: Boolean = true,
    val id: UUID = UUID.randomUUID(),
)

object HelperAsk {
    const val dontKnow = "I don't know that. It isn't in my notes about BOMBOCUT. Try other words, or pick a guide below."

    private val longDash = Regex("\\s*\u2014\\s*")

    /** No long dashes in the app's texts. */
    fun clean(s: String): String = s.replace(longDash, ", ").replace("\u2013", "-").trim()

    /** The ready-made answer: the guide or the bit of help that fits best, in the app's words. */
    fun prepared(question: String): HelperAnswer {
        if (HelperSearch.words(question).isNotEmpty()) HelperGuides.search(question).firstOrNull()?.let { g ->
            return HelperAnswer(question, title = loc(g.title), text = loc("I'll show you, step by step."), guide = g)
        }
        HelperKnowledge.search(question, limit = 1).firstOrNull()?.let { e ->
            return HelperAnswer(question, title = e.title?.current,
                text = listOfNotNull(e.text.current, e.where?.current).joinToString("\n"), guide = e.guide)
        }
        return HelperAnswer(question, text = loc(dontKnow), known = false)
    }
}
