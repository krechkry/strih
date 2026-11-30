// Ported from LogAsk, LogAskCard and LogFootageSetting in Bombocut/Home/LogFootage.swift (iOS 1.4): the question
// about LOG clips on import and the Settings > Defaults row. The logic (which clips, the filter, the setting) is in
// model/LogFootage.kt.
package cz.krechler.bombocut.home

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locp
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.LogFootage
import cz.krechler.bombocut.model.MovColor
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Asks about LOG clips on import and waits for the answer (one per view that imports). */
class LogAsk {
    /** How many LOG clips the open question is about (null: no question). */
    var count by mutableStateOf<Int?>(null)
        private set
    private var waiting: CompletableDeferred<Boolean>? = null

    /** New clips as they go into a project: the LOG ones converted when the setting or the answer says so. */
    suspend fun treat(clips: List<Clip>): List<Clip> {
        val choice = LogFootage.choice
        if (choice == LogFootage.Choice.keep || clips.isEmpty()) return clips
        val ids = withContext(Dispatchers.IO) {
            LogFootage.logClips(clips) { name ->
                val tags = MovColor.read(Paths.mediaFile(name))
                android.util.Log.i("Bombocut", "LOG check: $name $tags")
                tags?.looksAppleLog == true
            }
        }
        if (ids.isEmpty()) return clips
        val convert = if (choice == LogFootage.Choice.ask) ask(ids.size) else true
        return if (convert) LogFootage.converted(clips, ids) else clips
    }

    private suspend fun ask(n: Int): Boolean {
        answer(false, remember = false)   // an older question still open: left as it was
        val d = CompletableDeferred<Boolean>()
        waiting = d
        count = n
        return d.await()
    }

    /** The answer (closing the question without one = don't convert, ask next time). */
    fun answer(convert: Boolean, remember: Boolean) {
        if (remember) LogFootage.choice = if (convert) LogFootage.Choice.convert else LogFootage.Choice.keep
        count = null
        waiting?.complete(convert)
        waiting = null
    }
}

/** The question of `ask` when there is one: a card at the bottom over a dark screen (a tap outside = don't convert). */
@Composable
fun LogAskLayer(ask: LogAsk) {
    val n = ask.count ?: return
    Dialog({ ask.answer(false, remember = false) }, DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().clickable(interactionSource = null, indication = null) { ask.answer(false, remember = false) }
                .safeDrawingPadding(), contentAlignment = Alignment.BottomCenter) {
            Box(Modifier.padding(12.dp).widthIn(max = 480.dp).fillMaxWidth()
                    .background(Theme.panel, RoundedCornerShape(24.dp)).border(1.dp, Theme.line, RoundedCornerShape(24.dp))
                    .clickable(interactionSource = null, indication = null) {}) {
                LogAskCard(n) { convert, remember -> ask.answer(convert, remember) }
            }
        }
    }
}

/** Convert the LOG clips to Rec.709, or leave them flat; "Don't ask me again" keeps the answer. */
@Composable
private fun LogAskCard(count: Int, done: (convert: Boolean, remember: Boolean) -> Unit) {
    var remember by remember { mutableStateOf(false) }
    Column(Modifier.padding(horizontal = 20.dp, vertical = 22.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(if (count == 1) loc("This clip was shot in LOG") else locp("%lld clips were shot in LOG", count),
             color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
        Text(loc("Apple Log looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Column(Modifier.fillMaxWidth().heightIn(min = 58.dp).background(Theme.accent, RoundedCornerShape(14.dp))
                   .clickable { done(true, remember) }.padding(8.dp),
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Text(loc("Convert to Rec.709"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Text(loc("The Log Neutral filter, you can change it in Filters"), color = Color.Black.copy(alpha = 0.7f),
                 fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).background(Theme.panel2, RoundedCornerShape(14.dp))
                .clickable { done(false, remember) }, contentAlignment = Alignment.Center) {
            Text(loc("Don't convert, I'll grade it myself"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 16.sp)
        }
        Row(Modifier.fillMaxWidth().clickable { remember = !remember }, verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(if (remember) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank, null,
                 tint = if (remember) Theme.accent else Theme.muted, modifier = Modifier.size(24.dp))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(loc("Don't ask me again"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                Text(loc("You can change it in Settings, Defaults."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
            }
        }
    }
}

/** Settings > Defaults row: what happens to LOG clips on import. */
@Composable
fun LogFootageSetting() {
    var choice by remember { mutableStateOf(LogFootage.choice) }
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(loc("LOG footage"), color = Color.White, fontWeight = FontWeight.SemiBold)
            Text(loc("Clips shot in Apple Log, also from the Blackmagic Camera app. Converting puts the Log Neutral filter on them."),
                 color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        Box {
            Row(Modifier.clickable { menu = true }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(loc(choice.title), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1)
                Icon(Icons.Filled.UnfoldMore, null, tint = Theme.accent, modifier = Modifier.size(16.dp))
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                for (c in LogFootage.Choice.entries) {
                    DropdownMenuItem(text = { Text(loc(c.title)) }, onClick = { menu = false; choice = c; LogFootage.choice = c })
                }
            }
        }
    }
}
