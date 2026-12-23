// Ported from Bombocut/App/KeyCommands.swift and TimelineView's WheelScrub: a hardware keyboard (tablets, Bluetooth, a
// Chromebook) and a mouse wheel in the editor. Ctrl stands for the iPad's command key.
package cz.krechler.bombocut.editor

import android.os.SystemClock
import android.view.KeyEvent
import android.view.ViewTreeObserver
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.isCtrlPressed
import androidx.compose.ui.input.pointer.isMetaPressed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimelineSnap
import kotlin.math.abs
import kotlin.math.exp

/** What a key does in the editor (iOS EditorKey). */
sealed interface EditorKey {
    data object Play : EditorKey
    data class Frame(val by: Int) : EditorKey
    data class Second(val by: Int) : EditorKey
    data class Cut(val dir: Int) : EditorKey
    data object Start : EditorKey
    data object End : EditorKey
    data object Undo : EditorKey
    data object Redo : EditorKey
    data object Split : EditorKey
    data object Duplicate : EditorKey
    data object Delete : EditorKey
    data object Keyframe : EditorKey
    /** Return: finish what is open (a panel, slipping, picking, the selection). */
    data object Done : EditorKey
    /** Escape: back out of it. */
    data object Close : EditorKey
    data class Zoom(val dir: Int) : EditorKey
    data object Export : EditorKey
    data object Fullscreen : EditorKey

    companion object {
        /** The key pressed, null when it means nothing here. `command`: Ctrl (or the Meta key). */
        fun of(code: Int, command: Boolean, shift: Boolean): EditorKey? =
            if (command) when (code) {
                KeyEvent.KEYCODE_Z -> if (shift) Redo else Undo
                KeyEvent.KEYCODE_Y -> Redo
                KeyEvent.KEYCODE_B -> Split
                KeyEvent.KEYCODE_D -> Duplicate
                KeyEvent.KEYCODE_K -> Keyframe
                KeyEvent.KEYCODE_E -> Export
                KeyEvent.KEYCODE_EQUALS, KeyEvent.KEYCODE_PLUS, KeyEvent.KEYCODE_NUMPAD_ADD -> Zoom(1)
                KeyEvent.KEYCODE_MINUS, KeyEvent.KEYCODE_NUMPAD_SUBTRACT -> Zoom(-1)
                else -> null
            } else when (code) {
                KeyEvent.KEYCODE_SPACE -> Play
                KeyEvent.KEYCODE_F -> Fullscreen
                KeyEvent.KEYCODE_DPAD_LEFT -> if (shift) Second(-1) else Frame(-1)
                KeyEvent.KEYCODE_DPAD_RIGHT -> if (shift) Second(1) else Frame(1)
                KeyEvent.KEYCODE_DPAD_UP -> Cut(-1)
                KeyEvent.KEYCODE_DPAD_DOWN -> Cut(1)
                KeyEvent.KEYCODE_MOVE_HOME -> Start
                KeyEvent.KEYCODE_MOVE_END -> End
                KeyEvent.KEYCODE_DEL, KeyEvent.KEYCODE_FORWARD_DEL -> Delete
                KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> Done
                KeyEvent.KEYCODE_ESCAPE -> Close
                else -> null
            }
    }
}

/** Where up and down go: the cut before or after `t`, and the very start and end (`last`: the last frame). */
fun cutFrom(p: Project, t: Double, dir: Int, last: Double): Double? {
    val cuts = p.clipStarts + last
    val half = 0.5 / TimelineSnap.fps
    return if (dir < 0) cuts.filter { it < t - half }.maxOrNull() ?: 0.0 else cuts.filter { it > t + half }.minOrNull()
}

/** Keys reach the open editor here: MainActivity asks before anything else does. */
object EditorKeys {
    internal var run: ((EditorKey) -> Boolean)? = null
    /** When the screen last went from fingers to keys (ms), and the key whose press came here last. */
    internal var leftTouch: Long? = null
    private var pressed = 0

    /** After a touch Android keeps the first arrow, Space, Return, Home or End for itself (it only gives something the
     *  focus), and just the key's release comes: that one counts as the press. */
    internal fun swallowed(code: Int, downTime: Long, pressed: Int, leftTouch: Long?): Boolean =
        code != pressed && leftTouch != null && leftTouch - downTime in 0..500

    /** The window's key event; true: it was one of ours. */
    fun handle(e: KeyEvent, activity: ComponentActivity): Boolean {
        val go = run ?: return false
        val k = EditorKey.of(e.keyCode, e.isCtrlPressed || e.isMetaPressed, e.isShiftPressed) ?: return false
        // typing: the keys belong to the text
        val typing = (activity.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as InputMethodManager).isAcceptingText
        if (typing) return false
        if (e.action == KeyEvent.ACTION_UP) {
            val lost = swallowed(e.keyCode, e.downTime, pressed, leftTouch)
            pressed = 0
            if (lost) { leftTouch = null; return go(k) }
            return false
        }
        pressed = e.keyCode
        // only stepping, zooming and undo repeat while a key is held
        if (e.repeatCount == 0 || k is EditorKey.Frame || k is EditorKey.Second || k is EditorKey.Cut || k is EditorKey.Zoom || k == EditorKey.Undo || k == EditorKey.Redo) return go(k)
        return true
    }
}

/** What the keys do in this editor. `enabled`: nothing covers it (the export); the rest is what only the screen knows. */
@Composable
internal fun EditorKeyHandler(model: EditorModel, tl: TimelineState, enabled: Boolean, sheet: String?, toggle: () -> Unit, scrub: (Double) -> Unit,
                              openSheet: (String?) -> Unit, delete: (() -> Unit)?,
                              fullscreen: Boolean, setFullscreen: (Boolean) -> Unit, export: () -> Unit) {
    val run by rememberUpdatedState<(EditorKey) -> Boolean> { k ->
        val editing = model.pickKind == null && model.slip == null && !model.locked
        fun to(t: Double) = scrub(model.frameTime(t))
        fun out(keep: Boolean) {
            when {
                fullscreen -> setFullscreen(false)
                model.preciseTrim != null -> if (keep) model.applyPreciseTrim(model.preciseLength) else model.cancelPreciseTrim()
                model.slip != null -> model.finishSlip(apply = keep)
                model.pickKind != null -> if (!keep) model.cancelPick { openSheet("captions") } else if (model.pickIsEnough) model.finishPick { openSheet("captions") }
                sheet != null -> openSheet(null)
                else -> model.selectNothing()
            }
        }
        if (!enabled) false
        else {
            when (k) {
                EditorKey.Play -> if (model.project.clips.isNotEmpty()) toggle()
                is EditorKey.Frame -> to(model.currentTime + k.by / TimelineSnap.fps)
                is EditorKey.Second -> to(model.currentTime + k.by)
                is EditorKey.Cut -> cutFrom(model.project, model.currentTime, k.dir, model.frameTime(model.duration))?.let(::to)
                EditorKey.Start -> to(0.0)
                EditorKey.End -> to(model.duration)
                EditorKey.Undo -> if (model.canUndo && !model.locked) model.undo()
                EditorKey.Redo -> if (model.canRedo && !model.locked) model.redo()
                EditorKey.Split -> if (editing) when {
                    model.selectedOverlayID != null -> model.splitOverlay()
                    model.selectedAudioID != null -> model.splitAudio()
                    model.selectedCue != null -> model.splitCaption()
                    model.selectedIndex != null -> model.split()
                    model.selectedStackID != null -> model.splitStack()
                    else -> model.splitAll()
                }
                EditorKey.Duplicate -> if (editing) when {
                    model.selectedOverlayID != null -> model.duplicateOverlay(model.selectedOverlayID!!)
                    model.selectedAudioID != null -> model.duplicateAudio(model.selectedAudioID!!)
                    model.selectedIndex != null -> model.duplicateSelected()
                }
                EditorKey.Delete -> if (editing) delete?.invoke()
                EditorKey.Keyframe -> if (editing && (model.selectedIndex != null || model.selectedStack != null || model.selectedOverlay?.isAdjustment == false)) model.toggleKeyframe()
                EditorKey.Done -> out(true)
                EditorKey.Close -> out(false)
                // around the playhead, the same range as pinching
                is EditorKey.Zoom -> tl.pxPerSec = (tl.pxPerSec * (if (k.dir > 0) 1.5f else 1 / 1.5f)).coerceIn(TimelineTouch.minZoom, TimelineTouch.maxZoom)
                EditorKey.Export -> if (model.project.clips.isNotEmpty()) export()
                EditorKey.Fullscreen -> if (fullscreen || model.project.clips.isNotEmpty()) setFullscreen(!fullscreen)
            }
            true
        }
    }
    val view = LocalView.current
    DisposableEffect(view) {
        val mine: (EditorKey) -> Boolean = { run(it) }
        val touch = ViewTreeObserver.OnTouchModeChangeListener { on -> EditorKeys.leftTouch = if (on) null else SystemClock.uptimeMillis() }
        EditorKeys.run = mine
        view.viewTreeObserver.addOnTouchModeChangeListener(touch)
        onDispose {
            if (EditorKeys.run === mine) EditorKeys.run = null
            view.viewTreeObserver.removeOnTouchModeChangeListener(touch)
        }
    }
}

/** A mouse wheel or trackpad over the timeline scrubs, with Ctrl it zooms. */
internal fun Modifier.timelineWheel(model: EditorModel, tl: TimelineState, scrub: (Double) -> Unit): Modifier = pointerInput(model, tl) {
    awaitPointerEventScope {
        while (true) {
            val e = awaitPointerEvent()
            if (e.type != PointerEventType.Scroll || tl.reorder != null || model.holdsEdge || model.slip != null) continue
            val d = e.changes.fold(androidx.compose.ui.geometry.Offset.Zero) { a, c -> a + c.scrollDelta }
            // (a notch of the wheel is 1: about 40 dp)
            val by = (if (abs(d.y) >= abs(d.x)) d.y else d.x) * 40
            if (by == 0f) continue
            model.quickMenu = null
            if (e.keyboardModifiers.isCtrlPressed || e.keyboardModifiers.isMetaPressed) tl.pxPerSec = (tl.pxPerSec * exp(-by / 200)).coerceIn(TimelineTouch.minZoom, TimelineTouch.maxZoom)
            else tl.wheel(model, (by / tl.pxPerSec).toDouble(), scrub)
            e.changes.forEach { it.consume() }
        }
    }
}
