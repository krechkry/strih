// The touch half of Bombocut/Helper/Helper.swift (HelperWindow.hitTest, HelperTapWatcher, HelperFingers): on Android
// every touch goes through here before the window gets it.
package cz.krechler.bombocut.helper

import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.Menu
import android.view.MotionEvent
import android.view.View
import android.view.Window
import kotlin.math.abs
import kotlin.math.hypot

/** Catches the touches a running guide doesn't let through, and watches the others without taking them: taps, swipes,
 *  pinches and holds (`Helper.tapped`, `Helper.gestured`). A gesture is let through or caught whole, by its first finger. */
object HelperTouch {
    /** A finger is on the screen now. */
    var touching = false; private set
    private var caught = false
    private var own = false
    private var down = HPoint(0f, 0f)
    private var downAt = 0L
    private var fingers = 0
    private var moved = false
    /** The distance between two fingers when the second one came down. */
    private var span = 0f
    private val main = Handler(Looper.getMainLooper())
    private val hold = Runnable { if (touching && !moved && fingers == 1) Helper.gestured(HelperGesture.HOLD, down) }

    /** `pass` hands the event on to the window. */
    fun dispatch(e: MotionEvent, view: View, pass: (MotionEvent) -> Boolean): Boolean {
        if (!Helper.active && !HelperSandbox.active && !touching) return pass(e)
        val d = view.resources.displayMetrics.density
        fun at(i: Int) = HPoint(e.getRawX(i) / d, e.getRawY(i) / d)
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                down = at(0); downAt = e.eventTime
                own = Helper.owns(down)
                caught = !own && Helper.catches(down)
                touching = !own && !caught
                fingers = 1; moved = false; span = 0f
                main.removeCallbacks(hold)
                if (touching) main.postDelayed(hold, 450)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                fingers = maxOf(fingers, e.pointerCount)
                if (e.pointerCount == 2) span = at(0).let { a -> at(1).let { b -> hypot(a.x - b.x, a.y - b.y) } }
            }
            MotionEvent.ACTION_MOVE -> if (touching) {
                val p = at(0)
                val far = hypot(p.x - down.x, p.y - down.y)
                if (far > 10) moved = true
                if (fingers == 1 && far > 24) Helper.gestured(HelperGesture.SWIPE, p)
                if (e.pointerCount >= 2 && span > 1) {
                    val q = at(1)
                    if (abs(hypot(p.x - q.x, p.y - q.y) / span - 1) > 0.12f) Helper.gestured(HelperGesture.PINCH, HPoint((p.x + q.x) / 2, (p.y + q.y) / 2))
                }
            }
        }
        val end = e.actionMasked == MotionEvent.ACTION_UP || e.actionMasked == MotionEvent.ACTION_CANCEL
        if (caught) { if (end) caught = false; return true }
        // the app gets it first, so what a tap did is there when the Helper looks
        val taken = pass(e)
        if (end && touching) {
            touching = false
            main.removeCallbacks(hold)
            val tap = e.actionMasked == MotionEvent.ACTION_UP && fingers == 1 && !moved && e.eventTime - downAt < 800
            if (tap) Helper.tapped(at(0))
            Helper.released()
        }
        return taken
    }

    /** The same for a full-screen dialog's window (Storage): it gets its touches on its own. Returns what puts it back. */
    fun watch(window: Window): () -> Unit {
        val was = window.callback ?: return {}
        val ours = object : Window.Callback by was {
            override fun dispatchTouchEvent(event: MotionEvent): Boolean = dispatch(event, window.decorView) { was.dispatchTouchEvent(it) }
            // Kotlin's delegation leaves the interface's own default methods out
            override fun onProvideKeyboardShortcuts(data: MutableList<KeyboardShortcutGroup>?, menu: Menu?, deviceId: Int) =
                was.onProvideKeyboardShortcuts(data, menu, deviceId)
            override fun onPointerCaptureChanged(hasCapture: Boolean) = was.onPointerCaptureChanged(hasCapture)
            override fun dispatchKeyEvent(event: KeyEvent): Boolean = was.dispatchKeyEvent(event)
        }
        window.callback = ours
        return { if (window.callback === ours) window.callback = was }
    }
}
