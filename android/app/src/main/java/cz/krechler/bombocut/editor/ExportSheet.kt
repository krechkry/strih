// Part port of Bombocut/Editor/Sheets.swift (ExportSheet): a preset, or resolution, frame rate, bitrate and codec by
// hand, the size it will be, HDR export, render, save to the gallery.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.material.icons.filled.Close
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.engine.ExportMath
import cz.krechler.bombocut.engine.ExportPreset
import cz.krechler.bombocut.engine.ExportSettings
import cz.krechler.bombocut.engine.HdrExport
import cz.krechler.bombocut.model.Project

@Composable
fun ExportSheet(project: Project, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val practice = cz.krechler.bombocut.helper.LocalHelperPractice.current
    val run = remember { ExportRun(context.applicationContext, scope) }
    cz.krechler.bombocut.app.KeepScreenOn(run.running)
    androidx.compose.runtime.DisposableEffect(run.running) {
        cz.krechler.bombocut.app.Exporting.on = run.running
        onDispose { cz.krechler.bombocut.app.Exporting.on = false }
    }
    // Back never throws a running export away (Cancel does); from a trouble page it goes to the settings, else it leaves
    // this page, not the editor
    androidx.activity.compose.BackHandler {
        when (run.phase) {
            ExportRun.Phase.Exporting -> android.widget.Toast.makeText(context, loc("Keep the app open while exporting."), android.widget.Toast.LENGTH_SHORT).show()
            is ExportRun.Phase.Failed, ExportRun.Phase.TooHeavy -> run.back()
            else -> close()
        }
    }

    Column(Modifier.fillMaxSize().background(Theme.panel).clickable(interactionSource = null, indication = null) {}.safeDrawingPadding()) {
        Box(Modifier.fillMaxWidth().height(60.dp).padding(horizontal = 20.dp), contentAlignment = Alignment.Center) {
            Text(loc("Export"), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            if (run.phase !is ExportRun.Phase.Done && !run.running)
                Box(Modifier.align(Alignment.CenterStart).size(36.dp).background(Theme.panel2, androidx.compose.foundation.shape.CircleShape).clickable(onClick = close),
                    contentAlignment = Alignment.Center) {
                    androidx.compose.material3.Icon(androidx.compose.material.icons.Icons.Filled.Close, loc("Close"), Modifier.size(18.dp), tint = Color.White.copy(alpha = 0.8f))
                }
        }
        when (val p = run.phase) {
            ExportRun.Phase.Setup -> Unit
            ExportRun.Phase.Exporting -> ExportingPage(run)
            is ExportRun.Phase.Done -> ExportDonePage(run, p, project, close)
            is ExportRun.Phase.Failed -> ExportFailedPage(run, p.message)
            ExportRun.Phase.TooHeavy -> ExportHeavyPage(run)
        }
        ExportSetup(project, shown = run.phase == ExportRun.Phase.Setup) {
            // Bombo's practice project is never really exported
            if (practice) close() else run.start(project, it)
        }
    }
}

/** What the export page remembers between exports (iOS @AppStorage export.*). */
private class ExportPrefs(context: android.content.Context) {
    private val p = context.getSharedPreferences("bombocut", android.content.Context.MODE_PRIVATE)
    var autoBitrate: Boolean get() = p.getBoolean("export.autoBitrate", true); set(v) = p.edit().putBoolean("export.autoBitrate", v).apply()
    var bitrate: Double get() = p.getFloat("export.bitrate", 12f).toDouble(); set(v) = p.edit().putFloat("export.bitrate", v.toFloat()).apply()
    var customW: Int get() = p.getInt("export.customW", 1920); set(v) = p.edit().putInt("export.customW", v).apply()
    var customH: Int get() = p.getInt("export.customH", 1080); set(v) = p.edit().putInt("export.customH", v).apply()
    var endCard: Boolean get() = p.getBoolean("export.endCard", true); set(v) = p.edit().putBoolean("export.endCard", v).apply()
    /** HDR export, remembered for the next export (iOS @AppStorage export.hdr). */
    var hdr: Boolean get() = p.getBoolean("export.hdr", false); set(v) = p.edit().putBoolean("export.hdr", v).apply()
}

/** The settings page (iOS setupForm): presets, Resolution, Frame rate, Bitrate, Codec and the Export button. It stays while
 *  another page shows (`shown` false), so Cancel and Back find it the way it was left. */
@Composable
private fun ExportSetup(project: Project, shown: Boolean, start: (ExportSettings) -> Unit) {
    val context = LocalContext.current
    val prefs = remember { ExportPrefs(context) }
    var preset by remember { mutableStateOf<String?>(null) }
    var shortSide by remember { mutableStateOf(1080) }
    var fps by remember { mutableStateOf(30.0) }
    var hevc by remember { mutableStateOf(false) }
    var autoBitrate by remember { mutableStateOf(prefs.autoBitrate) }
    var bitrate by remember { mutableStateOf(prefs.bitrate) }
    var customW by remember { mutableStateOf(prefs.customW) }
    var customH by remember { mutableStateOf(prefs.customH) }
    var customFps by remember { mutableStateOf("") }
    var hdr by remember { mutableStateOf(prefs.hdr) }
    // the end card: everyone can switch it off; only the full version remembers it, in the trial and after it every
    // export starts with the card on again (iOS cardForgotten / cardOffOnce)
    val access by cz.krechler.bombocut.app.Purchases.access.collectAsState()
    val cardForgotten = access !is cz.krechler.bombocut.app.Purchases.Access.Owned
    var cardOffOnce by remember { mutableStateOf(false) }
    var endCardPref by remember { mutableStateOf(prefs.endCard) }
    val withEndCard = if (cardForgotten) !cardOffOnce else endCardPref
    var boughtHere by remember { mutableStateOf(false) }
    LaunchedEffect(access) {
        if (EndCardBuy.keepOff(boughtHere, access)) { endCardPref = false; prefs.endCard = false; boughtHere = false }
    }
    val buyError by cz.krechler.bombocut.app.Purchases.error.collectAsState()
    if (boughtHere && buyError != null) androidx.compose.material3.AlertDialog(
        onDismissRequest = { cz.krechler.bombocut.app.Purchases.error.value = null; boughtHere = false },
        confirmButton = { androidx.compose.material3.TextButton({ cz.krechler.bombocut.app.Purchases.error.value = null; boughtHere = false }) { Text(loc("OK")) } },
        title = { Text("BOMBOCUT") }, text = { Text(buyError ?: "") })
    val (w, h) = ExportMath.outSize(project.canvas, shortSide, customW, customH)
    val tooBig = ExportMath.tooBigForH264(w, h)
    // Basic: the presets only (iOS `pro` in ExportSheet)
    val pro = cz.krechler.bombocut.app.UIMode.isPro
    val useHevc = HdrExport.hevc((hevc && pro && preset == null) || tooBig, hdr)
    val mbps = ExportPreset.all.firstOrNull { it.id == preset }?.mbps
        ?: if (autoBitrate) ExportMath.autoBitrate(w, h, fps, useHevc) else bitrate
    fun handPicked() { preset = null }
    // the first clip's size, frame rate and codec to start from (iOS matchFirstClip, "Same as your first clip")
    var matched by remember { mutableStateOf<ExportMath.Match?>(null) }
    androidx.compose.runtime.LaunchedEffect(project.id) {
        val m = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { ExportMath.firstClip(project) }
        // Basic with nothing to match (only photos): Full HD 30 for socials
        if (m == null) { if (!pro) ExportPreset.all.first().let { preset = it.id; shortSide = it.shortSide; fps = it.fps }; return@LaunchedEffect }
        matched = m
        shortSide = m.shortSide; fps = m.fps; hevc = m.hevc; customFps = ""; preset = null
    }
    val isMatched = matched?.let { preset == null && it.shortSide == shortSide && it.fps == fps && (it.hevc == useHevc || !pro) } == true

    val part = project.exportPart
    var asking by remember { mutableStateOf<ExportSettings?>(null) }
    asking?.let { st -> PartQuestion(project, part ?: return@let, { asking = null; start(st.copy(range = part)) },
                                     { asking = null; start(st) }) { asking = null } }
    val scroll = rememberScrollState()
    if (!shown) return
    Column(Modifier.fillMaxSize().padding(horizontal = 20.dp)) {
    Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(scroll), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // a part of the timeline is set: an orange note at the top (iOS partGroup)
        if (part != null) Text("\u26A0 " + cz.krechler.bombocut.app.locf("Exporting only part: %@ to %@ (%@)",
                                   cz.krechler.bombocut.app.Fmt.time(part.start), cz.krechler.bombocut.app.Fmt.time(part.end), partSeconds(part.length)),
                               color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 14.sp,
                               modifier = Modifier.fillMaxWidth().background(Color(0xFFFF9F0A).copy(alpha = 0.13f), RoundedCornerShape(14.dp))
                                   .border(1.dp, Color(0xFFFF9F0A).copy(alpha = 0.4f), RoundedCornerShape(14.dp)).padding(horizontal = 14.dp, vertical = 11.dp))
        Label("Presets")
        Column(Modifier.helperAnchor(HelperAnchor.exportPresets), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // always there (the page doesn't jump): lime while in use, dim when there is no video to match
        Column(Modifier.fillMaxWidth().background(if (isMatched) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
                   .clickable(enabled = matched != null) {
                       val m = matched ?: return@clickable
                       preset = null; shortSide = m.shortSide; fps = m.fps; customFps = ""; hevc = m.hevc
                       autoBitrate = true; prefs.autoBitrate = true
                   }
                   .padding(10.dp).then(if (matched == null) Modifier.alpha(0.45f) else Modifier),
               horizontalAlignment = Alignment.CenterHorizontally) {
            val ink = if (isMatched) Color.Black else Color.White
            Text(loc("Same as your first clip"), color = ink, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1)
            Text(matched?.let { ExportMath.detail(it) } ?: " ", color = ink.copy(alpha = 0.65f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
        for (row in ExportPreset.all.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (p in row) {
                val (pw, ph) = project.canvas.size(p.shortSide)
                val on = preset == p.id
                Column(Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp)).clickable {
                    preset = p.id; shortSide = p.shortSide; fps = p.fps; customFps = ""; hevc = false
                }.padding(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(loc(p.title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1)
                    Text("${pw}x$ph", color = (if (on) Color.Black else Color.White).copy(alpha = 0.65f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        }
        if (pro) {
        Label("Resolution")
        Chips(ExportMath.sizes + (loc("Custom") to 0), shortSide) { shortSide = it; handPicked() }
        if (shortSide == 0) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                NumberField("Width", customW, Modifier.weight(1f)) { customW = it; prefs.customW = it }
                Text("×", color = Theme.muted, fontWeight = FontWeight.Bold)
                NumberField("Height", customH, Modifier.weight(1f)) { customH = it; prefs.customH = it }
                Text(loc("Aspect"), color = Color.White, fontWeight = FontWeight.Bold,
                     modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable {
                         customH = cz.krechler.bombocut.model.Canvas.even(customW / project.canvas.aspect); prefs.customH = customH
                     }.padding(horizontal = 14.dp, vertical = 10.dp))
            }
            if (kotlin.math.abs(w.toDouble() / h - project.canvas.aspect) > 0.01)
                Note(cz.krechler.bombocut.app.locf("Different shape than the canvas (%@). Clips fit or fill this frame instead.", project.canvas.label))
        }
        Label("Frame rate")
        Chips(ExportMath.rates.map { cz.krechler.bombocut.app.Fmt.g(it) to it }, if (customFps.isEmpty()) fps else -1.0) {
            fps = it; customFps = ""; handPicked()
        }
        Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp)).padding(horizontal = 14.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Custom fps"), color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            androidx.compose.foundation.text.BasicTextField(customFps, { t ->
                customFps = t.filter { it.isDigit() || it == '.' || it == ',' }.take(6)
                customFps.replace(',', '.').toDoubleOrNull()?.takeIf { it in 1.0..240.0 }?.let { fps = it; handPicked() }
            }, singleLine = true, textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontWeight = FontWeight.SemiBold,
               textAlign = androidx.compose.ui.text.style.TextAlign.End),
               cursorBrush = androidx.compose.ui.graphics.SolidColor(Theme.accent),
               keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal),
               modifier = Modifier.width(90.dp).padding(vertical = 10.dp),
               decorationBox = { inner -> Box(contentAlignment = Alignment.CenterEnd) {
                   if (customFps.isEmpty()) Text(loc("e.g. 18"), color = Theme.muted); inner() } })
        }
        Label("Bitrate")
        Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp)).padding(vertical = 4.dp)) {
            OnOffRow("Automatic", isOn = autoBitrate && preset == null) { autoBitrate = it; prefs.autoBitrate = it; handPicked() }
            Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) {
                    // a double tap: automatic again
                    SliderReset({ autoBitrate = true; prefs.autoBitrate = true; handPicked() }) {
                        BSlider(ExportMath.mbpsToSlider(mbps), 0.0..1.0, { x ->
                            bitrate = ExportMath.sliderToMbps(x); autoBitrate = false; handPicked()
                        }) { if (!autoBitrate) { prefs.bitrate = bitrate; prefs.autoBitrate = false } }
                    }
                }
                MbpsField(mbps) { bitrate = it; prefs.bitrate = it; autoBitrate = false; prefs.autoBitrate = false; handPicked() }
            }
        }
        }
        Note(cz.krechler.bombocut.app.locf("About %.0f MB for %@.", ExportMath.estimatedMB(mbps, (part?.length ?: project.duration) + if (withEndCard) cz.krechler.bombocut.engine.EndCard.length else 0.0), cz.krechler.bombocut.app.Fmt.duration(part?.length ?: project.duration)))
        if (pro) {
        Label("Codec")
        Chips(listOf("H.264" to false, "HEVC" to true), useHevc) { if (!tooBig && !hdr) { hevc = it; handPicked() } }
        Note(loc(if (hdr) "HDR is always 10-bit HEVC." else if (tooBig) "Above 4096 px only HEVC works." else "H.264 plays everywhere. HEVC is about 40% smaller at the same quality."))
        }
        // HDR export: 10-bit HEVC, HDR footage keeps its highlights; remembered for the next export (iOS hdrGroup)
        Label("HDR")
        OnOffRow("HDR export", "10-bit HEVC in HLG, like the iPhone films. HDR footage keeps its bright highlights on HDR screens.", hdr) {
            hdr = it; prefs.hdr = it
        }
        if (hdr) Note(loc("Filters and LUTs are SDR looks: on HDR footage they can flatten the brightest highlights."))
        Label("End card")
        OnOffRow("BOMBOCUT end card", "A short Made with BOMBOCUT card after your last clip. Thanks for spreading the word!", withEndCard) { on ->
            if (cardForgotten) cardOffOnce = !on else { endCardPref = on; prefs.endCard = on }
        }
        if (cardForgotten) Note(loc("You can turn it off for this export. The full version remembers your choice."))
        // bought from here to lose the card: it goes off right away, and stays off (iOS endCardGroup)
        if (EndCardBuy.showBuy(access)) {
            val activity = LocalContext.current as? android.app.Activity
            val busy by cz.krechler.bombocut.app.Purchases.busy.collectAsState()
            val price by cz.krechler.bombocut.app.Purchases.price.collectAsState()
            Row(Modifier.fillMaxWidth().padding(vertical = 6.dp).height(40.dp)
                    .background(Theme.accent.copy(alpha = if (busy) 0.5f else 1f), RoundedCornerShape(50))
                    .clickable(enabled = !busy && activity != null) {
                        boughtHere = true
                        activity?.let { cz.krechler.bombocut.app.Purchases.buy(it) }
                    },
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                if (busy) androidx.compose.material3.CircularProgressIndicator(color = Color.Black, strokeWidth = 2.dp,
                    modifier = Modifier.size(16.dp).padding(end = 2.dp))
                Text(cz.krechler.bombocut.app.locf("Buy for %@ to keep it off", price ?: cz.krechler.bombocut.app.Purchases.priceText()),
                     color = Color.Black, fontWeight = FontWeight.Black, fontSize = 15.sp, modifier = Modifier.padding(start = 8.dp))
            }
        }
        androidx.compose.foundation.layout.Spacer(Modifier.height(6.dp))
    }
        // always in reach under the settings
        Column(Modifier.fillMaxWidth().padding(vertical = 10.dp).helperAnchor(HelperAnchor.exportStart).background(Theme.accent, RoundedCornerShape(16.dp)).clickable {
            val st = ExportSettings(w, h, fps, mbps, useHevc, endCard = withEndCard, hdr = hdr)
            // a part is set (iOS 1.5 08): the question first, the part or all of it
            if (part != null) asking = st else start(st)
        }.padding(vertical = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(loc("Export"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp)
            Text("$w × $h · ${cz.krechler.bombocut.app.Fmt.g(fps)} fps · ${cz.krechler.bombocut.app.Fmt.cFixed(mbps, 1)} Mbps · ${if (useHevc) "HEVC" else "H.264"}",
                 color = Color.Black.copy(alpha = 0.65f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun Label(t: String) = Text(loc(t).uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)

@Composable
private fun Note(t: String) = Text(t, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)

/** A row of choices that scrolls sideways (iOS ChipRow). */
@Composable
private fun <V> Chips(items: List<Pair<String, V>>, selected: V, pick: (V) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((t, v) in items) {
            val on = v == selected
            Text(t, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable { pick(v) }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
}

@Composable
private fun NumberField(hint: String, value: Int, modifier: Modifier, set: (Int) -> Unit) {
    var text by remember(value) { mutableStateOf(value.toString()) }
    androidx.compose.foundation.text.BasicTextField(text, { t ->
        text = t.filter { it.isDigit() }.take(4)
        text.toIntOrNull()?.let(set)
    }, singleLine = true, textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontWeight = FontWeight.SemiBold,
       textAlign = androidx.compose.ui.text.style.TextAlign.Center),
       cursorBrush = androidx.compose.ui.graphics.SolidColor(Theme.accent),
       keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Number),
       modifier = modifier.background(Theme.panel2, RoundedCornerShape(12.dp)).padding(vertical = 12.dp),
       decorationBox = { inner -> Box(contentAlignment = Alignment.Center) { if (text.isEmpty()) Text(loc(hint), color = Theme.muted); inner() } })
}

/** The bitrate typed by hand, 0.1 to 200 Mbps (iOS TextField "Mbps"). Empty or out of range: the last good one stays. */
@Composable
private fun MbpsField(mbps: Double, set: (Double) -> Unit) {
    var typed by remember { mutableStateOf<String?>(null) }
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    androidx.compose.foundation.text.BasicTextField(typed ?: cz.krechler.bombocut.app.Fmt.g(Math.round(mbps * 10) / 10.0), { t ->
        typed = t.filter { it.isDigit() || it == '.' || it == ',' }.take(5)
        ExportMath.typedMbps(typed!!)?.let(set)
    }, singleLine = true, textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp,
       textAlign = androidx.compose.ui.text.style.TextAlign.End),
       cursorBrush = androidx.compose.ui.graphics.SolidColor(Theme.accent),
       keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal,
                                                                         imeAction = androidx.compose.ui.text.input.ImeAction.Done),
       keyboardActions = androidx.compose.foundation.text.KeyboardActions(onDone = { focus.clearFocus() }),
       modifier = Modifier.padding(start = 10.dp).width(52.dp).onFocusChanged { if (!it.isFocused) typed = null }.padding(vertical = 10.dp))
    Text("Mbps", color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, modifier = Modifier.padding(start = 6.dp))
}

/** The end card's Buy button on the export page (iOS endCardGroup): shown while the card can't stay off (trial,
 *  expired); after buying from there the card goes off and stays off. */
object EndCardBuy {
    fun showBuy(access: cz.krechler.bombocut.app.Purchases.Access): Boolean =
        access !is cz.krechler.bombocut.app.Purchases.Access.Owned && access != cz.krechler.bombocut.app.Purchases.Access.Checking
    fun keepOff(boughtHere: Boolean, access: cz.krechler.bombocut.app.Purchases.Access): Boolean =
        boughtHere && access is cz.krechler.bombocut.app.Purchases.Access.Owned
}

/** 5.5 -> "5.5 s" ("5,5 s" in Czech), iOS Fmt.seconds. */
fun partSeconds(t: Double): String {
    val s = cz.krechler.bombocut.app.fmt("%.1f s", maxOf(0.0, t))
    return if (cz.krechler.bombocut.app.AppLanguage.current == "cs") s.replace(".", ",") else s
}

/** The question before exporting a part (iOS partPopup): what goes out, then green "Export the part", grey
 *  "Export all", red "Cancel". */
@Composable
private fun PartQuestion(project: Project, part: cz.krechler.bombocut.model.ExportRange, exportPart: () -> Unit, exportAll: () -> Unit, cancel: () -> Unit) {
    androidx.compose.ui.window.Dialog(onDismissRequest = cancel) {
        Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(24.dp)).padding(18.dp),
               verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(loc("Exporting only part"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
            Text(cz.krechler.bombocut.app.locf("%@ to %@ · %@ of %@", cz.krechler.bombocut.app.Fmt.time(part.start), cz.krechler.bombocut.app.Fmt.time(part.end),
                                               partSeconds(part.length), partSeconds(project.duration)),
                 color = Color.White.copy(alpha = 0.7f), fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1)
            for ((title, fill, ink, act) in listOf(
                Quad("Export the part", Theme.accent, Color.Black, exportPart),
                Quad("Export all", Color.White.copy(alpha = 0.12f), Color.White, exportAll),
                Quad("Cancel", Color.Red.copy(alpha = 0.85f), Color.White, cancel))) {
                Box(Modifier.fillMaxWidth().height(48.dp).background(fill, RoundedCornerShape(14.dp)).clickable(onClick = act),
                    contentAlignment = Alignment.Center) { Text(loc(title), color = ink, fontWeight = FontWeight.Bold) }
            }
        }
    }
}

private data class Quad(val a: String, val b: Color, val c: Color, val d: () -> Unit)
