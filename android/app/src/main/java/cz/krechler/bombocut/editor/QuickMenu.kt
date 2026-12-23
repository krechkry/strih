// The quick menu (iOS QuickMenu): a second tap on a picked clip or closed Stack opens a small bar over it with the tools
// you use most. Which ones, and in what order, is picked in Settings (QuickMenuSettings, model/QuickAction.kt).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.Animation
import androidx.compose.material.icons.filled.CenterFocusStrong
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Contrast
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.FilterNone
import androidx.compose.material.icons.filled.FilterVintage
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LayersClear
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.OpenWith
import androidx.compose.material.icons.filled.PersonOutline
import androidx.compose.material.icons.filled.RecordVoiceOver
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material.icons.filled.ZoomIn
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.QuickAction
import cz.krechler.bombocut.model.quickActions
import kotlin.math.roundToInt

private val red = Color(1f, 0.38f, 0.36f)
private val bar = Color(0.17f, 0.17f, 0.17f)
private const val menuHeight = 54

val QuickAction.icon: ImageVector
    get() = when (this) {
        QuickAction.split -> Icons.Filled.ContentCut
        QuickAction.captions -> Icons.Filled.ClosedCaption
        QuickAction.adjust -> Icons.Filled.Tune
        QuickAction.filters -> Icons.Filled.FilterVintage
        QuickAction.speed -> Icons.Filled.Speed
        QuickAction.slip -> Icons.Filled.SwapHoriz
        QuickAction.crop -> Icons.Filled.OpenWith
        QuickAction.autoZoom -> Icons.Filled.ZoomIn
        QuickAction.track -> Icons.Filled.CenterFocusStrong
        QuickAction.mask -> Icons.Filled.PersonOutline
        QuickAction.chromaKey -> Icons.Filled.Contrast
        QuickAction.stabilize -> Icons.Filled.Vibration
        QuickAction.motionBlur -> Icons.Filled.Air
        QuickAction.transition -> Icons.Filled.Animation
        QuickAction.freeze -> Icons.Filled.AcUnit
        QuickAction.reverse -> Icons.Filled.FastRewind
        QuickAction.fill -> Icons.Filled.OpenInFull
        QuickAction.duplicate -> Icons.Filled.ContentCopy
        QuickAction.copyAsOverlay -> Icons.Filled.FilterNone
        QuickAction.soundFromVideo -> Icons.Filled.LibraryMusic
        QuickAction.speech -> Icons.Filled.RecordVoiceOver
        QuickAction.volume -> Icons.AutoMirrored.Filled.VolumeUp
        QuickAction.delete -> Icons.Filled.Delete
        QuickAction.silence -> Icons.Filled.VolumeOff
        QuickAction.disable -> Icons.Filled.VisibilityOff
    }

/** Does what the clip toolbar's button of the same name does. */
fun EditorModel.performQuick(a: QuickAction, open: (String) -> Unit, freeze: () -> Unit, reverse: () -> Unit) {
    quickMenu = null
    fun over(panel: String) { playheadIntoSelected(); open(panel) }
    when (a) {
        QuickAction.split -> split()
        QuickAction.captions -> selectedClipID?.let { openClipCaptions(it)?.let(open) }
        QuickAction.adjust -> open("adjust")
        QuickAction.filters -> open("filters")
        QuickAction.speed -> open("speed")
        QuickAction.slip -> if (!startSlip()) toast(loc("Slip slides the footage inside a trimmed clip. This clip plays all of it: trim it first."))
        QuickAction.crop -> over("transform")
        QuickAction.autoZoom -> open("autozoom")
        QuickAction.track -> over("cliptrack")
        QuickAction.mask -> over("mask")
        QuickAction.chromaKey -> over("key")
        QuickAction.stabilize -> open("stabilize")
        QuickAction.motionBlur -> open("motionblur")
        QuickAction.transition -> { openTransitionForSelection(); open("transition") }
        QuickAction.freeze -> freeze()
        QuickAction.reverse -> reverse()
        QuickAction.fill -> fitClip(fill = true)
        QuickAction.duplicate -> duplicateSelected()
        QuickAction.copyAsOverlay -> copyClipAsOverlay()
        QuickAction.soundFromVideo -> soundFromVideo()
        QuickAction.speech -> open("speech")
        QuickAction.volume -> open("volume")
        QuickAction.delete -> deleteSelected()
        QuickAction.silence -> open("silence")
        QuickAction.disable -> toggleDisabled()
    }
}

private class QuickItem(val icon: ImageVector, val label: String, val tint: Color = Color.White, val action: () -> Unit)

/** The menu over the part of the picked clip or Stack that is on the screen, with a pointer to it. */
@Composable
internal fun QuickMenuLayer(model: EditorModel, place: TimelinePlaces, zero: () -> Dp, px: Float, width: Dp, stripY: Dp, quick: (QuickAction) -> Unit) {
    val id = model.quickMenu ?: return
    if (model.slip != null || model.locked) return
    val p = model.project
    val context = LocalContext.current
    val clip = p.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 && model.selectedClipID == id }
    val stack = p.stacks.firstOrNull { it.id == id && model.selectedStackID == id }
    val items: List<QuickItem>
    val from: Double; val to: Double
    if (clip != null) {
        val c = p.clips[clip]
        from = place.starts[clip]; to = from + place.lengths[clip]
        val old = if (c.stack.isNullOrEmpty()) emptyList() else listOf(QuickItem(Icons.Filled.LayersClear, "Unstack") { model.quickMenu = null; model.unstackSelected() })
        items = old + QuickAction.forClip(c, cz.krechler.bombocut.app.UIMode.isPro).map { a ->
            if (a == QuickAction.disable && c.isOff) QuickItem(Icons.Filled.Visibility, "Enable", Theme.accent) { quick(a) }
            else QuickItem(a.icon, a.title, if (a == QuickAction.delete) red else if (a == QuickAction.slip && !model.canSlip) Color.White.copy(alpha = 0.35f) else Color.White) { quick(a) }
        }
    } else if (stack != null) {
        val ix = p.clips.indices.filter { p.clips[it].id in stack.clipIDs }
        if (ix.isEmpty()) return
        from = place.starts[ix.first()]; to = place.starts[ix.last()] + place.lengths[ix.last()]
        fun run(f: () -> Unit): () -> Unit = { model.quickMenu = null; f() }
        items = listOf(
            QuickItem(Icons.Filled.UnfoldMore, "Open stack", action = run { model.toggleStackOpen(stack.id) }),
            QuickItem(Icons.Filled.ContentCut, "Split", action = run {
                if (!model.splitStack()) android.widget.Toast.makeText(context, loc("Move the playhead inside the stack."), android.widget.Toast.LENGTH_SHORT).show()
            }),
            QuickItem(Icons.Filled.Layers, "Layers", if (stack.layerIDs.isEmpty()) Color.White else Theme.accent, run { model.startStackLayersPick() }),
            QuickItem(Icons.Filled.ContentCopy, "Duplicate", action = run { model.duplicateStack() }),
            QuickItem(Icons.Filled.LayersClear, "Unstack", action = run { model.unstackSelected() }),
            QuickItem(Icons.Filled.Delete, "Delete", red, run { model.deleteSelectedStack() }))
    } else return
    if (items.isEmpty()) return
    val each = if (items.size > 5) 58 else 64
    val w = minOf((items.size * each + 12).toFloat(), width.value - 8)
    // over the visible part, kept on the screen (read when placing: it slides along without being built again)
    fun mid(): Float { val z = zero().value; return (maxOf(z + (from * px).toFloat(), 0f) + minOf(z + (to * px).toFloat(), width.value)) / 2 }
    fun left(): Float { val lo = w / 2 + 4; return mid().coerceIn(lo, maxOf(lo, width.value - w / 2 - 4)) - w / 2 }
    Box(Modifier.zIndex(8f).offset { IntOffset((left() * density).roundToInt(), (stripY - 8.dp - menuHeight.dp).roundToPx()) }.size(w.dp, menuHeight.dp)
            .pointerInput(Unit) { detectTapGestures {} }) {
        Canvas(Modifier.align(Alignment.BottomStart).size(w.dp, 8.dp).offset(y = 7.5.dp)) {
            val x = (mid() - left()).coerceIn(22f, w - 22) * density
            drawPath(Path().apply { moveTo(x - 8 * density, 0f); lineTo(x + 8 * density, 0f); lineTo(x, size.height); close() }, bar)
        }
        Row(Modifier.matchParentSize().background(bar, RoundedCornerShape(17.dp)).border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(17.dp)).padding(horizontal = 6.dp)) {
            for (it in items) MenuItem(it.icon, it.label, it.tint, Modifier.weight(1f).fillMaxHeight().clickable(role = Role.Button, onClick = it.action))
        }
    }
}

/** One tool the way the menu draws it. */
@Composable
private fun MenuItem(icon: ImageVector, label: String, tint: Color, modifier: Modifier) =
    Column(modifier.padding(horizontal = 1.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(19.dp))
        val text = loc(label)
        Text(text, color = tint, fontSize = (if (text.length > 11) 8 else if (text.length > 9) 9 else 10).sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
    }

// MARK: Settings > Quick menu

/** Which tools the quick menu shows, in order (Settings places it): on top the menu as it shows in a project, under it
 *  every other tool. Hold a tool and drag it onto a spot; a tap adds or removes. */
@Composable
fun QuickMenuSettings(modifier: Modifier = Modifier) {
    var picked by remember { mutableStateOf(Defaults.quickActions) }
    // the spots of the menu and the tile being dragged, in the window
    val spots = remember { mutableStateMapOf<Int, Rect>() }
    val tiles = remember { HashMap<QuickAction, Rect>() }
    var home by remember { mutableStateOf(Offset.Zero) }
    var dragged by remember { mutableStateOf<Pair<QuickAction, Offset>?>(null) }
    fun save(p: List<QuickAction>) { picked = p; Defaults.quickActions = p }
    fun spot(at: Offset): Int? = spots.entries.firstOrNull { it.value.contains(at) }?.key
    fun tap(a: QuickAction) {
        if (a !in picked) { if (picked.size < QuickAction.most) save(picked + a) }
        // at least one stays, or the menu would open empty
        else if (picked.size > 1) save(picked - a)
    }
    fun drop(a: QuickAction, at: Offset) {
        val i = spot(at)
        if (i != null) QuickAction.placed(picked, a, i)?.let(::save)
        else if (a in picked) tap(a)     // dragged off the menu
    }
    @Composable
    fun held(a: QuickAction): Modifier {
        val drops by rememberUpdatedState<(Offset) -> Unit> { drop(a, it) }
        val taps by rememberUpdatedState { tap(a) }
        return Modifier.onGloballyPositioned { tiles[a] = it.boundsInRoot() }
            .pointerInput(a) { detectTapGestures { taps() } }
            .pointerInput(a) {
                detectDragGesturesAfterLongPress(
                    onDragStart = { dragged = a to (tiles[a]?.topLeft ?: Offset.Zero) + it },
                    onDragEnd = { dragged?.let { drops(it.second) }; dragged = null }, onDragCancel = { dragged = null },
                ) { ch, d -> ch.consume(); dragged = dragged?.let { it.first to it.second + d } }
            }
    }
    Box(modifier.fillMaxWidth().onGloballyPositioned { home = it.boundsInRoot().topLeft }) {
        Column(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(Modifier.fillMaxWidth().height((menuHeight + 8).dp).background(bar, RoundedCornerShape(17.dp)).border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(17.dp)).padding(horizontal = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                for (i in 0 until QuickAction.most) {
                    val a = picked.getOrNull(i)
                    val lit = dragged?.let { spot(it.second) == i } == true
                    Box(Modifier.weight(1f).height(menuHeight.dp).onGloballyPositioned { spots[i] = it.boundsInRoot() }, contentAlignment = Alignment.Center) {
                        Canvas(Modifier.matchParentSize().padding(vertical = 3.dp)) {
                            if (lit) { drawRoundRect(Theme.accent.copy(alpha = 0.25f), cornerRadius = androidx.compose.ui.geometry.CornerRadius(11 * density)); frame(Theme.accent, 2f, 11f) }
                            else if (a == null) frame(Color.White.copy(alpha = 0.25f), 1.2f, 11f, floatArrayOf(4f, 3f))
                        }
                        if (a == null) Icon(Icons.Filled.Add, null, tint = Color.White.copy(alpha = 0.35f), modifier = Modifier.size(15.dp))
                        else key(a) { MenuItem(a.icon, a.title, if (a == QuickAction.delete) red else Color.White, Modifier.fillMaxWidth().fillMaxHeight().then(held(a))) }
                    }
                }
            }
            for (row in QuickAction.entries.filter { it !in picked && (cz.krechler.bombocut.app.UIMode.isPro || !it.pro) }.chunked(4)) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (a in row) key(a) {
                    MenuItem(a.icon, a.title, Color.White, Modifier.weight(1f).height(60.dp).background(Theme.panel2, RoundedCornerShape(12.dp)).then(held(a)))
                }
                repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                Text(locf("Up to %lld, in this order. Hold a tool and drag it onto a spot, or tap to add or remove. Tap a selected clip again to open the menu.", QuickAction.most),
                     color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                if (picked != QuickAction.standard) {
                    Spacer(Modifier.width(8.dp))
                    Text(loc("Reset"), color = Theme.accent, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clickable { save(QuickAction.standard) })
                }
            }
        }
        // the tool under the finger
        dragged?.let { (a, at) ->
            MenuItem(a.icon, a.title, Color.White, Modifier.zIndex(2f).offset { IntOffset((at.x - home.x - 40 * density).roundToInt(), (at.y - home.y - 44 * density).roundToInt()) }
                .size(80.dp, 60.dp).graphicsLayer { alpha = 0.92f }.background(bar, RoundedCornerShape(12.dp)).border(1.5.dp, Theme.accent, RoundedCornerShape(12.dp)))
        }
    }
}
