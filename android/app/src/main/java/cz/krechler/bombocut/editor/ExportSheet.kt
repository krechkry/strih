// Port of Bombocut/Editor/Sheets.swift (ExportSheet): presets (the first clip's own settings on top, then the
// social presets), size, frame rate, codec and bitrate, the estimated file size, then render, save to the gallery
// and share. Not yet on Android: custom size and fps typed by hand, HDR, the end card, the green guy's export show.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.ExportPreset
import cz.krechler.bombocut.engine.Exporter
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val sizes = listOf("144p" to 144, "240p" to 240, "360p" to 360, "480p" to 480, "720p" to 720, "1080p" to 1080,
                           "1440p" to 1440, "4K" to 2160)
private val rates = listOf(12.0, 15.0, 23.976, 24.0, 25.0, 29.97, 30.0, 48.0, 50.0, 59.94, 60.0, 120.0)

/** Remembered between exports (iOS @AppStorage export.autoBitrate / export.bitrate). */
private object ExportPrefs {
    private fun prefs(c: android.content.Context) = c.getSharedPreferences("export", android.content.Context.MODE_PRIVATE)
    fun autoBitrate(c: android.content.Context) = prefs(c).getBoolean("autoBitrate", true)
    fun bitrate(c: android.content.Context) = prefs(c).getFloat("bitrate", 12f).toDouble()
    fun save(c: android.content.Context, auto: Boolean, mbps: Double) =
        prefs(c).edit().putBoolean("autoBitrate", auto).putFloat("bitrate", mbps.toFloat()).apply()
}

private sealed class Phase {
    data object Setup : Phase()
    data class Exporting(val progress: Double) : Phase()
    data class Done(val uri: android.net.Uri?, val note: String?) : Phase()
    data class Failed(val message: String) : Phase()
}

@Composable
fun ExportSheet(project: Project, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var phase by remember { mutableStateOf<Phase>(Phase.Setup) }
    var job by remember { mutableStateOf<Job?>(null) }
    // size, frame rate and codec start from the first clip every time the page opens
    var shortSide by remember { mutableStateOf(1080) }
    var fps by remember { mutableStateOf(30.0) }
    var hevc by remember { mutableStateOf(false) }
    var autoBitrate by remember { mutableStateOf(ExportPrefs.autoBitrate(context)) }
    var bitrate by remember { mutableStateOf(ExportPrefs.bitrate(context)) }
    /** A social preset while nothing was changed by hand (it sets its own bitrate). */
    var preset by remember { mutableStateOf<String?>(null) }
    var matched by remember { mutableStateOf<Pair<Int, Double>?>(null) }
    LaunchedEffect(project.id) {
        val m = withContext(Dispatchers.IO) { Exporter.firstClip(project) } ?: return@LaunchedEffect
        val side = sizes.minByOrNull { kotlin.math.abs(it.second - m.first) }?.second ?: 1080
        val rate = rates.minByOrNull { kotlin.math.abs(it - m.second) } ?: 30.0
        matched = side to rate
        if (preset == null) { shortSide = side; fps = rate }
    }

    val (w, h) = project.canvas.size(shortSide)
    val tooBigForH264 = maxOf(w, h) > 4096
    val effectiveHEVC = (hevc && preset == null) || tooBigForH264
    val mbps = ExportPreset.all.firstOrNull { it.id == preset }?.mbps
        ?: if (autoBitrate) Exporter.autoBitrate(w, h, fps, effectiveHEVC) else bitrate
    val estimatedMB = (mbps * 1_000_000 + 192_000) * project.duration / 8 / 1_000_000
    val isMatched = matched?.let { it.first == shortSide && it.second == fps && !effectiveHEVC } == true

    fun start() {
        ExportPrefs.save(context, autoBitrate, bitrate)
        phase = Phase.Exporting(0.0)
        job = scope.launch {
            val r = Exporter.render(context, project, w, h, fps, mbps, effectiveHEVC) { phase = Phase.Exporting(it) }
            phase = when (r) {
                is Exporter.Result.Saved -> {
                    val uri = withContext(Dispatchers.IO) { Exporter.saveToGalleryUri(context, r.file, project.name.replace("/", "-")) }
                    Phase.Done(uri, if (uri == null) loc("Couldn't save the video.") else null)
                }
                is Exporter.Result.Failed -> Phase.Failed(r.message)
            }
        }
    }

    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)).safeDrawingPadding(), contentAlignment = Alignment.BottomCenter) {
        Column(
            Modifier.fillMaxWidth().fillMaxHeight(0.92f).background(Theme.panel, RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
                .clickable(enabled = false) {},
        ) {
            // header: the title, a close button while nothing is running
            Box(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(horizontal = 18.dp), contentAlignment = Alignment.Center) {
                Text(loc("Export"), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                if (phase !is Phase.Exporting && phase !is Phase.Done) {
                    Text("✕", color = Color.White.copy(alpha = 0.8f), fontWeight = FontWeight.Bold,
                         modifier = Modifier.align(Alignment.CenterStart).background(Theme.panel2, RoundedCornerShape(50))
                             .clickable { close() }.padding(horizontal = 12.dp, vertical = 6.dp))
                }
            }
            when (val ph = phase) {
                Phase.Setup -> {
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp),
                           verticalArrangement = Arrangement.spacedBy(26.dp)) {
                        Group(loc("Presets")) {
                            val m = matched
                            Tile(loc("Same as your first clip"),
                                 m?.let { (sizes.firstOrNull { s -> s.second == it.first }?.first ?: "${it.first}p") + " · " + Fmt.g(it.second) + " fps" } ?: " ",
                                 on = preset == null && isMatched, enabled = m != null) {
                                val mm = matched ?: return@Tile
                                preset = null; shortSide = mm.first; fps = mm.second; hevc = false; autoBitrate = true
                            }
                            ExportPreset.all.chunked(2).forEach { row ->
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    row.forEach { p ->
                                        Box(Modifier.weight(1f)) {
                                            Tile(loc(p.title), p.detail, on = preset == p.id) {
                                                preset = p.id; shortSide = p.shortSide; fps = p.fps; hevc = false
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Group(loc("Resolution")) {
                            Chips(sizes.map { it.first to it.second }, shortSide) { shortSide = it; preset = null }
                        }
                        Group(loc("Frame rate")) {
                            Chips(rates.map { Fmt.g(it) to it }, fps) { fps = it; preset = null }
                        }
                        Group(loc("Bitrate"), footer = locf("About %.0f MB for %@.", estimatedMB, Fmt.duration(project.duration))) {
                            Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(vertical = 6.dp)) {
                                OnOffRow("Automatic", isOn = autoBitrate && preset == null) { autoBitrate = it; preset = null }
                                Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Box(Modifier.weight(1f)) {
                                        BSlider(mbps.coerceIn(0.5, 100.0), 0.5..100.0, { bitrate = Math.round(it * 10) / 10.0; autoBitrate = false; preset = null })
                                    }
                                    Text(fmt("%.1f", mbps) + " Mbps", color = Color.White, fontWeight = FontWeight.SemiBold,
                                         modifier = Modifier.padding(start = 10.dp))
                                }
                            }
                        }
                        Group(loc("Codec"), footer = loc(if (tooBigForH264) "Above 4096 px only HEVC works."
                                                         else "H.264 plays everywhere. HEVC is about 40% smaller at the same quality.")) {
                            Chips(listOf("H.264" to false, "HEVC" to true), effectiveHEVC) { if (!tooBigForH264) { hevc = it; preset = null } }
                        }
                        Spacer(Modifier.padding(4.dp))
                    }
                    // the Export button with what it will make
                    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp)
                               .background(Theme.accent, RoundedCornerShape(16.dp)).clickable { start() }.padding(vertical = 10.dp),
                           horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(loc("Export"), color = Color.Black, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                        Text("$w × $h · ${Fmt.g(fps)} fps · ${fmt("%.1f", mbps)} Mbps · ${if (effectiveHEVC) "HEVC" else "H.264"}",
                             color = Color.Black.copy(alpha = 0.65f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
                is Phase.Exporting -> Column(Modifier.weight(1f).fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.Center,
                                             horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(fmt("%d %%", (ph.progress * 100).toInt()), color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Black)
                    LinearProgressIndicator({ ph.progress.toFloat() }, Modifier.fillMaxWidth().padding(vertical = 16.dp),
                                            color = Theme.accent, trackColor = Theme.panel2)
                    Text(loc("Cancel"), color = Theme.muted, fontWeight = FontWeight.Bold,
                         modifier = Modifier.clickable { job?.cancel(); phase = Phase.Setup }.padding(12.dp))
                }
                is Phase.Done -> Column(Modifier.weight(1f).fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
                                        horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(loc(if (ph.uri != null) "Saved to the gallery (Movies / BOMBOCUT)" else "Export finished"),
                         color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
                    ph.note?.let { Text(it, color = Theme.muted, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center) }
                    ph.uri?.let { uri ->
                        Text(loc("Share"), color = Color.White, fontWeight = FontWeight.Bold,
                             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { Exporter.share(context, uri) }
                                 .padding(horizontal = 18.dp, vertical = 10.dp))
                    }
                    Spacer(Modifier.weight(1f))
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(loc("Back"), color = Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                             modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(16.dp)).clickable { phase = Phase.Setup }.padding(16.dp))
                        Text(loc("OK"), color = Color.Black, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                             modifier = Modifier.weight(1f).background(Theme.accent, RoundedCornerShape(16.dp)).clickable { close() }.padding(16.dp))
                    }
                }
                is Phase.Failed -> Column(Modifier.weight(1f).fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
                                          horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(loc("Export failed"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black)
                    Text(ph.message, color = Theme.muted, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    Text(loc("Back"), color = Color.White, fontWeight = FontWeight.Bold,
                         modifier = Modifier.background(Theme.panel2, RoundedCornerShape(16.dp)).clickable { phase = Phase.Setup }.padding(16.dp))
                }
            }
        }
    }
}

@Composable
private fun Group(title: String, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title.uppercase(), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        content()
        footer?.let { Text(it, color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
    }
}

/** A preset tile: lime when it is the one in use. */
@Composable
private fun Tile(title: String, detail: String, on: Boolean, enabled: Boolean = true, action: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().heightIn(min = 54.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
            .clickable(enabled = enabled, onClick = action).padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        val ink = (if (on) Color.Black else Color.White).copy(alpha = if (enabled) 1f else 0.45f)
        Text(title, color = ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        Text(detail, color = ink.copy(alpha = ink.alpha * 0.65f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** iOS ChipRow: a grid of equal pills (at least 66 wide) that wraps to more rows, the picked one lime and bold. */
@Composable
private fun <T> Chips(items: List<Pair<String, T>>, selected: T, pick: (T) -> Unit) {
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth()) {
        val cols = maxOf(1, ((maxWidth + 8.dp) / (66.dp + 8.dp)).toInt())
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items.chunked(cols).forEach { row ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    row.forEach { (label, v) ->
                        val on = v == selected
                        androidx.compose.foundation.layout.Box(
                            Modifier.weight(1f).height(34.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                                .clip(RoundedCornerShape(50)).clickable { pick(v) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(label, color = if (on) Color.Black else Color.White, fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                                 fontSize = 14.sp, maxLines = 1)
                        }
                    }
                    repeat(cols - row.size) { androidx.compose.foundation.layout.Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}
