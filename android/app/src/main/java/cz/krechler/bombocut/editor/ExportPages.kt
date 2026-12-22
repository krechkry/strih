// The export page's other faces (iOS ExportSheet progressView, doneView, failedView, tooHeavyView). Not here: throwing
// the green guy around while it renders (DeadpanPlayground).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.layout.boundsInParent
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.StepRow
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locPhone
import cz.krechler.bombocut.home.RotatingTip
import cz.krechler.bombocut.model.EditEffort
import cz.krechler.bombocut.model.Project

/** The green guy cheering up with the progress, the percent, the steps, a tip, Cancel. */
@Composable
fun ExportingPage(run: ExportRun) {
    val p = run.progress
    BoxWithConstraints(Modifier.fillMaxSize()) {
        // a small phone: he makes room for the steps
        val guy = (maxHeight - 500.dp).coerceIn(90.dp, 230.dp)
        Column(Modifier.fillMaxSize().padding(horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
                   verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically)) {
                MemeView("deadpan", guy, mood = exportSmile(p))
                Text(fmt("%d %%", (p * 100).toInt()), color = Color.White, fontSize = 40.sp, fontWeight = FontWeight.Black)
                LinearProgressIndicator({ p.toFloat() }, Modifier.widthIn(max = 260.dp).fillMaxWidth().height(8.dp), color = Theme.accent,
                                        trackColor = Theme.panel2, strokeCap = StrokeCap.Round, gapSize = 0.dp, drawStopIndicator = {})
                run.work?.let { w -> Column(Modifier.widthIn(max = 340.dp).fillMaxWidth()) { for (s in w.steps) StepRow(s) } }
                Text(loc("Keep the app open while exporting."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                RotatingTip()
            }
            PageButton("Cancel", main = false) { run.cancel() }
        }
    }
}

/** A meme by how much of the editor was used, where the video is, Share, Back and OK. */
@Composable
fun ExportDonePage(run: ExportRun, d: ExportRun.Phase.Done, project: Project, close: () -> Unit) {
    val context = LocalContext.current
    var meme by remember { mutableStateOf(Rect.Zero) }
    val effort = remember { EditEffort.share(project) }
    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().padding(horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.weight(1f))
            MemeView(d.meme, 250.dp, Modifier.onGloballyPositioned { meme = it.boundsInParent() })
            Column(Modifier.padding(top = 14.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Title(loc(if (d.saved) "Saved to the gallery (Movies / BOMBOCUT)" else "Export finished"))
                for (n in d.notes) Small(n)
                d.video?.let { v ->
                    Row(Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { ExportRun.share(context, v) }.padding(horizontal = 18.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Filled.Share, null, Modifier.size(18.dp), tint = Color.White)
                        Text(loc("Share"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
                    }
                }
            }
            Spacer(Modifier.weight(1f))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                PageButton("Back", main = false, Modifier.weight(1f)) { run.back() }
                PageButton("OK", main = true, Modifier.weight(1f), close)
            }
        }
        if (meme != Rect.Zero) MascotConfetti(meme, effort)
    }
}

/** What went wrong and what to do about it; the text can be copied for support. */
@Composable
fun ExportFailedPage(run: ExportRun, message: String) = TroublePage({ run.back() }) {
    Icon(Icons.Filled.Warning, null, Modifier.size(48.dp), tint = Color(0xFFFF9F0A))
    Title(loc("Export failed"))
    SelectionContainer { Small(message) }
}

/** The phone ran out of memory: a smaller size or rate needs less. */
@Composable
fun ExportHeavyPage(run: ExportRun) = TroublePage({ run.back() }) {
    MemeView("shocked", 200.dp)
    Title(locPhone("Too heavy for this iPhone"))
    Small(locPhone("This export needs more memory than your iPhone has free, so it stopped before the app could crash. A lower resolution or frame rate uses less."))
}

@Composable
private fun TroublePage(back: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize().padding(horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically), content = content)
        PageButton("Back to settings", main = true, action = back)
    }
}

@Composable
private fun Title(t: String) = Text(t, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)

@Composable
private fun Small(t: String) = Text(t, color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)

/** A wide button at the bottom: lime for the main one. */
@Composable
fun PageButton(title: String, main: Boolean, modifier: Modifier = Modifier, action: () -> Unit) {
    Box(modifier.fillMaxWidth().padding(bottom = 20.dp).height(54.dp).background(if (main) Theme.accent else Theme.panel2, RoundedCornerShape(16.dp)).clickable(onClick = action),
        contentAlignment = Alignment.Center) {
        Text(loc(title), color = if (main) Color.Black else Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold, fontSize = 17.sp)
    }
}
