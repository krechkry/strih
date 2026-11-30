// Ported from Bombocut/Editor/CaptionsSheet.swift (iOS 1.3.2), the captions editor: one panel everywhere, tabs
// Text (every line: type, hear it again, delete), Style (Layout, Font, Color, Outline, Shadow, Box, Animation) and
// Presets (CaptionTemplate: tap one, Save, hold one to update or delete it), Regenerate on the right, a chip per track
// when there are two or more. Not on Android: Translate (Apple's Translation framework), app fonts (FontCatalog),
// the eyedropper and spectrum of ColorControl (the palette is here), the animation tiles' live loop (CaptionAnimTile).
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
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionFont
import cz.krechler.bombocut.model.CaptionPrefs
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.TemplateStore
import cz.krechler.bombocut.model.captionTrackName
import cz.krechler.bombocut.model.remembering
import cz.krechler.bombocut.model.restyled
import cz.krechler.bombocut.model.styleFrame
import cz.krechler.bombocut.model.withLines
import cz.krechler.bombocut.model.withTemplate

private const val TAB_TEXT = 0
private const val TAB_STYLE = 1
private const val TAB_PRESETS = 4

@Composable
fun CaptionsEditor(model: EditorModel, scrub: (Double) -> Unit) {
    val ui = model.captionUi
    val k = model.project.activeCaption.coerceIn(0, maxOf(0, model.project.captionTracks.size - 1))
    val caps = model.project.captionTracks.getOrNull(k) ?: return
    var tab by remember { mutableStateOf(if (ui.focus != null) TAB_TEXT else ui.tab ?: TAB_TEXT) }
    // the toolbar asks for a tab (Edit text, Style, Presets) or a line to edit
    LaunchedEffect(ui.tab) { ui.tab?.let { tab = it; ui.tab = null } }
    LaunchedEffect(ui.focus) { if (ui.focus != null) tab = TAB_TEXT }
    // Style and Presets change how the captions look, so a caption has to be on screen in full
    LaunchedEffect(tab, caps.style.anim) {
        if (tab == TAB_STYLE || tab == TAB_PRESETS) caps.styleFrame(model.currentTime)?.let(scrub)
    }

    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Pill("Text", tab == TAB_TEXT) { tab = TAB_TEXT }
            Pill("Style", tab == TAB_STYLE) { tab = TAB_STYLE }
            // Translate (iOS tab 3) needs Apple's Translation framework: not on Android
            Pill("Presets", tab == TAB_PRESETS) { tab = TAB_PRESETS }
        }
        // far right: the generate page again (language, names)
        Box(Modifier.size(36.dp).background(Theme.panel2, CircleShape)
                .clickable { ui.closeClipCaptions(); ui.newTrack = false; ui.generator = true },
            contentAlignment = Alignment.Center) {
            Text("↻", color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp)
        }
    }
    // two tracks or more: which one this panel works on (tapping a line in a lane picks its track too)
    if (model.project.captionTracks.size > 1) {
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (j in model.project.captionTracks.indices) {
                SmallPill(model.project.captionTrackName(j), j == k) {
                    if (j != k) {
                        if (model.selectedCue?.first != j) model.selectCue(j, null)
                        model.pickCaptionTrack(j)
                    }
                }
            }
        }
    }
    when (tab) {
        TAB_STYLE -> StyleTab(model, k, caps)
        TAB_PRESETS -> PresetsTab(model, k, caps)
        else -> TextTab(model, k, caps, scrub)
    }
}

// MARK: Text

@Composable
private fun TextTab(model: EditorModel, k: Int, caps: Captions, scrub: (Double) -> Unit) {
    val ui = model.captionUi
    val list = rememberLazyListState()
    var editing by remember { mutableStateOf<java.util.UUID?>(null) }
    // a line asked for (Edit text, a line tapped twice): scrolled to the top and typed in
    LaunchedEffect(ui.focus) {
        val id = ui.focus ?: return@LaunchedEffect
        ui.focus = null
        val i = caps.cues.indexOfFirst { it.id == id }
        if (i >= 0) { list.scrollToItem(i); editing = id }
    }
    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 420.dp), state = list, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items(caps.cues, key = { it.id }) { cue -> CueRow(model, k, cue, editing == cue.id, { editing = it }, scrub) }
    }
}

/**
 * One line: Regenerate above its time on the left, the text, delete on the right. Regenerate and delete only act on
 * the selected line (at the playhead or being typed in): on another line their first tap just selects it.
 */
@Composable
private fun CueRow(model: EditorModel, k: Int, cue: CaptionCue, focus: Boolean, setEditing: (java.util.UUID?) -> Unit,
                   scrub: (Double) -> Unit) {
    val context = LocalContext.current
    val on = model.currentTime >= cue.start && model.currentTime < cue.end
    var typing by remember { mutableStateOf(false) }
    val selected = on || typing
    fun select() { scrub(cue.start + 0.01) }
    var text by remember(cue.id) { mutableStateOf(cue.text) }
    // what was heard again (or undo) comes back into the field
    LaunchedEffect(cue.text) { if (!typing) text = cue.text }
    val fr = remember { FocusRequester() }
    LaunchedEffect(focus) {
        if (!focus) return@LaunchedEffect
        kotlinx.coroutines.delay(150)
        runCatching { fr.requestFocus() }
        setEditing(null)
    }
    CaptionTypingStep(model, text, typing)
    Row(
        Modifier.fillMaxWidth()
            .background(if (on) Theme.accent.copy(alpha = 0.08f) else Theme.panel2, RoundedCornerShape(12.dp))
            .clickable { select() }
            .padding(10.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val running = model.regeneratingCue == cue.id
            Box(Modifier.size(32.dp).background(Color.White.copy(alpha = if (selected || running) 0.12f else 0f), CircleShape)
                    .clickable(enabled = model.regeneratingCue == null) {
                        if (!selected) select() else model.regenerateCue(context, k, cue.id)
                    },
                contentAlignment = Alignment.Center) {
                if (running) CircularProgressIndicator(Modifier.size(16.dp), color = Color.White, strokeWidth = 2.dp)
                else Text("↻", color = if (selected) Color.White else Theme.muted, fontWeight = FontWeight.Black)
            }
            Text(Fmt.time(cue.start), color = if (on) Color.Black else Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Color.Transparent, RoundedCornerShape(50))
                     .padding(horizontal = 6.dp, vertical = 3.dp))
        }
        Column(Modifier.weight(1f).padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            BasicTextField(
                value = text,
                onValueChange = { t ->
                    text = t
                    // typing is one undo step (it ends a moment after the last key, or when the panel closes)
                    model.editCaptionsLive(k) { c -> c.copy(cues = c.cues.map { if (it.id == cue.id) it.withText(t) else it }) }
                },
                textStyle = TextStyle(color = if (cue.disabled == true) Theme.muted else Color.White, fontSize = 16.sp,
                                      fontWeight = FontWeight.SemiBold),
                cursorBrush = SolidColor(Theme.accent),
                modifier = Modifier.fillMaxWidth().focusRequester(fr).onFocusChanged {
                    if (it.isFocused && !typing) select()
                    typing = it.isFocused
                },
            )
            model.cueNote?.takeIf { it.id == cue.id }?.let { Text(it.text, color = Red, fontWeight = FontWeight.SemiBold, fontSize = 13.sp) }
        }
        Box(Modifier.size(32.dp).background(Color.White.copy(alpha = if (selected) 0.12f else 0f), CircleShape)
                .clickable { if (!selected) select() else model.deleteCue(k, cue.id) },
            contentAlignment = Alignment.Center) {
            Text("✕", color = if (selected) Color.White else Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        }
    }
}

/** Ends a typing undo step 0.8 s after the last key, or when the line stops being typed in / the panel goes away. */
@Composable
private fun CaptionTypingStep(model: EditorModel, text: String, typing: Boolean) {
    var typed by remember { mutableStateOf(false) }
    LaunchedEffect(text, typing) {
        if (typing) typed = true
        if (!typed) return@LaunchedEffect
        if (typing) kotlinx.coroutines.delay(800)
        model.laneDragEnded()
        typed = typing
    }
    val wasTyped by androidx.compose.runtime.rememberUpdatedState(typed)
    DisposableEffect(Unit) { onDispose { if (wasTyped) model.laneDragEnded() } }
}

// MARK: Style

private val styleSections = listOf("Layout", "Font", "Color", "Outline", "Shadow", "Box", "Animation")
private const val styleTabKey = "captionStyleTab"

@Composable
private fun StyleTab(model: EditorModel, k: Int, caps: Captions) {
    // iOS @AppStorage("captionStyleTab")
    var section by remember { mutableStateOf((Defaults.store.double(styleTabKey) ?: 0.0).toInt().coerceIn(0, styleSections.size - 1)) }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        styleSections.forEachIndexed { i, name ->
            val on = section == i
            Text(loc(name), color = if (on) Color.Black else Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold, fontSize = 13.sp,
                 modifier = Modifier.background(if (on) Color.White else Theme.panel2, RoundedCornerShape(50))
                     .clickable { section = i; Defaults.store.set(styleTabKey, i.toDouble()) }
                     .padding(horizontal = 11.dp, vertical = 5.dp))
        }
    }
    val s = caps.style
    when (section) {
        1 -> FontSection(model, k, s)
        2 -> {
            ColorRow("Text", s.text) { c -> setStyle(model, k) { it.copy(text = c) } }
            ColorRow("Highlight", s.highlight) { c -> setStyle(model, k) { it.copy(highlight = c) } }
            Note("Highlight colors the word being said (the Highlight animation).")
        }
        3 -> {
            ColorRow("Outline", s.stroke) { c -> setStyle(model, k) { it.copy(stroke = c) } }
            StyleSlider(model, k, "Outline width", s.strokeWidth, 0.0..2.0) { st, v -> st.copy(strokeWidth = v) }
            if (s.strokeWidth > 0) OnOffRow("Outline outside only", isOn = s.strokeOutside) { v -> setStyle(model, k) { it.copy(strokeOutside = v) } }
        }
        4 -> {
            OnOffRow("Shadow", isOn = s.shadow) { v -> setStyle(model, k) { it.copy(shadow = v) } }
            if (s.shadow) {
                StyleSlider(model, k, "Shadow opacity", s.shadowOpacity, 0.05..1.0) { st, v -> st.copy(shadowOpacity = v) }
                StyleSlider(model, k, "Shadow blur", s.shadowBlur, 0.0..1.2) { st, v -> st.copy(shadowBlur = v) }
                StyleSlider(model, k, "Shadow distance", s.shadowDistance, 0.0..0.6) { st, v -> st.copy(shadowDistance = v) }
                StyleSlider(model, k, "Shadow angle", s.shadowAngle, 0.0..360.0) { st, v -> st.copy(shadowAngle = v) }
            }
        }
        5 -> {
            OnOffRow("Box", isOn = s.box) { v -> setStyle(model, k) { it.copy(box = v) } }
            if (s.box) {
                ColorRow("Box color", s.boxColor) { c -> setStyle(model, k) { it.copy(boxColor = c) } }
                StyleSlider(model, k, "Box opacity", s.boxOpacity, 0.1..1.0) { st, v -> st.copy(boxOpacity = v) }
            }
        }
        6 -> AnimationSection(model, k, s)
        else -> LayoutSection(model, k, s)
    }
}

/** A look change: the template is let go (it is another look now). One undo step. */
private fun setStyle(model: EditorModel, k: Int, change: (CaptionStyle) -> CaptionStyle) {
    val c = model.project.captionTracks.getOrNull(k) ?: return
    val n = change(c.style)
    if (n == c.style) return
    model.setCaptions(k, c.copy(style = n, templateID = null))
}

/** Commas / natural breaks: the lines are cut again, the template stays picked (not a look). */
private fun setTextSetting(model: EditorModel, k: Int, change: (CaptionStyle) -> CaptionStyle) {
    val c = model.project.captionTracks.getOrNull(k) ?: return
    model.setCaptions(k, c.restyled(change))
}

/** 1 or 2 lines and the characters per line, then the text settings (they cut the lines again). */
@Composable
private fun LayoutSection(model: EditorModel, k: Int, s: CaptionStyle) {
    fun setLines(lines: Int, chars: Int) {
        val c = model.project.captionTracks.getOrNull(k) ?: return
        if (c.style.lines == lines && c.style.maxChars == chars) return
        // your own template picked: it keeps the lines and length too
        c.templateID?.let { tid ->
            val list = TemplateStore.load()
            val kept = list.remembering(lines, chars, tid)
            if (kept != list) TemplateStore.save(kept)
        }
        model.setCaptions(k, c.withLines(lines, chars))
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Pill("1 line", s.lines == 1) { setLines(1, s.maxChars) }
        Pill("2 lines", s.lines != 1) { setLines(2, s.maxChars) }
        Spacer(Modifier.weight(1f))
        // iOS NumberWheel: 8 ... 48 by 2
        RoundButton("-") { setLines(s.lines, maxOf(8, s.maxChars - 2)) }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("${s.maxChars}", color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp)
        }
        RoundButton("+") { setLines(s.lines, minOf(48, s.maxChars + 2)) }
    }
    Note("Characters per line")
    OnOffRow("Commas and full stops", isOn = s.punctuation) { v ->
        CaptionPrefs.remember(punctuation = v)
        setTextSetting(model, k) { it.copy(punctuation = v) }
    }
    OnOffRow("Natural line breaks", "Lines end where sentences and phrases do", isOn = s.naturalBreaks) { v ->
        CaptionPrefs.remember(natural = v)
        setTextSetting(model, k) { it.copy(naturalBreaks = v) }
    }
    OnOffRow("Behind subject", "Needs a subject mask on the clip (Mask tool)", isOn = s.behindSubject) { v ->
        setStyle(model, k) { it.copy(behindSubject = v) }
    }
}

/** The phone's own fonts (iOS FontPicker.builtIn, named for what they are on Android). */
private val captionFonts = listOf(
    CaptionFont.heavy to "System", CaptionFont.rounded to "Rounded", CaptionFont.condensed to "Condensed",
    CaptionFont.serif to "Serif", CaptionFont.typewriter to "Typewriter", CaptionFont.mono to "Mono",
)

/** The font and how the letters sit: size, spacing, capitals. */
@Composable
private fun FontSection(model: EditorModel, k: Int, s: CaptionStyle) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((f, name) in captionFonts) {
            val on = f == s.font && s.fontName == null
            Text(loc(name), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 fontFamily = FontFamily(TextRenderer.typeface(f)),
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { setStyle(model, k) { it.copy(font = f, fontName = null, fontWeight = null) } }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
    StyleSlider(model, k, "Size", s.size, 0.03..0.28) { st, v -> st.copy(size = v) }
    StyleSlider(model, k, "Letter spacing", s.tracking, -0.2..1.0) { st, v -> st.copy(tracking = v) }
    StyleSlider(model, k, "Line spacing", s.lineSpacing, 0.2..4.0) { st, v -> st.copy(lineSpacing = v) }
    OnOffRow("Capital letters", isOn = s.caps) { v -> setStyle(model, k) { it.copy(caps = v) } }
}

@Composable
private fun AnimationSection(model: EditorModel, k: Int, s: CaptionStyle) {
    CaptionAnim.entries.chunked(3).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (a in row) Box(Modifier.weight(1f)) { AnimTile(a, s, s.anim == a) { setStyle(model, k) { it.copy(anim = a) } } }
            repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
    if (s.anim == CaptionAnim.highlight) ColorRow("Highlight", s.highlight) { c -> setStyle(model, k) { it.copy(highlight = c) } }
}

/** iOS CaptionAnimTile, still: a short word in your caption font and colors, the animation's name under it. */
@Composable
private fun AnimTile(a: CaptionAnim, s: CaptionStyle, selected: Boolean, tap: () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    Column(
        Modifier.fillMaxWidth().background(Color(0xFF121212), shape)
            .border(if (selected) 2.5.dp else 1.dp, if (selected) Theme.accent else Color.White.copy(alpha = 0.08f), shape)
            .clickable(onClick = tap).padding(vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val hi = a == CaptionAnim.highlight
        Row {
            Text(if (s.caps) "AHOJ " else "Ahoj ", color = s.text.compose(), fontFamily = FontFamily(TextRenderer.typeface(s.font)),
                 fontSize = 18.sp, fontWeight = FontWeight.Black)
            Text(if (s.caps) "LIDI" else "lidi", color = if (hi) s.highlight.compose() else s.text.compose().copy(alpha = if (a == CaptionAnim.words || a == CaptionAnim.typewriter) 0.3f else 1f),
                 fontFamily = FontFamily(TextRenderer.typeface(s.font)), fontSize = 18.sp, fontWeight = FontWeight.Black)
        }
        Text(loc(a.title), color = if (selected) Theme.accent else Color.White.copy(alpha = 0.75f), fontSize = 12.sp,
             fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

/** A style slider: live while the finger moves, one undo step when it lifts; the template is let go. */
@Composable
private fun StyleSlider(model: EditorModel, k: Int, title: String, value: Double, range: ClosedFloatingPointRange<Double>,
                        make: (CaptionStyle, Double) -> CaptionStyle) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold)
        BSlider(value.coerceIn(range.start, range.endInclusive), range,
                { v -> model.editCaptionsLive(k) { c -> c.copy(style = make(c.style, v), templateID = null) } },
                { model.laneDragEnded() })
    }
}

/** iOS ColorControl's quick colors (RGBA.palette). */
@Composable
private fun ColorRow(title: String, current: RGBA, pick: (RGBA) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (c in RGBA.palette) {
                val on = c.near(current)
                Box(Modifier.size(32.dp).background(c.compose(), CircleShape)
                        .border(if (on) 3.dp else 1.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.2f), CircleShape)
                        .clickable { pick(c) })
            }
        }
    }
}

// MARK: Presets

/** Every style setting in one tap (layout, font, colors, outline, shadow, box, animation), and your own ones. */
@Composable
private fun PresetsTab(model: EditorModel, k: Int, caps: Captions) {
    var templates by remember { mutableStateOf(runCatching { TemplateStore.load() }.getOrDefault(CaptionTemplate.builtIns)) }
    var saving by remember { mutableStateOf(false) }
    val cells: List<CaptionTemplate?> = templates + listOf(null)   // null: the Save tile
    cells.chunked(4).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (t in row) Box(Modifier.weight(1f)) {
                if (t == null) SaveTile { saving = true }
                else TemplateCard(t, caps.templateID == t.id,
                    apply = {
                        val c = model.project.captionTracks.getOrNull(k) ?: return@TemplateCard
                        model.setCaptions(k, c.withTemplate(t))
                    },
                    update = {
                        // the preset takes over the look the captions have now (everything in Style)
                        val c = model.project.captionTracks.getOrNull(k) ?: return@TemplateCard
                        templates = templates.map { if (it.id == t.id) it.copy(style = c.style) else it }
                        TemplateStore.save(templates)
                        model.setCaptions(k, c.copy(templateID = t.id))
                    },
                    delete = {
                        templates = templates.filter { it.id != t.id }
                        TemplateStore.save(templates)
                    })
            }
            repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
    Note("A preset holds the whole style: layout, font, colors, outline, shadow, box and animation. Save makes one from how your captions look now; hold a preset to update it with the current look or delete it.")
    if (saving) {
        var name by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { saving = false },
            title = { Text(loc("Save template")) },
            text = { OutlinedTextField(name, { name = it }, singleLine = true, placeholder = { Text(loc("Name")) }) },
            confirmButton = {
                TextButton({
                    saving = false
                    val c = model.project.captionTracks.getOrNull(k) ?: return@TextButton
                    val n = name.trim()
                    val t = CaptionTemplate(name = n.ifEmpty { "Mine ${templates.size + 1}" }, style = c.style)
                    templates = templates + t
                    TemplateStore.save(templates)
                    model.setCaptions(k, c.copy(templateID = t.id))
                }) { Text(loc("Save")) }
            },
            dismissButton = { TextButton({ saving = false }) { Text(loc("Cancel")) } },
        )
    }
}

@Composable
private fun SaveTile(tap: () -> Unit) {
    Column(Modifier.fillMaxWidth().heightIn(min = 84.dp).background(Theme.panel2, RoundedCornerShape(14.dp)).clickable(onClick = tap)
               .padding(vertical = 14.dp),
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("+", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 22.sp)
        Text(loc("Save"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp)
    }
}

/** "Aa" in the preset's font and colors (on its box), its name under it; hold it to update or delete it. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun TemplateCard(t: CaptionTemplate, selected: Boolean, apply: () -> Unit, update: () -> Unit, delete: () -> Unit) {
    val st = t.style
    var menu by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    Box {
        Column(
            Modifier.fillMaxWidth().heightIn(min = 84.dp).background(Color.Black, shape)
                .border(if (selected) 2.5.dp else 1.dp, if (selected) Theme.accent else Theme.line, shape)
                .combinedClickable(onClick = apply, onLongClick = { if (!t.builtIn) menu = true })
                .padding(vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(if (st.caps) "AA" else "Aa", color = st.text.compose(), fontFamily = FontFamily(TextRenderer.typeface(st.font)),
                 fontWeight = FontWeight.Black, fontSize = 22.sp,
                 modifier = Modifier.background(if (st.box) st.boxColor.compose().copy(alpha = st.boxOpacity.toFloat()) else Color.Transparent,
                                                RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 2.dp))
            Text(t.name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp, maxLines = 1,
                 modifier = Modifier.padding(horizontal = 6.dp))
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem(text = { Text(loc("Update with current look")) }, onClick = { menu = false; update() })
            DropdownMenuItem(text = { Text(loc("Delete template"), color = Red) }, onClick = { menu = false; delete() })
        }
    }
}

// MARK: Small building blocks

private fun RGBA.compose() = Color(r.toFloat().coerceIn(0f, 1f), g.toFloat().coerceIn(0f, 1f), b.toFloat().coerceIn(0f, 1f), a.toFloat().coerceIn(0f, 1f))

@Composable
private fun Pill(title: String, on: Boolean, tap: () -> Unit) {
    Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
}

@Composable
private fun SmallPill(title: String, on: Boolean, tap: () -> Unit) {
    Text(title, color = if (on) Color.Black else Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold, fontSize = 13.sp,
         maxLines = 1,
         modifier = Modifier.background(if (on) Color.White else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = tap).padding(horizontal = 11.dp, vertical = 5.dp))
}

@Composable
private fun RoundButton(label: String, tap: () -> Unit) {
    Box(Modifier.size(40.dp).background(Theme.panel2, CircleShape).clickable(onClick = tap), contentAlignment = Alignment.Center) {
        Text(label, color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp)
    }
}

@Composable
private fun Note(text: String) {
    Text(loc(text), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}
