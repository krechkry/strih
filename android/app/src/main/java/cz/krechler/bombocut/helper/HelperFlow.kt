// Ported from Bombocut/Helper/HelperFlow.swift, plus one Android rule at the end (steps Android can't show).
package cz.krechler.bombocut.helper

import kotlin.math.min

/** What the current step points at. */
sealed class HelperTarget {
    data object None : HelperTarget()

    /** On screen, here. */
    data class Rect(val r: HRect) : HelperTarget()

    /** There, but scrolled out of view (a tool further along the bar). */
    data object Offscreen : HelperTarget()

    /** Under an open editor panel: the ball shows the panel's check (here) instead. */
    data class Covered(val r: HRect) : HelperTarget()

    /** There, but another screen is on top of it (a sheet, a picker). */
    data object Hidden : HelperTarget()

    /** Not on this screen. */
    data object Missing : HelperTarget()

    /** Small moves (a scroll settling) don't count as a new place. */
    fun same(o: HelperTarget): Boolean {
        fun near(a: HRect, b: HRect) = kotlin.math.abs(a.minX - b.minX) < 2 && kotlin.math.abs(a.minY - b.minY) < 2 &&
            kotlin.math.abs(a.w - b.w) < 2 && kotlin.math.abs(a.h - b.h) < 2
        return when {
            this is Rect && o is Rect -> near(r, o.r)
            this is Covered && o is Covered -> near(r, o.r)
            else -> this == o
        }
    }
}

/** How a guide moves on: the rules without the screen, so tests can run them. The Helper feeds them what is on
 *  screen now (`sees`) and what the user just tapped. */
object HelperFlow {
    /** After a done step: the hop starts at once, the next step comes this soon, and the hop goes on while the
     *  ball flies there (side by side, not one after the other). Krystof 2026-12-05: the wait felt long. */
    const val cheerPause = 0.15
    /** How long the next step takes to slide in. */
    const val stepSlide = 0.25
    /** The whole wait from the right tap to the next step's card (under half a second). */
    const val cheerWait = cheerPause + stepSlide
    /** The happy eyes (^ ^) stay a little longer than the wait, while the ball still hops. */
    const val happyFor = 0.6
    /** A step that changes the screen (tapping a project opens the editor): the next step waits this long for
     *  the new screen before the guide says it's on another one. */
    const val settle = 0.8
    /** An earlier step has to look undone this long before the guide goes back to it, and a control Android
     *  doesn't have has to be gone this long before its step is skipped. */
    const val undoneFor = 1.5
    /** The step's `redo` control has to be back this long. */
    const val redoFor = 1.2

    sealed class Move {
        /** Nothing new. */
        data object Stay : Move()
        /** The user did this step: a little cheer, then the next one. */
        data object Done : Move()
        /** The user undid an earlier step (let go of the clip, left the editor): back to that step. */
        data class Back(val to: Int) : Move()
    }

    /** The part of a control that's on screen, null when it isn't (enough of it). */
    fun visiblePart(r: HRect, screen: HRect, tool: Boolean): HRect? {
        val inside = r.intersection(screen) ?: return null
        if (tool) {
            // a tool scrolled mostly out of the bar: the user has to swipe to it
            return if (inside.w >= r.w * 0.6f && inside.h >= r.h * 0.6f) r else null
        }
        // big areas (the timeline, a list) only get outlined where they're on screen; small buttons (Export is
        // 28 points tall) count when most of them is
        val w = min(30f, r.w * 0.6f); val h = min(30f, r.h * 0.6f)
        return if (inside.w >= w && inside.h >= h) inside else null
    }

    /** Where a guide really starts: steps the user has already done are skipped, quietly.
     *  `steps.size` means everything is done already. `has`: the control is there at all (a tool further
     *  along the bar counts), defaults to `sees`. */
    fun catchUp(steps: List<HelperStep>, from: Int, sees: (String) -> Boolean, has: (String) -> Boolean = sees): Int {
        var i = from
        while (i < steps.size && skips(steps[i], sees, has)) i++
        return i
    }

    /** Already done (its `until` is there), an optional step with nothing to show here, or a step that only
     *  runs on a screen that isn't there (`when`). */
    fun skips(s: HelperStep, sees: (String) -> Boolean, has: (String) -> Boolean = sees): Boolean {
        if (s.until != null && present(s.until, sees, has)) return true
        if (s.`when` != null && !sees(s.`when`)) return true
        return s.optional && s.anchor != null && !has(s.anchor)
    }

    /** What a step waits for (`until`) is there: on screen, or a tool only scrolled along the bar. A clip is
     *  still selected when the tool bar is scrolled to its end and Filters is out of view; going by the view
     *  alone sent guides back to "select a clip" over and over (Krystof, 2026-12-04). */
    fun present(id: String, sees: (String) -> Boolean, has: (String) -> Boolean = sees): Boolean =
        sees(id) || (id.startsWith("tool.") && has(id))

    // MARK: Opening screens (the Helper may open a screen, never edit)

    /** The screen "Take me there" opens to get the user to this step, null when it can't (or needn't).
     *  From the editor, home-screen things go home first (the arrow at the top left); the step's own screen
     *  (Settings, Export, a panel) opens from where it lives. */
    fun way(step: HelperStep, screen: Screen): HelperGo? {
        val a = step.anchor ?: ""
        if (screen.keyboard || screen.underAnotherScreen) return null
        val homeThing = a.startsWith("home.") || step.go?.fromHome == true
        if (homeThing && screen.editor) return HelperGo.Home
        val g = step.go ?: return null
        return if (g.fromHome == !screen.editor) g else null
    }

    /** The guide is paused (the user is on another screen than the step's): the way back to the step's
     *  screen, null when the Helper can't take them there. */
    fun wayBack(step: HelperStep, here: HelperPlace): HelperGo? {
        val want = step.place
        if (want == HelperPlace.ANYWHERE || want == here) return null
        // another screen over home or the editor: close it first
        if (here.isSheet) return HelperGo.CloseSheet
        return when {
            here == HelperPlace.EDITOR && (want == HelperPlace.HOME || want == HelperPlace.SETTINGS || want == HelperPlace.STORAGE) -> HelperGo.Home
            here == HelperPlace.HOME && want == HelperPlace.SETTINGS -> HelperGo.Settings
            here == HelperPlace.HOME && want == HelperPlace.STORAGE -> HelperGo.Storage
            here == HelperPlace.EDITOR && want == HelperPlace.EXPORT -> HelperGo.Export
            else -> null
        }
    }

    // MARK: The lock (where touches may go while a step runs)

    /** What the app may get while a step runs: touches inside `open`, or everything when `free`. */
    data class Lock(val open: HRect? = null, val free: Boolean = false)

    /** Only an action step lets its control be touched (and the area to get to it, `seek`, while it's not on
     *  screen); a step to look at catches everything; a step the user does on their own lets everything
     *  through. Paused on another screen: everything is caught when the card can lead back, else the user
     *  finds the way. */
    fun lock(s: HelperStep, target: HelperTarget, paused: Boolean, canLeadBack: Boolean, seek: HRect? = null, tools: HRect? = null): Lock {
        if (paused) return Lock(free = !canLeadBack)
        if (s.anchor == null) return Lock(free = true)
        return when {
            // the area to get to it stays open too: a timeline still gliding must not carry the control away
            // where the user can't stop it or swipe back (Krystof 2026-12-19, the round transition button)
            target is HelperTarget.Rect -> Lock(open = if (s.waits) (seek?.let { target.r.union(it) } ?: target.r) else if (s.tryIt) target.r else null)
            // an open panel covers the control: its check closes it
            target is HelperTarget.Covered -> Lock(open = target.r)
            target == HelperTarget.Offscreen && s.waits -> Lock(open = tools)
            // (an info step only has a `seek` on Android: the user may swipe to what it shows)
            else -> Lock(open = seek)
        }
    }

    /** The Helper catches this touch (it never reaches the app). */
    fun catches(p: HPoint, lock: Lock): Boolean {
        if (lock.open?.inset(-8f)?.contains(p) == true) return false
        return !lock.free
    }

    /** What happens on the current step now. `tapped`: the user tapped one of the step's controls.
     *  `pointable`: the step's control is on screen (when it isn't, an earlier step may have come undone).
     *  `aheadAtStart`: the next step was already done when this one began (then getting there doesn't count).
     *  `has`: the control is there at all (for `untilGone`), defaults to `sees`. */
    fun check(steps: List<HelperStep>, i: Int, sees: (String) -> Boolean, tapped: Boolean, pointable: Boolean,
              aheadAtStart: Boolean = true, has: (String) -> Boolean = sees): Move {
        val s = steps.getOrNull(i) ?: return Move.Stay
        if (tapped && s.tapTargets.isNotEmpty()) return Move.Done
        if (s.until != null && present(s.until, sees, has)) return Move.Done
        if (s.untilGone != null && !has(s.untilGone)) return Move.Done
        // the user got past this step another way (the control is gone, and what the next step waits for is
        // there): it counts as done
        val nextUntil = steps.getOrNull(i + 1)?.until
        if (!pointable && !aheadAtStart && nextUntil != null && present(nextUntil, sees, has)) return Move.Done
        // in an open panel the user is where the step wants them, whatever is missing there
        if (!pointable && !(s.anchor?.startsWith("panel.") == true && sees(HelperAnchor.editorPanel))) {
            // something done earlier on this same screen came undone (the clip isn't selected any more, the
            // editor closed): back to that step. Steps of other screens (Storage, closed long ago) don't count.
            // the latest such step, and the ones right before it that came undone too (left the editor: back
            // to opening a project, not only to selecting a clip)
            // what a later step closed on purpose (the panel's check, moving off a keyframe) isn't undone
            fun closedLater(j: Int, u: String) = (j + 1 until i).any { k ->
                steps[k].untilGone.let { it == u || (it == HelperAnchor.editorPanel && u.startsWith("panel.")) }
            }
            fun undone(j: Int): Boolean {
                val u = steps[j].until
                // a swipe or pinch did the step, with or without its `until`
                if (steps[j].optional || steps[j].gestureAction || u == null || closedLater(j, u)) return false
                return !present(u, sees, has) && HelperPlace.of(u) == s.place
            }
            var j = (0 until i).lastOrNull(::undone)
            if (j != null) {
                while (j!! > 0 && undone(j - 1)) j -= 1
                return Move.Back(j)
            }
        }
        return Move.Stay
    }

    /** An info step shows Next only while its control is really in front of the user: not while another screen
     *  or a panel covers it (the card then says "close this first", and Next would skip what it wants to show). */
    fun showsNext(s: HelperStep, target: HelperTarget): Boolean =
        !s.waits && target !is HelperTarget.Covered && target != HelperTarget.Hidden

    /** The line under the step when its control can't be pointed at: what to do to get there, never a guess. */
    data class Screen(
        /** The editor is open (its timeline is there). */
        val editor: Boolean = false,
        /** The keyboard is up (the user is typing something). */
        val keyboard: Boolean = false,
        /** Advanced mode is on. */
        val pro: Boolean = true,
        /** The control is there, but another screen (a sheet, a picker) is on top of it. */
        val underAnotherScreen: Boolean = false,
    )

    fun missingNote(step: HelperStep, screen: Screen): String {
        if (screen.keyboard) return "Finish typing first, I'll wait right here."
        if (screen.underAnotherScreen) return "Close this screen first, then I'll carry on."
        val a = step.anchor ?: ""
        if ((a.startsWith("home.") || a.startsWith("settings.") || a.startsWith("storage.")) && screen.editor)
            return "That's on the home screen: tap the arrow at the top left to get back to your projects."
        if ((a.startsWith("editor.") || a.startsWith("tool.") || a.startsWith("export.")) && !screen.editor)
            return "That's in the editor: open a project first."
        step.missing?.let { return it }
        if (a.startsWith("tool.")) {
            val entry = HelperKnowledge.entries.firstOrNull { it.kind == "tool" && it.anchor == a }
            if (entry?.pro == true && !screen.pro) return "This tool only shows in Advanced mode (Settings)."
            return when (entry?.context) {
                "clip" -> "Select a clip first: tap it on the timeline."
                "none" -> "Tap an empty spot on the timeline first, so nothing is selected."
                "layer" -> "Select a text, picture or video first: tap it above your clips."
                "captions" -> "Select the captions first: tap them on the timeline."
                "sound" -> "Select a sound first: tap it on the timeline."
                "stack" -> "Select a Stack first: tap it on the timeline."
                "gap" -> "Select an empty place first: tap it on the timeline."
                "adjustment" -> "Select an adjustment layer first: tap it on the timeline."
                else -> "I can't see this tool right now."
            }
        }
        return "I can't see it on this screen."
    }

    // MARK: Android only: steps about something this app doesn't have (iCloud), or doesn't have yet

    /** The step's control isn't here and nothing the user can do brings it: after `undoneFor` seconds its step is
     *  skipped. Not for a step that says what to do to get there (select a clip, swipe to the edge, make a
     *  project), and in a panel only while a panel is open (else "Open the panel again" is the way). */
    fun notHere(s: HelperStep, sees: (String) -> Boolean, has: (String) -> Boolean = sees): Boolean {
        val a = s.anchor ?: return false
        if (has(a) || s.seek != null) return false
        if (a.startsWith("panel.")) return sees(HelperAnchor.editorPanel)
        // New project is only away after the free week, not for good
        return s.missing == null && a != HelperAnchor.homeNew
    }

    /** Past step `i`, whose control isn't here, and past the steps of the screen or the panel it would have opened. */
    fun pastMissing(steps: List<HelperStep>, i: Int): Int {
        var j = i + 1
        val opens = steps[i].until?.let(HelperPlace::of)
        if (opens != null && opens.isSheet) while (j < steps.size && steps[j].place == opens) j++
        else if (steps[i].anchor?.startsWith("tool.") == true)
            while (j < steps.size && (steps[j].inPanel || steps[j].anchor == HelperAnchor.editorPanelDone)) j++
        return j
    }
}
