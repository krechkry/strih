// Clean fullscreen playback, good for screen recording (iOS FullscreenPlayer): tap = play / pause (felt, not seen),
// double tap or a swipe up or down = back to the editor, hold = without effects. The scrub bar exists only while paused.
// The picture is the preview's own surface: the editor around it just steps aside.
package cz.krechler.bombocut.editor

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloseFullscreen
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import kotlin.math.abs

/** Kept as it is but takes no room and isn't drawn (the timeline remembers where it was). */
fun Modifier.gone(on: Boolean): Modifier = if (!on) this else layout { m, c -> m.measure(c); layout(0, 0) {} }

@Composable
fun FullscreenPlayer(model: EditorModel, preview: PreviewState, seek: (Double) -> Unit, exit: () -> Unit) {
    BackHandler(onBack = exit)
    val activity = LocalActivity.current
    // a horizontal video: turn the phone and it fills the screen sideways (iOS Orientation.allowLandscape)
    val wide = model.project.canvas.aspect > 1
    DisposableEffect(activity, wide) {
        val w = activity?.window
        if (wide) activity?.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_USER
        val bars = w?.let { WindowCompat.getInsetsController(it, it.decorView) }
        bars?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars?.hide(WindowInsetsCompat.Type.systemBars())
        onDispose {
            bars?.show(WindowInsetsCompat.Type.systemBars())
            if (wide) activity?.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
    }
    val haptic = LocalHapticFeedback.current
    val out by rememberUpdatedState(exit)
    Box(Modifier.fillMaxSize().pointerInput(Unit) {
        awaitEachGesture {
            var down = awaitFirstDown()
            while (true) {
                val at = fingerFor(down, hold = { on -> if (model.project.hasAnyEffects || !on) preview.comparing = on }, exit = { out() }) ?: return@awaitEachGesture
                val next = withTimeoutOrNull(260) { awaitFirstDown() }
                if (next == null || (next.position - at).getDistance() > 60 * density) {
                    preview.toggle(); haptic.performHapticFeedback(HapticFeedbackType.ContextClick)
                    if (next == null) return@awaitEachGesture
                    down = next; continue
                }
                if (fingerFor(next, hold = {}, exit = { out() }) != null) out()
                return@awaitEachGesture
            }
        }
    }) {
        if (!preview.playing) FullscreenBar(model, seek, exit, Modifier.align(Alignment.BottomCenter))
    }
}

/** One finger from down to up: where it tapped, null when it held (before / after) or swiped (up or down: out). */
private suspend fun AwaitPointerEventScope.fingerFor(down: PointerInputChange, hold: (Boolean) -> Unit, exit: () -> Unit): Offset? {
    var held = false; var moved = false
    while (true) {
        val left = 350 - (android.os.SystemClock.uptimeMillis() - down.uptimeMillis)
        val ev = if (!held && !moved && left > 0) withTimeoutOrNull(left) { awaitPointerEvent() } else awaitPointerEvent()
        if (ev == null) { held = true; hold(true); continue }
        if (ev.changes.any { it.isConsumed }) { if (held) hold(false); return null }
        val c = ev.changes.firstOrNull { it.id == down.id } ?: ev.changes.first()
        val d = c.position - down.position
        if (d.getDistance() > 10 * density) moved = true
        ev.changes.forEach { it.consume() }
        if (ev.changes.any { it.pressed }) continue
        if (held) { hold(false); return null }
        if (moved) { if (abs(d.y) > 80 * density && abs(d.y) > abs(d.x) * 1.5f) exit(); return null }
        return down.position
    }
}

@Composable
private fun FullscreenBar(model: EditorModel, seek: (Double) -> Unit, exit: () -> Unit, modifier: Modifier) {
    val total = model.project.duration
    var w by remember { mutableFloatStateOf(1f) }
    val to by rememberUpdatedState(seek); val len by rememberUpdatedState(total)
    Row(modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.75f))))
            .padding(start = 22.dp, end = 22.dp, top = 50.dp, bottom = 40.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            val f = if (total > 0) (model.currentTime / total).coerceIn(0.0, 1.0).toFloat() else 0f
            Box(Modifier.fillMaxWidth().height(30.dp).onSizeChanged { w = it.width.toFloat() }.pointerInput(Unit) {
                awaitEachGesture {
                    val d = awaitFirstDown(); d.consume()
                    fun go(x: Float) = to((x / w).coerceIn(0f, 1f).toDouble() * len)
                    go(d.position.x)
                    while (true) { val e = awaitPointerEvent(); val c = e.changes.first(); c.consume(); if (!c.pressed) break; go(c.position.x) }
                }
            }, contentAlignment = Alignment.CenterStart) {
                Box(Modifier.fillMaxWidth().height(4.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(50)))
                Box(Modifier.fillMaxWidth(f).height(4.dp).background(Theme.accent, RoundedCornerShape(50)))
                Box(Modifier.offset { IntOffset((w * f - 8.dp.toPx()).toInt(), 0) }.size(16.dp).background(Color.White, CircleShape))
            }
            Row {
                Text(Fmt.time(model.currentTime), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                Spacer(Modifier.weight(1f))
                Text(Fmt.time(total), color = Color.White.copy(alpha = 0.6f), fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            }
        }
        // a visible way out next to the bar (double tap and swiping still work too)
        Box(Modifier.size(44.dp).background(Color.White.copy(alpha = 0.16f), CircleShape).clickable(onClick = exit), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.CloseFullscreen, loc("Exit fullscreen"), tint = Color.White, modifier = Modifier.size(18.dp))
        }
    }
}
