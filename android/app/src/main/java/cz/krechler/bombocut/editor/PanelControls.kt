// Bombocut's panel pieces (Editor/PanelControls.swift, BSlider.swift, Sheets.swift Panel): a bottom panel with a
// done check, a lime slider, an on / off row.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc

/**
 * The bottom panel like iOS Sheets.swift Panel: rounded top (24) with a soft shadow, a grab handle in the middle
 * of the header (drag it down to close) and the grey done check at the top right.
 */
@Composable
fun Panel(height: Dp, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    // Back closes the panel, not the project
    androidx.activity.compose.BackHandler(onBack = close)
    val onClose by androidx.compose.runtime.rememberUpdatedState(close)
    Column(
        Modifier.fillMaxWidth().heightIn(max = height)
            .shadow(16.dp, RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp), ambientColor = Color.Black, spotColor = Color.Black)
            .background(Theme.panel, RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)),
    ) {
        PanelHeader(onClose)
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            content = content,
        )
    }
}

/** The panel's top row: the grab handle (a drag down closes) and the grey done check on the right. */
@Composable
fun PanelHeader(close: () -> Unit, check: Boolean = true) {
    val onClose by androidx.compose.runtime.rememberUpdatedState(close)
    androidx.compose.foundation.layout.Box(
        Modifier.fillMaxWidth().height(if (check) 48.dp else 30.dp)
            .pointerInput(Unit) {
                var dy = 0f
                detectVerticalDragGestures(
                    onDragStart = { dy = 0f },
                    onDragEnd = { if (dy > 60.dp.toPx()) onClose() },
                ) { ch, d -> ch.consume(); dy += d }
            },
    ) {
        androidx.compose.foundation.layout.Box(Modifier.align(Alignment.Center).size(38.dp, 5.dp)
            .background(Color.White.copy(alpha = 0.3f), RoundedCornerShape(50)))
        if (check) DoneCheck(Modifier.align(Alignment.TopEnd).padding(top = 8.dp, end = 16.dp), close = close)
    }
}

/** iOS DoneCheck: a filled circle with a heavy check, light grey with dark ink in panels (Theme.check). */
@Composable
fun DoneCheck(modifier: Modifier = Modifier, size: Dp = 32.dp, fill: Color = Theme.check, ink: Color = Theme.bg,
              label: String = "Done", icon: androidx.compose.ui.graphics.vector.ImageVector = Icons.Filled.Check, close: () -> Unit) {
    androidx.compose.foundation.layout.Box(
        modifier.size(size).background(fill, CircleShape).clip(CircleShape).clickable(onClick = close)
            .semantics { contentDescription = loc(label); role = androidx.compose.ui.semantics.Role.Button },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(size * 0.56f))
    }
}

/**
 * BSlider (iOS BSlider.swift): a thin track with the lime part up to the value and a round white handle with a soft
 * shadow, a little bigger while it is held. Dragging is relative like iOS (a touch never makes the value jump,
 * only movement changes it) and only a sideways drag grabs it, so a panel full of sliders still scrolls up and down.
 * `done` when the finger lifts (one undo step).
 */
@Composable
fun BSlider(value: Double, range: ClosedFloatingPointRange<Double>, change: (Double) -> Unit, done: () -> Unit = {}) {
    val color = Theme.accent
    val thumb = 28.dp
    val span = maxOf(range.endInclusive - range.start, 1e-9)
    val f = ((value.coerceIn(range.start, range.endInclusive) - range.start) / span).toFloat()
    // the newest value and callbacks: the drag keeps going with them while the slider redraws
    val now by androidx.compose.runtime.rememberUpdatedState(value)
    val onChange by androidx.compose.runtime.rememberUpdatedState(change)
    val onDone by androidx.compose.runtime.rememberUpdatedState(done)
    var held by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    val grow by androidx.compose.animation.core.animateFloatAsState(if (held) 1.08f else 1f, label = "thumb")
    androidx.compose.foundation.layout.BoxWithConstraints(
        Modifier.fillMaxWidth().height(34.dp)
            .pointerInput(range) {
                var start = 0.0
                var moved = 0f
                detectHorizontalDragGestures(
                    onDragStart = { start = now; moved = 0f; held = true },
                    onDragEnd = { held = false; onDone() },
                    onDragCancel = { held = false; onDone() },
                ) { ch, dx ->
                    ch.consume()
                    moved += dx
                    val w = maxOf(1f, size.width - thumb.toPx())
                    onChange((start + moved / w * span).coerceIn(range.start, range.endInclusive))
                }
            },
    ) {
        val w = maxWidth - thumb
        val x = w * f
        // the track, then the lime part up to the value
        androidx.compose.foundation.layout.Box(Modifier.align(Alignment.CenterStart).padding(start = thumb / 2).width(w).height(4.dp)
            .background(Color.White.copy(alpha = 0.16f), RoundedCornerShape(50)))
        androidx.compose.foundation.layout.Box(Modifier.align(Alignment.CenterStart).padding(start = thumb / 2).width(x).height(4.dp)
            .background(color, RoundedCornerShape(50)))
        // the round handle
        androidx.compose.foundation.layout.Box(
            Modifier.align(Alignment.CenterStart).offset(x = x).size(thumb)
                .graphicsLayer { scaleX = grow; scaleY = grow }
                .shadow(3.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.25f), spotColor = Color.Black.copy(alpha = 0.25f))
                .background(Color.White, CircleShape),
        )
    }
}

/** A labelled on / off switch in the app's lime (iOS OnOffRow: a Toggle tinted lime). */
@Composable
fun OnOffRow(title: String, subtitle: String? = null, isOn: Boolean, set: (Boolean) -> Unit) {
    // the whole row flips it (the title too, not only the switch)
    Row(Modifier.fillMaxWidth().clickable { set(!isOn) }.padding(horizontal = 14.dp).heightIn(min = 50.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            subtitle?.let { Text(loc(it), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
        }
        Spacer(Modifier.padding(4.dp))
        BToggle(isOn, set)
    }
}

/**
 * The iOS switch: a 51 x 31 capsule, lime when on and grey when off, with a round white knob (soft shadow) that
 * slides across. Drawn by hand: Material's Switch has a bordered track and a knob that changes size.
 */
@Composable
fun BToggle(isOn: Boolean, set: (Boolean) -> Unit, modifier: Modifier = Modifier) {
    val x by androidx.compose.animation.core.animateDpAsState(if (isOn) 22.dp else 2.dp,
        androidx.compose.animation.core.spring(dampingRatio = 0.8f, stiffness = 600f), label = "knob")
    val track by androidx.compose.animation.animateColorAsState(if (isOn) Theme.accent else Theme.switchOff, label = "track")
    androidx.compose.foundation.layout.Box(
        modifier.size(51.dp, 31.dp).clip(RoundedCornerShape(50)).background(track)
            .toggleable(value = isOn, role = androidx.compose.ui.semantics.Role.Switch, onValueChange = set),
    ) {
        androidx.compose.foundation.layout.Box(
            Modifier.align(Alignment.CenterStart).offset(x = x).size(27.dp)
                .shadow(2.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.3f), spotColor = Color.Black.copy(alpha = 0.3f))
                .background(Color.White, CircleShape),
        )
    }
}
