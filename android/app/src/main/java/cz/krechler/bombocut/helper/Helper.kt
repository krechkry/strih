// Ported from Bombocut/Helper/Helper.swift. Android differences: the overlay is drawn inside the app's own window
// (HelperHost), touches are watched and caught where the window gets them (HelperTouch), and a step whose control
// this app doesn't have is skipped (HelperFlow.notHere).
package cz.krechler.bombocut.helper

import android.os.SystemClock
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Defaults
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Carries a screen the Helper wants opened to the view that can open it (home: Settings, Storage; the
 *  editor: Export, panels, back home). Not kept: a view that comes later never gets an old request. */
object HelperRouter {
    val requests = MutableSharedFlow<HelperGo>(extraBufferCapacity = 4)
    fun go(g: HelperGo) { requests.tryEmit(g) }
}

/** A guide is running: screens turn off what could carry the user away from it (holding a project for its menu). */
object HelperLock {
    var on by mutableStateOf(false)
        internal set
}

/** The first time: the home screen tour opens by itself once. */
object HelperWelcome {
    const val key = "helper.welcomed"
    const val guide = "welcome"
    /** Off for builds driven by a script (MainActivity: a debug build started by adb, not from its icon). */
    var allowed = true
    val due: Boolean get() = allowed && Defaults.store.bool(key) != true
    fun done() = Defaults.store.set(key, true)
}

/** A window of the app the Helper can draw in: the main one, or a full-screen dialog (Storage, Settings). */
class HelperWindow(val view: View, val dialog: Boolean, val close: (() -> Unit)?)

/**
 * The Helper: the help button opens it, it walks the user through a task step by step and points at the
 * real controls with a little lime ball. It only shows, it never taps for the user.
 */
object Helper {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /** Seconds, for everything that is timed here. */
    fun now(): Double = SystemClock.uptimeMillis() / 1000.0
    private const val never = -1e6

    /** The list of guides with the search field. */
    var panelOpen by mutableStateOf(false); private set
    var guide by mutableStateOf<HelperGuide?>(null); private set
    var stepIndex by mutableStateOf(0); private set
    /** Where the current step points, refreshed a few times a second. */
    var target by mutableStateOf<HelperTarget>(HelperTarget.None); private set
    /** The overlay is on screen (stays a moment after closing, while the ball flies off). */
    var shown by mutableStateOf(false); private set
    var query by mutableStateOf("")
    /** Questions asked and their answers, oldest first (cleared when the Helper closes). */
    var answers by mutableStateOf<List<HelperAnswer>>(emptyList()); private set

    /** The step card (dp on the screen): it takes touches while a guide runs, everything else goes to the app. */
    var cardRect: HRect? = null
    /** Bombo's seat in the list's header (the ball sits there, bouncing, while the list is open). */
    var panelSeat: HPoint? = null
    /** Where the ball came from and goes back to (the help button that opened it). */
    var home: HPoint? = null; private set
    /** Goes up each time the Helper comes on screen, so the ball knows to start again from the button. */
    var appearance = 0; private set
    /** The step was just done: a little hop before the next one. */
    var cheering by mutableStateOf(false); private set
    var cheerStart = never; private set
    /** A tap the Helper didn't let through (not what it shows): the ball shakes its head. */
    var nudgedAt = never; private set
    /** Top of the keyboard while it's up: the card stays above it. */
    var keyboardTop by mutableStateOf<Float?>(null)
    /** Something of the system's is on top (the photo picker, a menu, a question): the Helper steps aside. */
    var systemUp by mutableStateOf(false); private set
    /** The user is on another screen than the step's (the step's card never shows there). */
    var offScreen by mutableStateOf(false); private set
    var place by mutableStateOf(HelperPlace.HOME); private set
    /** Bombo stepped aside: no bubble, no dimming, he floats out of the video's way. After Play the user watches
     *  what they made, as often as they like; in a panel the user picks and tries things with the video in view
     *  (Krystof 2026-12-18). A tap on him brings the bubble back. */
    var tucked by mutableStateOf(false); private set
    var tuckedAt = never; private set
    /** The user played the video on a Play step: its bubble now has Next (playing doesn't move on by itself). */
    var played by mutableStateOf(false); private set
    /** Where Bombo floats while tucked: a tap there brings the bubble back. */
    var tuckRect: HRect? = null
    /** After Play, with Bombo aside: the whole editor is the user's until they tap him (Krystof 2026-12-19). */
    private val roaming get() = tucked && played

    /** The guide waits on another screen (not while cheering, when the screen changes by the step itself). */
    val paused get() = offScreen && !cheering

    /** Where touches may go to the app while a guide runs, and whether they may go anywhere. */
    private var lock = HelperFlow.Lock()
    private var revealedAt = never
    /** Taps here do the current step. */
    private var tapRects: List<HRect> = emptyList()
    private var redoSince: Double? = null
    private var aheadAtStart = true
    private var undoneSince: Double? = null
    /** Since when the step's control has been one this app doesn't have (`HelperFlow.notHere`). */
    private var notHereSince: Double? = null
    /** It never showed up since the step began: no card for it, the ball waits a moment and goes on. */
    var passing by mutableStateOf(false); private set
    private var seenControl = false
    private var unfocusedSince: Double? = null
    /** When the current step began. */
    var stepStart = 0.0; private set
    /** The user already did the step's swipe, pinch or hold: the ball stops acting it out. */
    var gestured by mutableStateOf(false); private set
    /** The step whose gesture the user did, done once they let go. */
    private var gestureDone: Int? = null
    private var settleUntil = never
    private val settling get() = now() < settleUntil

    private var cheerJob: Job? = null
    private var poll: Job? = null
    private var hide: Job? = null

    val active get() = panelOpen || guide != null
    val step: HelperStep? get() = guide?.steps?.getOrNull(stepIndex)

    // MARK: The app's windows

    private val windows = mutableListOf<HelperWindow>()
    /** The window on top: the overlay is drawn there. */
    var top by mutableStateOf<HelperWindow?>(null); private set

    fun attach(w: HelperWindow) { windows += w; top = windows.last() }
    fun detach(w: HelperWindow) { windows -= w; top = windows.lastOrNull() }

    /** The app's screen in dp (the whole of it, under the bars too). */
    val screen: HRect
        get() {
            val v = windows.firstOrNull()?.view ?: return HRect(0f, 0f, 360f, 800f)
            val d = v.resources.displayMetrics.density
            return HRect(0f, 0f, v.rootView.width / d, v.rootView.height / d)
        }

    private val exportUp get() = has(HelperAnchor.exportStart)
    /** Nothing is open over the app's main screen (home or the editor). */
    private val mainOnTop get() = top?.dialog == false && !exportUp
    private val sheetOnTop get() = top?.dialog == true || exportUp

    // MARK: Opening and closing

    fun open(from: String? = null) {
        home = from?.let(HelperAnchors::rect)?.let { HPoint(it.midX, it.midY) }
        show()
        guide = null
        HelperVoice.check()
        panelOpen = true
    }

    /** The question in the field gets the ready-made answer from the help, read out loud when that's on. */
    fun ask() {
        val q = query.trim()
        if (q.isEmpty()) return
        query = ""
        val a = HelperAsk.prepared(q)
        answers = (answers + a).takeLast(6)
        HelperVoice.say(a)
    }

    /** The mic button: listens, the words show in the field as they come, and after a pause the question goes
     *  the same way as a typed one. Tapped while listening: sends what was heard. */
    fun listen() {
        if (HelperVoice.listening) { HelperVoice.stopListening(send = true); return }
        HelperVoice.listen(heard = { query = it }) { text -> if (panelOpen) { query = text; ask() } }
    }

    /** Starts a guide. A hands-on one (`HelperGuide.practice`) runs in Bombo's practice project, so it never
     *  gets stuck on what the user's project lacks; `practice` false keeps it in the user's own project
     *  ("Show me" from a question or the help, which only shows where something is). */
    fun start(g: HelperGuide, practice: Boolean = true) {
        HelperVoice.quiet()
        show()
        query = ""
        cheerJob?.cancel()
        cheering = false
        val wants = g.practice && practice
        if (wants && HelperSandbox.phase != HelperSandbox.Phase.ON) {
            // the list goes, a curtain grows out of Bombo, and the guide begins in the practice project
            val from = if (panelOpen) panelSeat ?: home else home
            guide = null
            panelOpen = false
            HelperSandbox.enter(from) { begin(g) }
            return
        }
        if (!wants && HelperSandbox.active) {
            // a guide for the user's own project: out of the practice first
            guide = null
            panelOpen = false
            HelperSandbox.leave()
            scope.launch { delay(1400); begin(g) }
            return
        }
        begin(g)
    }

    private fun begin(g: HelperGuide) {
        show()
        cheerJob?.cancel()
        cheering = false
        guide = g
        stepIndex = 0
        HelperLock.on = true
        panelOpen = false
        enter(0)
    }

    /** Next on the card (steps the user only looks at). */
    fun next() { if (guide != null && !cheering) enter(stepIndex + 1) }

    fun back() {
        val j = backIndex ?: return
        if (cheering) return
        stepIndex = j
        began()
        refresh()
    }

    /** Back goes to the step before when it's one to look at on this same screen (an action can't be undone
     *  by going back, and the card never leads to another screen). */
    val backIndex: Int?
        get() {
            val g = guide ?: return null
            val s = step ?: return null
            var j = stepIndex - 1
            while (j >= 0 && HelperFlow.skips(g.steps[j], ::sees, ::has)) j--
            return j.takeIf { it >= 0 && !g.steps[it].waits && g.steps[it].place == s.place }
        }

    /** Goes to step `i`, quietly past the ones the user has already done; past the end the guide is finished. */
    private fun enter(i: Int) {
        val g = guide ?: return
        val j = HelperFlow.catchUp(g.steps, i, ::sees, ::has)
        if (j >= g.steps.size) { close(finished = true); return }
        stepIndex = j
        began()
        refresh()
    }

    /** A step begins: remember what's already done after it. */
    private fun began() {
        gestureDone = null
        redoSince = null; undoneSince = null; notHereSince = null
        passing = false; seenControl = false
        stepStart = now()
        gestured = false
        played = false
        tucked = false
        val u = guide?.steps?.getOrNull(stepIndex + 1)?.until
        aheadAtStart = u == null || HelperFlow.present(u, ::sees, ::has)
    }

    /** The user did the step: the ball hops for joy and the guide moves on right away, the hop goes on while
     *  the ball flies to the next step (`HelperFlow.cheerWait`, under half a second). */
    private fun complete() {
        val g = guide ?: return
        if (cheering) return
        cheerStart = now()
        cheering = true
        buzz(HapticFeedbackConstants.CONFIRM)
        val from = stepIndex
        cheerJob?.cancel()
        cheerJob = scope.launch {
            delay((HelperFlow.cheerPause * 1000).toLong())
            // the screen or the panel this step opened may need a moment longer to come (a slow phone): the next
            // step, when it's one that may be skipped, isn't skipped before that
            var waited = 0
            while (waited < 700 && comingUp(g.steps.getOrNull(from + 1))) { delay(50); waited += 50 }
            if (guide?.id != g.id || stepIndex != from) return@launch
            cheering = false
            settleUntil = now() + HelperFlow.settle
            enter(from + 1)
        }
    }

    private fun comingUp(s: HelperStep?): Boolean {
        val a = s?.anchor ?: return false
        return s.optional && !has(a) && (s.inPanel || HelperAnchor.onSheet(a)) && s.until?.let { !HelperFlow.present(it, ::sees, ::has) } != false
    }

    /** A tap somewhere in the app (seen, never taken): when it's on what the step asks for, the step is done. */
    fun tapped(p: HPoint) {
        val s = step ?: return
        if (cheering || systemUp) return
        if (tapRects.any { it.inset(-6f).contains(p) }) {
            // Play is the reward: Bombo steps aside and lets the user watch, the guide waits for a tap on him
            if (s.reward) { played = true; tuck() } else complete()
            return
        }
        worked(p)
    }

    /** The user works in the panel the step shows (picks a filter, drags a slider): Bombo steps aside so the
     *  video stays in view. The step still moves on the usual way when it's done. */
    private fun worked(p: HPoint) {
        val s = step ?: return
        val open = lock.open ?: return
        if (tucked || !s.inPanel || !open.inset(-8f).contains(p) || visibleRect(HelperAnchor.editorPanel) == null) return
        tuck()
    }

    private fun tuck() { tuckedAt = now(); tucked = true }

    /** A tap on Bombo while he's aside: the bubble comes back (after Play, with Next). */
    fun untuck() { tucked = false }

    /** A swipe, pinch or hold in the app (seen, never taken): on what the ball shows, it stops acting it out.
     *  When that gesture is what the step asks for, the step is done. */
    fun gestured(g: HelperGesture, p: HPoint) {
        val s = step ?: return
        if (cheering) return
        worked(p)
        // on the control itself (the lock may open more: the timeline around a clip's edge)
        val rect = target as? HelperTarget.Rect
        val on = rect?.r ?: lock.open ?: return
        if (gestured || !on.inset(-8f).contains(p)) return
        val off = target == HelperTarget.Offscreen
        if (HelperMime.gesture(s, offscreen = off, done = false) != g) return
        gestured = true
        // done once the fingers come off the screen, not mid-gesture
        if (!off && s.gestureAction && rect != null) if (HelperTouch.touching) gestureDone = stepIndex else complete()
    }

    /** The last finger came off the screen: a gesture step done meanwhile moves on now, and the screen is
     *  checked again right away (what the drag made counts now). */
    fun released() {
        if (guide == null || cheering) { gestureDone = null; return }
        gestureDone?.let { i -> gestureDone = null; if (i == stepIndex) { complete(); return } }
        refresh()
    }

    /** `finished`: the guide got to its end (the practice says well done on the way out). */
    fun close(finished: Boolean = false) {
        val practising = HelperSandbox.active
        if (practising) HelperSandbox.leave(done = finished)
        HelperVoice.quiet()
        cheerJob?.cancel()
        cheering = false
        lock = HelperFlow.Lock()
        tapRects = emptyList()
        HelperLock.on = false
        offScreen = false
        tucked = false
        panelOpen = false
        guide = null
        target = HelperTarget.None
        query = ""
        answers = emptyList()
        hide?.cancel()
        hide = scope.launch {
            // the ball flies home and fades first (the practice's curtain goes first)
            delay(if (practising) 2300 else 700)
            if (active) return@launch
            shown = false
            poll?.cancel()
        }
    }

    // MARK: Touches

    /** The Helper's own things on the screen: its card, Bombo while he's aside, the whole screen with the list open. */
    fun owns(p: HPoint): Boolean = when {
        panelOpen -> true
        guide == null || systemUp -> false
        tucked -> tuckRect?.inset(-10f)?.contains(p) == true
        else -> cardRect?.inset(-6f)?.contains(p) == true
    }

    /** While a guide runs, only the control of an action step goes through to the app; every other touch is caught,
     *  so nothing can change the screen under the guide. A step the user does on their own (picking clips) lets
     *  everything through, and so does a pause the Helper can't lead back from. */
    fun catches(p: HPoint): Boolean {
        // the curtain in or out of the practice project: nothing gets through
        val practice = HelperSandbox.phase
        if (practice == HelperSandbox.Phase.ENTERING || practice == HelperSandbox.Phase.LEAVING) return true
        if (guide == null || systemUp) return false
        // cheering, or waiting for the screen the step just opened: nothing gets through, no head shake
        if (cheering || (settling && lock.open == null && !lock.free)) return true
        if (!HelperFlow.catches(p, lock)) return false
        if (now() - nudgedAt > 0.5) {
            nudgedAt = now()
            buzz(HapticFeedbackConstants.CLOCK_TICK)
        }
        return true
    }

    private fun buzz(kind: Int) { top?.view?.performHapticFeedback(kind) }

    // MARK: Following the screen

    /** The anchor's rect when it's on screen (at least mostly; tools scrolled out of the bar don't count). */
    fun visibleRect(id: String): HRect? {
        var r = HelperAnchors.rect(id) ?: return null
        // clips and sounds scrolled under the add column on the left: outline only the part you see
        if (id == HelperAnchor.editorClips || id == HelperAnchor.editorSounds) {
            val add = HelperAnchors.rect(HelperAnchor.editorAdd)
            if (add != null && r.minX < add.maxX && r.maxX > add.maxX + 40) r = HRect(add.maxX, r.minY, r.maxX - add.maxX, r.h)
        }
        // a control inside a panel that's scrolled out of the panel (under the video) isn't in view: the panel
        // scrolls to it (the keyframe bar floats above the panel, it's no part of it)
        if (id.startsWith("panel.") && id != HelperAnchor.panelKeys && id != HelperAnchor.panelKeyHere) {
            HelperAnchors.rect(HelperAnchor.editorPanel)?.let { panel ->
                val inside = r.intersection(panel) ?: return null
                if (inside.h < minOf(20f, r.h * 0.6f)) return null
                r = inside
            }
        }
        val tool = id.startsWith("tool.")
        // a tool under the red bin at the bar's right end isn't really in view (the bar scrolls it out)
        if (tool) HelperAnchors.rect(HelperAnchor.editorDelete)?.let { bin ->
            r.intersection(bin)?.let { if (it.w * it.h > r.w * r.h * 0.3f) return null }
        }
        return HelperFlow.visiblePart(r, screen, tool)
    }

    /** On screen now (for `until`: what the user did shows, even under a panel). */
    private fun sees(id: String) = visibleRect(id) != null

    /** There at all, maybe scrolled out of view (a tool further along the bar, a row further down Settings). */
    private fun has(id: String) = HelperAnchors.rect(id) != null

    /** Which screen the user is on: home, the editor, or one of the screens over them. */
    private fun placeNow(): HelperPlace = when {
        mainOnTop -> if (has(HelperAnchor.editorTimeline)) HelperPlace.EDITOR else HelperPlace.HOME
        has(HelperAnchor.settingsDone) -> HelperPlace.SETTINGS
        has(HelperAnchor.storageDone) -> HelperPlace.STORAGE
        exportUp -> HelperPlace.EXPORT
        else -> HelperPlace.OTHER
    }

    /** Where the step's control is for the user: on top, under an editor panel, under another screen, or not here. */
    private fun pointing(s: HelperStep): HelperTarget {
        val a = s.anchor ?: return HelperTarget.None
        val panel = visibleRect(HelperAnchor.editorPanel)
        val raw = HelperAnchors.rect(a)
        val sheet = HelperAnchor.onSheet(a)
        if (!sheet && panel != null && raw != null && a != HelperAnchor.editorPanelDone && a != HelperAnchor.editorPanel &&
            !a.startsWith("panel.") && (a.startsWith("tool.") || raw.maxY > panel.minY + 4)) {
            // an open panel covers the tools and the timeline: first close it (its check)
            return visibleRect(HelperAnchor.editorPanelDone)?.let { HelperTarget.Covered(it) } ?: HelperTarget.Hidden
        }
        val r = visibleRect(a) ?: return if (a.startsWith("tool.") && raw != null) HelperTarget.Offscreen else HelperTarget.Missing
        return if (if (sheet) sheetOnTop else mainOnTop) HelperTarget.Rect(r) else HelperTarget.Hidden
    }

    /** Something of the system's took the app's window: the photo picker, a menu, a question. A moment without the
     *  focus (a dialog of ours opening or closing) doesn't count. */
    private fun systemOnTop(): Boolean {
        val v = top?.view ?: return false
        if (v.hasWindowFocus()) { unfocusedSince = null; return false }
        val since = unfocusedSince ?: now().also { unfocusedSince = it }
        return now() - since > 0.3
    }

    /** Follows the screen a few times a second: what the step shows, whether the user did it, or undid an
     *  earlier step, and whether the user is still on the step's screen. */
    private fun refresh() {
        val g = guide
        if (g == null || stepIndex >= g.steps.size) {
            target = HelperTarget.None
            lock = HelperFlow.Lock(); tapRects = emptyList()
            return
        }
        // a system screen on top, or clips coming in: the Helper steps aside and waits
        val up = systemOnTop() || sees(HelperAnchor.homeBusy)
        systemUp = up
        val here = placeNow()
        place = here
        if (cheering) {
            // the step itself may change the screen (tapping a project opens the editor): its card goes
            offScreen = g.steps[stepIndex].place != HelperPlace.ANYWHERE && g.steps[stepIndex].place != here
            return
        }
        var s = g.steps[stepIndex]
        var new = pointing(s)
        val pointable = new is HelperTarget.Rect || new is HelperTarget.Covered || new == HelperTarget.None
        val move = if (roaming) HelperFlow.Move.Stay
                   else HelperFlow.check(g.steps, stepIndex, ::sees, tapped = false, pointable = pointable, aheadAtStart = aheadAtStart, has = ::has)
        when (move) {
            // a drag or pinch on the video makes what the step waits for while the fingers are still down:
            // the next step comes once the user lets go (Krystof 2026-12-19: Bombo jumped on mid-drag)
            HelperFlow.Move.Done -> if (!HelperTouch.touching) { complete(); return }
            // while tracking or captions are being made the picking is over: nothing came undone
            is HelperFlow.Move.Back -> if (has(HelperAnchor.editorWorking)) undoneSince = null else {
                // only when it stays undone for a moment: a tool bar redrawing, a drag in progress or a panel
                // sliding away must not throw the guide back (and then forward, round and round)
                val since = undoneSince ?: now().also { undoneSince = it }
                if (now() - since > HelperFlow.undoneFor) {
                    undoneSince = null
                    stepIndex = move.to
                    began()
                    s = g.steps[move.to]
                    new = pointing(s)
                }
            }
            HelperFlow.Move.Stay -> undoneSince = null
        }
        // the user cancelled what the step before started (closed the picker): back to it after a moment
        if (!roaming && s.redo != null && stepIndex > 0 && !up && keyboardTop == null && sees(s.redo) && mainOnTop) {
            val since = redoSince ?: now().also { redoSince = it }
            if (now() - since > HelperFlow.redoFor) {
                stepIndex -= 1
                began()
                refresh()
                return
            }
        } else redoSince = null

        // the step belongs to another screen: the guide pauses (no card of another screen, ever)
        val off = s.place != HelperPlace.ANYWHERE && s.place != here
        // this app has no such control (yet), nothing to do about it: after a moment on to the next step
        if (s.anchor?.let(::has) == true) seenControl = true
        if (!off && !up && keyboardTop == null && !g.id.startsWith("kb.") && move == HelperFlow.Move.Stay &&
            HelperFlow.notHere(s, ::sees, ::has)) {
            // captions or tracking are being made: the step waits, with no card asking for a button that isn't here
            val working = has(HelperAnchor.editorWorking)
            val since = (if (working) null else notHereSince) ?: now().also { notHereSince = it }
            passing = !seenControl
            if (!working && now() - since > if (passing) HelperFlow.settle else HelperFlow.undoneFor) {
                enter(HelperFlow.pastMissing(g.steps, stepIndex))
                return
            }
        } else { notHereSince = null; passing = false }
        // the step itself is still changing the screen: wait for it a moment, no "another screen" bubble
        if (off && !offScreen && settling) {
            target = HelperTarget.None
            lock = HelperFlow.Lock(); tapRects = emptyList()
            return
        }
        offScreen = off
        if (off) {
            // the card leads back when it can; when it can't, the user finds the way and the guide goes on there
            lock = HelperFlow.lock(s, HelperTarget.None, paused = true, canLeadBack = HelperFlow.wayBack(s, here) != null)
            tapRects = emptyList()
            target = HelperTarget.None
            return
        }
        // a control further along the bar or down the list (or scrolled out of a panel): it scrolls to it
        val away = new == HelperTarget.Missing || new == HelperTarget.Offscreen
        if (s.anchor != null && has(s.anchor) && if (away) now() - revealedAt > 0.8 else revealedAt < stepStart && cutOff(s.anchor)) {
            revealedAt = now()
            HelperAnchors.reveal(s.anchor)
        }
        val l = HelperFlow.lock(s, new, paused = false, canLeadBack = false, seek = s.seek?.let(::visibleRect), tools = visibleRect(HelperAnchor.editorTools))
        lock = if (roaming) l.copy(free = true) else l
        tapRects = (new as? HelperTarget.Rect)?.let { t -> s.tapTargets.mapNotNull { if (it == s.anchor) t.r else visibleRect(it) } } ?: emptyList()
        if (!new.same(target)) target = new
    }

    /** A tool at the bar's edge, a part of it scrolled out. */
    private fun cutOff(id: String): Boolean {
        if (!id.startsWith("tool.")) return false
        val r = HelperAnchors.rect(id) ?: return false
        val bar = HelperAnchors.rect(HelperAnchor.editorTools) ?: return false
        return r.minX < bar.minX - 2 || r.maxX > bar.maxX + 2
    }

    /** What the rules need to know about the screen now. */
    private fun screenNow(under: Boolean = false) = HelperFlow.Screen(
        editor = has(HelperAnchor.editorTimeline), keyboard = keyboardTop != null, pro = advanced(), underAnotherScreen = under)

    /** Advanced mode is on (Settings > Interface). Android shows every tool until it has the switch. */
    var advanced: () -> Boolean = { true }

    /** "Take me there" on the card: the screen the Helper can open when the step's control isn't here, or the
     *  way back to the step's screen while the guide is paused. */
    fun way(s: HelperStep): HelperGo? = when {
        offScreen -> HelperFlow.wayBack(s, place)
        target == HelperTarget.Missing || target == HelperTarget.Offscreen -> HelperFlow.way(s, screenNow())
        else -> null
    }

    fun takeThere() {
        val g = step?.let(::way) ?: return
        if (cheering) return
        // like the screen's own Done: the screen on top closes
        val close = top?.close
        if (g == HelperGo.CloseSheet && close != null) close() else HelperRouter.go(g)
    }

    // MARK: The first time

    /** The first time the app opens, the home screen tour starts by itself. Waits until nothing is open over home. */
    suspend fun welcomeIfDue() {
        if (!HelperWelcome.due) return
        delay(1200)
        repeat(240) {
            if (!HelperWelcome.due) return
            if (!active && mainOnTop && !systemOnTop() && keyboardTop == null && has(HelperAnchor.homeNew) && !has(HelperAnchor.homeBusy)) {
                val g = HelperGuides.all.first { it.id == HelperWelcome.guide }
                HelperWelcome.done()
                home = HelperAnchors.rect(HelperAnchor.homeHelp)?.let { HPoint(it.midX, it.midY) }
                start(g)
                return
            }
            delay(500)
        }
    }

    /** The step's control is there, only further along the timeline: the timeline, to swipe. */
    fun further(s: HelperStep): HRect? =
        if (target == HelperTarget.Missing && mainOnTop && s.seek != null && s.anchor != null && has(s.anchor)) visibleRect(s.seek) else null

    /** The line under the step when the ball can't point at its control. */
    fun note(s: HelperStep): String? = when (target) {
        HelperTarget.Offscreen -> loc("It's further along the tools: swipe them to find it.")
        is HelperTarget.Covered -> loc("First close this panel: tap the check.")
        HelperTarget.Hidden, HelperTarget.Missing -> {
            val a = s.anchor
            // only scrolled out of view: the list is on its way to it
            if (a != null && has(a) && listOf("tool.", "settings.", "storage.").any { a.startsWith(it) } && (!HelperAnchor.onSheet(a) || sheetOnTop)) null
            // further along the timeline: the fingertip shows the swipe
            else if (further(s) != null) null
            // about to be skipped (`notHere`): no "I can't see it" for a moment
            else if (notHereSince != null || has(HelperAnchor.editorWorking)) null
            else loc(HelperFlow.missingNote(s, screenNow(under = target == HelperTarget.Hidden)))
        }
        else -> null
    }

    private fun show() {
        hide?.cancel()
        if (!shown) appearance += 1
        shown = true
        if (poll?.isActive != true) poll = scope.launch { while (isActive) { delay(150); refresh() } }
    }
}
