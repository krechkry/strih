// Ported from EditorMock in Bombocut/Home/UIMode.swift: a still drawing of the editor that morphs between Basic and
// Advanced. The Advanced parts grow in (more cuts, transition marks, keyframes, text and overlay lanes and their boxes on
// the video, Socials overlay); only Advanced's tool bar keeps moving, sliding through all of its tools.
package cz.krechler.bombocut.home

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.Animation
import androidx.compose.material.icons.filled.AspectRatio
import androidx.compose.material.icons.filled.CenterFocusStrong
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Contrast
import androidx.compose.material.icons.filled.CropFree
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.PersonOutline
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.editor.SoundLibraryFeature
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

private object Mock {
    fun shown(tools: List<Pair<String, ImageVector>>) = tools.filter { SoundLibraryFeature.on || it.first != "Sound library" }
    val basic get() = shown(listOf("Add" to Icons.Filled.Add, "Split" to Icons.Filled.ContentCut, "Text" to Icons.Filled.TextFields, "Add sound" to Icons.Filled.MusicNote,
        "Sound library" to Icons.Filled.LibraryMusic, "Captions" to Icons.Filled.ClosedCaption, "Aspect" to Icons.Filled.AspectRatio))
    val pro get() = shown(listOf("Add" to Icons.Filled.Add, "Split" to Icons.Filled.ContentCut, "Text" to Icons.Filled.TextFields, "Overlay" to Icons.Filled.Image,
        "Add sound" to Icons.Filled.MusicNote, "Sound library" to Icons.Filled.LibraryMusic, "Captions" to Icons.Filled.ClosedCaption, "Adjust" to Icons.Filled.Tune,
        "Speed" to Icons.Filled.Speed, "Transition" to Icons.Filled.Animation, "Track" to Icons.Filled.CenterFocusStrong, "Mask" to Icons.Filled.PersonOutline,
        "Chroma Key" to Icons.Filled.Contrast, "Stabilize" to Icons.Filled.Vibration, "Motion blur" to Icons.Filled.Air, "Sound from video" to Icons.Filled.LibraryMusic,
        "Fill" to Icons.Filled.OpenInFull, "Volume" to Icons.AutoMirrored.Filled.VolumeUp, "Duplicate" to Icons.Filled.ContentCopy,
        "Socials overlay" to Icons.Filled.CropFree, "Aspect" to Icons.Filled.AspectRatio))

    // the made-up project (seconds). Every cut in Advanced; Basic has only the ones in `basicCuts`
    val cuts = listOf(0.0, 1.8, 3.2, 5.4, 6.9, 9.0, 10.6, 12.6)
    val basicCuts = setOf(0.0, 3.2, 6.9, 10.6, 12.6)
    val hues = listOf(0.55, 0.6, 0.66, 0.72, 0.78, 0.85, 0.92)
    val transitions = listOf(1.8, 6.9, 10.6)
    val keyframes = listOf(0.5, 1.2, 2.6, 4.1, 4.6, 6.2, 8.1, 9.6, 11.4)
    val captions = listOf(0.2 to 0.9, 1.3 to 0.8, 2.3 to 1.1, 3.6 to 0.8, 4.6 to 1.0, 5.9 to 0.7, 6.9 to 1.2, 8.4 to 0.9, 9.5 to 0.8, 10.6 to 1.1)
    /** The playhead rests here. */
    const val now = 4.6

    /** Texts and overlays: lane row, start, length, keyframes, color, solid (a picture) or a text box, its place on the video. */
    class Item(val row: Int, val start: Double, val length: Double, val keys: List<Double>, val color: Color, val solid: Boolean, val box: Rect?)
    val items = listOf(
        Item(0, 2.4, 2.8, listOf(2.8, 4.4), Color(1f, 0.6f, 0.25f), false, Rect(0.12f, 0.1f, 0.88f, 0.21f)),
        Item(0, 8.6, 2.4, listOf(9.2), Color(1f, 0.6f, 0.25f), false, null),
        Item(1, 4.0, 3.8, listOf(4.5, 6.6), Color(0.6f, 0.42f, 1f), true, Rect(0.5f, 0.33f, 0.88f, 0.57f)),
        Item(2, 3.6, 2.4, listOf(5.3), Color(0.3f, 0.85f, 1f), false, Rect(0.18f, 0.68f, 0.82f, 0.77f)),
    )

    /** A Basic clip keeps the color of the first Advanced clip it covers. */
    fun basicHue(t: Double): Double = hues[cuts.dropLast(1).indexOfLast { it <= t && it in basicCuts }.coerceAtLeast(0)]
    fun color(hue: Double, top: Boolean) = Color.hsv((hue * 360).toFloat(), if (top) 0.42f else 0.38f, if (top) 0.72f else 0.3f)
}

@Composable
fun EditorMock(advanced: Boolean) {
    val pro by animateFloatAsState(if (advanced) 1f else 0f, tween(500), label = "pro")
    val shape = RoundedCornerShape(22.dp)
    // a picture: nothing in it is for the screen reader
    Column(Modifier.fillMaxSize().background(Theme.bg, shape).border(1.dp, Color.White.copy(alpha = 0.15f), shape).padding(10.dp).clearAndSetSemantics {},
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(7.dp)) {
        TopBar(pro)
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) { Picture(pro) }
        Transport(pro)
        Canvas(Modifier.fillMaxWidth().height(54.dp + 28.dp * pro).clipToBounds()) { timeline(pro) }
        Box {
            Row(Modifier.fillMaxWidth().graphicsLayer { alpha = 1 - pro }.background(Theme.panel, RoundedCornerShape(6.dp)).padding(vertical = 8.dp)) {
                for (t in Mock.basic) Tool(t, 13, 6.5.sp, Modifier.weight(1f))
            }
            if (pro > 0.01f) SlidingTools(pro)
        }
    }
}

@Composable
private fun Small(text: String, size: TextUnit, color: Color = Color.White, modifier: Modifier = Modifier) =
    Text(text, color = color, fontSize = size, lineHeight = size * 1.2f, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Clip, softWrap = false, modifier = modifier)

@Composable
private fun TopBar(pro: Float) = Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
    Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null, tint = Color.White, modifier = Modifier.size(14.dp))
    Spacer(Modifier.weight(1f))
    Row(Modifier.graphicsLayer { alpha = pro; scaleX = 0.7f + 0.3f * pro; scaleY = scaleX }.height(15.dp).background(Theme.panel2, RoundedCornerShape(50)).padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        Icon(Icons.Filled.CropFree, null, tint = Color.White, modifier = Modifier.size(8.dp))
        Small(loc("Socials overlay"), 7.sp)
    }
    Box(Modifier.height(15.dp).background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 7.dp), contentAlignment = Alignment.Center) { Small(loc("Export"), 7.sp, Color.Black) }
}

@Composable
private fun Picture(pro: Float) = Box(Modifier.fillMaxHeight().aspectRatio(9f / 16, matchHeightConstraintsFirst = true).clip(RoundedCornerShape(8.dp))
        .background(Brush.verticalGradient(listOf(Mock.color(Mock.hues[2], true), Mock.color(Mock.hues[2], false))))) {
    Canvas(Modifier.fillMaxSize().graphicsLayer { alpha = pro }) {
        for (i in Mock.items) {
            val b = i.box ?: continue
            val k = 0.85f + 0.15f * pro
            val full = Rect(b.left * size.width, b.top * size.height, b.right * size.width, b.bottom * size.height)
            val r = Rect(full.center - Offset(full.width, full.height) * (k / 2), full.center + Offset(full.width, full.height) * (k / 2))
            if (i.solid) {
                drawRoundRect(i.color.copy(alpha = 0.75f), r.topLeft, r.size, CornerRadius(3.dp.toPx()))
                drawRoundRect(i.color, r.topLeft, r.size, CornerRadius(3.dp.toPx()), style = Stroke(1.dp.toPx()))
            } else {
                drawRect(i.color.copy(alpha = 0.12f), r.topLeft, r.size)
                // corner brackets around a text box
                val l = minOf(r.width, r.height) * 0.45f
                val p = Path()
                for ((x, y, dx, dy) in listOf(floatArrayOf(r.left, r.top, 1f, 1f), floatArrayOf(r.right, r.top, -1f, 1f), floatArrayOf(r.left, r.bottom, 1f, -1f), floatArrayOf(r.right, r.bottom, -1f, -1f))) {
                    p.moveTo(x + dx * l, y); p.lineTo(x, y); p.lineTo(x, y + dy * l)
                }
                drawPath(p, i.color, style = Stroke(1.4.dp.toPx(), cap = StrokeCap.Round))
            }
        }
    }
    Row(Modifier.align(Alignment.BottomStart).padding(6.dp).height(13.dp).background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(50)).padding(horizontal = 5.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(8.dp))
        Small(Fmt.time(Mock.now), 6.sp)
        Small(" / " + Fmt.time(Mock.cuts.last()), 6.sp, Color.White.copy(alpha = 0.6f))
    }
}

@Composable
private fun Transport(pro: Float) = Row(Modifier.fillMaxWidth().height(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
    // the playhead sits on a keyframe in Advanced
    Canvas(Modifier.size(10.dp).graphicsLayer { alpha = pro; scaleX = 0.6f + 0.4f * pro; scaleY = scaleX }) { diamond(center, size.width / 2) }
    Spacer(Modifier.weight(1f))
    Icon(Icons.AutoMirrored.Filled.Undo, null, tint = Color.White, modifier = Modifier.size(11.dp))
    Icon(Icons.AutoMirrored.Filled.Redo, null, tint = Color.White.copy(alpha = 0.4f), modifier = Modifier.size(11.dp))
    Icon(Icons.Filled.OpenInFull, null, tint = Color.White, modifier = Modifier.size(10.dp))
}

private fun DrawScope.diamond(p: Offset, r: Float, alpha: Float = 1f) =
    drawPath(Path().apply { moveTo(p.x, p.y - r); lineTo(p.x + r, p.y); lineTo(p.x, p.y + r); lineTo(p.x - r, p.y); close() }, Theme.accent, alpha = alpha)

private fun DrawScope.timeline(k: Float) {
    val u = 1.dp.toPx()
    val perSec = size.width * 0.13f
    val mid = size.width / 2
    fun x(sec: Double) = mid + (sec - Mock.now).toFloat() * perSec
    // ruler
    for (s in 0..13) drawRect(Color.White.copy(alpha = 0.35f), Offset(x(s.toDouble()), 6 * u), Size(0.6f * u, if (s % 2 == 0) 3 * u else 1.5f * u))
    // clips
    val top = 11 * u; val h = 24 * u
    for (i in 0 until Mock.cuts.size - 1) {
        val a = Mock.cuts[i]; val b = Mock.cuts[i + 1]
        val ga = if (a in Mock.basicCuts) 0.75f * u else 0.75f * u * k
        val gb = if (b in Mock.basicCuts) 0.75f * u else 0.75f * u * k
        val at = Offset(x(a) + ga, top); val s = Size(x(b) - x(a) - ga - gb, h)
        if (at.x + s.width <= 0 || at.x >= size.width) continue
        fun fill(hue: Double, alpha: Float) = drawRoundRect(Brush.verticalGradient(listOf(Mock.color(hue, true), Mock.color(hue, false)), top, top + h), at, s, CornerRadius(4 * u), alpha = alpha)
        val basic = Mock.basicHue(a)
        fill(basic, 1f)
        if (Mock.hues[i] != basic && k > 0) fill(Mock.hues[i], k)
        var fx = at.x + 12 * u
        while (fx < at.x + s.width - 2 * u) { drawRect(Color.Black.copy(alpha = 0.22f), Offset(fx, top), Size(0.6f * u, h)); fx += 12 * u }
    }
    if (k > 0) {
        // transitions: a diagonal across the overlap
        for (cut in Mock.transitions) {
            val l = x(cut - 0.25 * k); val r = x(cut + 0.25 * k)
            drawRoundRect(Color.Black.copy(alpha = 0.45f), Offset(l, top), Size(r - l, h), CornerRadius(3 * u), alpha = k)
            drawLine(Color.White, Offset(l + u, top + h - u), Offset(r - u, top + u), 1.4f * u, StrokeCap.Round, alpha = k)
        }
        for (kf in Mock.keyframes) diamond(Offset(x(kf), top + h - u), 4 * u * k, k)
    }
    // sound
    var y = top + h + 4 * u
    val lane = 6 * u
    val ax = x(0.0); val bx = x(Mock.cuts.last())
    drawRoundRect(Color(0.25f, 0.78f, 0.62f).copy(alpha = 0.5f), Offset(ax, y), Size(bx - ax, lane), CornerRadius(2 * u))
    var wx = ax + 2 * u; var n = 0
    while (wx < bx - 2 * u) {
        val hgt = (lane - 2 * u) * (0.35f + 0.6f * abs(sin(n * 1.7) * cos(n * 0.43)).toFloat())
        drawRect(Color.White.copy(alpha = 0.55f), Offset(wx, y + (lane - hgt) / 2), Size(u, hgt)); wx += 2.5f * u; n++
    }
    // captions
    y += lane + 2 * u
    for ((at, len) in Mock.captions) drawRoundRect(if (Mock.now >= at && Mock.now < at + len) Theme.accent else Theme.accent.copy(alpha = 0.25f),
        Offset(x(at), y), Size(x(at + len) - x(at) - u, lane), CornerRadius(2 * u))
    // texts and overlays, one lane per row
    if (k > 0) {
        val rowH = (lane + 2 * u) * k
        for (i in Mock.items) {
            val ry = y + lane + 2 * u + i.row * (rowH + 2 * u * k)
            drawRoundRect(i.color.copy(alpha = 0.6f), Offset(x(i.start), ry), Size(x(i.start + i.length) - x(i.start), rowH), CornerRadius(2 * u), alpha = k)
            for (kt in i.keys) diamond(Offset(x(kt), ry + rowH / 2), 3 * u * k, k)
        }
    }
    // playhead
    drawRect(Color.White, Offset(mid - 0.75f * u, 0f), Size(1.5f * u, size.height))
    drawCircle(Color.White, 3 * u, Offset(mid, 7 * u))
}

/** Advanced: more tools than fit, so the bar keeps sliding through all of them. */
@Composable
private fun SlidingTools(pro: Float) = BoxWithConstraints(Modifier.fillMaxWidth().graphicsLayer { alpha = pro }.background(Theme.panel, RoundedCornerShape(6.dp)).padding(vertical = 6.dp).clipToBounds()) {
    val tools = Mock.pro
    val each = maxWidth / 5.5f
    val row = each * tools.size
    var shift by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(row) { while (true) withFrameNanos { shift = ((it / 1e9 * 22) % row.value).toFloat() } }
    Row(Modifier.wrapContentWidth(Alignment.Start, unbounded = true).offset(x = 0.dp).graphicsLayer { translationX = -shift * density }.requiredWidth(row * 2)) {
        repeat(2) { for (t in tools) Tool(t, 10, 5.5.sp, Modifier.width(each)) }
    }
    // soft ends
    Box(Modifier.matchParentSize().background(Brush.horizontalGradient(0f to Theme.panel, 0.06f to Color.Transparent, 0.9f to Color.Transparent, 1f to Theme.panel)))
}

@Composable
private fun Tool(tool: Pair<String, ImageVector>, icon: Int, label: TextUnit, modifier: Modifier) =
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Icon(tool.second, null, tint = Color.White, modifier = Modifier.size((icon + 2).dp))
        Small(loc(tool.first), label)
    }
