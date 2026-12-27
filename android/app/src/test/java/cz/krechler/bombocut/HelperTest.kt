package cz.krechler.bombocut

import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.helper.HPoint
import cz.krechler.bombocut.helper.HRect
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.HelperAnswer
import cz.krechler.bombocut.helper.HelperAsk
import cz.krechler.bombocut.helper.HelperBall
import cz.krechler.bombocut.helper.HelperBubbleLayout
import cz.krechler.bombocut.helper.HelperFlow
import cz.krechler.bombocut.helper.HelperGesture
import cz.krechler.bombocut.helper.HelperGo
import cz.krechler.bombocut.helper.HelperGuide
import cz.krechler.bombocut.helper.HelperGuides
import cz.krechler.bombocut.helper.HelperIcons
import cz.krechler.bombocut.helper.HelperKnowledge
import cz.krechler.bombocut.helper.HelperMime
import cz.krechler.bombocut.helper.HelperMimePose
import cz.krechler.bombocut.helper.HelperPlace
import cz.krechler.bombocut.helper.HelperPractice
import cz.krechler.bombocut.helper.HelperSearch
import cz.krechler.bombocut.helper.HelperStep
import cz.krechler.bombocut.helper.HelperTarget
import cz.krechler.bombocut.helper.HelperVoice
import cz.krechler.bombocut.helper.HelperVoiceRules
import cz.krechler.bombocut.helper.HelperWelcome
import cz.krechler.bombocut.helper.murmur
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.max

/** Bombo's search, knowledge and guides (iOS HelperTests, the parts without Apple Intelligence). */
class HelperTest {
    private val catalog = File("../../Bombocut/Localizable.xcstrings")
    private val own = File("src/main/assets/strings-android.json")
    private val cs by lazy { Strings.fromXcstrings(catalog.readText(), "cs") }
    private val csOwn by lazy { Strings.fromXcstrings(own.readText(), "cs") }
    private fun czech(key: String): String = cs.translate(key).takeIf { it != key } ?: csOwn.translate(key)

    @Before fun knowledge() {
        HelperKnowledge.source = { File("../../Bombocut/Helper/Knowledge.json").readText() }
        Defaults.store = MemorySettings()
        HelperGuides.settings = true
    }

    private fun guide(id: String): HelperGuide = HelperGuides.all.first { it.id == id }
    private fun step(id: String, text: String): HelperStep = guide(id).steps.first { it.text.startsWith(text) }

    // MARK: Search

    @Test fun knowledgeLoads() {
        val e = HelperKnowledge.entries
        assertTrue(e.size > 50)
        assertTrue(e.any { it.id == "tool.Speed" && it.context == "clip" })
        assertTrue(e.all { it.text.cs.isNotEmpty() || it.kind == "tool" })
        // nothing about iCloud or an iPad's keyboard
        assertTrue(e.none { "iCloud" in it.text.en || "iPad" in it.text.en })
    }

    @Test fun czechEndingsAndAccents() {
        assertEquals(1.0, HelperSearch.match("zpomalit", "zpomaleni"), 0.0)
        assertEquals(2.0, HelperSearch.match("titulk", "titulky"), 0.0)
        assertEquals(listOf("pridam", "titulky"), HelperSearch.words("Jak přidám TITULKY?"))
    }

    @Test fun guidesSearch() {
        assertEquals("captions", HelperGuides.search("titulky").first().id)
        assertEquals("speed", HelperGuides.search("jak zpomalit video").first().id)
        assertEquals("sound", HelperGuides.search("hudba").first().id)
        assertEquals("cutting", HelperGuides.search("rozdelit klip").first().id)
        assertEquals("cutting", HelperGuides.search("trimovani").first().id)
        assertEquals("transitions", HelperGuides.search("prechody").first().id)
        assertEquals("keyframes", HelperGuides.search("keyframy").first().id)
        assertEquals("tracking", HelperGuides.search("sledovani").first().id)
        assertEquals("welcome", HelperGuides.search("prohlidka uvodni obrazovky").first().id)
        assertEquals(HelperGuides.all.size, HelperGuides.search("").size)
        // an app without the gear doesn't offer a tour of Settings
        assertTrue(HelperGuides.search("nastaveni").any { it.id == "settings" })
        HelperGuides.settings = false
        assertTrue(HelperGuides.search("").none { it.id == "settings" })
        assertTrue(HelperGuides.search("nastaveni").none { it.id == "settings" })
    }

    @Test fun unknownSaysNothing() {
        assertTrue(HelperGuides.search("pizza").isEmpty())
        assertTrue(HelperKnowledge.search("pizza").isEmpty())
    }

    @Test fun knowledgeSearchFindsTools() {
        assertTrue(HelperKnowledge.search("stabilize").any { it.id == "tool.Stabilize" })
        assertTrue(HelperKnowledge.search("stabilizace").any { it.id == "tool.Stabilize" })
        assertTrue(HelperKnowledge.search("chroma key").any { it.kind == "tip" })
    }

    @Test fun showMeGoesThroughTheRightBar() {
        val g = HelperKnowledge.entries.first { it.id == "tool.Fades" }.guide!!
        assertEquals(HelperAnchor.editorTimeline, g.steps.first().until)
        assertEquals("tool.Fades", g.steps[1].until)
        assertEquals("tool.Fades", g.steps.last().anchor)
    }

    @Test fun knowledgeKnowsTheNewTools() {
        val tools = HelperKnowledge.entries.filter { it.kind == "tool" }
        assertTrue(tools.all { it.text.en.isNotEmpty() && it.text.cs.isNotEmpty() })
        assertTrue(tools.any { it.id == "tool.Autotune" })
        assertTrue(tools.any { it.id == "tool.Disable" })
        assertTrue(HelperKnowledge.entries.none { "robo" in it.id })
        // Audio FX is the iPhone's for now: no effect Android doesn't have is ever offered, Autotune is found
        assertTrue(HelperKnowledge.entries.none { it.kind == "effect" || it.anchor == "tool.Audio FX" })
        assertEquals("tool.Autotune", HelperKnowledge.search("autotune").first().id)
        // neither are Replace on a GIF and the color layer
        assertTrue(HelperKnowledge.entries.none { it.id == "tool.Replace" || "color layer" in it.text.en })
        // nor are the blurred video and Ambient in Background
        val background = HelperKnowledge.entries.first { it.id == "tool.Background" }
        assertTrue("blur" !in background.text.en && "Ambient" !in background.text.en && "Záře" !in background.text.cs && background.also == null)
        // nor are Fisheye and Lens distortion
        val effects = HelperKnowledge.entries.first { it.id == "tool.Effects" }.text
        assertTrue("Fisheye" !in effects.en && "Lens distortion" !in effects.en && "Rybí oko" !in effects.cs)
        // nor is a mask of more shapes
        val crop = tools.first { it.id == "tool.Crop" }.text
        assertTrue("joins the mask" !in crop.en && "cross" !in crop.en && "Shrink" !in crop.en && "Zúžit" !in crop.cs && "do masky" !in crop.cs && "Mirror" in crop.en && "Zrcadlit" in crop.cs)
        // nor are the color wheels
        val adjust = tools.first { it.id == "tool.Adjust" }
        assertTrue("wheel" !in adjust.text.en && "koleč" !in adjust.text.cs && "HSL" !in adjust.text.en && adjust.also == null && "own filter" in adjust.text.en)
        // nor is Add in the captions' tools
        assertTrue(tools.none { it.id == "tool.Add" } && tools.any { it.id == "tool.Merge" })
        // nor is the search in Fonts, your own fonts are
        assertTrue(HelperKnowledge.entries.none { "magnifying glass in Fonts" in it.text.en } && HelperKnowledge.entries.any { "your own fonts" in it.text.en })
        // nor are Auto and Manual in Remove silence
        val silence = tools.first { it.id == "tool.Remove silence" }.text
        assertTrue("Manual" !in silence.en && "Ručně" !in silence.cs && "quiet parts" in silence.en)
        // nor is a default color for every GIF
        val gifs = tools.first { it.id == "tool.GIFs" }.text
        assertTrue(gifs.en.endsWith("in any color).") && gifs.cs.endsWith("v jakékoli barvě)."))
        // nor are the words at once and texts with the captions' panel
        val style = tools.first { it.id == "tool.Style" }.text
        assertTrue(style.en.endsWith("animation of the captions.") && style.cs.endsWith("animace titulků."))
        val edit = tools.first { it.id == "tool.Edit" }.text
        assertTrue(edit.en.endsWith("how it moves.") && edit.cs.endsWith("jak se hýbe."))
        assertTrue("Paper Texture lays" in effects.en && "On an adjustment layer" in effects.en)
        assertTrue(HelperKnowledge.entries.none { "have their own keyframes" in it.text.en })
        assertTrue("round button" in tools.first { it.id == "tool.Transition" }.where!!.en)
    }

    /** A Stack is called Group since 1.6. People still type the old name. */
    @Test fun groupIsFoundByItsOldNameToo() {
        for (q in listOf("stack", "group", "seskupit")) assertTrue(q, HelperKnowledge.search(q).any { it.id == "tool.Stack" })
        val e = HelperKnowledge.entries.first { it.id == "tool.Stack" }
        assertEquals("Group", e.title?.en)
        assertEquals(e.anchor, HelperAnchor.tool("Group"))
        assertEquals("Group", e.guide?.steps?.last()?.arg)
    }

    // MARK: Questions

    @Test fun preparedAnswers() {
        assertEquals("captions", HelperAsk.prepared("jak přidám titulky").guide?.id)
        assertEquals("tool.Stabilize", HelperAsk.prepared("stabilizace").guide?.steps?.last()?.anchor)
        val unknown = HelperAsk.prepared("pizza")
        assertFalse(unknown.known)
        assertNull(unknown.guide)
    }

    @Test fun noLongDashes() = assertEquals("Tap Speed, then pick one.", HelperAsk.clean(" Tap Speed \u2014 then pick one. "))

    // MARK: Voice

    @Test fun voiceLocale() {
        assertEquals("cs-CZ", HelperVoiceRules.locale("cs", "US"))
        assertEquals("en-GB", HelperVoiceRules.locale("en", "GB"))
        // a Czech phone with the app in English listens as US English
        assertEquals("en-US", HelperVoiceRules.locale("en", "CZ"))
        assertEquals("en-US", HelperVoiceRules.locale("en", null))
    }

    @Test fun listeningStopsAfterAPause() {
        assertFalse(HelperVoiceRules.shouldStop("how do I", 0.5, 3.0))
        assertTrue(HelperVoiceRules.shouldStop("how do I add music", 2.0, 4.0))
        assertFalse(HelperVoiceRules.shouldStop(" ", 5.0, 5.0))
        assertTrue(HelperVoiceRules.shouldStop("", 9.0, 9.0))
        assertTrue(HelperVoiceRules.shouldStop("and then", 0.2, 31.0))
    }

    @Test fun whatGetsReadOut() {
        assertEquals("Přidat titulky. Ukážu ti to, krok po kroku. Tady.",
            HelperVoiceRules.spoken(HelperAnswer("titulky", title = "Přidat titulky", text = "Ukážu ti to \u2014 krok po kroku.\nTady.")))
        assertEquals("Speed: Select a clip.", HelperVoiceRules.spoken(HelperAnswer("?", title = "Speed:", text = "Select a clip.")))
    }

    @Test fun bestVoice() {
        fun v(id: String, language: String, quality: Int) = HelperVoiceRules.Voice(id, language, quality)
        val voices = listOf(v("cs-low", "cs-CZ", 300), v("cs-high", "cs-CZ", 400), v("gb", "en-GB", 300), v("us", "en-US", 500))
        assertEquals("cs-high", HelperVoiceRules.bestVoice(voices, "cs-CZ"))
        assertEquals("gb", HelperVoiceRules.bestVoice(voices, "en-GB"))
        assertEquals("us", HelperVoiceRules.bestVoice(voices, "en-US"))
        assertNull(HelperVoiceRules.bestVoice(voices, "de-DE"))
    }

    // MARK: Steps

    @Test fun smallButtonsCountAsOnScreen() {
        val screen = HRect(0f, 0f, 390f, 844f)
        val export = HRect(320f, 70f, 60f, 28f)
        assertEquals(export, HelperFlow.visiblePart(export, screen, tool = false))
        // a tool scrolled mostly out of the bar isn't
        assertNull(HelperFlow.visiblePart(HRect(360f, 780f, 66f, 60f), screen, tool = true))
        // a long timeline counts where it's on screen
        assertEquals(390f, HelperFlow.visiblePart(HRect(-500f, 600f, 2000f, 60f), screen, tool = false)?.w)
    }

    @Test fun stepsWithSomethingToDoHaveNoNext() {
        for (g in HelperGuides.all) for (s in g.steps) {
            if (s.anchor?.startsWith("tool.") == true && s.taps == null) assertTrue("${g.id}: ${s.anchor}", s.waits)
            if (s.text.startsWith("Tap ") || s.text.startsWith("Now ") || ". Tap it" in s.text) assertTrue("${g.id}: ${s.text}", s.waits)
            if (s.gestureAction) assertTrue("${g.id}: ${s.text}", s.waits)
        }
        val tour = guide("tour").steps
        assertFalse(tour.first { it.anchor == HelperAnchor.editorPreview }.waits)
        assertFalse("the tour only shows Export", tour.first { it.anchor == HelperAnchor.editorExport }.waits)
        assertTrue(tour.first { it.anchor == HelperAnchor.editorPlay }.waits)
        for (id in listOf("export", "storage", "settings")) assertTrue(id, guide(id).steps.last().waits)
    }

    // MARK: The lock and the screens

    @Test fun actionStepLetsOnlyItsControlThrough() {
        val steps = guide("tour").steps
        val i = steps.indexOfFirst { it.anchor == HelperAnchor.editorPlay }
        val lock = HelperFlow.lock(steps[i], HelperTarget.Rect(HRect(180f, 400f, 40f, 40f)), paused = false, canLeadBack = false)
        assertFalse("the control itself goes to the app", HelperFlow.catches(HPoint(200f, 420f), lock))
        assertTrue("anything else is caught", HelperFlow.catches(HPoint(30f, 700f), lock))
        assertTrue("the swipe back from the edge too", HelperFlow.catches(HPoint(20f, 300f), lock))
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(steps, i, { true }, tapped = false, pointable = true))
        assertEquals(HelperFlow.Move.Done, HelperFlow.check(steps, i, { true }, tapped = true, pointable = true))
    }

    @Test fun infoStepCatchesEverything() {
        val preview = guide("tour").steps.first { it.anchor == HelperAnchor.editorPreview }
        val lock = HelperFlow.lock(preview, HelperTarget.Rect(HRect(0f, 100f, 390f, 400f)), paused = false, canLeadBack = false)
        assertTrue(HelperFlow.catches(HPoint(200f, 300f), lock))
        assertTrue(HelperFlow.catches(HPoint(200f, 700f), lock))
        // the welcome's project list is to look at: tapping a project doesn't open the editor under the tour
        val projects = guide("welcome").steps.first { it.anchor == HelperAnchor.homeProjects }
        assertFalse(projects.waits)
        assertTrue(HelperFlow.catches(HPoint(100f, 500f),
            HelperFlow.lock(projects, HelperTarget.Rect(HRect(0f, 400f, 390f, 300f)), paused = false, canLeadBack = false)))
    }

    @Test fun notOnScreenYetOnlyTheWayThere() {
        val trim = guide("cutting").steps.first { it.anchor == HelperAnchor.editorTrim }
        val lock = HelperFlow.lock(trim, HelperTarget.Missing, paused = false, canLeadBack = false, seek = HRect(0f, 560f, 390f, 140f))
        assertFalse(HelperFlow.catches(HPoint(100f, 600f), lock))
        assertTrue(HelperFlow.catches(HPoint(100f, 200f), lock))
        // an open panel covers the tools: its check closes it
        val speed = guide("speed").steps.first { it.anchor == "tool.Speed" }
        assertFalse(HelperFlow.catches(HPoint(350f, 520f),
            HelperFlow.lock(speed, HelperTarget.Covered(HRect(330f, 500f, 44f, 44f)), paused = false, canLeadBack = false)))
        // a step the user does on their own (picking clips) lets everything through
        assertFalse(HelperFlow.catches(HPoint(10f, 10f),
            HelperFlow.lock(guide("newProject").steps[1], HelperTarget.None, paused = false, canLeadBack = false)))
    }

    @Test fun stepBelongsToItsScreen() {
        val welcome = guide("welcome").steps
        assertEquals(HelperPlace.HOME, welcome.first { it.anchor == HelperAnchor.homeProjects }.place)
        assertEquals(HelperPlace.STORAGE, welcome.first { it.anchor == HelperAnchor.storageTotal }.place)
        assertEquals(HelperPlace.SETTINGS, welcome.first { it.anchor == HelperAnchor.settingsMode }.place)
        assertEquals(HelperPlace.EXPORT, guide("export").steps.last().place)
        assertEquals(HelperPlace.EDITOR, HelperStep.selectClip.place)
        assertEquals(HelperPlace.ANYWHERE, guide("newProject").steps[1].place)

        // the home tour, then the user opens a project: the step is done, the next card is the editor's
        val open = welcome.indexOfFirst { it.text.startsWith("Now open a project") }
        val editor = setOf(HelperAnchor.editorTimeline, HelperAnchor.editorHelp)
        assertEquals(HelperFlow.Move.Done, HelperFlow.check(welcome, open, editor::contains, tapped = false, pointable = false))
        assertEquals(HelperPlace.EDITOR, welcome[HelperFlow.catchUp(welcome, open + 1, editor::contains)].place)
        // no project yet: the tour ends on home, the editor step never shows there
        val home = setOf(HelperAnchor.homeNew, HelperAnchor.homeHelp)
        assertEquals(welcome.size, HelperFlow.catchUp(welcome, open, home::contains))
    }

    @Test fun pausedGuideLeadsBackAndGoesOn() {
        val total = guide("storage").steps[1]
        assertEquals(HelperGo.Storage, HelperFlow.wayBack(total, HelperPlace.HOME))
        assertNull("back where it belongs: no pause", HelperFlow.wayBack(total, HelperPlace.STORAGE))
        assertEquals(HelperGo.CloseSheet, HelperFlow.wayBack(HelperStep.selectClip, HelperPlace.EXPORT))
        assertEquals(HelperGo.CloseSheet, HelperFlow.wayBack(HelperStep.selectClip, HelperPlace.OTHER))
        assertEquals(HelperGo.Home, HelperFlow.wayBack(guide("welcome").steps[0], HelperPlace.EDITOR))
        // nothing to lead back with: the user goes back on their own
        assertNull(HelperFlow.wayBack(HelperStep.selectClip, HelperPlace.HOME))
        val p = HPoint(5f, 5f)
        assertFalse(HelperFlow.catches(p, HelperFlow.lock(HelperStep.selectClip, HelperTarget.None, paused = true, canLeadBack = false)))
        assertTrue(HelperFlow.catches(p, HelperFlow.lock(total, HelperTarget.None, paused = true, canLeadBack = true)))
        // an earlier screen's step (Storage, closed long ago) doesn't pull a later screen's step back
        val w = guide("welcome").steps
        val lang = w.indexOfFirst { it.anchor == HelperAnchor.settingsLanguage }
        val inSettings = setOf(HelperAnchor.settingsDone, HelperAnchor.settingsMode)
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(w, lang, inSettings::contains, tapped = false, pointable = false))
    }

    @Test fun undoneGoesBackToTheLatestStep() {
        val captions = guide("captions").steps
        val text = captions.indexOfFirst { it.anchor == "tool.Text" }
        val selected = setOf(HelperAnchor.editorTimeline, "tool.Style")
        assertEquals(HelperFlow.Move.Back(text - 1), HelperFlow.check(captions, text, selected::contains, tapped = false, pointable = false))

        val look = guide("look").steps
        // on "tap Filters", the user let go of the clip: back to "tap a clip"
        val deselected = setOf(HelperAnchor.editorTimeline, "tool.Text")
        assertEquals(HelperFlow.Move.Back(1), HelperFlow.check(look, 2, deselected::contains, tapped = false, pointable = false))
        // left the editor altogether: back to opening a project
        assertEquals(HelperFlow.Move.Back(0), HelperFlow.check(look, 2, { false }, tapped = false, pointable = false))
        // a tool still there but scrolled away doesn't undo anything
        val still = setOf(HelperAnchor.editorTimeline, "tool.Filters")
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(look, 2, still::contains, tapped = false, pointable = false))
    }

    /** A panel the guide closed itself, or the keyframe it moved off, isn't undone: the last step of Transitions doesn't
     *  start the guide over when the half button is scrolled out of view. */
    @Test fun closingAPanelIsNotUndone() {
        val steps = guide("transitions").steps
        val here = setOf(HelperAnchor.editorTimeline, "tool.Text")
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(steps, steps.lastIndex, here::contains, tapped = false, pointable = false))
        // a control the open panel doesn't have never sends the guide back
        val keys = guide("keyframes").steps
        val diamond = keys.indexOfFirst { it.anchor == HelperAnchor.panelKeys }
        val panel = setOf(HelperAnchor.editorTimeline, HelperAnchor.editorPanel, "tool.Filters")
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(keys, diamond, panel::contains, tapped = false, pointable = false))
        // the user may swipe to it
        val timeline = HRect(0f, 600f, 390f, 160f)
        assertEquals(timeline, HelperFlow.lock(steps.last(), HelperTarget.Missing, paused = false, canLeadBack = false, seek = timeline).open)
    }

    @Test fun panelStepsGoOnWhenThePanelCloses() {
        val steps = guide("speed").steps
        val i = steps.indexOfFirst { it.untilGone == HelperAnchor.editorPanel }
        assertTrue(steps[i].waits)
        val open = setOf(HelperAnchor.editorTimeline, HelperAnchor.editorPanel, "tool.Speed")
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(steps, i, open::contains, tapped = false, pointable = true))
        val closed = open - HelperAnchor.editorPanel
        assertEquals(HelperFlow.Move.Done, HelperFlow.check(steps, i, closed::contains, tapped = false, pointable = false))
    }

    @Test fun scrolledToolBarDoesNotUndoTheSelection() {
        val steps = guide("cutting").steps
        val dup = steps.indexOfFirst { it.anchor == "tool.Duplicate" }
        val select = steps.indexOfFirst { it.until == "tool.Filters" }
        val onScreen = setOf(HelperAnchor.editorTimeline, "tool.Duplicate")
        val inBar = onScreen + "tool.Filters"
        for (i in select + 1..dup)
            assertNotEquals("step $i", HelperFlow.Move.Back(select),
                HelperFlow.check(steps, i, onScreen::contains, tapped = false, pointable = false, has = inBar::contains))
        // really let go of the clip (Filters gone from the bar): back to selecting
        assertEquals(HelperFlow.Move.Back(select),
            HelperFlow.check(steps, dup, onScreen::contains, tapped = false, pointable = false, has = onScreen::contains))
        // a step waiting for a tool that is only scrolled away counts as done
        assertEquals(HelperFlow.Move.Done,
            HelperFlow.check(steps, select, { it == HelperAnchor.editorTimeline }, tapped = false, pointable = true, has = inBar::contains))
    }

    @Test fun tappingTheToolOrSelectingMovesOn() {
        val steps = guide("captions").steps
        val seen = setOf(HelperAnchor.editorTimeline, "tool.Text", "tool.Captions")
        val i = HelperFlow.catchUp(steps, 0, seen::contains)
        assertEquals("tool.Captions", steps[i].anchor)
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(steps, i, seen::contains, tapped = false, pointable = true))
        assertEquals(HelperFlow.Move.Done, HelperFlow.check(steps, i, seen::contains, tapped = true, pointable = true))

        val look = guide("look").steps
        assertEquals(1, HelperFlow.catchUp(look, 0, setOf(HelperAnchor.editorTimeline, "tool.Text")::contains))
        assertEquals(HelperFlow.Move.Done,
            HelperFlow.check(look, 1, setOf(HelperAnchor.editorTimeline, "tool.Filters")::contains, tapped = false, pointable = true))
    }

    @Test fun newProjectWithPhotosOrFiles() {
        val steps = guide("newProject").steps
        assertEquals(setOf(HelperAnchor.homePhotos, HelperAnchor.homeFiles), steps[0].tapTargets.toSet())
        assertEquals(HelperAnchor.editorTimeline, steps.last().until)
        val editor: (String) -> Boolean = { it == HelperAnchor.editorTimeline }
        // the project got made another way: no getting stuck
        assertEquals(HelperFlow.Move.Done, HelperFlow.check(steps, 0, editor, tapped = false, pointable = false, aheadAtStart = false))
        // started from the editor: it says where to go instead of finishing by itself
        assertEquals(HelperFlow.Move.Stay, HelperFlow.check(steps, 0, editor, tapped = false, pointable = false, aheadAtStart = true))
    }

    @Test fun optionalStepWithNothingToShowIsSkipped() {
        val g = guide("welcome").steps
        val i = g.indexOfFirst { it.anchor == HelperAnchor.homeProjects }
        val home = setOf(HelperAnchor.homeHelp, HelperAnchor.homeNew, HelperAnchor.homeStorage, HelperAnchor.homeSettings)
        assertEquals(i + 1, HelperFlow.catchUp(g, i, home::contains))
        assertEquals(i, HelperFlow.catchUp(g, i, (home + HelperAnchor.homeProjects)::contains))
        // a tool further along the bar is there: its step isn't skipped
        val speed = guide("speed").steps
        val freeze = speed.indexOfFirst { it.anchor == "tool.Freeze" }
        assertEquals(freeze, HelperFlow.catchUp(speed, freeze, { false }, { it == "tool.Freeze" }))
        // a normal step whose control isn't here is not skipped at once (the card says where it is)
        val cutting = guide("cutting").steps
        val split = cutting.indexOfFirst { it.anchor == "tool.Split" }
        assertEquals(split, HelperFlow.catchUp(cutting, split, { false }))
    }

    // MARK: Android only: what this app doesn't have

    @Test fun stepsWithoutAControlAreSkipped() {
        val w = guide("welcome").steps
        val home = setOf(HelperAnchor.homeHelp, HelperAnchor.homeNew, HelperAnchor.homeStorage)
        // no Settings on this phone: past the gear, past everything inside
        val gear = w.indexOfFirst { it.anchor == HelperAnchor.homeSettings }
        assertTrue(HelperFlow.notHere(w[gear], home::contains))
        val next = HelperFlow.pastMissing(w, gear)
        assertEquals(HelperPlace.HOME, w[next].place)
        assertTrue(w[next].text.startsWith("Stuck?"))
        // Settings without iCloud: only that one step
        val cloud = w.indexOfFirst { it.anchor == HelperAnchor.settingsICloud }
        assertTrue(HelperFlow.notHere(w[cloud], setOf(HelperAnchor.settingsMode)::contains))
        assertEquals(cloud + 1, HelperFlow.pastMissing(w, cloud))
        // there, only scrolled away: not skipped
        assertFalse(HelperFlow.notHere(w[cloud], { false }, { it == HelperAnchor.settingsICloud }))
        // the user can get there (swipe to the edge, open the panel again): not skipped
        val trim = guide("cutting").steps.first { it.anchor == HelperAnchor.editorTrim }
        assertFalse(HelperFlow.notHere(trim, setOf(HelperAnchor.editorTimeline)::contains))
        val slider = guide("look").steps.first { it.anchor == HelperAnchor.panelAdjustSlider }
        assertFalse(HelperFlow.notHere(slider, setOf(HelperAnchor.editorTimeline)::contains))
        assertTrue(HelperFlow.notHere(slider, setOf(HelperAnchor.editorTimeline, HelperAnchor.editorPanel)::contains))
    }

    // MARK: Notes

    @Test fun notesTellTheTruth() {
        val text = step("captions", "Now a text")
        fun note(s: HelperStep, sc: HelperFlow.Screen) = HelperFlow.missingNote(s, sc)
        assertEquals("Finish typing first, I'll wait right here.", note(text, HelperFlow.Screen(editor = true, keyboard = true)))
        assertEquals("Tap an empty spot on the timeline first, so nothing is selected.", note(text, HelperFlow.Screen(editor = true, pro = false)))
        assertTrue("home screen" in note(guide("newProject").steps[0], HelperFlow.Screen(editor = true)))
        assertEquals("That's in the editor: open a project first.", note(text, HelperFlow.Screen(editor = false)))
        assertEquals("Close this screen first, then I'll carry on.", note(text, HelperFlow.Screen(editor = true, underAnotherScreen = true)))
        assertTrue("home screen" in note(guide("settings").steps[1], HelperFlow.Screen(editor = true)))
        assertEquals("That's in the editor: open a project first.", note(guide("export").steps[3], HelperFlow.Screen(editor = false)))
    }

    @Test fun everyTextIsTranslated() {
        val screens = listOf(HelperFlow.Screen(editor = true, keyboard = true), HelperFlow.Screen(editor = true, underAnotherScreen = true),
            HelperFlow.Screen(editor = false), HelperFlow.Screen(editor = true, pro = false), HelperFlow.Screen(editor = true))
        // words that are the same in Czech have a translation too: look into the catalogs themselves
        val keys = catalog.readText() + own.readText()
        fun known(k: String) = assertTrue(k, czech(k) != k || "\"${k.replace("\"", "\\\"")}\"" in keys)
        for (g in HelperGuides.all) {
            known(g.title)
            for (s in g.steps) {
                known(s.text); s.missing?.let(::known)
                for (sc in screens) known(HelperFlow.missingNote(s, sc))
            }
        }
        for (k in listOf(HelperAsk.dontKnow, "Read answers aloud", "Show me", "Skip", "End the guide", "Bombo's practice project",
            "Try it in my practice project", "Tap me when you're done and we'll carry on.", "I don't know about that yet. Try other words, or pick one of these.",
            "Pick what you want to do and I'll show you, step by step. I only point, you tap.", "Bombo is here to help!")) assertNotEquals(k, k, czech(k))
    }

    /** No text promises what this phone doesn't have (Apple Intelligence, an iPhone). Steps about iCloud are skipped,
     *  they only show where Settings have it. */
    @Test fun nothingApple() {
        for (g in HelperGuides.all) for (s in g.steps) for (t in listOf(s.text, czech(s.text))) {
            assertFalse(t, "iPhone" in t || "Apple" in t || "iPad" in t)
            if (s.anchor != HelperAnchor.settingsICloud) assertFalse(t, "iCloud" in t)
        }
    }

    @Test fun helperIsCalledBombo() {
        assertEquals("Bombo ti poradí", czech("Bombo is here to help!"))
        val hello = guide(HelperWelcome.guide).steps.first().text
        assertTrue("Bombo" in hello && "Bombo" in czech(hello))
        for (g in HelperGuides.all) for (s in g.steps) for (t in listOf(s.text, czech(s.text))) {
            assertFalse(t, "Helper" in t)
            assertFalse(t, "question mark" in t.lowercase() || "otazník" in t)
            assertFalse(t, '\u2014' in t)
        }
    }

    // MARK: First launch and opening screens

    @Test fun welcomeWalksThroughTheMenus() {
        val g = guide("welcome")
        assertTrue(g.skippable)
        assertEquals(g.id, HelperWelcome.guide)
        val storage = g.steps.first { it.anchor == HelperAnchor.homeStorage }
        assertTrue(storage.waits)
        assertEquals(HelperAnchor.storageTotal, storage.until)
        assertTrue(g.steps.any { it.place == HelperPlace.STORAGE && !it.waits })
        assertTrue(g.steps.any { it.anchor == HelperAnchor.storageDone && it.waits })
        val settings = g.steps.first { it.anchor == HelperAnchor.homeSettings }
        assertEquals(listOf(HelperAnchor.homeSettings), settings.tapTargets)
        assertTrue(g.steps.count { it.place == HelperPlace.SETTINGS && !it.waits } > 2)
    }

    @Test fun welcomeComesOnce() {
        assertTrue(HelperWelcome.due)
        HelperWelcome.done()
        assertFalse(HelperWelcome.due)
        // the same keys as on iOS
        assertEquals("helper.welcomed", HelperWelcome.key)
        assertEquals("helperSpeaks", HelperVoice.speaksKey)
    }

    @Test fun takeMeThere() {
        val export = guide("export").steps[1]
        assertEquals(HelperGo.Export, export.go)
        assertEquals(HelperGo.Export, HelperFlow.way(export, HelperFlow.Screen(editor = true)))
        assertNull(HelperFlow.way(export, HelperFlow.Screen(editor = true, keyboard = true)))
        assertNull(HelperFlow.way(export, HelperFlow.Screen(editor = true, underAnotherScreen = true)))
        val settings = guide("settings").steps[0]
        assertEquals(HelperGo.Settings, HelperFlow.way(settings, HelperFlow.Screen(editor = false)))
        assertEquals(HelperGo.Home, HelperFlow.way(settings, HelperFlow.Screen(editor = true)))
        assertEquals(HelperGo.Storage, HelperFlow.way(guide("storage").steps[0], HelperFlow.Screen(editor = false)))
        assertEquals(HelperGo.Home, HelperFlow.way(guide("newProject").steps[0], HelperFlow.Screen(editor = true)))
        val split = guide("cutting").steps.first { it.anchor == "tool.Split" }
        assertNull(HelperFlow.way(split, HelperFlow.Screen(editor = true)))
        assertNull(HelperFlow.way(split, HelperFlow.Screen(editor = false)))
    }

    /** Every screen a guide opens is one that its own button opens, and the step is done once it shows. */
    @Test fun openingIsNeverAnEdit() {
        for (g in HelperGuides.all) for (s in g.steps) {
            val go = s.go ?: continue
            assertEquals(when (go) {
                is HelperGo.Panel -> HelperAnchor.tool(go.tool)
                HelperGo.Export -> HelperAnchor.editorExport
                HelperGo.Settings -> HelperAnchor.homeSettings
                HelperGo.Storage -> HelperAnchor.homeStorage
                else -> error("going home or closing is only a button")
            }, s.anchor)
            assertNotNull(s.text, s.until)
        }
    }

    // MARK: The bubble

    private class Phone(val w: Float, val h: Float, val top: Float, val bottom: Float)
    private val phones = listOf(Phone(360f, 640f, 24f, 0f), Phone(393f, 852f, 59f, 34f), Phone(440f, 956f, 62f, 34f))

    @Test fun bubbleComesOutOfTheBall() {
        for (s in phones) for (card in listOf(110f, 220f)) {
            val targets = listOf(null, HRect(s.w - 90, s.top + 4, 30f, 30f), HRect(10f, s.h - s.bottom - 70, 66f, 60f),
                HRect(0f, s.top + 40, s.w, s.h * 0.75f), HRect(16f, s.h * 0.5f, s.w - 32, 60f))
            for (t in targets) {
                val l = HelperBubbleLayout.make(s.w, s.h, s.top, s.bottom, 328f, card, t)
                val at = "${s.w} $t"
                assertTrue(at, l.bubble.minY >= s.top && l.bubble.maxY <= s.h - s.bottom && l.bubble.minX >= 0 && l.bubble.maxX <= s.w)
                // right next to the ball, the tail between them (or the ball on its corner, short on room)
                val edge = if (l.ballAbove) l.bubble.minY else l.bubble.maxY
                assertEquals(at, if (l.tight) HelperBubbleLayout.tightLift else HelperBubbleLayout.radius + HelperBubbleLayout.tail, abs(l.ball.y - edge), 0.5f)
                assertEquals(at, l.bubble.minX + l.tailX, l.ball.x, 0.5f)
                // small controls stay uncovered
                if (t != null && t.h < 100) assertFalse(at, l.bubble.intersects(t))
            }
        }
        // typing: above the keyboard
        val k = HelperBubbleLayout.make(390f, 844f, 47f, 34f, 340f, 120f, null, keyboardTop = 500f)
        assertTrue(k.bubble.maxY <= 500)
    }

    /** The bubble stays off the control whenever the control leaves room for it anywhere above or below. */
    @Test fun bubbleNeverCoversTheControl() {
        for (s in phones) for (h in 90..240 step 30) for (th in 24..(s.h * 0.5f).toInt() step 22)
            for (y in s.top.toInt()..(s.h - s.bottom).toInt() - th step 17)
                for ((x, w) in listOf(16f to s.w - 32, s.w - 80 to 40f, 10f to 70f)) {
                    val t = HRect(x, y.toFloat(), w, th.toFloat())
                    val l = HelperBubbleLayout.make(s.w, s.h, s.top, s.bottom, 328f, h.toFloat(), t)
                    val clear = HelperBubbleLayout.keepClear(t)
                    val room = max(clear.minY - (s.top + 8), s.h - s.bottom - 8 - clear.maxY) - HelperBubbleLayout.tightGap + HelperBall.pad -
                        HelperBubbleLayout.radius - HelperBubbleLayout.tightLift
                    if (room >= h + 1) assertEquals("${s.w} card $h target $t", 0f, l.covers(t), 0f)
                    assertTrue(l.bubble.minY >= s.top - 0.5f && l.bubble.maxY <= s.h - s.bottom + 0.5f)
                }
    }

    @Test fun cheerWaitIsShort() {
        assertTrue(HelperFlow.cheerWait < 0.5)
        assertTrue(HelperFlow.happyFor >= HelperFlow.cheerWait)
    }

    /** After Play, Bombo's "tap me when you're done" comes after a few seconds, then now and then, never for good. */
    @Test fun murmurComesNowAndThen() {
        for ((t, v) in listOf(0.0 to 0f, 3.0 to 0f, 6.5 to 1f, 12.0 to 0f, 24.5 to 1f)) assertEquals("$t", v, murmur(t), 0.001f)
    }

    // MARK: The practice project

    @Test fun practiceGuides() {
        assertEquals(setOf("tour", "cutting", "transitions", "speed", "captions", "sound", "look", "keyframes", "tracking", "export"),
            HelperGuides.all.filter { it.practice }.map { it.id }.toSet())
        for (e in HelperKnowledge.entries) assertFalse(e.id, e.guide?.practice ?: false)
        for (n in listOf(HelperPractice.clipName(0), HelperPractice.songName, HelperPractice.talkName("cs"))) assertTrue(n.startsWith(HelperPractice.prefix))
        assertFalse(HelperPractice.line("en").isEmpty())
    }

    /** The practice store keeps its project in memory only: no file, no cleanup of the user's media. */
    @Test fun practiceStoreWritesNothing() {
        val root = File.createTempFile("bombo", "").also { it.delete(); it.mkdirs() }
        Paths.docs = root
        Paths.ensure()
        val media = File(Paths.media, "keep.mov").also { it.writeBytes(byteArrayOf(1, 2, 3)); it.setLastModified(System.currentTimeMillis() - 3_600_000) }
        val store = ProjectStore(persist = false)
        val p = Project(name = "practice")
        store.save(p)
        assertEquals(1, store.projects.value.size)
        assertTrue(Paths.projects.listFiles().orEmpty().isEmpty())
        store.cleanupMedia()
        assertTrue(media.exists())
        // the user's store never cleans up the practice clips, it does the file nobody uses
        val clip = File(Paths.media, HelperPractice.clipName(0)).also { it.writeBytes(byteArrayOf(1)); it.setLastModified(media.lastModified()) }
        ProjectStore().cleanupMedia()
        assertTrue(clip.exists())
        root.deleteRecursively()
    }

    @Test fun practiceProject() {
        val clips = (0..2).map { Clip(mediaFile = HelperPractice.clipName(it), sourceDuration = 4.0, inPoint = 0.0, outPoint = 4.0) }
        val p = HelperPractice.project(clips, HelperPractice.songName)
        assertEquals(3, p.clips.size)
        assertEquals(1, p.audio.size)
        assertTrue(p.duration > 10)
        assertTrue(p.audio[0].duration <= p.duration)
        assertTrue(HelperPractice.project(clips, null).audio.isEmpty())
        // a WAV the players know, as long as the song
        val beat = HelperPractice.beat()
        assertEquals(HelperPractice.songLength, beat.size / 44_100.0, 0.01)
        val wav = HelperPractice.wav(beat, 44_100)
        assertEquals("RIFF", String(wav, 0, 4, Charsets.US_ASCII))
        assertEquals(44 + beat.size * 2, wav.size)
    }

    // MARK: The ball acts out gestures

    @Test fun stepsGetTheirGesture() {
        assertEquals(HelperGesture.TAP, HelperStep.selectClip.hint)
        assertEquals(HelperGesture.TAP, step("speed", "Tap Speed").hint)
        assertNull(step("tour", "This is your video").hint)
        assertNull(step("newProject", "Pick your clips").hint)
        assertEquals(HelperGesture.SWIPE, step("cutting", "Swipe the timeline").hint)
        assertEquals(HelperGesture.SWIPE, step("cutting", "The lime edges").hint)
        assertEquals(HelperGesture.HOLD, step("cutting", "To move a clip").hint)
        assertEquals(HelperGesture.PINCH, step("tour", "Pinch").hint)
        val slide = step("cutting", "Slide:")
        assertEquals(HelperAnchor.editorTrim, slide.anchor)
        assertEquals(HelperGesture.HOLD, slide.hint)
        assertTrue(slide.waits)
    }

    @Test fun whatTheBallActsOut() {
        val pinch = step("tour", "Pinch")
        assertEquals(HelperGesture.PINCH, HelperMime.gesture(pinch, offscreen = false, done = false))
        assertNull(HelperMime.gesture(pinch, offscreen = false, done = true))
        // a tool further along the bar: a swipe on the tools
        assertEquals(HelperGesture.SWIPE, HelperMime.gesture(step("speed", "Tap Speed"), offscreen = true, done = false))
        assertNull(HelperMime.gesture(step("tour", "This is your video"), offscreen = false, done = false))
    }

    @Test fun swipeGoesRightToLeftThenLiftsBack() {
        fun pose(t: Double) = HelperMime.pose(HelperGesture.SWIPE, t)
        assertEquals(HelperMimePose(), pose(-0.5))
        assertEquals(0f, pose(0.1).along)
        val mid = pose(0.85)
        assertTrue(mid.along > 0.2f && mid.along < 0.8f && mid.lift == 0f)
        assertEquals(1f, pose(1.4).along)
        assertEquals(1f, pose(2.0).lift)
        assertEquals(0f, pose(2.4).lift)
        assertEquals(mid.along, pose(0.85 + HelperMime.cycle(HelperGesture.SWIPE)).along, 0.001f)
        var last = -1f
        for (i in 0..27) pose(0.35 + i * 0.037).along.let { assertTrue(it >= last); last = it }
    }

    @Test fun pinchAndHold() {
        fun split(t: Double) = HelperMime.pose(HelperGesture.PINCH, t).split
        assertEquals(0f, split(0.2)); assertTrue(split(1.0) > 0.2f); assertEquals(1f, split(1.8)); assertTrue(split(2.5) < 1f); assertEquals(0f, split(3.0))
        fun pressed(g: HelperGesture): Double { val c = HelperMime.cycle(g); return (0 until 1000).sumOf { HelperMime.pose(g, c * it / 1000).press.toDouble() } * c / 1000 }
        assertTrue(pressed(HelperGesture.TAP) in 0.1..0.3)
        assertTrue(pressed(HelperGesture.HOLD) > 0.9)
    }

    @Test fun swipeIsActedOutInRoundsWithARest() {
        val m = HelperMime; val g = HelperGesture.SWIPE
        assertNull(m.round(g, 0.2))
        assertNotNull(m.round(g, m.lead + 0.5))
        assertNull(m.round(g, m.lead + m.cycle(g) + 0.5))
        assertNotNull(m.round(g, m.lead + m.cycle(g) + m.rest + 0.5))
    }

    // MARK: Guides that go inside the features

    @Test fun transitionsTour() {
        val steps = guide("transitions").steps
        val cut = steps.indexOfFirst { it.anchor == HelperAnchor.editorCut }
        assertEquals(listOf(HelperAnchor.editorCut), steps[cut].tapTargets)
        val here = setOf(HelperAnchor.editorTimeline, "tool.Text", HelperAnchor.editorCut)
        assertEquals(HelperFlow.Move.Done, HelperFlow.check(steps, cut, here::contains, tapped = true, pointable = true))
        assertTrue("Advanced" in HelperFlow.missingNote(steps[cut], HelperFlow.Screen(editor = true, pro = false)))
        assertEquals(HelperAnchor.panelTransitionOn, steps[cut + 1].until)
        assertTrue(steps[cut + 2].tryIt && !steps[cut + 2].waits)
        val again = (cut + 1 until steps.size).first { steps[it].until == "tool.Text" }
        assertEquals(HelperAnchor.editorPanel, steps[again - 1].untilGone)
        assertEquals(HelperAnchor.editorFadeIn, steps.last().anchor)
        assertTrue(steps.last().optional)
    }

    @Test fun tryItStepsLetTheControlThroughAndKeepNext() {
        val s = HelperStep(HelperAnchor.panelAdjustSlider, "x", taps = emptyList(), tryIt = true)
        assertFalse(s.waits)
        val r = HRect(10f, 500f, 300f, 40f)
        assertTrue(HelperFlow.showsNext(s, HelperTarget.Rect(r)))
        assertEquals(r, HelperFlow.lock(s, HelperTarget.Rect(r), paused = false, canLeadBack = false).open)
        assertEquals(HelperPlace.EDITOR, s.place)
        assertEquals(HelperGesture.TAP, s.hint)
    }

    @Test fun playIsTheRewardAndPanelsTuck() {
        val plays = HelperGuides.all.flatMap { it.steps }.filter { it.anchor == HelperAnchor.editorPlay }
        assertTrue(plays.isNotEmpty() && plays.all { it.reward && it.waits && !it.inPanel })
        assertTrue(HelperStep(HelperAnchor.panelAdjustSlider, "").inPanel)
        assertTrue(HelperStep(HelperAnchor.editorPanel, "").inPanel)
        assertFalse(HelperStep(HelperAnchor.editorPreview, "").inPanel)
    }

    @Test fun seekStaysOpenOnceTheControlShows() {
        val timeline = HRect(0f, 600f, 390f, 160f); val button = HRect(120f, 650f, 40f, 40f)
        val cut = guide("transitions").steps.first { it.anchor == HelperAnchor.editorCut }
        val lock = HelperFlow.lock(cut, HelperTarget.Rect(button), paused = false, canLeadBack = false, seek = timeline)
        assertFalse(HelperFlow.catches(HPoint(350f, 700f), lock))
        assertFalse(HelperFlow.catches(HPoint(140f, 670f), lock))
        assertTrue(HelperFlow.catches(HPoint(200f, 300f), lock))
    }

    @Test fun keyframesTrackingLookAndCaptions() {
        val keys = guide("keyframes").steps
        val diamonds = keys.filter { it.anchor == HelperAnchor.editorKey }
        assertEquals(2, diamonds.size)
        assertTrue(diamonds.all { it.until == HelperAnchor.editorKeyHere && it.waits })
        assertEquals(2, keys.count { it.untilGone == HelperAnchor.editorKeyHere })
        assertEquals(2, keys.count { it.anchor == HelperAnchor.editorPreview && it.until == HelperAnchor.editorKeyTwo })
        assertTrue(keys.any { it.until == HelperAnchor.tool("Composite") })
        val track = guide("tracking").steps
        assertEquals(2, track.count { it.anchor == HelperAnchor.editorPreview && it.until == HelperAnchor.panelTrackReady })
        assertTrue(track.any { it.anchor == HelperAnchor.panelTrackStart && it.until == HelperAnchor.panelTrackFollow })
        val look = guide("look").steps
        for (i in 0..2) assertTrue("tab $i", look.any { it.until == HelperAnchor.panelAdjustIn(i) })
        assertTrue(guide("captions").steps.any { it.anchor == HelperAnchor.panelCaptionsGenerate && it.until == HelperAnchor.panelCaptionsTabs })
    }

    @Test fun noNextWhileSomethingCoversTheStep() {
        val look = HelperStep(HelperAnchor.storageTotal, "x", taps = emptyList())
        val r = HRect(0f, 0f, 1f, 1f)
        assertTrue(HelperFlow.showsNext(look, HelperTarget.Rect(r)))
        assertFalse(HelperFlow.showsNext(look, HelperTarget.Hidden))
        assertFalse(HelperFlow.showsNext(look, HelperTarget.Covered(r)))
        assertFalse(HelperFlow.showsNext(HelperStep.selectClip, HelperTarget.Rect(r)))
    }

    @Test fun everySymbolHasAnIcon() {
        val used = HelperGuides.all.flatMap { g -> g.steps.map { it.icon } + g.icon } +
            HelperKnowledge.entries.flatMap { e -> listOf(e.icon) + e.guide?.steps.orEmpty().map { it.icon } }
        assertEquals(emptyList<String>(), used.distinct().filter { HelperIcons.find(it) == null })
    }
}

/** Which controls the guides point at that this app doesn't mark (`Modifier.helperAnchor`). A guide goes past such a step
 *  by itself (HelperFlow.notHere). When a control is added, mark it and take it off the list here. */
class HelperAnchorTest {
    /** Not in the app: iCloud (no cloud on Android) and the tracking's Fast / Precise (hidden on the iPhone too). */
    private val missing = setOf("settings.icloud", "panel.trackMethod")
    /** Tools Bombo knows about that have no button in the bar yet ("Show me" goes past them). */
    private val missingTools = emptySet<String>()

    /** Ids of numbered controls (tabs) without the number. */
    private fun bare(id: String) = id.trimEnd { it.isDigit() }

    private fun marked(): Set<String> {
        val ids = HelperAnchor::class.java.declaredFields.filter { it.type == String::class.java }
            .associate { it.isAccessible = true; it.name to it.get(null) as String } +
            mapOf("panelAdjustTab" to "panel.adjustTab", "panelAdjustIn" to "panel.adjustIn", "panelSpeedTab" to "panel.speedTab")
        val out = HashSet<String>()
        File("src/main/java/cz/krechler/bombocut").walk().filter { it.extension == "kt" && it.parentFile.name != "helper" }.forEach { f ->
            for (line in f.readLines()) {
                for (m in Regex("HelperAnchor\\.(\\w+)").findAll(line)) ids[m.groupValues[1]]?.let(out::add)
                val tool = line.indexOf("ToolButton(")
                if (tool >= 0) for (m in Regex("\"([^\"]+)\"").findAll(line.substring(tool))) out += HelperAnchor.tool(m.groupValues[1])
            }
        }
        return out
    }

    @Test fun guidesPointAtControlsThatAreThere() {
        val here = marked()
        val asked = HelperGuides.all.flatMap { g -> g.steps.flatMap { listOfNotNull(it.anchor, it.until, it.untilGone, it.seek) + it.tapTargets } }
        val lost = asked.map(::bare).toSet() - here
        println("Guide anchors without a control: " + lost.sorted())
        assertEquals(missing.sorted(), lost.sorted())
    }

    @Test fun toolsBomboKnowsAreThere() {
        HelperKnowledge.source = { File("../../Bombocut/Helper/Knowledge.json").readText() }
        val here = marked()
        val lost = HelperKnowledge.entries.mapNotNull { it.anchor }.map(::bare).toSet() - here
        println("Tools Bombo knows without a button: " + lost.sorted())
        assertEquals(missingTools.sorted(), lost.sorted())
    }
}
