// Shared bits of Home's full screen pages (Settings, About, Subtitle languages): the header with Done, groups, cards.
package cz.krechler.bombocut.home

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.helperAnchor

/** A whole page over Home: its title in the middle, Done on the right, the rest scrolls. */
@Composable
fun FullPage(title: String, done: () -> Unit, doneAnchor: String? = null, content: @Composable ColumnScope.() -> Unit) =
    Dialog(done, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) { cz.krechler.bombocut.app.LightBarIcons(); cz.krechler.bombocut.helper.HelperHost(dialog = true, close = done) {
        Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding()) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp)) {
                Text(loc(title), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp, modifier = Modifier.align(Alignment.Center))
                TextButton(done, Modifier.align(Alignment.CenterEnd).helperAnchor(doneAnchor ?: "", on = doneAnchor != null)) { Text(loc("Done"), color = Theme.accent, fontWeight = FontWeight.Bold) }
            }
            Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(26.dp), content = content)
        }
    } }

/** A group's small grey title and what is in it. */
@Composable
fun PageGroup(title: String, anchor: String? = null, content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.helperAnchor(anchor ?: "", on = anchor != null), verticalArrangement = Arrangement.spacedBy(10.dp)) { SmallTitle(title); content() }

@Composable
fun SmallTitle(title: String) = Text(loc(title).uppercase(), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)

@Composable
fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).padding(vertical = 4.dp), content = content)

@Composable
fun CardLine() = Box(Modifier.padding(horizontal = 14.dp).fillMaxWidth().height(1.dp).background(Theme.line))

/** A round button with an icon (iOS AboutView.pill). */
@Composable
fun Pill(title: String, icon: ImageVector, action: () -> Unit) =
    Row(Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable(onClick = action).heightIn(min = 38.dp).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(16.dp))
        Text(loc(title), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold)
    }

/** The big button at a page's bottom: lime for going on, grey for the other one. */
@Composable
fun WideButton(title: String, main: Boolean = true, action: () -> Unit) =
    Box(Modifier.fillMaxWidth().heightIn(min = if (main) 54.dp else 50.dp).background(if (main) Theme.accent else Theme.panel2, RoundedCornerShape(16.dp)).clickable(onClick = action),
        contentAlignment = Alignment.Center) {
        Text(loc(title), color = if (main) Color.Black else Color.White.copy(alpha = 0.75f), fontWeight = FontWeight.Bold, fontSize = 17.sp)
    }

/** English | Čeština, the picked one lime. */
@Composable
fun AppLanguagePicker(height: Int = 44) {
    val context = androidx.compose.ui.platform.LocalContext.current
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for ((code, name, flag) in cz.krechler.bombocut.app.AppLanguage.options) {
            val on = cz.krechler.bombocut.app.AppLanguage.current == code
            Box(Modifier.weight(1f).height(height.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(12.dp))
                    .clickable { cz.krechler.bombocut.app.AppLanguage.set(context, code) }, contentAlignment = Alignment.Center) {
                Text("$flag $name", color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, textAlign = TextAlign.Center)
            }
        }
    }
}
