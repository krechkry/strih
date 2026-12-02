// Ported from Bombocut/Editor/TranslateSheet.swift + EditorModel.translateCaptions / translateWithPacks (iOS 1.4):
// translate the captions into another language, offline, with the downloaded language (Firefox's models). Android
// has no built-in translator like Apple's, so a language has to be downloaded once first.
package cz.krechler.bombocut.editor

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
    Text(loc("Translate captions"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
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
    val list = rememberLazyListState(initialFirstVisibleItemIndex = maxOf(0, targets.indexOfFirst { it.code == target } - 1))
    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 150.dp).background(Theme.panel2, RoundedCornerShape(16.dp)), state = list) {
        items(targets, key = { it.code }) { l ->
            val on = l.code == target
            val have = TranslationPacks.directions(caps.language, l.code)?.let { TranslationPacks.isInstalled(it) } == true
            Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { picked = l.code; prefs.set("translateTarget", l.code) }
                    .background(if (on) Theme.accent.copy(alpha = 0.18f) else Color.Transparent).padding(horizontal = 16.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("${l.flag}  ${TranslateLanguage.localName(l.code, app)}", color = if (on) Theme.accent else Color.White,
                     fontWeight = if (on) FontWeight.Bold else FontWeight.SemiBold, modifier = Modifier.weight(1f))
                if (have) Text("✓", color = Theme.accent, fontWeight = FontWeight.Bold)
            }
        }
    }
    // Add as a new track / Replace
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((label, on) in listOf(loc("Add as a new track") to asNewTrack, loc("Replace") to !asNewTrack)) {
            Text(label, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1, textAlign = TextAlign.Center,
                 modifier = Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
                     .clickable(enabled = !busy) { asNewTrack = !asNewTrack; prefs.set("translateAsNewTrack", asNewTrack) }.padding(vertical = 12.dp))
        }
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
        BigButton(locf("Translate to %@", name), enabled = !busy) { model.translateCaptions(context, target, dirs!!, asNewTrack) }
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
            dirs != null -> BigButton(locf("Download (%@)", TranslationPacks.sizeLabel(TranslationPacks.downloadSize(dirs))), enabled = !busy) { TranslationPacks.download(dirs) }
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
private fun BigButton(title: String, enabled: Boolean, action: () -> Unit) {
    Text(title, color = Color.Black, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 1,
         modifier = Modifier.fillMaxWidth().background(Theme.accent.copy(alpha = if (enabled) 1f else 0.35f), RoundedCornerShape(16.dp))
             .clickable(enabled = enabled, onClick = action).padding(vertical = 16.dp))
}
