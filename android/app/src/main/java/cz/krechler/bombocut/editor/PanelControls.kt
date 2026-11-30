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
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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

/** The bottom panel: rounded top, the lime check closes it. */
@Composable
fun Panel(height: Dp, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    // Back closes the panel, not the project
    androidx.activity.compose.BackHandler(onBack = close)
    Column(
        Modifier.fillMaxWidth().heightIn(max = height)
            .background(Theme.panel, RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp)),
    ) {
        Row(Modifier.fillMaxWidth().padding(end = 8.dp, top = 4.dp), horizontalArrangement = Arrangement.End) {
            IconButton(close) { Icon(Icons.Filled.Check, loc("Done"), tint = Theme.accent) }
        }
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            content = content,
        )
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

@Composable
fun OnOffRow(title: String, subtitle: String? = null, isOn: Boolean, set: (Boolean) -> Unit) {
    // the whole row flips it (the title too, not only the switch)
    Row(Modifier.fillMaxWidth().clickable { set(!isOn) }.padding(horizontal = 14.dp).heightIn(min = 50.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold)
            subtitle?.let { Text(loc(it), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
        }
        Spacer(Modifier.padding(4.dp))
        Switch(isOn, set, colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
    }
}
