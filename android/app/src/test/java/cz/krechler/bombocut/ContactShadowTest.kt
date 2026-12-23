package cz.krechler.bombocut

import cz.krechler.bombocut.engine.ContactShadowEffect
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ContactShadowFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.tan

/** iOS 1.5 07 Contact Shadow (Tests/ContactShadowTests.swift): how long and how far it leans, the floor found from the
 *  picture's alpha. The shadow itself is drawn on the GPU: not here. */
class ContactShadowTest {
    @Test fun lengthLeanAndBlur() {
        // length 0...1 covers 5 % to 150 % of the object
        assertEquals(0.05, ContactShadowFX(length = 0.0).stretch, 1e-9)
        assertEquals(1.5, ContactShadowFX(length = 1.0).stretch, 1e-9)
        assertEquals(1.0, ContactShadowFX(length = 0.95 / 1.45).stretch, 1e-9)
        // 45 degrees: the far end goes sideways as far as it goes down, a negative angle leans left
        assertEquals(1.0, ContactShadowFX(angle = 45.0).lean, 1e-9)
        assertEquals(-1.0, ContactShadowFX(angle = -45.0).lean, 1e-9)
        // the lean stops at 75 degrees (no endless smear)
        assertEquals(tan(75 * PI / 180), ContactShadowFX(angle = 89.0).lean, 1e-9)
        // sharp at 0, softer the taller the object
        assertEquals(0.0, ContactShadowFX(blur = 0.0).radius(400.0, 1080.0), 0.0)
        assertTrue(ContactShadowFX().radius(800.0, 1080.0) > ContactShadowFX().radius(400.0, 1080.0))
    }

    /** What the rows of a picture say (the most alpha in each, row 0 at the bottom). */
    private fun rows(height: Int, shown: IntRange) = IntArray(height) { if (it in shown) 255 else 0 }

    @Test fun floorFollowsTheAlphaNotTheBox() {
        // a picture 100 high whose lower 40 rows are see-through (a sticker with empty space under it)
        val s = ContactShadowEffect.span(rows(100, 40..79), 100)!!
        assertEquals(40.0, s.first, 1e-9); assertEquals(80.0, s.second, 1e-9)
        // read in fewer rows than the picture has: within a row
        val big = ContactShadowEffect.span(rows(160, 19..100), 3840)!!
        assertEquals(19 * 24.0, big.first, 1e-9); assertEquals(101 * 24.0, big.second, 1e-9)
        // nothing there: no floor
        assertNull(ContactShadowEffect.span(IntArray(100), 100))
    }

    @Test fun savedAndOffered() {
        fun read(json: String) = BomboJson.decodeFromString(ClipFX.serializer(), json)
        val fx = read("""{"kind":"contactShadow","contact":{"angle":-30}}""")
        assertEquals(FXKind.contactShadow, fx.kind)
        assertEquals(ContactShadowFX(angle = -30.0), fx.contactSettings)
        assertNull(fx.steps)
        assertEquals(ContactShadowFX(), read("""{"kind":"contactShadow"}""").contactSettings)
        assertNotNull(ClipFX.factory(FXKind.contactShadow).contact)
        assertTrue(FXKind.contactShadow in FXKind.offered)
        for (o in listOf(OverlayKind.Text("Hi"), OverlayKind.Image("x.png"))) assertTrue(FXKind.contactShadow.fits(Overlay(kind = o)))
    }
}
