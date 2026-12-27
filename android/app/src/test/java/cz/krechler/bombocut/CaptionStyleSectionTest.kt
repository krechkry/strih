package cz.krechler.bombocut

import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.editor.CaptionStyleSection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import java.io.File

/** Caption style in sections, same order as iOS StyleSection (StyleSections.swift); the new texts come from the iOS strings. */
class CaptionStyleSectionTest {
    @Test fun sameSectionsAsIos() {
        val swift = File("../../Bombocut/Editor/StyleSections.swift").readText()
        val titles = swift.substringAfter("enum StyleSection:").substringAfter("switch self {").substringBefore("}")
        val ios = Regex("return \"([^\"]+)\"").findAll(titles).map { it.groupValues[1] }.toList()
        assertEquals(ios, CaptionStyleSection.entries.map { it.title })
    }

    @Test fun textsAreTranslated() {
        val cs = Strings.fromXcstrings(File("../../Bombocut/Localizable.xcstrings").readText(), "cs")
        for (key in CaptionStyleSection.entries.map { it.title }.filter { it != "Layout" } + listOf(
            "Captions for this clip", "Pick a captions track or make a new one", "New track",
            "Listens to this clip only. Captions on the other clips stay as they are.", "Generate the new track",
            "Adds this clip's captions to this track, in its style.", "Opens this track to edit it.",
            "Shadow distance", "Box opacity", "Letter spacing"))
            assertNotEquals(key, key, cs.translate(key))
    }
}
