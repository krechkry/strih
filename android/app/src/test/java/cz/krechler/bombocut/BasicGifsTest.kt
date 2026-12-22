package cz.krechler.bombocut

import cz.krechler.bombocut.engine.BasicGif
import cz.krechler.bombocut.engine.Stickers
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.GifItem
import cz.krechler.bombocut.model.GifLibrary
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.RGBA
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The basic GIFs (iOS BasicGifTests, StickerTests): drawn in code, drawn on, then wiggling, number by number like iOS. */
class BasicGifsTest {
    @Test fun basicsAreInTheBasicCategoryAndKeepTheirIds() {
        for (b in BasicGif.entries) {
            assertEquals(b, BasicGif.of(b.id))
            assertEquals(listOf(GifLibrary.BASICS), GifItem.Sticker(b.id).categories)
            assertTrue(b.id in Stickers.all)
        }
        assertNull(BasicGif.of("basic.nope"))
        assertFalse(Stickers.known("basic.spiral"))
        assertEquals("basic.thinCircle", BasicGif.thinCircle.id)
    }

    @Test fun moreBasicsKeepTheOldWiggle() {
        assertEquals(25, BasicGif.entries.size)
        assertEquals(listOf(BasicGif.circle, BasicGif.oval, BasicGif.scribble, BasicGif.thinCircle, BasicGif.box, BasicGif.rays, BasicGif.squareRays),
                     BasicGif.entries.take(7))
        assertEquals(25, BasicGif.entries.map { it.seed }.toSet().size)
        assertEquals((0..8).toList(), listOf(BasicGif.circle, BasicGif.oval, BasicGif.scribble, BasicGif.thinCircle, BasicGif.arrow,
            BasicGif.thinArrow, BasicGif.curvedArrow, BasicGif.handArrow, BasicGif.blockArrow).map { it.seed })
        assertEquals(25, BasicGif.entries.map { it.title }.toSet().size)
    }

    /** Points written out by Bombocut/Engine/BasicGifs.swift itself: the same moment is the same line on both phones. */
    @Test fun sameLinesAsTheIphone() {
        val rows = javaClass.getResource("/basic-gifs.txt")!!.readText().lines().filter { it.isNotBlank() && !it.startsWith("#") }.map { it.split(" ") }
        assertEquals(BasicGif.entries.map { it.name }.toSet(), rows.map { it[0] }.toSet())
        for ((key, want) in rows.groupBy { it[0] to it[1].toDouble() }) {
            val lines = BasicGif.valueOf(key.first).lines(key.second)
            assertEquals("$key", want.size, lines.size)
            want.forEachIndexed { k, r ->
                val l = lines[k]
                assertEquals("$key line $k", r[3].toInt(), l.size)
                val got = listOf(l.first(), l[l.size / 2], l.last()).flatMap { listOf(it.x, it.y) }
                got.forEachIndexed { i, v -> assertEquals("$key line $k", r[4 + i].toDouble(), v, 2e-9) }
            }
        }
    }

    @Test fun drawsOnThenWiggles() {
        for (b in BasicGif.entries) {
            assertTrue("$b at 0", b.lines(0.0).isEmpty())
            assertEquals("$b same moment", b.lines(1.3), b.lines(1.3))
            assertNotEquals("$b wiggles", b.lines(1.3), b.lines(1.3 + 0.125))
            if (b == BasicGif.blockArrow) { assertTrue(b.progress(0.09) in 0.01..0.99); continue }
            assertTrue("$b part way", b.lines(b.drawOn * 0.3).sumOf { it.size } < b.lines(BasicGif.STILL).sumOf { it.size })
        }
    }

    /** What the layer's cache goes by: every frame of the drawing on, then one picture per wiggle, the iPhone's. */
    @Test fun aStepIsTheMomentsPicture() {
        for (b in BasicGif.entries) for (fps in listOf(24, 25, 30, 60)) for (k in 0..200) {
            val t = k.toDouble() / fps
            // a frame's time comes in whole microseconds, rounded down
            val m = Stickers.moment(b.id, Stickers.step(b.id, Math.floor(t * 1e6) / 1e6))
            assertEquals("$b $fps/$k", Math.floor(t * 8 + 1e-9), Math.floor(m * 8), 0.0)
            assertEquals("$b $fps/$k", b.progress(t), b.progress(m), 0.01)
        }
        assertEquals(Stickers.step("basic.circle", 1.01), Stickers.step("basic.circle", 1.12))
        assertEquals(1, Stickers.step("bombo", 0.033333))
        assertEquals(0, Stickers.step("bombo", -1.0))
    }

    @Test fun stickerLayersSaveLikeOnIos() {
        assertEquals(1 + 1 + 12 + 1 + 25, Stickers.all.toSet().size)
        val o = Overlay(kind = OverlayKind.Unknown(Stickers.kind("basic.heart", RGBA(1.0, 0.0, 0.0))), start = 1.0, duration = 3.0, aspect = 1.0)
        val back = BomboJson.decodeFromString(Overlay.serializer(), BomboJson.encodeToString(Overlay.serializer(), o))
        assertEquals("basic.heart" to RGBA(1.0, 0.0, 0.0), Stickers.parse((back.kind as OverlayKind.Unknown).raw))
        assertEquals("Heart", back.title)
        // one from a newer iPhone app: kept, just not drawn
        assertEquals("GIF", back.copy(kind = OverlayKind.Unknown(Stickers.kind("basic.nope", RGBA(1.0, 1.0, 1.0)))).title)
    }
}
