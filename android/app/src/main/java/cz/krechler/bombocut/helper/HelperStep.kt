// Ported from Bombocut/Helper/HelperGuides.swift: what a step, a guide and the ids of the controls are.
// The guides themselves are in HelperGuides.kt.
package cz.krechler.bombocut.helper

import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import kotlin.math.max
import kotlin.math.min

/** A place on the screen in dp (iOS points): the numbers in the Helper's rules are the same as on iOS. */
data class HRect(val x: Float, val y: Float, val w: Float, val h: Float) {
    val minX get() = x
    val minY get() = y
    val maxX get() = x + w
    val maxY get() = y + h
    val midX get() = x + w / 2
    val midY get() = y + h / 2

    /** Smaller by this on every side (bigger with a minus). */
    fun inset(d: Float) = HRect(x + d, y + d, w - 2 * d, h - 2 * d)
    fun contains(p: HPoint) = p.x >= minX && p.x < maxX && p.y >= minY && p.y < maxY
    fun intersects(o: HRect) = intersection(o)?.let { it.w > 0 && it.h > 0 } == true

    /** null when they don't touch. */
    fun intersection(o: HRect): HRect? {
        val l = max(minX, o.minX); val t = max(minY, o.minY)
        val r = min(maxX, o.maxX); val b = min(maxY, o.maxY)
        return if (r < l || b < t) null else HRect(l, t, r - l, b - t)
    }

    fun union(o: HRect): HRect {
        val l = min(minX, o.minX); val t = min(minY, o.minY)
        return HRect(l, t, max(maxX, o.maxX) - l, max(maxY, o.maxY) - t)
    }
}

data class HPoint(val x: Float, val y: Float)

/**
 * One step of a guide: what to point at and what to tell the user. The Helper only shows, it never taps.
 *
 * Two kinds of steps:
 * - an action step (`waits`): the user does something (a tap, a gesture, opening or closing a screen). Only
 *   that control takes touches, there is no Next, doing it moves the guide on.
 * - an info step: the user only reads. Next moves on, every touch on the app is caught.
 */
data class HelperStep(
    /** The control to outline (an id from `Modifier.helperAnchor`). null: no pointing, just the card, and the user
     *  works on this screen freely (picking clips in the picker). */
    val anchor: String?,
    /** English key, translated when shown. */
    val text: String,
    val icon: String = "lightbulb",
    /** The step is done by itself once this shows up (the user did it), so the guide moves on.
     *  A step whose `until` is already on screen is skipped. */
    val until: String? = null,
    /** Said instead when the anchor isn't on this screen. */
    val missing: String? = null,
    /** Goes into the text's %@ (an English UI name, translated too), for steps made from the knowledge. */
    val arg: String? = null,
    /** Controls whose tap does this step (null: the anchor itself, when it's a button, see `HelperAnchor.taps`).
     *  An empty list: a step to look at, done with Next. */
    val taps: List<String>? = null,
    /** Going back one step when this shows up again for a while (the user cancelled what the step before
     *  started, e.g. closed the Photos picker without picking). */
    val redo: String? = null,
    /** The screen "Take me there" opens when the user is somewhere else (Settings, Export, a panel). The Helper
     *  never opens it by itself: the user taps the button, that's the step. */
    val go: HelperGo? = null,
    /** Skipped quietly when its control isn't there (a tour: no projects yet, a tool only in Advanced). */
    val optional: Boolean = false,
    /** What the user does with their finger (the ball acts it out). A swipe, pinch or hold makes the step an
     *  action: doing it on the control moves on. null: a tap when the step is done on its control. */
    val gesture: HelperGesture? = null,
    /** Only runs when this is on screen as the step begins (else it's skipped): the editor part of the home tour. */
    val `when`: String? = null,
    /** Done once this is gone (a panel closed, by its check or by itself). */
    val untilGone: String? = null,
    /** While the step's control isn't on screen, this area takes touches so the user can get to it (the
     *  timeline, to scroll to a clip's edge). */
    val seek: String? = null,
    /** The screen the step belongs to, when its anchor doesn't say (`HelperPlace.of`). */
    val on: HelperPlace? = null,
    /** A step to try out: the control takes touches (move a slider, tap a few tiles), Next moves on when the
     *  user is done (Krystof 2026-12-16: guides should go inside the features, not only show them). */
    val tryIt: Boolean = false,
) {
    /** What tapping does this step. */
    val tapTargets: List<String>
        get() = taps ?: if (anchor != null && HelperAnchor.taps(anchor)) listOf(anchor) else emptyList()

    /** A Play step: the reward. Playing doesn't move on, Bombo steps aside and the user watches as often as they
     *  like, a tap on Bombo brings back the bubble with Next (Krystof 2026-12-18). */
    val reward get() = anchor == HelperAnchor.editorPlay

    /** A step inside an open panel: once the user works there, Bombo steps aside so the video stays in view. */
    val inPanel get() = anchor != null && (anchor.startsWith("panel.") || anchor == HelperAnchor.editorPanel)

    /** The step's gesture is something to do, not just shown (a swipe, pinch or hold). */
    val gestureAction get() = gesture != null && gesture != HelperGesture.TAP

    /** An action step: the user does it (a tap, a gesture, something that shows up or goes away), so there is no
     *  Next. Steps that only show something keep Next. */
    val waits get() = until != null || untilGone != null || tapTargets.isNotEmpty() || gestureAction

    /** The screen this step happens on. The card only shows there. */
    val place: HelperPlace get() = on ?: anchor?.let(HelperPlace::of) ?: HelperPlace.ANYWHERE

    /** The text as shown, in the app's language. */
    val display: String get() = if (arg == null) loc(text) else locf(text, loc(arg))

    /** The gesture this step asks for: its own, else a tap when the user does the step on its control. Steps
     *  that only show something have none. */
    val hint: HelperGesture?
        get() = gesture ?: if (anchor != null && (until != null || tapTargets.isNotEmpty() || tryIt)) HelperGesture.TAP else null

    companion object {
        /** First step of every editor guide: skipped when a project is already open. */
        val openProject = HelperStep(HelperAnchor.homeProjects, "Open one of your projects: tap it in the list.",
            icon = "film.stack", until = HelperAnchor.editorTimeline,
            missing = "No project yet? Start one with Photos or Files, then ask me again.")

        /** Select a clip; done once the clip tools show up (Filters is only there for a selected clip). */
        val selectClip = HelperStep(HelperAnchor.editorClips, "Tap a clip on the timeline to select it.",
            icon = "hand.tap", until = HelperAnchor.tool("Filters"))

        /** Nothing selected; done once the main tools are back (Text is only there with nothing selected). */
        val selectNothing = HelperStep(HelperAnchor.editorTimeline, "Tap an empty spot on the timeline, so nothing is selected.",
            icon = "hand.tap", until = HelperAnchor.tool("Text"))

        /** Getting to one of the editor's bottom bars ("clip", "layer"...); `until` is the tool only that bar has
         *  (from the knowledge, checked against the app in CI). */
        fun select(context: String, until: String?): HelperStep? = when (context) {
            "none" -> selectNothing
            "clip" -> selectClip
            "layer" -> HelperStep(HelperAnchor.editorLayers, "Tap a text, picture or video above your clips to select it.", icon = "hand.tap",
                until = until, missing = "No text, picture or video yet. Add one with the + left of your clips.")
            "captions" -> HelperStep(HelperAnchor.editorCaptions, "Tap the captions on the timeline to select them.", icon = "hand.tap",
                until = until, missing = "No captions yet. Make them first with Captions.")
            "sound" -> HelperStep(HelperAnchor.editorSounds, "Tap a sound or song on the timeline to select it.", icon = "hand.tap",
                until = until, missing = "No sound or song yet. Add one with the + left of your clips.")
            "stack" -> HelperStep(HelperAnchor.editorClips, "Tap a group on the timeline to select it.", icon = "hand.tap", until = until)
            "gap" -> HelperStep(HelperAnchor.editorClips, "Tap an empty place on the timeline to select it.", icon = "hand.tap",
                until = until, missing = "No empty place on the timeline now. One is there when a text or GIF starts the video or ends it.")
            "adjustment" -> HelperStep(HelperAnchor.editorLayers, "Tap an adjustment layer on the timeline to select it.", icon = "hand.tap",
                until = until, missing = "No adjustment layer yet. Add one with Adjustment, with nothing selected.")
            else -> null
        }
    }
}

/** The screens a guide step can belong to. */
enum class HelperPlace {
    HOME, EDITOR, SETTINGS, STORAGE, EXPORT,

    /** Another of the app's screens (a picker, About): no step belongs there. */
    OTHER,

    /** The step doesn't care (it has nothing to point at). */
    ANYWHERE;

    /** One of the screens that open over home or the editor. */
    val isSheet get() = this == SETTINGS || this == STORAGE || this == EXPORT || this == OTHER

    companion object {
        /** Where a control lives, from its id. */
        fun of(anchor: String): HelperPlace = when {
            anchor.startsWith("home.") -> HOME
            anchor.startsWith("editor.") || anchor.startsWith("tool.") || anchor.startsWith("panel.") -> EDITOR
            anchor.startsWith("settings.") -> SETTINGS
            anchor.startsWith("storage.") -> STORAGE
            anchor.startsWith("export.") -> EXPORT
            else -> ANYWHERE
        }
    }
}

/** A ready-made walk through one task. Texts are English keys (`loc` translates them). */
data class HelperGuide(
    val id: String,
    val title: String,
    val icon: String,
    /** Extra words people might search with, in English and Czech (matched without accents). */
    val keywords: String = "",
    val steps: List<HelperStep>,
    /** The card has Skip (the tour that opens by itself the first time). */
    val skippable: Boolean = false,
    /** Runs in Bombo's practice project (`HelperSandbox`), not in the user's own: a hands-on walk that needs
     *  clips (two at least for a cut), a song, a selection. Questions and "Show me" stay in the user's project. */
    val practice: Boolean = false,
)

/** A screen the Helper may open by itself when a guide needs it. Never an edit: only what tapping the same
 *  button would open (`HelperRouter` hands it to the home screen or the editor). */
sealed class HelperGo {
    /** Back to the home screen from the editor (the arrow at the top left). */
    data object Home : HelperGo()
    data object Settings : HelperGo()
    data object Storage : HelperGo()
    data object Export : HelperGo()

    /** An editor panel (the editor's own sheet name), opened like its tool in the bottom bar does.
     *  Only while that tool is there (the right thing is selected). */
    data class Panel(val name: String, val tool: String) : HelperGo()

    /** Closes the screen that's open over home or the editor (Settings, Storage, Export), like its Done does. */
    data object CloseSheet : HelperGo()

    /** Opened from the home screen (else from the editor). */
    val fromHome get() = this == Settings || this == Storage
}

/** Anchor ids used by the guides. The controls mark themselves with these (`Modifier.helperAnchor`), the same ids
 *  as on iOS. Tools in the editor's bottom bar mark themselves as "tool." + their English label. */
object HelperAnchor {
    const val homeNew = "home.new"
    const val homePhotos = "home.photos"
    const val homeFiles = "home.files"
    const val homeSettings = "home.settings"
    const val homeHelp = "home.help"
    const val homeProjects = "home.projects"
    const val homeStorage = "home.storage"
    /** Clips are coming in (the import screen): the Helper steps aside. */
    const val homeBusy = "home.busy"
    const val editorBack = "editor.back"
    const val editorExport = "editor.export"
    const val editorHelp = "editor.help"
    const val editorPreview = "editor.preview"
    const val editorPlay = "editor.play"
    const val editorUndo = "editor.undo"
    /** "[ In" and "Out ]" next to Play (nothing selected): export part of the timeline. */
    const val editorRange = "editor.range"
    const val editorTimeline = "editor.timeline"
    const val editorAdd = "editor.add"
    const val editorTools = "editor.tools"
    /** The clips themselves (the main strip), the caption lanes, the row of texts and pictures, the sound row. */
    const val editorClips = "editor.clips"
    const val editorCaptions = "editor.captions"
    const val editorLayers = "editor.layers"
    const val editorSounds = "editor.sounds"
    /** An open editor panel (it covers the tools and the timeline) and its check that closes it. */
    const val editorPanel = "editor.panel"
    const val editorPanelDone = "editor.panel.done"
    /** The right edge (trim handle) of the selected clip. */
    const val editorTrim = "editor.trim"
    /** The red bin that deletes what's selected. */
    const val editorDelete = "editor.delete"
    /** The round transition button on the first cut on screen (nothing selected), and the half button on the
     *  video's start (the way in from black). */
    const val editorCut = "editor.cut"
    const val editorFadeIn = "editor.fadeIn"
    /** Android only: the phone works on what the step before started (captions, tracking). The guide waits for it. */
    const val editorWorking = "editor.working"
    /** Inside screens that open over the app: Settings, Storage, Export. */
    const val settingsMode = "settings.mode"
    const val settingsLanguage = "settings.language"
    const val settingsDone = "settings.done"
    const val settingsICloud = "settings.icloud"
    const val settingsDefaults = "settings.defaults"
    const val settingsSubtitles = "settings.subtitles"
    const val storageTotal = "storage.total"
    const val storageClean = "storage.clean"
    const val storageModels = "storage.models"
    const val storageDone = "storage.done"
    const val exportPresets = "export.presets"
    const val exportStart = "export.start"
    /** The keyframe diamond next to Play, and the same only while a keyframe is under the playhead. */
    const val editorKey = "editor.key"
    const val editorKeyHere = "editor.keyHere"
    /** The selected item has two keyframes or more. */
    const val editorKeyTwo = "editor.keyTwo"
    /** Inside an open editor panel ("panel."): never covered by it. Some only show in a state (`on`), so a
     *  step knows the user did it (a transition is on, a subject is picked, the captions are made). */
    const val panelKeys = "panel.keys"
    const val panelKeyHere = "panel.keyHere"
    const val panelTransitions = "panel.transitions"
    const val panelTransitionOn = "panel.transitionOn"
    const val panelTransitionLength = "panel.transitionLength"
    const val panelAdjustParams = "panel.adjustParams"
    const val panelAdjustSlider = "panel.adjustSlider"
    const val panelAdjustAdvanced = "panel.adjustAdvanced"
    fun panelAdjustTab(i: Int) = "panel.adjustTab$i"
    fun panelAdjustIn(i: Int) = "panel.adjustIn$i"
    const val panelSpeedConstant = "panel.speedConstant"
    const val panelSpeedCurve = "panel.speedCurve"
    fun panelSpeedTab(i: Int) = "panel.speedTab$i"
    const val panelCaptionsLanguage = "panel.captionsLanguage"
    const val panelCaptionsGenerate = "panel.captionsGenerate"
    const val panelCaptionsTabs = "panel.captionsTabs"
    const val panelTrackMethod = "panel.trackMethod"
    const val panelTrackStart = "panel.trackStart"
    const val panelTrackReady = "panel.trackReady"
    const val panelTrackFollow = "panel.trackFollow"
    const val panelPinSelect = "panel.pinSelect"
    const val panelPinFollow = "panel.pinFollow"

    fun tool(label: String) = "tool.${before[label] ?: label}"

    /** The label of the tool an anchor marks. */
    fun label(id: String): String? {
        if (!id.startsWith("tool.")) return null
        val name = id.drop(5)
        return before.entries.firstOrNull { it.value == name }?.key ?: name
    }

    /** A Stack is called Group since 1.6. The tools' anchors keep their names, the ones in Knowledge.json too. */
    private val before = mapOf("Group" to "Stack", "Open group" to "Open stack", "Close group" to "Close stack", "Ungroup" to "Unstack")

    private val buttons = setOf(homePhotos, homeFiles, homeSettings, homeStorage, editorExport, editorPlay, editorBack,
        editorCut, settingsDone, storageDone, exportStart)

    /** Buttons: tapping one is what its step asks for. The rest (the video, the timeline) are only looked at
     *  or used with gestures. */
    fun taps(id: String) = id.startsWith("tool.") || id in buttons

    /** Lives on a screen that opens over the app (Settings, Storage, Export), not on home or in the editor. */
    fun onSheet(id: String) = listOf("settings.", "storage.", "export.").any { id.startsWith(it) }
}
