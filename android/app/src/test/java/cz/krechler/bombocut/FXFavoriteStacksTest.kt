package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyFXStack
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Port of FXFavoriteStacksTests (iOS 1.5.2 37): the effects in order with their settings under a name, kept on the
 *  phone, put on what is picked instead of its effects. */
class FXFavoriteStacksTest {
    private val sample = listOf(ClipFX.factory(FXKind.vhs).let { it.copy(vhs = it.vhsSettings.copy(intensity = 0.8)) },
                                ClipFX.factory(FXKind.wiggle).copy(wiggle = WiggleFX(0.6, 0.2, 0.0)), ClipFX.factory(FXKind.gaussianBlur))

    @Test fun encodeDecodeKeepsOrderAndSettings() {
        val s = SavedFXStack.of("Tape wobble", sample)
        val list = FXFavoriteStacks.kept.read(FXFavoriteStacks.kept.write(listOf(s, SavedFXStack.of("B", listOf(sample[2]))), null))
        assertEquals(s, list[0])
        assertEquals(listOf(FXKind.vhs, FXKind.wiggle, FXKind.gaussianBlur), list[0].effects.map { it.kind })
        assertEquals(0.8, list[0].effects[0].vhsSettings.intensity, 0.0)
        assertEquals(WiggleFX(0.6, 0.2, 0.0), list[0].effects[1].wiggleSettings)
        assertEquals(listOf("Tape wobble", "B"), list.map { it.name })
    }

    @Test fun anUnknownEffectIsLeftOutTheRestOpens() {
        val json = """[{"id":"6D3F1C2A-1111-2222-3333-444455556666","name":"New","effects":[{"kind":"vhs","vhs":{}},{"kind":"hologram"},{"kind":"wiggle","wiggle":{"amount":0.5}}]},{"name":"Empty","effects":[{"kind":"hologram"}]}]"""
        val list = FXFavoriteStacks.kept.read(json)
        assertEquals(1, list.size)   // a stack with nothing this app knows is dropped
        assertEquals(listOf(FXKind.vhs, FXKind.wiggle), list[0].effects.map { it.kind })
        assertEquals(0.5, list[0].effects[1].wiggleSettings.amount, 0.0)
        assertEquals(WiggleFX().size, list[0].effects[1].wiggleSettings.size, 0.0)
        assertTrue(FXFavoriteStacks.kept.read("nope").isEmpty())
    }

    @Test fun nameAndWhatBelongsToOneClip() {
        assertEquals("VHS Overlay + Wiggle + Gaussian Blur", SavedFXStack.autoName(sample))
        // Censor's tracking and found faces belong to one clip: left out like when it is remembered
        val censor = ClipFX.factory(FXKind.censor).let { it.copy(censor = it.censorSettings.copy(faces = true, track = true)) }
        val s = SavedFXStack.of("x", listOf(censor, censor, sample[0]))
        assertEquals(listOf(FXKind.censor, FXKind.vhs), s.effects.map { it.kind })   // one of each kind
        assertFalse(s.effects[0].censorSettings.faces)
        assertFalse(s.effects[0].censorSettings.track)
        assertTrue(s.matches(listOf(censor, sample[0])))
        assertFalse(s.matches(listOf(sample[0], censor)))   // another order is another look
        // what works where: a text takes no VHS
        val text = Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 1.0)
        assertEquals(listOf(FXKind.wiggle, FXKind.gaussianBlur), SavedFXStack.of("y", sample).fitting { it.fits(text) }.map { it.kind })
    }

    @Test fun addRenameDelete() {
        val store = FXFavoriteStacks(null)
        assertNull(store.add(emptyList()))
        val a = store.add(sample)!!
        val b = store.add(listOf(sample[2], sample[1]))!!
        assertEquals(listOf(b.id, a.id), store.all.map { it.id })   // the newest first
        assertEquals("Gaussian Blur + Wiggle", store.all[0].name)
        store.rename(a.id, "  Mine  ")
        assertEquals("Mine", store.all[1].name)
        store.rename(a.id, "   ")
        assertEquals("Mine", store.all[1].name)
        store.delete(b.id)
        assertEquals(listOf("Mine"), store.all.map { it.name })
    }

    @Test fun keptInTheFile() {
        val file = java.io.File.createTempFile("fx-stacks", ".json").also { it.delete() }
        try {
            FXFavoriteStacks(file).add(sample)
            val again = FXFavoriteStacks(file)
            assertEquals(1, again.all.size)
            assertEquals(SavedFXStack.cleaned(sample), again.all[0].effects)
        } finally { file.delete() }
    }

    /** iOS applyFXStack: instead of the effects on, what doesn't fit is left out, twice stays the same. */
    @Test fun aStackGoesOnWhatIsPicked() {
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 6.0).withFXs(listOf(ClipFX.factory(FXKind.dadcam)))),
                                    overlays = listOf(Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 1.0))), null)
        val s = SavedFXStack.of("s", sample)
        m.selectedClipID = m.project.clips[0].id
        m.applyFXStack(s)
        assertEquals(sample, m.project.clips[0].fxs)
        val once = m.project
        m.applyFXStack(s)
        assertEquals(once, m.project)
        m.undo()   // one step back: the effect before
        assertEquals(listOf(FXKind.dadcam), m.project.clips[0].fxs.map { it.kind })
        m.selectOverlay(m.project.overlays[0].id)
        m.applyFXStack(s)
        assertEquals(listOf(FXKind.wiggle, FXKind.gaussianBlur), m.project.overlays[0].fxs.map { it.kind })
        m.applyFXStack(SavedFXStack.of("vhs only", listOf(sample[0])))   // nothing of it works on a text
        assertEquals(listOf(FXKind.wiggle, FXKind.gaussianBlur), m.project.overlays[0].fxs.map { it.kind })
    }
}
