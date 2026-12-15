// Ported from Bombocut/Editor/CaptionsSheet.swift (iOS 1.4, editor part): with captions made, the panel has tabs.
// Text: every line of the track (Regenerate above its time, the words, delete), Style in sections, Translate,
// Presets as a grid of cards drawn by the caption renderer, plus Save / Update / Delete of your own presets.
// The arrow at the far right of the tabs opens the generate page again. Style and Presets put the playhead on a
// line where it shows in full (showCaptionForStyling).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.TemplateStore
import cz.krechler.bombocut.model.withTemplate
import java.util.UUID

/** The captions panel: the tabs once there are captions, else (or while listening, or on Regenerate) the generate page. */
@Composable
fun CaptionsSheet(model: EditorModel, seek: (Double) -> Unit = { model.currentTime = it }) {
    val k = model.project.activeCaption.coerceIn(0, maxOf(0, model.project.captionTracks.size - 1))
    val caps = model.project.captionTracks.getOrNull(k)
    if (caps != null && model.captionJob == null && !model.captionsGenerator) CaptionEditor(model, k, caps, seek)
    else CaptionGenerator(model)
}

/** The tabs (iOS: 0 Text, 1 Style, 3 Translate, 4 Presets; 2 was Animation, now in Style). */
object CaptionTabs {
    val shown = listOf(0 to "Text", 1 to "Style", 3 to "Translate", 4 to "Presets")
    /** The tab that glows after captions are made, and the wait before it does (iOS glowTranslate). */
    const val TRANSLATE = 3
    const val GLOW_DELAY_MS = 350L
}

@Composable
private fun CaptionEditor(model: EditorModel, k: Int, caps: Captions, seek: (Double) -> Unit) {
    var tab by rememberSaveable { mutableStateOf(0) }
    // a tab asked for by the tools (Edit text, Style, Translate, Presets), or a line to type in
    LaunchedEffect(model.captionTab) { model.captionTab?.let { tab = it; model.captionTab = null } }
    LaunchedEffect(model.captionFocus) { if (model.captionFocus != null) tab = 0 }
    // Style and Presets change the look: a caption has to be on screen to see it (iOS showCaptionForStyling)
    LaunchedEffect(tab, caps.style.anim, k, model.captionStyleSectionChanged) {
        if (tab == 1 || tab == 4) CaptionStyling.frameFor(caps, model.currentTime)?.let { seek(it) }
    }
    // captions were just made: the Translate tab's outline fades in quickly, then out slowly. Once (iOS glowTranslate)
    val glow = remember { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(model.hintTranslate) {
        if (!model.hintTranslate) return@LaunchedEffect
        model.hintTranslate = false
        kotlinx.coroutines.delay(CaptionTabs.GLOW_DELAY_MS)
        glow.animateTo(1f, androidx.compose.animation.core.tween(250, easing = androidx.compose.animation.core.FastOutLinearInEasing))
        kotlinx.coroutines.delay(450)
        glow.animateTo(0f, androidx.compose.animation.core.tween(2400, easing = androidx.compose.animation.core.LinearOutSlowInEasing))
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for ((i, title) in CaptionTabs.shown) {
                val on = tab == i
                val ring = if (i == CaptionTabs.TRANSLATE && glow.value > 0.001f)
                    Modifier.border(2.dp, Theme.accent.copy(alpha = glow.value), RoundedCornerShape(50)) else Modifier
                Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                     modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).then(ring)
                         .clickable { tab = i }.padding(horizontal = 14.dp, vertical = 8.dp))
            }
        }
        // far right: the generate page again (language, names, all or picked clips)
        Box(Modifier.size(36.dp).background(Theme.panel2, CircleShape).clickable {
                model.closeClipCaptions()
                model.captionsNewTrack = false
                model.captionsGenerator = true
            }, contentAlignment = Alignment.Center) {
            Text("↻", color = Color.White, fontWeight = FontWeight.Black)
        }
    }
    when (tab) {
        0 -> CaptionTextList(model, k, caps, seek)
        1 -> CaptionStyleControls(model, k)
        3 -> TranslateSheet(model)
        else -> CaptionPresets(model, k, caps)
    }
}

/** Where a caption shows in full (iOS fullyShown / bestFrame): for judging a look in Style and Presets. */
object CaptionStyling {
    /** After its way in (fade, pop, slide take up to 0.22 s) and before its way out; word by word and typewriter
     *  only near the end, once every word is there. */
    fun fullyShown(c: CaptionCue, anim: CaptionAnim): ClosedFloatingPointRange<Double> {
        val mid = (c.start + c.end) / 2
        var lo: Double; var hi = c.end - 0.15
        when (anim) {
            CaptionAnim.none -> { lo = c.start + 0.01; hi = c.end - 0.01 }
            CaptionAnim.words, CaptionAnim.typewriter, CaptionAnim.popWords, CaptionAnim.popRows ->
                lo = maxOf(c.start + (c.end - c.start) * 0.8, (c.words.lastOrNull()?.start ?: mid) + 0.05)
            CaptionAnim.wordRise -> lo = maxOf(c.start + (c.end - c.start) * 0.8, (c.words.lastOrNull()?.start ?: mid) + TextRenderer.riseTime)
            else -> lo = c.start + 0.25
        }
        if (lo > hi) { lo = mid; hi = mid }
        return lo..maxOf(lo, hi)
    }

    fun bestFrame(c: CaptionCue, anim: CaptionAnim): Double {
        val w = fullyShown(c, anim)
        return when (anim) {
            CaptionAnim.words, CaptionAnim.typewriter, CaptionAnim.popWords, CaptionAnim.popRows, CaptionAnim.wordRise -> w.endInclusive
            else -> ((c.start + c.end) / 2).coerceIn(w.start, w.endInclusive)
        }
    }

    /** Where the playhead goes so a caption shows in full: null when it already does. On a line but where its
     *  animation hides part of it: that line's best frame; between lines: the nearest line's. */
    fun frameFor(caps: Captions, t: Double): Double? {
        val anim = caps.style.anim
        caps.cues.firstOrNull { t >= it.start && t < it.end }?.let { on ->
            return if (t in fullyShown(on, anim)) null else bestFrame(on, anim)
        }
        fun gap(c: CaptionCue) = if (t < c.start) c.start - t else t - c.end
        val near = caps.cues.minByOrNull { gap(it) } ?: return null
        return bestFrame(near, anim)
    }
}

// MARK: Text

@Composable
private fun CaptionTextList(model: EditorModel, k: Int, caps: Captions, seek: (Double) -> Unit) {
    var focused by remember { mutableStateOf<UUID?>(null) }
    val focus = LocalFocusManager.current
    // a line asked for (tapped twice on the timeline, Edit text): typed in
    LaunchedEffect(model.captionFocus) { model.captionFocus?.let { focused = it; model.captionFocus = null } }
    for (cue in caps.cues) CueRow(model, k, cue, focused == cue.id, seek,
        onFocus = { id -> focused = id }, select = { focus.clearFocus(); focused = null; seek(cue.start + 0.01) })
    // subtitles made elsewhere into this track (iOS: Import SRT in the caption tools)
    val srt = rememberSrtPicker(model)
    Text(loc("Import SRT"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TextButton({ srt(cz.krechler.bombocut.model.CaptionImport.Mode.Replace(k)) },
                   modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(14.dp))) {
            Text(loc("Replace the captions in this track"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        }
        TextButton({ srt(cz.krechler.bombocut.model.CaptionImport.Mode.Add(k)) },
                   modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(14.dp))) {
            Text(loc("Add to this track"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        }
    }
}

/**
 * One line: Regenerate above its time on the left, the words, delete on the right. The circles behind the two
 * buttons only show while the line is the selected one (at the playhead or being typed in); on another line their
 * first tap just selects it. A tap on the line selects it (playhead to it), a tap on the words types in them.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CueRow(model: EditorModel, k: Int, cue: CaptionCue, typing: Boolean, seek: (Double) -> Unit,
                   onFocus: (UUID?) -> Unit, select: () -> Unit) {
    val context = LocalContext.current
    val on = model.currentTime >= cue.start && model.currentTime < cue.end
    val selected = on || typing
    val bring = remember { BringIntoViewRequester() }
    val focusRequester = remember { FocusRequester() }
    var text by remember(cue.id) { mutableStateOf(cue.text) }
    // what was heard again (or undone) comes back into the field while it is not being typed in
    LaunchedEffect(cue.text) { if (!typing) text = cue.text }
    LaunchedEffect(on) { if (on) bring.bringIntoView() }
    LaunchedEffect(typing) { if (typing) { runCatching { focusRequester.requestFocus() }; bring.bringIntoView() } }
    if (typing) TypingStep(model, text)
    Row(Modifier.fillMaxWidth().bringIntoViewRequester(bring)
            .background(if (on) Theme.accent.copy(alpha = 0.08f) else Theme.panel2, RoundedCornerShape(12.dp))
            .clickable(onClick = select).padding(10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val running = model.regeneratingCue == cue.id
            val busy = model.regeneratingCue != null && !running
            Box(Modifier.size(32.dp).background(Color.White.copy(alpha = if (selected || running) 0.12f else 0f), CircleShape)
                    .clickable(enabled = model.regeneratingCue == null) {
                        if (!selected) select() else { onFocus(null); model.regenerateCue(context, k, cue.id) }
                    }, contentAlignment = Alignment.Center) {
                if (running) CircularProgressIndicator(Modifier.size(16.dp), color = Color.White, strokeWidth = 2.dp)
                else Text("↻", color = (if (selected) Color.White else Theme.muted).copy(alpha = if (busy) 0.35f else 1f),
                          fontWeight = FontWeight.Black)
            }
            Text(Fmt.time(cue.start), color = if (on) Color.Black else Theme.muted, fontWeight = FontWeight.Bold, fontSize = 12.sp,
                 modifier = Modifier.background(if (on) Theme.accent else Color.Transparent, RoundedCornerShape(50))
                     .clickable(onClick = select).padding(horizontal = 6.dp, vertical = 3.dp))
        }
        Column(Modifier.weight(1f).padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            BasicTextField(text, { t ->
                text = t
                model.laneDragBegan()
                model.laneDragChanged { p ->
                    val tracks = p.captionTracks.toMutableList()
                    tracks.getOrNull(k)?.let { c -> tracks[k] = c.copy(cues = c.cues.map { if (it.id == cue.id) it.withText(t) else it }) }
                    p.copy(captionTracks = tracks)
                }
            }, Modifier.fillMaxWidth().focusRequester(focusRequester).onFocusChanged { f ->
                if (f.isFocused && !typing) { onFocus(cue.id); if (!on) seek(cue.start + 0.01) }
            }, textStyle = TextStyle(color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp),
               cursorBrush = SolidColor(Theme.accent))
            model.cueNote?.takeIf { it.id == cue.id }?.let { Text(it.text, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold, fontSize = 12.sp) }
            // Stacked emphasis (iOS 27 bigWordChips): the line's words as chips, the big ones lit; a tap flips one
            val caps = model.project.captionTracks.getOrNull(k)
            if (caps?.style?.stacked == true && selected && cue.words.isNotEmpty()) {
                val big = cz.krechler.bombocut.model.CaptionStyle.bigWords(cue.words.map { it.text }, cue.words.map { it.big })
                Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    cue.words.forEachIndexed { i, w ->
                        Text(w.text, color = if (big[i]) Color.Black else Color.White,
                             fontWeight = if (big[i]) FontWeight.Black else FontWeight.Medium, fontSize = if (big[i]) 13.sp else 12.sp,
                             modifier = Modifier.background(if (big[i]) Theme.accent else Color.White.copy(alpha = 0.1f), RoundedCornerShape(50))
                                 .clickable { model.toggleBigWord(k, cue.id, i) }.padding(horizontal = 9.dp, vertical = 5.dp))
                    }
                }
                Text(loc("Tap a word to make it big or small"), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 11.sp)
            }
        }
        Box(Modifier.size(32.dp).background(Color.White.copy(alpha = if (selected) 0.12f else 0f), CircleShape)
                .clickable { if (!selected) select() else { onFocus(null); model.deleteCue(k, cue.id) } },
            contentAlignment = Alignment.Center) {
            Text("✕", color = if (selected) Color.White else Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        }
    }
}

// MARK: Presets

/** The preset cards' pictures: two sample words drawn by the caption renderer, kept while the app runs (iOS PresetSample). */
object PresetSample {
    private val cache = HashMap<Pair<CaptionStyle, String>, android.graphics.Bitmap?>()

    /** The second word is the spoken one where the look shows it (highlight, spoken word color, second font). */
    fun active(style: CaptionStyle): Int? = if (TextRenderer.tracksSpoken(style)) 1 else null

    /** `text`: the captions track list draws a track's first words (iOS 1.4.1). */
    fun image(style: CaptionStyle, text: String = "Aa Bb", fontPixels: Float = 66f): android.graphics.Bitmap? = synchronized(cache) {
        cache.getOrPut(style to text) {
            if (cache.size > 60) cache.clear()
            val side = (fontPixels / maxOf(style.size, 0.01).toFloat()).toInt()
            runCatching { TextRenderer.render(text, style.copy(rotation = 0.0), side, side, wrap = false, active = active(style)) }.getOrNull()
        }
    }
}

/** Every style setting in one tap, and your own ones (iOS presets tab). */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CaptionPresets(model: EditorModel, k: Int, caps: Captions) {
    var templates by remember { mutableStateOf(TemplateStore.load()) }
    var saving by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf<UUID?>(null) }
    fun store(list: List<CaptionTemplate>) { templates = list; TemplateStore.save(list) }
    fun link(id: UUID) = model.setCaptionTrack(k) { it.copy(templateID = id) }
    val cards: List<CaptionTemplate?> = templates + listOf(null)       // null: the Save card
    for (row in cards.chunked(4)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (t in row) {
                val selected = t != null && caps.templateID == t.id
                Box(Modifier.weight(1f)) {
                    Column(Modifier.fillMaxWidth().heightIn(min = 84.dp)
                            .background(if (t == null) Brush.verticalGradient(listOf(Theme.panel2, Theme.panel2))
                                        else Brush.verticalGradient(listOf(Color(0xFF4D4D4D), Color(0xFF2B2B2B))), RoundedCornerShape(14.dp))
                            .border(if (selected) 2.5.dp else 1.dp, if (selected) Theme.accent else Theme.line, RoundedCornerShape(14.dp))
                            .combinedClickable(onClick = {
                                if (t == null) saving = true else model.setCaptionTrack(k) { it.withTemplate(t) }
                            }, onLongClick = { if (t != null && !t.builtIn) menu = t.id })
                            .padding(4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                        if (t == null) {
                            Text("+", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                            Text(loc("Save"), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        } else {
                            PresetSample.image(t.style)?.let { bmp ->
                                Image(bmp.asImageBitmap(), null, Modifier.fillMaxWidth().heightIn(max = 40.dp), contentScale = ContentScale.Fit)
                            }
                            Text(loc(t.name), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                        }
                    }
                    if (t != null) DropdownMenu(menu == t.id, { menu = null }) {
                        // the preset takes over the look the captions have now (everything in Style)
                        DropdownMenuItem({ Text(loc("Update with current look")) }, {
                            menu = null
                            store(templates.map { if (it.id == t.id) it.copy(style = caps.style) else it })
                            link(t.id)
                        })
                        DropdownMenuItem({ Text(loc("Delete template"), color = Color(0xFFFF453A)) }, {
                            menu = null
                            store(templates.filter { it.id != t.id })
                        })
                    }
                }
            }
            repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
    Text(loc("A preset holds the whole style: layout, font, colors, outline, shadow, box and animation. Save makes one from how your captions look now; hold a preset to update it with the current look or delete it."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    if (saving) {
        var name by remember { mutableStateOf("") }
        AlertDialog({ saving = false }, containerColor = Theme.panel,
            title = { Text(loc("Save template"), color = Color.White) },
            text = {
                OutlinedTextField(name, { name = it }, singleLine = true, placeholder = { Text(loc("Name"), color = Theme.muted) },
                    colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                                                              focusedBorderColor = Theme.accent, cursorColor = Theme.accent))
            },
            confirmButton = { TextButton({
                saving = false
                val t = TemplateStore.made(templates, name, caps.style)
                store(templates + t)
                link(t.id)
            }) { Text(loc("Save"), color = Theme.accent) } },
            dismissButton = { TextButton({ saving = false }) { Text(loc("Cancel"), color = Color.White) } })
    }
}

/** One captions track changed as a whole (one undo step). */
fun EditorModel.setCaptionTrack(track: Int, change: (Captions) -> Captions) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    val n = change(caps)
    if (n == caps) return@mutate p
    tracks[track] = n
    p.copy(captionTracks = tracks)
}

/** Two fonts and spoken word colors (iOS CaptionsSheet mixDefault and Add color). */
object CaptionMix {
    private val preset = CaptionTemplate.builtIns.first { it.name == "Mixed font" }.style
    /** The second font "Two fonts" starts with: the Mixed font preset's. */
    val name: String = preset.mixFontName ?: "InstrumentSerif-Italic"
    val weight: Double? = preset.mixFontWeight
    /** One more spoken word color: the first starting one not in the set yet, else pink. */
    fun addColor(set: List<cz.krechler.bombocut.model.RGBA>): List<cz.krechler.bombocut.model.RGBA> {
        if (set.size >= CaptionStyle.maxActiveColors) return set
        val next = CaptionStyle.brainrotActive.firstOrNull { c -> set.none { it.near(c) } } ?: cz.krechler.bombocut.model.RGBA.pink
        return set + next
    }
}

/** Stacked emphasis: word `i` of a line big or small (iOS toggleBig), one undo step. */
fun EditorModel.toggleBigWord(k: Int, cue: UUID, i: Int) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    tracks.getOrNull(k)?.let { c -> tracks[k] = c.toggledBig(cue, i) }
    p.copy(captionTracks = tracks)
}
