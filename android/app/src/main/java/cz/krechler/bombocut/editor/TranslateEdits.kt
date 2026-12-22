// Ported from Bombocut/Editor/TranslateSheet.swift + EditorModel.translateCaptions / translateWithPacks (iOS 1.4):
// translate the captions into another language, offline, with the downloaded language (Firefox's models). Android
// has no built-in translator like Apple's, so a language has to be downloaded once first.
package cz.krechler.bombocut.editor

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Sync
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.PrefsSettings
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.BergamotEngine
import cz.krechler.bombocut.engine.TranslationPacks
import cz.krechler.bombocut.model.CaptionTranslate
import cz.krechler.bombocut.model.TranslateLanguage
import cz.krechler.bombocut.model.absorbedEdits
import cz.krechler.bombocut.model.remapped
import cz.krechler.bombocut.model.timingKey
import kotlinx.coroutines.launch

/**
 * Translates the active captions (whole sentences, hint words kept) and lays them over the same lines: a new track a
 * line above (both languages on screen), or in place of the captions. Keeps going when the panel closes.
 */
fun EditorModel.translateCaptions(context: android.content.Context, target: String, directions: List<String>, asNewTrack: Boolean) {
    if (translateJob != null && translateJob?.error == null) return
    val caps0 = project.captions ?: return
    if (caps0.cues.isEmpty() || caps0.language == target) return
    val caps = caps0.absorbedEdits()
    val snapshot = project
    val sentences = CaptionTranslate.sentences(caps.words)
    val hints = CaptionTranslate.hints(PrefsSettings(context).string("captionNames") ?: "")
    val protected = sentences.map { CaptionTranslate.protect(it.text, hints) }
    translateJob = EditorModel.TranslateJob(0.0)
    translateTask = editorScope.launch {
        try {
            val texts = protected.map { it.text }
            val raw = mutableListOf<String>()
            try {
                for (start in texts.indices step 12) {
                    raw += BergamotEngine.translate(context, texts.subList(start, minOf(start + 12, texts.size)), directions)
                    translateJob = EditorModel.TranslateJob(raw.size.toDouble() / maxOf(1, texts.size))
                }
                val out = raw.mapIndexed { i, r -> CaptionTranslate.restore(r, protected[i].names) ?: r }.toMutableList()
                // a sentence whose hint word got mangled: translated again as it is
                val lost = raw.indices.filter { CaptionTranslate.restore(raw[it], protected[it].names) == null }
                if (lost.isNotEmpty()) {
                    val again = BergamotEngine.translate(context, lost.map { sentences[it].text }, directions)
                    for ((k, i) in lost.withIndex()) if (k < again.size) out[i] = again[k]
                }
                var c = CaptionTranslate.captions(caps, sentences, out, target)
                // you kept editing meanwhile: move the captions onto the timeline as it is now
                if (snapshot.timingKey != project.timingKey) c = c.remapped(snapshot, project)
                if (asNewTrack) {
                    // bilingual: the translation is its own track, a line above the original, styled on its own
                    val y = maxOf(0.08, caps.style.y - maxOf(0.08, caps.style.size * caps.style.lines * 1.35))
                    val made = c.copy(style = c.style.copy(y = y), templateID = null)
                    mutate { p -> p.copy(captionTracks = p.captionTracks + made, activeCaption = p.captionTracks.size) }
                } else {
                    val made = c
                    mutate { p -> p.withCaptions(made) }
                }
                translateJob = null
            } finally {
                BergamotEngine.unload()
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            translateJob = null
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "translation failed", e)
            translateJob = EditorModel.TranslateJob(0.0, e.message?.takeIf { it.isNotBlank() } ?: loc("The translation didn't work."))
        }
    }
}

fun EditorModel.cancelTranslation() { translateTask?.cancel(); translateTask = null; translateJob = null }

@Composable
fun TranslateSheet(model: EditorModel) {
    val context = LocalContext.current
    val prefs = remember { PrefsSettings(context) }
    val caps = model.project.captions
    LaunchedEffect(Unit) { if (model.translateJob?.error != null) model.translateJob = null; TranslationPacks.loadCatalog() }
    // inside the captions panel's tab there is no title (iOS)
    if (caps == null) { Text(loc("Make captions first."), color = Theme.muted); return }
    val app = AppLanguage.current
    var picked by remember { mutableStateOf(prefs.string("translateTarget") ?: "en") }
    var asNewTrack by remember { mutableStateOf(prefs.bool("translateAsNewTrack") ?: true) }
    val target = if (picked == caps.language) (if (caps.language == "en") "cs" else "en") else picked
    val dirs = TranslationPacks.directions(caps.language, target)
    val ready = dirs?.let { TranslationPacks.isInstalled(it) } ?: false
    val job = model.translateJob
    val busy = job != null && job.error == null
    // the languages in the app's language, alphabetical, without the captions' own (iOS wheel)
    val targets = remember(caps.language, app) {
        val coll = java.text.Collator.getInstance(java.util.Locale.forLanguageTag(app))
        TranslateLanguage.all.filter { it.code != caps.language }.sortedWith { a, b -> coll.compare(TranslateLanguage.localName(a.code, app), TranslateLanguage.localName(b.code, app)) }
    }
    // the language wheel (iOS Picker .wheel, 136 high): the one in the middle is picked when it settles
    WheelPicker(targets.map { "${it.flag}  ${TranslateLanguage.localName(it.code, app)}" }, targets.indexOfFirst { it.code == target }.coerceAtLeast(0),
                enabled = !busy) { i -> targets.getOrNull(i)?.let { picked = it.code; prefs.set("translateTarget", it.code) } }
    // Add as a new track / Replace
    TwoSideToggle("Add as a new track" to Icons.Filled.ClosedCaption,
                  "Replace" to Icons.Filled.Sync, asNewTrack, Modifier.fillMaxWidth(), enabled = !busy) { v ->
        asNewTrack = v; prefs.set("translateAsNewTrack", v)
    }
    if (job != null) {
        if (job.error != null) Text(job.error, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        else Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row {
                Text(locf("Translating %lld %%", Math.round(job.progress * 100)), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Text(loc("Cancel"), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.clickable { model.cancelTranslation() })
            }
            LinearProgressIndicator(progress = { maxOf(job.progress, 0.02).toFloat() }, color = Theme.accent, modifier = Modifier.fillMaxWidth())
        }
    }
    val name = TranslateLanguage.localName(target, app)
    if (ready) {
        BigButton(locf("Translate to %@", name), enabled = !busy, icon = Icons.Filled.Translate) { model.translateCaptions(context, target, dirs!!, asNewTrack) }
    } else {
        Text(locf("%@ isn't downloaded yet. Download it once and captions translate offline, right here.", name),
             color = Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        val p = TranslationPacks.progress
        when {
            p != null -> Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).background(Theme.accent, RoundedCornerShape(16.dp)).padding(horizontal = 18.dp),
                             verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                LinearProgressIndicator(progress = { maxOf(p, 0.01).toFloat() }, color = Color.Black, trackColor = Color.Black.copy(alpha = 0.2f), modifier = Modifier.weight(1f))
                Text("${Math.round(p * 100)} %", color = Color.Black, fontWeight = FontWeight.Bold)
                Text("✕", color = Color.Black, fontWeight = FontWeight.Black, modifier = Modifier.clickable { TranslationPacks.cancel() }.padding(6.dp))
            }
            dirs != null -> BigButton(locf("Download (%@)", TranslationPacks.sizeLabel(TranslationPacks.downloadSize(dirs))), enabled = !busy, icon = Icons.Filled.Download) { TranslationPacks.download(dirs) }
            else -> Text(if (TranslationPacks.catalog == null) (TranslationPacks.catalogError ?: loc("Checking…")) else loc("Not available yet"),
                         color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                         modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(16.dp)).padding(vertical = 17.dp))
        }
        TranslationPacks.downloadError?.let { Text(it, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold, fontSize = 13.sp) }
    }
    Text(loc(if (asNewTrack) "The translation becomes a second captions track, a line above these, with its own style. Both stay editable."
             else "The translation replaces the captions, with the same style and timing. Undo brings the original back."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
}

@Composable
private fun BigButton(title: String, enabled: Boolean, icon: androidx.compose.ui.graphics.vector.ImageVector? = null, action: () -> Unit) {
    // the icon before the words, like iOS (character.bubble / arrow.down.circle)
    Row(Modifier.fillMaxWidth().background(Theme.accent.copy(alpha = if (enabled) 1f else 0.35f), RoundedCornerShape(16.dp))
            .clickable(enabled = enabled, onClick = action).padding(vertical = 16.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        icon?.let { androidx.compose.material3.Icon(it, null, tint = Color.Black, modifier = Modifier.padding(end = 8.dp).size(20.dp)) }
        Text(title, color = Color.Black, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 1)
    }
}

/** A vertical wheel (iOS Picker .wheel): rows slide under a band in the middle, the one there is picked when it rests. */
@Composable
fun WheelPicker(items: List<String>, selected: Int, enabled: Boolean = true, pick: (Int) -> Unit) {
    val rowH = 34.dp
    val state = rememberLazyListState(initialFirstVisibleItemIndex = selected)
    val rowPx = with(androidx.compose.ui.platform.LocalDensity.current) { rowH.toPx() }
    val centered by androidx.compose.runtime.remember {
        androidx.compose.runtime.derivedStateOf {
            (state.firstVisibleItemIndex + if (state.firstVisibleItemScrollOffset > rowPx / 2) 1 else 0).coerceIn(0, maxOf(0, items.size - 1))
        }
    }
    val latest by androidx.compose.runtime.rememberUpdatedState(pick)
    LaunchedEffect(state) {
        androidx.compose.runtime.snapshotFlow { state.isScrollInProgress }.collect { moving ->
            if (!moving) { val i = centered; state.animateScrollToItem(i); latest(i) }
        }
    }
    LaunchedEffect(selected) { if (!state.isScrollInProgress && centered != selected) state.scrollToItem(selected) }
    Box(Modifier.fillMaxWidth().height(136.dp).background(Theme.panel2, RoundedCornerShape(16.dp)), contentAlignment = Alignment.Center) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp).height(rowH).background(Color.White.copy(alpha = 0.1f), RoundedCornerShape(8.dp)))
        LazyColumn(Modifier.fillMaxSize(), state = state, userScrollEnabled = enabled,
                   contentPadding = androidx.compose.foundation.layout.PaddingValues(vertical = (136.dp - rowH) / 2),
                   flingBehavior = androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior(state)) {
            items(items.size) { i ->
                val d = kotlin.math.abs(i - centered)
                Box(Modifier.fillMaxWidth().height(rowH).clickable(enabled = enabled) { pick(i) }, contentAlignment = Alignment.Center) {
                    Text(items[i], color = Color.White.copy(alpha = if (d == 0) 1f else if (d == 1) 0.55f else 0.3f),
                         fontWeight = if (d == 0) FontWeight.SemiBold else FontWeight.Normal, fontSize = 17.sp, maxLines = 1)
                }
            }
        }
    }
}
