package cz.krechler.bombocut

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** Every text written in the code as loc("...") or locf("...") has its Czech: in the iPhone's strings or in Android's own. */
class CzechTextsTest {
    private fun strings(path: String): JsonObject =
        Json.parseToJsonElement(File(path).readText()).jsonObject.let { it["strings"]!!.jsonObject }

    @Test fun everyTextHasItsCzech() {
        val all = listOf(strings("src/main/assets/strings-android.json"), strings("../../Bombocut/Localizable.xcstrings"))
        fun czech(k: String) = all.any { t ->
            val e = t[k]?.jsonObject ?: return@any false
            e["shouldTranslate"]?.toString() == "false" || e["localizations"]?.jsonObject?.containsKey("cs") == true
        }
        val call = Regex("\\blocf?\\(\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
        val missing = File("src/main/java").walkTopDown().filter { it.extension == "kt" }.flatMap { f ->
            call.findAll(f.readText()).map { it.groupValues[1] }
                .filter { "\${" !in it && !Regex("(?<!\\\\)\\$[a-z]").containsMatchIn(it) }
                .map { it.replace("\\\"", "\"").replace("\\n", "\n").replace("\\'", "'").replace("\\u2026", "…").replace("\\$", "$") }
                .filterNot(::czech).map { "${f.name}: $it" }
        }.toList()
        assertEquals(emptyList<String>(), missing)
    }
}
