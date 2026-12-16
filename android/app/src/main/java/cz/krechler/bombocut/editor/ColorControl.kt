// Ported from Bombocut/Editor/ColorControl.swift (iOS 1.5): every color control in the app. The color you have as a
// bubble (tap it for the color menu: hex code, your colors, hue / saturation / brightness), the eyedropper off the
// video, and your colors to pick with one tap. Your colors are shared by every control (newest first).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Colorize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.PrefsSettings
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.RGBA

/** Starts picking a color off the video in the preview (the editor sets it while it is open; null without a preview). */
object Eyedropper {
    var start: ((done: (RGBA) -> Unit) -> Unit)? = null
}

/** Your colors (iOS FavoriteColors, same key and format): "#RRGGBB;#RRGGBB", newest first, at most 18. */
object FavoriteColors {
    const val key = "favoriteColors"
    const val most = 18
    val start: String get() = encode(RGBA.palette)
    fun decode(raw: String): List<RGBA> = raw.split(";").mapNotNull { fromHex(it) }
    fun encode(c: List<RGBA>): String = c.take(most).joinToString(";") { hex(it) }

    fun hex(c: RGBA): String {
        fun v(x: Double) = Math.round(x.coerceIn(0.0, 1.0) * 255).toInt()
        return "#%02X%02X%02X".format(v(c.r), v(c.g), v(c.b))
    }

    /** "#RRGGBB", "RRGGBB" or "#RGB" (iOS RGBA(hex:)). */
    fun fromHex(s: String): RGBA? {
        var t = s.trim().uppercase().removePrefix("#")
        if (t.length == 3) t = t.map { "$it$it" }.joinToString("")
        if (t.length != 6) return null
        val v = t.toIntOrNull(16) ?: return null
        return RGBA(((v shr 16) and 0xFF) / 255.0, ((v shr 8) and 0xFF) / 255.0, (v and 0xFF) / 255.0)
    }
}

/** Hue, saturation, brightness (0..1) to a color and back (iOS RGBA.hsb / hsbValues). */
object HSB {
    fun color(h: Double, s: Double, v: Double): RGBA {
        val c = android.graphics.Color.HSVToColor(floatArrayOf((h.coerceIn(0.0, 0.9999) * 360).toFloat(), s.toFloat(), v.toFloat()))
        return RGBA(android.graphics.Color.red(c) / 255.0, android.graphics.Color.green(c) / 255.0, android.graphics.Color.blue(c) / 255.0)
    }
    fun of(c: RGBA): Triple<Double, Double, Double> {
        val hsv = FloatArray(3)
        android.graphics.Color.RGBToHSV(Math.round(c.r * 255).toInt(), Math.round(c.g * 255).toInt(), Math.round(c.b * 255).toInt(), hsv)
        return Triple(hsv[0] / 360.0, hsv[1].toDouble(), hsv[2].toDouble())
    }
}

private fun RGBA.ui() = Color(r.toFloat().coerceIn(0f, 1f), g.toFloat().coerceIn(0f, 1f), b.toFloat().coerceIn(0f, 1f))

/** `live` / `ended` (optional, iOS began / live / ended): the color changes on the video while a slider in the menu
 *  moves, one undo step when the finger lifts. Without them the color is set when the slider is let go. */
@Composable
fun ColorControl(current: RGBA, set: (RGBA) -> Unit, live: ((RGBA) -> Unit)? = null, ended: (() -> Unit)? = null) {
    val context = LocalContext.current
    val prefs = remember { PrefsSettings(context) }
    var raw by remember { mutableStateOf(prefs.string(FavoriteColors.key) ?: FavoriteColors.start) }
    var menu by remember { mutableStateOf(false) }
    val eyedropper = Eyedropper.start
    // the eyedropper's color goes to the control as it is when the tap comes (not a copy from when it started)
    val latestSet by androidx.compose.runtime.rememberUpdatedState(set)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            // the color you have, as a bubble: tap for the color menu
            Box(Modifier.size(46.dp).border(1.dp, Color.White.copy(alpha = 0.2f), CircleShape).padding(3.dp)
                    .background(current.ui(), CircleShape).border(2.5.dp, Color.White.copy(alpha = 0.9f), CircleShape)
                    .clickable { menu = !menu })
            if (eyedropper != null) EyedropperButton(40) { eyedropper { c -> latestSet(c) } }
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (c in FavoriteColors.decode(raw)) {
                    val on = c.near(current)
                    Box(Modifier.size(30.dp).background(c.ui(), CircleShape)
                        .border(if (on) 3.dp else 1.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.25f), CircleShape)
                        .clickable { set(c) })
                }
            }
        }
        // over the panel at its height, like iOS panelMenu (inline where there is no panel)
        if (menu) PanelMenu({ menu = false }) {
            ColorMenu(current, set, live, ended, raw, { raw = it; prefs.set(FavoriteColors.key, it) },
                      eyedropper?.let { e -> { menu = false; e { c -> latestSet(c) } } }) { menu = false }
        }
    }
}

@Composable
private fun EyedropperButton(size: Int, tap: () -> Unit) {
    Box(Modifier.size(size.dp).background(Theme.panel2, CircleShape).clickable(onClick = tap), contentAlignment = Alignment.Center) {
        Icon(Icons.Filled.Colorize, loc("Pick a color from the video"), tint = Color.White, modifier = Modifier.size((size * 0.45).dp))
    }
}

/** The color menu (iOS ColorMenu): hex code and the color big, the eyedropper, your colors (+ saves the color you
 *  have, hold one to remove it), hue / saturation / brightness on the app's sliders, each track showing its colors. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun ColorMenu(current: RGBA, set: (RGBA) -> Unit, live: ((RGBA) -> Unit)?, ended: (() -> Unit)?, raw: String, save: (String) -> Unit, eyedropper: (() -> Unit)?, close: () -> Unit) {
    val start = remember { HSB.of(current) }
    var h by remember { mutableStateOf(start.first) }
    var s by remember { mutableStateOf(start.second) }
    var b by remember { mutableStateOf(start.third) }
    var hex by remember { mutableStateOf(FavoriteColors.hex(current)) }
    fun load(c: RGBA) { val v = HSB.of(c); if (v.second > 0.001 && v.third > 0.001) h = v.first; s = v.second; b = v.third; hex = FavoriteColors.hex(c) }
    val color = HSB.color(h, s, b)
    // picked elsewhere (a favorite in the row, the eyedropper): the menu follows (iOS onChange of current)
    androidx.compose.runtime.LaunchedEffect(current) { if (!current.near(HSB.color(h, s, b))) load(current) }
    val favorites = FavoriteColors.decode(raw)
    Column(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(16.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Color"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp, modifier = Modifier.weight(1f))
            Box(Modifier.size(32.dp).background(Theme.accent, CircleShape).clickable(onClick = close), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Check, loc("Done"), tint = Theme.bg, modifier = Modifier.size(18.dp))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            BasicTextField(hex, { hex = it }, singleLine = true,
                textStyle = TextStyle(color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp),
                cursorBrush = SolidColor(Theme.accent),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { FavoriteColors.fromHex(hex)?.let { load(it); set(it) } ?: run { hex = FavoriteColors.hex(color) } }),
                modifier = Modifier.weight(1f).height(46.dp).background(Theme.panel2, RoundedCornerShape(12.dp)).padding(horizontal = 14.dp, vertical = 13.dp))
            // the color you have, big
            Box(Modifier.width(76.dp).height(46.dp).background(color.ui(), RoundedCornerShape(14.dp))
                .border(2.dp, Color.White.copy(alpha = 0.85f), RoundedCornerShape(14.dp)))
            if (eyedropper != null) EyedropperButton(46, eyedropper)
        }
        Text(loc("My colors"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(32.dp).clickable {
                    save(FavoriteColors.encode(listOf(current) + favorites.filter { !it.near(current) }))
                }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Add, loc("Save this color"), tint = Color.White)
            }
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (c in favorites) {
                    val on = c.near(current)
                    Box(Modifier.size(32.dp).background(c.ui(), CircleShape)
                        .border(if (on) 3.dp else 1.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.25f), CircleShape)
                        // hold: removed from your colors (iOS context menu Remove)
                        .combinedClickable(onLongClick = { save(FavoriteColors.encode(favorites.filter { !it.near(c) })) }) { load(c); set(c) })
                }
            }
        }
        @Composable
        fun slider(title: String, v: Double, track: List<Color>, change: (Double) -> Unit) {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            RoundSlider(v.toFloat(), {
                    change(it.toDouble())
                    val c = HSB.color(h, s, b)
                    hex = FavoriteColors.hex(c)
                    live?.invoke(c)
                },
                onValueChangeFinished = { if (live != null) ended?.invoke() else set(HSB.color(h, s, b)) }, trackColors = track)
        }
        slider("Hue", h, (0..12).map { Color.hsv((minOf(it / 12f, 0.999f)) * 360f, 1f, 1f) }) { h = it }
        slider("Saturation", s, listOf(HSB.color(h, 0.0, b).ui(), HSB.color(h, 1.0, b).ui())) { s = it }
        slider("Brightness", b, listOf(Color.Black, HSB.color(h, s, 1.0).ui())) { b = it }
    }
}
