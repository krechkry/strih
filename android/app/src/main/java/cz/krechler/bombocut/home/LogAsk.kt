// Port of LogAsk and its card in Bombocut/Home/LogFootage.swift: asks once per import what to do with LOG clips. A card
// over the screen; a tap outside means don't convert, ask next time.
package cz.krechler.bombocut.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.LogFootage
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.LookFilter
import kotlinx.coroutines.CompletableDeferred
import java.util.UUID

class LogAsk {
    /** The LOG clips the open question is about, one entry each (null: no question). */
    var asking by mutableStateOf<List<LogFootage.Kind>?>(null)
        private set
    private var waiting: CompletableDeferred<Boolean>? = null

    /** New clips as they go into a project: the LOG ones converted when the setting or the answer says so. `beforeAsking`
     *  runs just before the question shows; `detect` finds the LOG clips (tests hand in their own). Each gets the
     *  conversion made for its own log, also when an iPhone and a Sony clip come in together (one question for all). */
    suspend fun treat(clips: List<Clip>, beforeAsking: () -> Unit = {}, detect: suspend (List<Clip>) -> Map<UUID, LogFootage.Kind> = LogFootage::logClips): List<Clip> {
        val choice = LogFootage.choice
        if (choice == LogFootage.Choice.keep || clips.isEmpty()) return clips
        val logs = detect(clips)
        if (logs.isEmpty()) return clips
        val convert = if (choice == LogFootage.Choice.ask) { beforeAsking(); ask(clips.mapNotNull { logs[it.id] }) } else true
        if (!convert) return clips
        LogFootage.prepare(logs.values)
        return clips.map { c -> logs[c.id]?.let { c.copy(filter = LookFilter(it.filter)) } ?: c }
    }

    /** The same for a video added as a layer (iOS 1.5.2 40): the filter that converts it, null when it stays as it is. */
    suspend fun layerFilter(file: String, beforeAsking: () -> Unit = {}, detect: suspend (List<Clip>) -> Map<UUID, LogFootage.Kind> = LogFootage::logClips): LookFilter? =
        treat(listOf(Clip(mediaFile = file, sourceDuration = 1.0)), beforeAsking, detect).first().filter

    private suspend fun ask(logs: List<LogFootage.Kind>): Boolean {
        answer(false, remember = false)   // an older question still open: left as it was
        val w = CompletableDeferred<Boolean>()
        waiting = w
        asking = logs
        return try { w.await() } finally { if (waiting === w) { waiting = null; asking = null } }
    }

    fun answer(convert: Boolean, remember: Boolean) {
        if (remember) LogFootage.choice = if (convert) LogFootage.Choice.convert else LogFootage.Choice.keep
        asking = null
        waiting?.complete(convert)
        waiting = null
    }

    companion object {
        /** Which log it is, in the user's words. */
        fun what(logs: List<LogFootage.Kind>): String = when {
            logs.none { it.isSony } -> loc("Apple Log looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you.")
            logs.all { it.isSony } -> loc("Sony S-Log3 looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you.")
            else -> loc("Apple Log and Sony S-Log3 look flat and grey until they're graded. BOMBOCUT can turn them into normal colours for you, each clip with the conversion made for it.")
        }

        /** The filters a conversion puts on the clips. */
        fun filters(logs: List<LogFootage.Kind>): String {
            val ids = logs.map { it.filter }.distinct()
            fun name(id: String) = FilterLibrary.def(id)?.let { loc(it.name) } ?: id
            return when {
                ids == listOf(LogFootage.Kind.appleLog.filter) -> loc("The Log Neutral filter, you can change it in Filters")
                ids.size == 1 -> locf("The %@ filter, you can change it in Filters", name(ids[0]))
                else -> locf("The filters %@, you can change them in Filters", ids.joinToString(", ", transform = ::name))
            }
        }
    }
}

@Composable
fun LogAskLayer(ask: LogAsk) {
    val logs = ask.asking ?: return
    val n = logs.size
    var remember by remember(logs) { mutableStateOf(false) }
    BackHandler { ask.answer(false, remember = false) }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)).clickable(interactionSource = null, indication = null) { ask.answer(false, remember = false) },
        contentAlignment = Alignment.BottomCenter) {
        Column(Modifier.navigationBarsPadding().padding(12.dp).widthIn(max = 480.dp).fillMaxWidth().background(Theme.panel, RoundedCornerShape(24.dp))
                   .border(1.dp, Theme.line, RoundedCornerShape(24.dp)).clickable(interactionSource = null, indication = null) {}.padding(horizontal = 20.dp, vertical = 22.dp),
               verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(if (n == 1) loc("This clip was shot in LOG") else locf("%lld clips were shot in LOG", n), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black)
            Text(LogAsk.what(logs), color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Column(Modifier.fillMaxWidth().heightIn(min = 58.dp).background(Theme.accent, RoundedCornerShape(14.dp)).clickable { ask.answer(true, remember) }.padding(8.dp),
                   horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Text(loc("Convert to Rec.709"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                Text(LogAsk.filters(logs), color = Color.Black.copy(alpha = 0.7f), fontWeight = FontWeight.SemiBold, fontSize = 12.sp,
                     textAlign = TextAlign.Center)
            }
            Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).background(Theme.panel2, RoundedCornerShape(14.dp)).clickable { ask.answer(false, remember) }, contentAlignment = Alignment.Center) {
                Text(loc("Don't convert, I'll grade it myself"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
            }
            Row(Modifier.fillMaxWidth().clickable(interactionSource = null, indication = null) { remember = !remember }, verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(if (remember) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank, null, tint = if (remember) Theme.accent else Theme.muted)
                Column {
                    Text(loc("Don't ask me again"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
                    Text(loc("You can change it in Settings, Defaults."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                }
            }
        }
    }
}
