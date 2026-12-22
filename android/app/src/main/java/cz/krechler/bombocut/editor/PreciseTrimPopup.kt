// Ported from Bombocut/Editor/NumberPopup.swift: a second tap while an edge is held asks for the length on wheels and how
// much is trimmed on a ruler. The clip changes underneath as you turn them; the check keeps it (one undo step), the X puts
// it back as it was before the edge was grabbed.
package cz.krechler.bombocut.editor

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/** What the wheels may say, in hundredths of a second: never outside what the clip can do. */
fun hundredths(min: Double, max: Double): IntRange {
    val lo = maxOf(1, ceil(min * 100 - 1e-6).toInt())
    return lo..maxOf(lo, floor(minOf(max, 86_400.0) * 100 + 1e-6).toInt())
}

@Composable
fun PreciseTrimPopup(model: EditorModel, state: PreciseTrimState) {
    val range = remember(state.id) { hundredths(state.minLength, state.maxLength) }
    val start = Math.round(state.startLength * 100).toInt()
    var value by remember(state.id, state.leading) { mutableIntStateOf(Math.round(state.length * 100).toInt().coerceIn(range)) }
    var touched by remember(state.id, state.leading) { mutableStateOf(false) }
    fun set(v: Int) {
        val n = v.coerceIn(range)
        if (n == value) return
        value = n; touched = true
        model.previewPreciseTrim(n / 100.0)
    }
    BackHandler { model.cancelPreciseTrim() }
    PopupCard("Precise trim", if (state.layer) (if (state.leading) "Start of the layer" else "End of the layer") else if (state.leading) "Start of the clip" else "End of the clip",
              cancel = { model.cancelPreciseTrim() }, ok = { model.applyPreciseTrim(if (touched) value / 100.0 else state.length) }) {
        LengthWheels(value, range, ::set)
        TrimRuler(value - start, range.first - start..range.last - start, { model.tick(Tick.select) }) { set(start + it) }
    }
}

/** A small card in the middle of the screen: X on the left, the title, the lime check on the right. What it changes shows
 *  around it as you go; touches outside do nothing. */
@Composable
fun PopupCard(title: String, subtitle: String?, cancel: () -> Unit, ok: () -> Unit, content: @Composable () -> Unit) {
    // (a finger that was already down when the card opened stays out of it)
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures {} }, contentAlignment = Alignment.Center) {
        Column(Modifier.width(300.dp).background(Theme.panel, RoundedCornerShape(24.dp)).border(1.dp, Theme.line, RoundedCornerShape(24.dp)).padding(14.dp),
               verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Round(Icons.Filled.Close, Theme.panel2, Color.White, "Cancel", cancel)
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(loc(title), color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Black)
                    subtitle?.let { Text(loc(it), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
                }
                Round(Icons.Filled.Check, Theme.accent, Color.Black, "OK", ok)
            }
            content()
        }
    }
}

@Composable
private fun Round(icon: ImageVector, fill: Color, ink: Color, label: String, action: () -> Unit) =
    Box(Modifier.size(36.dp).background(fill, CircleShape).clip(CircleShape).clickable(onClick = action).semantics { contentDescription = loc(label) }, contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(18.dp))
    }

/** A length on wheels: minutes (only when the clip can be a minute or longer), seconds and milliseconds in steps of 10.
 *  A wheel turned past `range` rolls back. */
@Composable
fun LengthWheels(value: Int, range: IntRange, set: (Int) -> Unit) {
    val minutes = range.last >= 6000
    val m = value / 6000
    val s = if (minutes) value % 6000 / 100 else value / 100
    Row(Modifier.fillMaxWidth().height(132.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (minutes) Wheel(m, range.last / 6000 + 1, "min", { "$it" }) { set(value + (it - m) * 6000) }
        Wheel(s, if (minutes) 60 else range.last / 100 + 1, "s", { "$it" }) { set(value + (it - s) * 100) }
        Wheel(value % 100, 100, "ms", { (it * 10).toString().padStart(3, '0') }) { set(value - value % 100 + it) }
    }
}

private const val wheelRow = 33

@Composable
private fun Wheel(at: Int, count: Int, unit: String, text: (Int) -> String, picked: (Int) -> Unit) {
    val list = rememberLazyListState(at)
    val current by rememberUpdatedState(at)
    val pick by rememberUpdatedState(picked)
    val row = with(LocalDensity.current) { wheelRow.dp.toPx() }
    // turned by hand: what is in the middle is the value
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress to (list.firstVisibleItemIndex + if (list.firstVisibleItemScrollOffset > row / 2) 1 else 0) }.collect { (moving, i) ->
            if (moving && i != current) pick(i)
            // past what the clip can do: back to the value
            if (!moving && i != current) list.animateScrollToItem(current)
        }
    }
    // changed from outside (the ruler, another wheel): the wheel follows
    LaunchedEffect(at) { if (!list.isScrollInProgress) list.scrollToItem(at) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        Box(Modifier.width(60.dp).height((wheelRow * 4).dp), contentAlignment = Alignment.Center) {
            Box(Modifier.fillMaxWidth().height(wheelRow.dp).background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(8.dp)))
            LazyColumn(Modifier.fillMaxSize(), list, contentPadding = PaddingValues(vertical = (wheelRow * 1.5f).dp), flingBehavior = rememberSnapFlingBehavior(list),
                       horizontalAlignment = Alignment.CenterHorizontally) {
                items(count) { i ->
                    Box(Modifier.height(wheelRow.dp).graphicsLayer { alpha = (1f - 0.35f * abs(i - list.firstVisibleItemIndex - list.firstVisibleItemScrollOffset / row)).coerceIn(0.12f, 1f) }, contentAlignment = Alignment.Center) {
                        Text(text(i), color = Color.White, fontSize = 21.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
        Text(loc(unit), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(26.dp))
    }
}

/** How much was trimmed (hundredths, minus = shorter) as a sideways ruler: a tick every 0.05 s, a long one every 0.5 s; past
 *  the clip's limits the ticks fade and the ruler stops. */
@Composable
private fun TrimRuler(change: Int, range: IntRange, tick: () -> Unit, set: (Int) -> Unit) {
    val now by rememberUpdatedState(change)
    val limits by rememberUpdatedState(range)
    val put by rememberUpdatedState(set)
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(Fmt.delta(change / 100.0), color = Color.Black, fontSize = 15.sp, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.accent, CircleShape).padding(horizontal = 12.dp, vertical = 4.dp))
        Canvas(Modifier.fillMaxWidth().height(34.dp).clip(RoundedCornerShape(10.dp)).background(Theme.panel2).pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown()
                val base = now
                var last = base
                while (true) {
                    val c = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                    c.consume()
                    if (!c.pressed) break
                    val next = (base - ((c.position.x - down.position.x) / density / 3).roundToInt()).coerceIn(limits)
                    if (next != last) { if (next.floorDiv(5) != last.floorDiv(5)) tick(); last = next; put(next) }
                }
            }
        }) {
            val mid = size.width / 2
            val step = 3 * density
            val reach = (mid / step).toInt() + 5
            var k = Math.floorDiv(change - reach, 5) * 5
            while (k <= change + reach) {
                val long = k % 50 == 0
                val h = (if (long) 22 else 12) * density
                drawRect(Color.White.copy(alpha = if (k in range) (if (long) 0.9f else 0.5f) else 0.12f), Offset(mid + (k - change) * step - 0.75f * density, (size.height - h) / 2), Size(1.5f * density, h))
                k += 5
            }
            drawRoundRect(Theme.accent, Offset(mid - 1.5f * density, 0f), Size(3 * density, size.height), CornerRadius(1.5f * density))
        }
    }
}
