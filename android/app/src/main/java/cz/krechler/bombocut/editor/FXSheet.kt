// The Effects panel (iOS FXSheet.swift): what it works on, the library of effects and every effect's settings.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc

// MARK: Effects (iOS FXSheet, iOS 1.5 13): effects stack. A tap puts an effect on top of the others, a tap on one that
// is on takes it off; with two or more each tile shows its number and Order changes the order. Settings behind Fine-tune.

/** What the Effects panel works on: the picked text, picture or video layer (iOS 1.4.1), else the picked clip. */
val EditorModel.fxLayer: cz.krechler.bombocut.model.Overlay? get() = selectedOverlay
/** iOS 1.5 24: a Stack takes the whole frame effects and the shadows on its picture. */
val EditorModel.fxStack: cz.krechler.bombocut.model.ClipStack? get() = if (selectedOverlay == null) selectedStack else null
val EditorModel.canFX: Boolean get() = selectedOverlay != null || selectedStack != null || selectedIndex != null
/** Every effect on the picked clip or layer, in order. */
val EditorModel.editedFXs: List<cz.krechler.bombocut.model.ClipFX>
    get() = if (selectedOverlay != null) fxLayer?.fxs ?: emptyList() else fxStack?.fxs ?: selectedIndex?.let { project.clips[it].fxs } ?: emptyList()
val EditorModel.editedFX: cz.krechler.bombocut.model.ClipFX? get() = editedFXs.firstOrNull()

/** The whole stack, one undo step. */
fun EditorModel.setFXs(all: List<cz.krechler.bombocut.model.ClipFX>) {
    selectedOverlay?.let { o ->
        val fit = all.filter { it.kind.fits(o) }
        if (fit != o.fxs) changeOverlay(o.id) { it.withFXs(fit) }
        return
    }
    fxStack?.let { st ->
        val fit = all.filter { it.kind.fitsStack }
        if (fit != st.fxs) changeStack { it.withFXs(fit) }
        return
    }
    val i = selectedIndex ?: return
    if (project.clips[i].fxs == all) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].withFXs(all) }) }
}

/** One effect changed in the stack (its kind stays), remembered for next time (iOS FXMemory). */
fun EditorModel.setFX(fx: cz.krechler.bombocut.model.ClipFX) {
    val all = editedFXs
    val j = all.indexOfFirst { it.kind == fx.kind }
    if (j < 0) return
    setFXs(all.toMutableList().also { it[j] = fx })
    fx.remember()
}

/** A tap on a tile: on top of the others, or off when it is on; a short note when it doesn't go well with the rest. */
fun EditorModel.toggleFX(kind: cz.krechler.bombocut.model.FXKind) {
    val all = editedFXs.toMutableList()
    val j = all.indexOfFirst { it.kind == kind }
    if (j >= 0) { all.removeAt(j); setFXs(all); return }
    fxLayer?.let { if (!kind.fits(it)) return }
    fxStack?.let { if (!kind.fitsStack) return }
    val before = cz.krechler.bombocut.model.FXStack.warning(all)
    all.add(cz.krechler.bombocut.model.ClipFX.remembered(kind))
    cz.krechler.bombocut.model.FXStack.warning(all)?.let { if (it != before) toast(loc(it)) }
    setFXs(all)
}

@Composable
fun FXSheet(model: EditorModel) {
    if (!model.canFX) return
    val on = model.editedFXs
    val layer = model.fxLayer
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    var focus by remember(model.selectedClipID, model.selectedOverlayID) { mutableStateOf<cz.krechler.bombocut.model.FXKind?>(null) }
    var ordering by remember(model.selectedClipID, model.selectedOverlayID) { mutableStateOf(false) }
    val fx = focus?.let { k -> on.firstOrNull { it.kind == k } }
    if (ordering && on.size > 1) { FXOrderList(model, on) { ordering = false }; return }
    if (fx == null) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Effects"), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
            if (on.size > 1) Text(loc("Order").uppercase(), color = Color.White, fontWeight = FontWeight.Black, fontSize = 12.sp,
                modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(8.dp))
                    .clickable { ordering = true }.padding(horizontal = 12.dp, vertical = 6.dp))
        }
        val stack = model.fxStack
        val offered = cz.krechler.bombocut.model.LibraryShelf.fxLibrary.filter { if (layer != null) it.fits(layer) else if (stack != null) it.fitsStack else true }
        // Favorites, All and the categories on top (iOS 1.4 31)
        LibraryShelfView(cz.krechler.bombocut.model.LibraryShelf.Library.effects,
                         cz.krechler.bombocut.model.LibraryShelf.used(cz.krechler.bombocut.model.LibraryShelf.fxCategories, offered.map { cz.krechler.bombocut.model.LibraryShelf.categories(it) }),
                         "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.") { shelf, favorites, toggle ->
            val kinds = cz.krechler.bombocut.model.LibraryShelf.filter(offered, shelf, favorites, { cz.krechler.bombocut.model.LibraryShelf.favoriteID(it) },
                                                                      { cz.krechler.bombocut.model.LibraryShelf.categories(it) })
            LibraryGrid(kinds) { k, mod ->
                val n = on.indexOfFirst { it.kind == k }.takeIf { it >= 0 }
                val fid = cz.krechler.bombocut.model.LibraryShelf.favoriteID(k)
                LibraryTile(k.title, n != null, mod, pick = { model.toggleFX(k) },
                            adjust = { if (n == null) model.toggleFX(k); focus = k }, badge = if (on.size > 1) n?.plus(1) else null,
                            liked = fid in favorites, toggleLike = { toggle(fid) })
            }
        }
        cz.krechler.bombocut.model.FXStack.warning(on)?.let { WarningNote(it) }
        FXApplyRow(model)
        return
    }
    AdjustHeader(fx.kind.title) { focus = null }
    FXSettings(model, fx, layer)
    Row(horizontalArrangement = gap) {
        FXPill("Reset", false) { model.setFX(cz.krechler.bombocut.model.ClipFX.factory(fx.kind)) }
        FXPill("Remove", false) { model.toggleFX(fx.kind); focus = null }
    }
    FXApplyRow(model)
}

/** A short orange note (iOS warningNote). */
@Composable
fun WarningNote(text: String) {
    Text(loc(text), color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 12.sp,
         modifier = Modifier.fillMaxWidth().background(Color(0xFFFF9F0A).copy(alpha = 0.12f), androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).padding(10.dp))
}

@Composable
fun FXPill(label: String, on: Boolean, tap: () -> Unit) {
    Text(loc(label), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
             .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
}

@Composable
fun FXSlider(label: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, degrees: Boolean = false, shown: ((Double) -> String)? = null, set: (Double) -> Unit) {
    var v by remember(label, value) { mutableStateOf(value) }
    Row {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(shown?.invoke(v) ?: if (degrees) "${Math.round(v)}°" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    LiveSlider(v.coerceIn(range), range, { v = it }, set)
}

/** A gray line under an effect's settings. */
@Composable
fun FXNote(text: String) = Text(loc(text), color = Theme.muted, fontSize = 12.sp)

/** One on / off setting with what it does under its name (iOS OnOffRow). */
@Composable
fun FXSwitch(title: String, subtitle: String?, on: Boolean, set: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { set(!on) }, verticalAlignment = Alignment.CenterVertically) {
        androidx.compose.foundation.layout.Column(Modifier.weight(1f)) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
            if (subtitle != null) Text(loc(subtitle), color = Theme.muted, fontSize = 12.sp)
        }
        androidx.compose.material3.Switch(on, { set(it) }, colors = androidx.compose.material3.SwitchDefaults.colors(
            checkedThumbColor = Color.Black, checkedTrackColor = Theme.accent, uncheckedTrackColor = Theme.panel2, uncheckedThumbColor = Color.White))
    }
}

/** The Order list (iOS FXOrderList): the top one goes on last, on top of the others; arrows move, minus takes off. */
@Composable
private fun FXOrderList(model: EditorModel, on: List<cz.krechler.bombocut.model.ClipFX>, done: () -> Unit) {
    AdjustHeader("Order", done)
    Text(loc("Use the arrows to change the order. The top one goes on last, on top of the others."), color = Theme.muted, fontSize = 12.sp)
    val shown = on.reversed()
    for ((i, f) in shown.withIndex()) {
        val n = on.size - i
        Row(Modifier.fillMaxWidth().background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("$n", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 12.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.size(22.dp).background(Theme.accent, androidx.compose.foundation.shape.CircleShape))
            Text(loc(f.kind.title), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            fun move(to: Int) { val l = shown.toMutableList(); val x = l.removeAt(i); l.add(to, x); model.setFXs(l.reversed()) }
            Text("▲", color = if (i > 0) Color.White else Theme.muted, modifier = Modifier.clickable(enabled = i > 0) { move(i - 1) }.padding(6.dp))
            Text("▼", color = if (i < shown.size - 1) Color.White else Theme.muted, modifier = Modifier.clickable(enabled = i < shown.size - 1) { move(i + 1) }.padding(6.dp))
            Text("−", color = Color(0xFFFF453A), fontWeight = FontWeight.Black, fontSize = 18.sp,
                 modifier = Modifier.clickable { model.setFXs(on.filter { it.kind != f.kind }) }.padding(6.dp))
        }
    }
    Text(loc("The order changes how the picture looks mix (VHS, Dadcam) and the two shadows. Censor, Camera Shake, Stop Motion and Slow Shutter always work at their own step."),
         color = Theme.muted, fontSize = 12.sp)
    cz.krechler.bombocut.model.FXStack.warning(on)?.let { WarningNote(it) }
}

/** One effect's settings (iOS FXSheet.settings). */
@Composable
private fun FXSettings(model: EditorModel, fx: cz.krechler.bombocut.model.ClipFX, layer: cz.krechler.bombocut.model.Overlay?) {
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    @Composable
    fun rates(fps: Double, set: (Double) -> Unit) {
        Text(loc("Frame rate"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Row(horizontalArrangement = gap) {
            for (r in cz.krechler.bombocut.model.StopMotionFX.rates) FXPill("${r.toInt()} fps", kotlin.math.abs(fps - r) < 0.01) { set(r) }
        }
    }
    @Composable fun label(t: String) = Text(loc(t), color = Theme.muted, fontWeight = FontWeight.Bold)
    when (fx.kind) {
        cz.krechler.bombocut.model.FXKind.cameraShake -> {
            val s = fx.shakeSettings
            Row(horizontalArrangement = gap) {
                for (st in cz.krechler.bombocut.model.ShakeStyle.entries) FXPill(st.title, s.style == st) { model.setFX(fx.copy(shake = s.copy(style = st))) }
            }
            FXSlider("Intensity", s.intensity) { model.setFX(fx.copy(shake = s.copy(intensity = it))) }
            FXSlider("Speed", s.frequency) { model.setFX(fx.copy(shake = s.copy(frequency = it))) }
            FXSlider("Rotation", s.rotation) { model.setFX(fx.copy(shake = s.copy(rotation = it))) }
            FXSlider("Motion blur", s.shutter, 0.0..360.0, degrees = true) { model.setFX(fx.copy(shake = s.copy(shutter = Math.round(it).toDouble()))) }
            Row(horizontalArrangement = gap) {
                FXPill("Shuffle", false) { model.setFX(fx.copy(shake = s.copy(seed = s.seed + 1))) }
                if (layer == null) FXPill("Hide edges", s.autoZoom) { model.setFX(fx.copy(shake = s.copy(autoZoom = !s.autoZoom))) }
            }
        }
        cz.krechler.bombocut.model.FXKind.censor, cz.krechler.bombocut.model.FXKind.censorBar -> CensorSettings(model, fx, layer)
        cz.krechler.bombocut.model.FXKind.vhs -> {
            val v = fx.vhsSettings
            FXSlider("Intensity", v.intensity) { model.setFX(fx.copy(vhs = v.copy(intensity = it))) }
            FXSlider("Softness", v.softness) { model.setFX(fx.copy(vhs = v.copy(softness = it))) }
            FXSlider("Color bleed", v.bleed) { model.setFX(fx.copy(vhs = v.copy(bleed = it))) }
            FXSlider("Jitter", v.jitter) { model.setFX(fx.copy(vhs = v.copy(jitter = it))) }
            FXSlider("Noise", v.noise) { model.setFX(fx.copy(vhs = v.copy(noise = it))) }
            FXSlider("Dropouts", v.dropouts) { model.setFX(fx.copy(vhs = v.copy(dropouts = it))) }
            FXSlider("Scanlines", v.scanlines) { model.setFX(fx.copy(vhs = v.copy(scanlines = it))) }
            FXSwitch("Tracking band", "The noisy, torn strip near the bottom of the picture", v.tracking) { model.setFX(fx.copy(vhs = v.copy(tracking = it))) }
            if (v.tracking) FXSlider("Tracking", v.trackingAmount) { model.setFX(fx.copy(vhs = v.copy(trackingAmount = it))) }
            FXSwitch("Torn bottom", "The noisy strip at the very bottom, like a VCR's head switching", v.bottomNoise) { model.setFX(fx.copy(vhs = v.copy(bottomNoise = it))) }
            FXSwitch("Dark edges", "Ragged black edges left and right, like a tape on a TV", v.edges) { model.setFX(fx.copy(vhs = v.copy(edges = it))) }
            label("Screen text")
            Row(horizontalArrangement = gap) {
                for (t in cz.krechler.bombocut.model.VHSText.entries) FXPill(t.title, v.text == t) { model.setFX(fx.copy(vhs = v.copy(text = t))) }
            }
            FXSwitch("Clock", "When the clip was shot, under SP, like 3:48 PM", v.time) { model.setFX(fx.copy(vhs = v.copy(time = it))) }
            FXSwitch("Date stamp", "The day the clip was shot, bottom right, like a camcorder", v.date) { model.setFX(fx.copy(vhs = v.copy(date = it))) }
            FXSwitch("Timecode", "A running timecode in a black box", v.timecode) { model.setFX(fx.copy(vhs = v.copy(timecode = it))) }
        }
        cz.krechler.bombocut.model.FXKind.dropShadow -> {
            val sh = fx.shadowSettings
            label("Color")
            Swatches(sh.color) { c -> model.setFX(fx.copy(shadow = sh.copy(color = c))) }
            FXSlider("Shadow opacity", sh.opacity) { model.setFX(fx.copy(shadow = sh.copy(opacity = it))) }
            FXSlider("Shadow blur", sh.blur) { model.setFX(fx.copy(shadow = sh.copy(blur = it))) }
            FXSlider("Shadow distance", sh.distance) { model.setFX(fx.copy(shadow = sh.copy(distance = it))) }
            FXSlider("Shadow angle", sh.angle, 0.0..360.0, degrees = true) { model.setFX(fx.copy(shadow = sh.copy(angle = Math.round(it).toDouble()))) }
        }
        cz.krechler.bombocut.model.FXKind.contactShadow -> {
            val c = fx.contactSettings
            Row(horizontalArrangement = gap) {
                FXPill("In front", !c.behind) { model.setFX(fx.copy(contact = c.copy(behind = false))) }
                FXPill("Behind", c.behind) { model.setFX(fx.copy(contact = c.copy(behind = true))) }
            }
            FXSlider("Shadow angle", c.angle, -75.0..75.0, degrees = true) { model.setFX(fx.copy(contact = c.copy(angle = Math.round(it).toDouble()))) }
            FXSlider("Shadow length", c.length) { model.setFX(fx.copy(contact = c.copy(length = it))) }
            FXSlider("Shadow opacity", c.opacity) { model.setFX(fx.copy(contact = c.copy(opacity = it))) }
            FXSlider("Shadow blur", c.blur) { model.setFX(fx.copy(contact = c.copy(blur = it))) }
            FXSlider("Shadow fade", c.fade) { model.setFX(fx.copy(contact = c.copy(fade = it))) }
        }
        cz.krechler.bombocut.model.FXKind.stopMotion -> {
            val m = fx.stopMotionSettings
            rates(m.fps) { model.setFX(fx.copy(stopMotion = m.copy(fps = it))) }
        }
        cz.krechler.bombocut.model.FXKind.slowShutter -> {
            val m = fx.slowShutterSettings
            rates(m.fps) { model.setFX(fx.copy(slowShutter = m.copy(fps = it))) }
            FXSlider("Exposure", m.shutter, 0.1..1.0) { model.setFX(fx.copy(slowShutter = m.copy(shutter = it))) }
        }
        cz.krechler.bombocut.model.FXKind.dadcam -> {
            val d = fx.dadcamSettings
            FXSlider("Strength", d.strength) { model.setFX(fx.copy(dadcam = d.copy(strength = it))) }
            // iOS 1.5 18: one slider that snaps to 144p / 240p / 360p / 480p / 576p / 720p
            val steps = cz.krechler.bombocut.model.DadcamResolution.entries
            FXSlider("Resolution", d.resolution.step.toDouble(), 0.0..(steps.size - 1).toDouble(),
                     shown = { cz.krechler.bombocut.model.DadcamResolution.snapped(it).title }) {
                model.setFX(fx.copy(dadcam = d.copy(resolution = cz.krechler.bombocut.model.DadcamResolution.snapped(it))))
            }
            FXSlider("Glow", d.glow) { model.setFX(fx.copy(dadcam = d.copy(glow = it))) }
            FXSlider("Stars", d.stars) { model.setFX(fx.copy(dadcam = d.copy(stars = it))) }
            FXSlider("Lens dirt", d.dirt) { model.setFX(fx.copy(dadcam = d.copy(dirt = it))) }
            FXSlider("Sharpening", d.sharpen) { model.setFX(fx.copy(dadcam = d.copy(sharpen = it))) }
            label("Color")
            Row(horizontalArrangement = gap) {
                for (c in cz.krechler.bombocut.model.DadcamColor.entries) FXPill(c.title, d.color == c) { model.setFX(fx.copy(dadcam = d.copy(color = c))) }
            }
        }
        cz.krechler.bombocut.model.FXKind.lowQuality -> {
            val q = fx.lowQualitySettings
            FXSlider("Pixelation", q.pixelation) { model.setFX(fx.copy(lowQuality = q.copy(pixelation = it))) }
            FXSlider("Color loss", q.colorLoss) { model.setFX(fx.copy(lowQuality = q.copy(colorLoss = it))) }
            FXSlider("Sharpness loss", q.blur) { model.setFX(fx.copy(lowQuality = q.copy(blur = it))) }
            FXSlider("Sharpening", q.sharpen) { model.setFX(fx.copy(lowQuality = q.copy(sharpen = it))) }
            FXSlider("Noise", q.noise) { model.setFX(fx.copy(lowQuality = q.copy(noise = it))) }
        }
        cz.krechler.bombocut.model.FXKind.lensBlur -> {
            val l = fx.lensSettings
            FXSlider("Amount", l.amount) { model.setFX(fx.copy(lens = l.copy(amount = it))) }
            label("Blades")
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (b in cz.krechler.bombocut.model.BokehBlades.entries) FXPill(b.title, l.blades == b) { model.setFX(fx.copy(lens = l.copy(blades = b))) }
            }
            FXSlider("Imperfections", l.imperfections) { model.setFX(fx.copy(lens = l.copy(imperfections = it))) }
            FXSlider("Highlights", l.highlights) { model.setFX(fx.copy(lens = l.copy(highlights = it))) }
            BokehSubjectRow(l.useSubject, l.subject, { model.setFX(fx.copy(lens = l.copy(useSubject = it))) }) { model.setFX(fx.copy(lens = l.copy(subject = it))) }
        }
        cz.krechler.bombocut.model.FXKind.helios -> {
            val h = fx.heliosSettings
            FXSlider("Amount", h.amount) { model.setFX(fx.copy(helios = h.copy(amount = it))) }
            FXSlider("Swirl", h.swirl) { model.setFX(fx.copy(helios = h.copy(swirl = it))) }
            FXSlider("Sharp area", h.sharpArea) { model.setFX(fx.copy(helios = h.copy(sharpArea = it))) }
            FXSlider("Highlights", h.highlights) { model.setFX(fx.copy(helios = h.copy(highlights = it))) }
            BokehSubjectRow(h.useSubject, h.subject, { model.setFX(fx.copy(helios = h.copy(useSubject = it))) }) { model.setFX(fx.copy(helios = h.copy(subject = it))) }
        }
        cz.krechler.bombocut.model.FXKind.gaussianBlur -> {
            FXSlider("Amount", fx.gaussianSettings.amount) { model.setFX(fx.copy(gaussian = cz.krechler.bombocut.model.GaussianBlurFX(it))) }
            FXNote("Softens the whole picture. On a GIF, a cut-out or a text its edge blurs too.")
        }
        cz.krechler.bombocut.model.FXKind.invertColor -> {
            val v = fx.invertSettings
            label("Channels")
            Row(horizontalArrangement = gap) {
                FXPill("R", v.red) { model.setFX(fx.copy(invert = v.copy(red = !v.red))) }
                FXPill("G", v.green) { model.setFX(fx.copy(invert = v.copy(green = !v.green))) }
                FXPill("B", v.blue) { model.setFX(fx.copy(invert = v.copy(blue = !v.blue))) }
            }
            FXNote("Turns the colors to their negative. Switch R, G or B off to keep that channel as it is. On a GIF, a cut-out or a text the see-through parts stay see-through.")
        }
        cz.krechler.bombocut.model.FXKind.wiggle -> {
            val w = fx.wiggleSettings
            FXSlider("Amount", w.amount) { model.setFX(fx.copy(wiggle = w.copy(amount = it))) }
            FXSlider("Size", w.size) { model.setFX(fx.copy(wiggle = w.copy(size = it))) }
            FXSlider("Speed", w.speed) { model.setFX(fx.copy(wiggle = w.copy(speed = it))) }
            FXNote("Moves the picture a little with a living noise, like a hand drawn frame. Size goes from a fine shimmer to big slow waves, Speed 0 holds a still warp. On a GIF, a cut-out or a text the edge wobbles too.")
        }
    }
}

@Composable
private fun BokehSubjectRow(use: Boolean, subject: cz.krechler.bombocut.model.BokehSubject, setUse: (Boolean) -> Unit, setSubject: (cz.krechler.bombocut.model.BokehSubject) -> Unit) {
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    Row(horizontalArrangement = gap) { FXPill("Use subject", use) { setUse(!use) } }
    if (use) Row(horizontalArrangement = gap) {
        for (k in cz.krechler.bombocut.model.BokehSubject.entries) FXPill(k.title, subject == k) { setSubject(k) }
    }
}

/** Apply to (iOS ApplyRow .fx / .overlayFX): the effects with their settings on other clips, or the layers that take them. */
@Composable
private fun FXApplyRow(model: EditorModel) {
    if (model.editedFXs.isEmpty()) return
    if (model.fxStack == null && model.fxLayer?.isAdjustment != true) {
        if (model.fxLayer != null) LayerApplyRow(model, LayerApply.fx) else ApplyAllRow(model, ApplyKind.fx)
    }
    // effects onto any kind that takes them (iOS 1.5 24: a clip's effects onto an adjustment layer, a Stack...)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.fx)
}
