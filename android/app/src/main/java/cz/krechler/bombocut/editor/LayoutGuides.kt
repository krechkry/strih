// What the editor lays over the picture to compose by, never exported (iOS GuidesSheet.swift, PlatformMock.swift, the
// top bar's safeZoneMenu / guidesMenu): the composition guides, a frame for another shape, and a see-through copy of an
// app's screen. Each has its panel with a switch; holding its button in the top bar switches it right there.
package cz.krechler.bombocut.editor

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Reply
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.filled.Comment
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.ThumbDown
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.FrameGuide
import cz.krechler.bombocut.model.GuideFrame
import cz.krechler.bombocut.model.SafeZone

/** Which layout and guides are picked, and whether they show; remembered like iOS (@AppStorage safeZone, safeZoneAlways,
 *  guides, guidesOn, guideFrame). */
class ViewGuides {
    private var zoneState by mutableStateOf(Defaults.safeZonePicked)
    private var zoneOnState by mutableStateOf(Defaults.safeZoneOn)
    private var guidesState by mutableStateOf(Defaults.guidesPicked)
    private var onState by mutableStateOf(Defaults.guidesOn)
    private var frameState by mutableStateOf(Defaults.guideFrameShown)

    var zone: SafeZone get() = zoneState; set(v) { zoneState = v; Defaults.safeZonePicked = v }
    var zoneOn: Boolean get() = zoneOnState; set(v) { zoneOnState = v; Defaults.safeZoneOn = v }
    var guides: Set<FrameGuide> get() = guidesState; set(v) { guidesState = v; Defaults.guidesPicked = v }
    var on: Boolean get() = onState; set(v) { onState = v; Defaults.guidesOn = v }
    var frame: GuideFrame get() = frameState; set(v) { frameState = v; Defaults.guideFrameShown = v }

    /** The layout over the picture now. */
    val shownZone: SafeZone get() = if (zoneOn) zone else SafeZone.off

    /** A guide's chip: on or off (and the guides on, so it shows right away). */
    fun tap(g: FrameGuide) { if (on && g in guides) guides = guides - g else { guides = guides + g; on = true } }
    fun pick(f: GuideFrame) { frame = f; if (f != GuideFrame.off) on = true }
    fun pick(z: SafeZone) { zone = z; zoneOn = true }
}

/** Tap, or hold a moment (iOS onLongPressGesture 0.22 s) with a buzz. */
@Composable
fun Modifier.tapOrHold(tap: () -> Unit, hold: () -> Unit): Modifier {
    val t by rememberUpdatedState(tap); val h by rememberUpdatedState(hold)
    val haptic = LocalHapticFeedback.current
    return semantics { onClick { t(); true } }.pointerInput(Unit) {
        awaitEachGesture {
            val d = awaitFirstDown(); d.consume()
            var held = false
            while (true) {
                val left = 220 - (android.os.SystemClock.uptimeMillis() - d.uptimeMillis)
                val ev = if (held) awaitPointerEvent() else if (left > 0) withTimeoutOrNull(left) { awaitPointerEvent() } else null
                if (ev == null) { held = true; haptic.performHapticFeedback(HapticFeedbackType.LongPress); h(); continue }
                val c = ev.changes.first()
                c.consume()
                if (c.pressed) continue
                if (!held && c.position.x in 0f..size.width.toFloat() && c.position.y in 0f..size.height.toFloat()) t()
                break
            }
        }
    }
}

// MARK: Panels

@Composable
private fun SwitchHeader(title: String, on: Boolean, set: (Boolean) -> Unit) = Row(verticalAlignment = Alignment.CenterVertically) {
    Text(loc(title), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
    Switch(on, set, colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
}

/** Which guides are on, a frame for another shape, on / off (iOS GuidesSheet). */
@Composable
fun GuidesSheet(v: ViewGuides) {
    val haptic = LocalHapticFeedback.current
    SwitchHeader("Guides", v.on) { v.on = it }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (row in FrameGuide.entries.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (g in row) {
                val lit = v.on && g in v.guides
                val ink = if (lit) Color.Black else Color.White
                Row(Modifier.weight(1f).height(40.dp).background(if (lit) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                        .clickable { v.tap(g); haptic.performHapticFeedback(HapticFeedbackType.SegmentTick) }.padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    // a tiny frame with the guide drawn in it
                    Canvas(Modifier.size(22.dp, 16.dp)) {
                        drawRoundRect(ink.copy(alpha = 0.5f), cornerRadius = androidx.compose.ui.geometry.CornerRadius(3 * density), style = Stroke(density))
                        val dash = if (g == FrameGuide.safeAreas) PathEffect.dashPathEffect(floatArrayOf(2 * density, 1.5f * density)) else null
                        for (l in g.lines(size.width, size.height)) drawLine(ink, Offset(l[0], l[1]), Offset(l[2], l[3]), 1.2f * density, pathEffect = dash)
                    }
                    Text(loc(g.title), color = ink, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            if (row.size == 1) Spacer(Modifier.weight(1f))
        }
    }
    Text(loc("Frame for"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (f in GuideFrame.entries) {
            val lit = v.frame == f
            Text(if (f == GuideFrame.off) loc(f.title) else f.title, color = if (lit) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1,
                 modifier = Modifier.background(if (lit) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { v.pick(f); haptic.performHapticFeedback(HapticFeedbackType.SegmentTick) }.padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
    Text(loc("Dims what a crop to that shape would cut off, the guides fit inside it. Only you see the guides, they never go into the export."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

/** Which app's screen to lay over the preview, and on / off (iOS LayoutSheet). */
@Composable
fun LayoutSheet(v: ViewGuides) {
    SwitchHeader("Social layout", v.zoneOn) { v.zoneOn = it }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (z in SafeZone.entries.filter { it != SafeZone.off }) {
            val lit = v.zoneOn && v.zone == z
            Text(loc(z.short), color = if (lit) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, textAlign = TextAlign.Center, maxLines = 1,
                 modifier = Modifier.weight(1f).background(if (lit) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable { v.pick(z) }.padding(vertical = 10.dp))
        }
    }
    Text(loc("Shows the app's buttons and texts over your video while you edit. The shaded area is what they cover; a title that goes into it lights the layout up orange."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

// MARK: Over the picture

/** The guides (iOS FrameGuidesView): the frame's outside dimmed, then the lines, white with a dark edge so they show on
 *  bright and dark footage alike; safe areas dashed. */
@Composable
fun FrameGuidesLayer(guides: Set<FrameGuide>, frame: GuideFrame) = Canvas(Modifier.fillMaxSize()) {
    val box = frame.rect(size.width.toDouble(), size.height.toDouble())?.let { r -> Rect(Offset(r[0].toFloat(), r[1].toFloat()), Size(r[2].toFloat(), r[3].toFloat())) }
    if (box != null) {
        shadeOutside(box, Color.Black.copy(alpha = 0.55f))
        drawRect(Color.White.copy(alpha = 0.7f), box.topLeft, box.size, style = Stroke(density))
    }
    val r = box ?: Rect(Offset.Zero, size)
    for ((color, width) in listOf(Color.Black.copy(alpha = 0.35f) to 2.5f, Color.White.copy(alpha = 0.75f) to 1f)) for (g in guides) {
        val dash = if (g == FrameGuide.safeAreas) PathEffect.dashPathEffect(floatArrayOf(5 * density, 4 * density)) else null
        for (l in g.lines(r.width, r.height)) drawLine(color, r.topLeft + Offset(l[0], l[1]), r.topLeft + Offset(l[2], l[3]), width * density, pathEffect = dash)
    }
}

private fun DrawScope.shadeOutside(box: Rect, color: Color) =
    drawPath(Path().apply { fillType = PathFillType.EvenOdd; addRect(Rect(Offset.Zero, size)); addRect(box) }, color)

private val Warn = Color(1f, 0.68f, 0.12f)   // yellow-orange, a nudge not an alarm

/**
 * A see-through copy of an app's screen (iOS PlatformMock), so titles can be placed around its real buttons. `active`: a
 * title is moving, a bit stronger; `danger`: it is under the app's buttons or texts, the layout lights up. Positions are
 * fractions of the app's 9:16 screen, which is as wide as the canvas and centered on it.
 */
@Composable
fun PlatformMock(zone: SafeZone, active: Boolean, danger: Boolean) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val w = constraints.maxWidth.toFloat(); val h = constraints.maxHeight.toFloat()
    val free = zone.rect(w.toDouble(), h.toDouble()) ?: return@BoxWithConstraints
    val d = LocalDensity.current
    val shade by animateColorAsState(if (danger) Warn.copy(alpha = 0.3f) else Color.Black.copy(alpha = if (active) 0.32f else 0.22f), label = "veil")
    Canvas(Modifier.fillMaxSize()) { shadeOutside(Rect(free[0].toFloat(), free[1].toFloat(), free[2].toFloat(), free[3].toFloat()), shade) }
    val ink = if (danger) Warn else Color.White
    val sh = w * 16 / 9; val sy = (h - sh) / 2
    /** iOS points at the width of a phone screen. */
    fun pt(v: Float): Dp = with(d) { (v * w / 390f).toDp() }
    @Composable
    fun at(x: Float, y: Float, content: @Composable () -> Unit) = Box(Modifier.layout { m, _ ->
        val p = m.measure(Constraints())
        layout(p.width, p.height) { p.place((x * w - p.width / 2).toInt(), (sy + y * sh - p.height / 2).toInt()) }
    }) { content() }
    @Composable
    fun label(t: String, size: Float, weight: FontWeight = FontWeight.Normal, alpha: Float = 1f, modifier: Modifier = Modifier, lines: Int = 1) =
        with(d) { Text(t, color = ink.copy(alpha = alpha), fontWeight = weight, fontSize = pt(size).toSp(), lineHeight = pt(size * 1.2f).toSp(), maxLines = lines, overflow = TextOverflow.Ellipsis,
                       style = TextStyle(shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(alpha = 0.35f), Offset(0f, density), 2 * density)), modifier = modifier) }
    @Composable
    fun icon(i: ImageVector, x: Float, y: Float, size: Float = 26f, text: String? = null, flip: Boolean = false) = at(x, y) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(i, null, tint = ink, modifier = Modifier.size(pt(size * 1.15f)).then(if (flip) Modifier.layout { m, c -> val p = m.measure(c); layout(p.width, p.height) { p.placeWithLayer(0, 0) { scaleX = -1f } } } else Modifier))
            if (text != null) label(text, 11f, FontWeight.SemiBold)
        }
    }
    @Composable
    fun text(t: String, x: Float, y: Float, size: Float = 13f, weight: FontWeight = FontWeight.Normal, width: Float = 0.62f) =
        at(x + width / 2, y) { label(t, size, weight, lines = 2, modifier = Modifier.width(with(d) { (width * w).toDp() })) }
    @Composable
    fun disc(x: Float, y: Float, dia: Float, alpha: Float, shape: androidx.compose.ui.graphics.Shape = CircleShape, inside: @Composable () -> Unit = {}) =
        at(x, y) { Box(Modifier.size(pt(dia)).background(ink.copy(alpha = alpha), shape), contentAlignment = Alignment.Center) { inside() } }
    @Composable
    fun avatar(x: Float, y: Float, dia: Float = 30f) = disc(x, y, dia, 0.85f) { Icon(Icons.Filled.Person, null, tint = Color.Gray, modifier = Modifier.size(pt(dia * 0.65f))) }

    Box(Modifier.fillMaxSize().alpha(if (danger) 1f else if (active) 0.8f else 0.5f)) {
        when (zone) {
            SafeZone.off -> {}
            SafeZone.reels -> {
                icon(Icons.Filled.ChevronLeft, 0.1f, 0.115f, 22f); at(0.5f, 0.115f) { label("Reels", 17f, FontWeight.SemiBold) }
                icon(Icons.Outlined.CameraAlt, 0.88f, 0.115f, 22f)
                icon(Icons.Filled.FavoriteBorder, 0.875f, 0.655f, text = "1"); icon(Icons.Outlined.ChatBubbleOutline, 0.875f, 0.74f, text = "1")
                icon(Icons.AutoMirrored.Filled.Send, 0.875f, 0.825f); icon(Icons.Filled.MoreHoriz, 0.875f, 0.885f, 18f); icon(Icons.Filled.MusicNote, 0.875f, 0.945f, 20f)
                avatar(0.13f, 0.845f); text("username", 0.2f, 0.845f, 14f, FontWeight.SemiBold, 0.5f)
                text("Lorem ipsum dolor sit amet, consectetur…", 0.07f, 0.892f, 13f, width = 0.7f); text("♫ username · Original audio", 0.07f, 0.945f, 12f, width = 0.7f)
            }
            SafeZone.tiktok -> {
                icon(Icons.Filled.LiveTv, 0.1f, 0.115f, 18f)
                at(0.52f, 0.115f) { Row(horizontalArrangement = Arrangement.spacedBy(pt(14f))) { label("Explore", 15f, FontWeight.Medium, 0.75f); label("Following", 15f, FontWeight.Medium, 0.75f); label("For You", 15f, FontWeight.Bold) } }
                icon(Icons.Filled.Search, 0.88f, 0.115f, 20f)
                avatar(0.88f, 0.52f, 40f)
                icon(Icons.Filled.Favorite, 0.88f, 0.61f, 28f, "516.3K"); icon(Icons.AutoMirrored.Filled.Comment, 0.88f, 0.695f, 26f, "1937")
                icon(Icons.Filled.Bookmark, 0.88f, 0.775f, 24f, "38.6K"); icon(Icons.AutoMirrored.Filled.Reply, 0.88f, 0.855f, 24f, "13.6K", flip = true)
                disc(0.88f, 0.945f, 38f, 0.35f) { Icon(Icons.Filled.MusicNote, null, tint = ink, modifier = Modifier.size(pt(16f))) }
                text("username", 0.07f, 0.85f, 15f, FontWeight.SemiBold, 0.6f)
                text("Lorem ipsum dolor sit amet, consectetur adipiscing elit… more", 0.07f, 0.9f, 13f, width = 0.7f); text("♫ original sound - username", 0.07f, 0.96f, 12f, width = 0.7f)
            }
            SafeZone.shorts -> {
                icon(Icons.Filled.Search, 0.77f, 0.12f, 20f); icon(Icons.Filled.MoreHoriz, 0.9f, 0.12f, 18f)
                icon(Icons.Filled.ThumbUp, 0.87f, 0.47f, text = "3.9M"); icon(Icons.Filled.ThumbDown, 0.87f, 0.56f, text = "Dislike")
                icon(Icons.AutoMirrored.Filled.Comment, 0.87f, 0.65f, text = "9.2K"); icon(Icons.AutoMirrored.Filled.Reply, 0.87f, 0.745f, 24f, "Share", flip = true)
                icon(Icons.Filled.Repeat, 0.87f, 0.84f, 24f, "Remix")
                disc(0.87f, 0.945f, 34f, 0.35f, RoundedCornerShape(pt(6f)))
                avatar(0.14f, 0.815f, 34f); text("@username", 0.22f, 0.815f, 14f, FontWeight.SemiBold, 0.5f)
                text("Lorem ipsum dolor sit amet consectetur. Adipiscing eu non", 0.07f, 0.885f, 14f, width = 0.68f); text("♫ Original Sound", 0.07f, 0.96f, 12f, width = 0.6f)
            }
            SafeZone.stories -> {
                at(0.5f, 0.018f) { Box(Modifier.size(with(d) { (w * 0.94f).toDp() }, pt(2.5f)).background(ink.copy(alpha = 0.7f), RoundedCornerShape(50))) }
                avatar(0.09f, 0.062f, 32f); text("Your Story", 0.16f, 0.062f, 14f, FontWeight.SemiBold, 0.5f); icon(Icons.Filled.Close, 0.92f, 0.062f, 20f)
                at(0.5f, 0.945f) {
                    Row(Modifier.size(with(d) { (w * 0.9f).toDp() }, pt(44f)).border(1.dp, ink.copy(alpha = 0.7f), RoundedCornerShape(50)).padding(start = pt(6f)),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(pt(10f))) {
                        Box(Modifier.size(pt(32f)).background(ink.copy(alpha = 0.3f), CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Filled.CameraAlt, null, tint = ink, modifier = Modifier.size(pt(16f))) }
                        label("Reply to this story", 14f, alpha = 0.8f)
                    }
                }
            }
        }
    }
}
