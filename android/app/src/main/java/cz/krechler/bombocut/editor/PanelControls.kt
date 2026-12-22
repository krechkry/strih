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
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.graphicsLayer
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

/** A menu opened from a control in the panel (iOS panelMenu): it covers the panel at the panel's own height, so the
 *  video stays in view and shows the change. Back closes the menu first. */
class PanelMenuHost {
    var content by androidx.compose.runtime.mutableStateOf<(@Composable () -> Unit)?>(null)
    var close: (() -> Unit)? = null
    var owner: Any? = null
}

val LocalPanelMenu = androidx.compose.runtime.staticCompositionLocalOf<PanelMenuHost?> { null }

/** Rows that stay at the top of the panel while the rest scrolls (iOS: tabs and section chips sit above the
 *  panel's ScrollView). `order` puts them in place: 0 the tabs, 1 a tab's own chips. */
class PanelHeaderHost {
    val rows = androidx.compose.runtime.mutableStateMapOf<Int, @Composable () -> Unit>()
}

val LocalPanelHeader = androidx.compose.runtime.staticCompositionLocalOf<PanelHeaderHost?> { null }

/** `row` pinned at the top of the panel while this is in the composition (inline where there is no panel). */
@Composable
fun PanelHeader(order: Int, row: @Composable () -> Unit) {
    val host = LocalPanelHeader.current
    if (host == null) { row(); return }
    androidx.compose.runtime.SideEffect { host.rows[order] = row }
    androidx.compose.runtime.DisposableEffect(host, order) { onDispose { host.rows.remove(order) } }
}

/** Shows `menu` over the panel while this is in the composition (a control's menu is open); inline without a panel. */
@Composable
fun PanelMenu(close: () -> Unit, menu: @Composable () -> Unit) {
    val host = LocalPanelMenu.current
    if (host == null) { menu(); return }
    val token = androidx.compose.runtime.remember { Any() }
    androidx.compose.runtime.SideEffect { host.content = menu; host.close = close; host.owner = token }
    androidx.compose.runtime.DisposableEffect(host) {
        onDispose { if (host.owner === token) { host.content = null; host.close = null; host.owner = null } }
    }
}

/** The bottom panel: rounded top, the lime check closes it. */
@Composable
fun Panel(height: Dp, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val host = androidx.compose.runtime.remember { PanelMenuHost() }
    val header = androidx.compose.runtime.remember { PanelHeaderHost() }
    // Back closes the panel, not the project (an open menu first)
    androidx.activity.compose.BackHandler(onBack = { host.close?.invoke() ?: close() })
    // half and half (iOS maxPanel): a panel takes its own height, never more than about half the screen, so the
    // video above it stays big; taller content scrolls
    val cap = (androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp * 0.47f).dp
    // typing: a small panel over the keyboard, the line you type in kept in view (iOS compactPanel)
    val imeInsets = androidx.compose.foundation.layout.WindowInsets.ime
    val density = androidx.compose.ui.platform.LocalDensity.current
    val typing by androidx.compose.runtime.remember { androidx.compose.runtime.derivedStateOf { imeInsets.getBottom(density) > 0 } }
    // a menu over a short panel (a sticker's or the background's color) gets the room it needs, like iOS's menu sheet
    val shown = if (typing) minOf(height, 190.dp) else if (host.content != null) cap else minOf(height, cap)
    val pull = androidx.compose.runtime.remember { PanelPull() }
    androidx.compose.foundation.layout.Box(Modifier.fillMaxWidth().height(shown).pulled(pull)) {
        Column(
            Modifier.fillMaxWidth().fillMaxHeight()
                .background(Theme.panel, RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp)),
        ) {
            // the handle (pull it down to close, iOS grab) and the check
            androidx.compose.foundation.layout.Box(Modifier.fillMaxWidth().panelGrab(pull, close).padding(end = 8.dp, top = 4.dp)) {
                androidx.compose.foundation.layout.Box(Modifier.align(Alignment.Center).size(38.dp, 5.dp).background(Color.White.copy(alpha = 0.3f), RoundedCornerShape(50)))
                IconButton(close, Modifier.align(Alignment.CenterEnd)) { Icon(Icons.Filled.Check, loc("Done"), tint = Theme.accent) }
            }
            // pinned rows (tabs, section chips), then what scrolls
            if (header.rows.isNotEmpty()) Column(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, bottom = 12.dp),
                                                 verticalArrangement = Arrangement.spacedBy(12.dp)) {
                for (k in header.rows.keys.sorted()) header.rows[k]?.invoke()
            }
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                val scope = this
                androidx.compose.runtime.CompositionLocalProvider(LocalPanelMenu provides host, LocalPanelHeader provides header) { scope.content() }
            }
        }
        host.content?.let { menu ->
            Column(Modifier.matchParentSize()
                    .background(Theme.panel, RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
                    // taps on the menu's empty space don't reach the panel under it
                    .clickable(interactionSource = null, indication = null) {}
                    .verticalScroll(rememberScrollState()).padding(start = 6.dp, end = 6.dp, top = 6.dp, bottom = 20.dp)) {
                menu()
            }
        }
    }
}

/** BSlider: lime on dark, `done` when the finger lifts (one undo step). */
@Composable
fun BSlider(value: Double, range: ClosedFloatingPointRange<Double>, change: (Double) -> Unit, done: () -> Unit = {}) {
    RoundSlider(
        value = value.toFloat(),
        onValueChange = { change(it.toDouble()) },
        onValueChangeFinished = done,
        valueRange = range.start.toFloat()..range.endInclusive.toFloat(),
    )
}

@Composable
fun OnOffRow(title: String, subtitle: String? = null, isOn: Boolean, set: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp).heightIn(min = 50.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold)
            subtitle?.let { Text(loc(it), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
        }
        Spacer(Modifier.padding(4.dp))
        Switch(isOn, set, colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
    }
}

/**
 * A row of numbers that spins sideways and settles on one, the one in the middle on a lime box (iOS NumberWheel).
 * `set` gets the number it settled on.
 */
@Composable
fun NumberWheel(values: List<Int>, value: Int, modifier: Modifier = Modifier, set: (Int) -> Unit) {
    fun nearest(v: Int) = values.indices.minByOrNull { kotlin.math.abs(values[it] - v) } ?: 0
    val state = androidx.compose.foundation.lazy.rememberLazyListState(initialFirstVisibleItemIndex = nearest(value))
    val density = androidx.compose.ui.platform.LocalDensity.current
    val itemPx = with(density) { 48.dp.toPx() }
    val centered by androidx.compose.runtime.remember {
        androidx.compose.runtime.derivedStateOf {
            (state.firstVisibleItemIndex + if (state.firstVisibleItemScrollOffset > itemPx / 2) 1 else 0).coerceIn(0, values.size - 1)
        }
    }
    val latestSet by androidx.compose.runtime.rememberUpdatedState(set)
    // settled: that number is the value
    androidx.compose.runtime.LaunchedEffect(state) {
        androidx.compose.runtime.snapshotFlow { state.isScrollInProgress }.collect { moving ->
            if (!moving) { val i = centered; state.animateScrollToItem(i); if (values[i] != value) latestSet(values[i]) }
        }
    }
    // changed from elsewhere (undo, a preset): the wheel follows
    androidx.compose.runtime.LaunchedEffect(value) { if (!state.isScrollInProgress && values[centered] != value) state.scrollToItem(nearest(value)) }
    androidx.compose.foundation.layout.BoxWithConstraints(modifier.height(50.dp).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(15.dp))) {
        val side = (maxWidth - 48.dp) / 2
        androidx.compose.foundation.layout.Box(Modifier.align(Alignment.Center).size(44.dp, 42.dp)
            .background(Theme.accent, androidx.compose.foundation.shape.RoundedCornerShape(11.dp)))
        androidx.compose.foundation.lazy.LazyRow(state = state, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = side),
            flingBehavior = androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior(state),
            modifier = Modifier.fillMaxWidth()
                .graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
                .drawWithContent {
                    drawContent()
                    // the ends fade out (iOS mask)
                    drawRect(androidx.compose.ui.graphics.Brush.horizontalGradient(0f to Color.Transparent, 0.18f to Color.White,
                                                                                    0.82f to Color.White, 1f to Color.Transparent),
                             blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
                }) {
            items(values.size) { i ->
                androidx.compose.foundation.layout.Box(Modifier.width(48.dp).height(50.dp), contentAlignment = Alignment.Center) {
                    Text("${values[i]}", color = if (i == centered) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                }
            }
        }
    }
}

/**
 * One big two-sided switch (iOS TwoSideToggle): a lighter grey pill slides to the picked side, the other side is
 * dimmed. Quiet on purpose (no lime): a setting, not the panel's main action. Tap a side to pick it.
 */
@Composable
fun TwoSideToggle(left: Pair<String, androidx.compose.ui.graphics.vector.ImageVector>, right: Pair<String, androidx.compose.ui.graphics.vector.ImageVector>,
                  leftOn: Boolean, modifier: Modifier = Modifier, enabled: Boolean = true, set: (Boolean) -> Unit) {
    val shift by androidx.compose.animation.core.animateFloatAsState(if (leftOn) 0f else 1f,
        androidx.compose.animation.core.spring(dampingRatio = 0.82f, stiffness = 380f), label = "side")
    androidx.compose.foundation.layout.BoxWithConstraints(modifier.height(50.dp).background(Theme.panel2, RoundedCornerShape(15.dp)).padding(4.dp)) {
        val half = maxWidth / 2
        androidx.compose.foundation.layout.Box(Modifier.offset(x = half * shift).width(half).height(42.dp)
            .background(Color.White.copy(alpha = 0.16f), RoundedCornerShape(11.dp)))
        Row {
            for ((side, on) in listOf(left to leftOn, right to !leftOn)) {
                Row(Modifier.width(half).height(42.dp).clickable(enabled = enabled && !on) { set(side === left) }.padding(horizontal = 6.dp),
                    horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    val ink = if (on) Color.White else Color.White.copy(alpha = 0.4f)
                    Icon(side.second, null, tint = ink, modifier = Modifier.size(16.dp))
                    Text(loc(side.first), color = ink, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1,
                         overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.padding(start = 6.dp))
                }
            }
        }
    }
}
