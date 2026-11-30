// Ported from Bombocut/Editor/CutStyleControls.swift and the cut-look actions of EditorModel.swift (iOS 1.4):
// the transition looks (Flash, Shake, Light Leak, Glitch) on a cut, their settings, and the snappiness and motion
// blur of the moves (zoom, slide, pop). A slider shows its change when it's let go; taps show at once. Each look
// starts with the settings it was last used with; Reset goes back to the factory ones.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CutMotionMemory
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.FlashCut
import cz.krechler.bombocut.model.GlitchCut
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.LeakCut
import cz.krechler.bombocut.model.LeakPalette
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.ShakeCut
import kotlin.math.roundToInt

// MARK: Model actions

private fun EditorModel.replaceCut(k: Int, c: CutTransition) {
    editLive { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = c) }) }
}

/** A slider's finger is down (CutSlider): changes are seen live and the drag becomes one undo step when it lifts. */
internal object SliderDrag {
    var down = false
    var model: EditorModel? = null
    fun lifted() {
        down = false
        model?.liveEnded()
        model = null
    }
}

/** A change from a panel: live while a slider is dragged (EditorModel.liveChange), else one undo step. */
fun EditorModel.editLive(change: (Project) -> Project) {
    if (SliderDrag.down) { SliderDrag.model = this; liveChange(change) } else mutate(change)
}

/** Shows the cut's middle, not while a slider is dragged (the preview is being built again then). */
private fun EditorModel.showCut(k: Int, scrub: (Double) -> Unit) {
    if (!SliderDrag.down) scrub(LayerEdits.cutMiddle(project, k + 1).coerceIn(0.0, duration))
}

/**
 * Puts a transition look on the cut being edited, with the settings it was last used with. Underneath it stays a
 * crossfade (what apps that don't know the look play).
 */
fun EditorModel.setCutStyle(kind: CutStyleKind, scrub: (Double) -> Unit) {
    val k = layerUi.transitionCut ?: return
    if (k + 1 >= project.clips.size) return
    val n = LayerEdits.cutWithStyle(project.clips[k + 1].cut, CutStyle.remembered(kind), Defaults.transitionLength) ?: return
    replaceCut(k, n)
    scrub(LayerEdits.cutMiddle(project, k + 1).coerceIn(0.0, duration))
}

/** The look's settings changed (a slider let go or a tap): one undo step, remembered for next time. */
fun EditorModel.changeCutStyle(scrub: (Double) -> Unit, change: (CutStyle) -> CutStyle) {
    val k = layerUi.transitionCut ?: return
    val c = project.clips.getOrNull(k + 1)?.cut ?: return
    val st = c.style ?: return
    val n = change(st)
    n.remember()
    if (n == st) return
    replaceCut(k, c.copy(style = n))
    showCut(k, scrub)
}

/** The look's factory settings (also what it starts with next time). */
fun EditorModel.resetCutStyle(scrub: (Double) -> Unit) {
    val st = layerUi.transitionCut?.let { project.clips.getOrNull(it + 1)?.cut?.style } ?: return
    changeCutStyle(scrub) { CutStyle.factory(st.kind) }
}

/** Snappiness or motion blur of a zoom, slide or pop (let go), remembered for next time. */
fun EditorModel.cutMotionChanged(scrub: (Double) -> Unit, snap: Double? = null, shutter: Double? = null) {
    val k = layerUi.transitionCut ?: return
    val c = project.clips.getOrNull(k + 1)?.cut ?: return
    if (!c.moves) return
    snap?.let { CutMotionMemory.snap = it }
    shutter?.let { CutMotionMemory.shutter = it }
    val n = c.copy(snap = snap ?: c.snap, shutter = shutter ?: c.shutter)
    if (n == c) return
    replaceCut(k, n)
    showCut(k, scrub)
}

// MARK: Panel parts

@Composable
fun CutStyleControls(model: EditorModel, style: CutStyle, scrub: (Double) -> Unit) {
    fun tap(change: (CutStyle) -> CutStyle) = model.changeCutStyle(scrub, change)
    when (style.kind) {
        CutStyleKind.flash -> {
            val f = style.flashSettings
            Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
            ColorDots(f.color) { c -> tap { it.copy(flash = f.copy(color = c)) } }
            CutSlider("Intensity", f.intensity) { v -> tap { it.copy(flash = f.copy(intensity = v)) } }
            CutSlider("Glow", f.glow) { v -> tap { it.copy(flash = f.copy(glow = v)) } }
            CutSlider("Peak", f.peak, 0.1..0.9) { v -> tap { it.copy(flash = f.copy(peak = v)) } }
        }
        CutStyleKind.shake -> {
            val s = style.shakeSettings
            CutSlider("Intensity", s.intensity) { v -> tap { it.copy(shake = s.copy(intensity = v)) } }
            CutSlider("Speed", s.frequency) { v -> tap { it.copy(shake = s.copy(frequency = v)) } }
            CutSlider("Rotation", s.rotation) { v -> tap { it.copy(shake = s.copy(rotation = v)) } }
            CutSlider("Motion blur", s.shutter, 0.0..360.0, degrees = true) { v ->
                tap { it.copy(shake = s.copy(shutter = Math.round(v).toDouble())) }
            }
            WideButton("Shuffle") { tap { it.copy(shake = s.copy(seed = s.seed + 1)) } }
        }
        CutStyleKind.lightLeak -> {
            val l = style.leakSettings
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (pal in LeakPalette.entries) {
                    val on = l.palette == pal
                    Row(Modifier.weight(1f).height(36.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                            .clickable { tap { it.copy(leak = l.copy(palette = pal)) } }.padding(horizontal = 6.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                        Row(horizontalArrangement = Arrangement.spacedBy((-4).dp)) {
                            for (c in pal.colors) Box(Modifier.size(10.dp).background(c.ui(), CircleShape))
                        }
                        Spacer(Modifier.width(4.dp))
                        Text(loc(pal.title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                             fontSize = 11.sp, maxLines = 1)
                    }
                }
            }
            CutSlider("Intensity", l.intensity) { v -> tap { it.copy(leak = l.copy(intensity = v)) } }
            CutSlider("Speed", l.speed) { v -> tap { it.copy(leak = l.copy(speed = v)) } }
            CutSlider("Leaks", l.count.toDouble(), 1.0..6.0, whole = true) { v ->
                tap { it.copy(leak = l.copy(count = v.roundToInt())) }
            }
            WideButton("Shuffle") { tap { it.copy(leak = l.copy(seed = l.seed + 1)) } }
        }
        CutStyleKind.glitch -> {
            val g = style.glitchSettings
            CutSlider("Block size", g.blockSize) { v -> tap { it.copy(glitch = g.copy(blockSize = v)) } }
            CutSlider("Randomness", g.randomness) { v -> tap { it.copy(glitch = g.copy(randomness = v)) } }
            CutSlider("RGB split", g.rgbSplit) { v -> tap { it.copy(glitch = g.copy(rgbSplit = v)) } }
            OnOffRow("Flash at the switch", isOn = g.flash) { on -> tap { it.copy(glitch = g.copy(flash = on)) } }
            WideButton("Shuffle") { tap { it.copy(glitch = g.copy(seed = g.seed + 1)) } }
        }
    }
    WideButton("Reset") { model.resetCutStyle(scrub) }
}

/** Snappiness and Motion blur of a zoom, slide or pop (TRANS-00). */
@Composable
fun CutMotionControls(model: EditorModel, cut: CutTransition, scrub: (Double) -> Unit) {
    CutSlider("Snappiness", cut.snapAmount) { v -> model.cutMotionChanged(scrub, snap = v) }
    CutSlider("Motion blur", cut.shutterAngle, 0.0..360.0, degrees = true) { v ->
        model.cutMotionChanged(scrub, shutter = Math.round(v).toDouble())
    }
}

private fun RGBA.ui() = Color(r.toFloat().coerceIn(0f, 1f), g.toFloat().coerceIn(0f, 1f), b.toFloat().coerceIn(0f, 1f))

/**
 * A titled slider with its value (percent, degrees or a whole number), live like on iPhone: each move is set
 * (EditorModel.editLive), the whole drag is one undo step when the finger lifts.
 */
@Composable
fun CutSlider(title: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, degrees: Boolean = false,
              whole: Boolean = false, set: (Double) -> Unit) {
    var v by remember(value) { mutableStateOf(value) }
    Column {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold)
            Spacer(Modifier.weight(1f))
            Text(when {
                degrees -> "${v.roundToInt()}°"
                whole -> "${v.roundToInt()}"
                else -> "${(v * 100).roundToInt()}"
            }, color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v.coerceIn(range), range, {
            val n = if (whole) it.roundToInt().toDouble() else it
            if (n != v) { v = n; SliderDrag.down = true; set(n) }
        }, {
            if (!SliderDrag.down) set(v)
            SliderDrag.lifted()
        })
    }
}

@Composable
fun WideButton(title: String, action: () -> Unit) {
    Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
         modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = action).padding(vertical = 10.dp))
}

/** iOS ColorControl's quick colors. */
@Composable
private fun ColorDots(current: RGBA, pick: (RGBA) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        val colors = listOf(RGBA.white) + RGBA.palette.filter { !it.near(RGBA.white) } +
            listOf(RGBA(0.04, 0.52, 1.0), RGBA(1.0, 0.18, 0.57))
        for (c in colors) {
            val on = c.near(current)
            Box(Modifier.size(32.dp).background(c.ui(), CircleShape)
                    .border(if (on) 3.dp else 1.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.2f), CircleShape)
                    .clickable { pick(c) })
        }
    }
}
