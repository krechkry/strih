// Ported from SettingsView in Bombocut/Home/UIMode.swift and Bombocut/Home/DefaultsSettings.swift (iOS 1.3.2):
// app language, Defaults (how new transitions, photos, texts and clips start out, LOG footage), Playback (Battery saver) and the
// subtitle languages. Not on Android yet: Interface (Basic / Advanced), iCloud, Quick menu, Smooth playback, Sound.
package cz.krechler.bombocut.home

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.editor.OnOffRow
import cz.krechler.bombocut.engine.PowerSaver
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Prefs

/** A full screen over Home with its title and Done (iOS: a sheet with a navigation bar). */
@Composable
fun HomeScreen(title: String, onDone: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Dialog(onDone, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.width(72.dp))
                Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 17.sp,
                     modifier = Modifier.weight(1f), textAlign = TextAlign.Center)
                TextButton(onDone, Modifier.width(72.dp), colors = androidx.compose.material3.ButtonDefaults.textButtonColors(containerColor = Theme.panel2)) { Text(loc("Done"), color = Theme.accent, fontWeight = FontWeight.Bold) }
            }
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
                   verticalArrangement = Arrangement.spacedBy(26.dp), content = content)
        }
    }
}

/** A titled group of a Settings-like screen (bold muted capitals over its rows). */
@Composable
fun SettingsGroup(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc(title).uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        content()
    }
}

@Composable
fun SettingsView(onDone: () -> Unit) {
    val context = LocalContext.current
    var languages by remember { mutableStateOf(false) }
    var saver by remember { mutableStateOf(PowerSaver.setting) }
    var captionLanguages by remember { mutableStateOf(Prefs.languages) }
    HomeScreen(loc("Settings"), onDone) {
        SettingsGroup("App language") {
            AppLanguagePicker(context, Modifier.heightIn(min = 44.dp))
        }
        SettingsGroup("Defaults") { DefaultsSettings() }
        SettingsGroup("Playback") {
            Box(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).padding(vertical = 10.dp)) {
                OnOffRow("Battery saver",
                         "A lighter preview: 720p. Less heat, longer battery. It also turns on by itself when the phone is hot or in Battery Saver mode. Exports are always full quality.",
                         saver) { saver = it; PowerSaver.setting = it }
            }
        }
        SettingsGroup("Subtitles") {
            Row(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).clickable { languages = true }.padding(14.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(loc("Subtitle languages"), color = Color.White, fontWeight = FontWeight.Bold)
                    Text(captionLanguages.sorted().joinToString(", ") { CaptionLanguage.name(it) }, color = Theme.muted,
                         fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Theme.muted)
            }
        }
    }
    if (languages) Dialog({ languages = false }, DialogProperties(usePlatformDefaultWidth = false)) {
        LanguageSetupView(firstLaunch = false) { languages = false; captionLanguages = Prefs.languages }
    }
}

/** English | Čeština: the app's own language (iOS AppLanguage.options); every text changes right away. */
@Composable
fun AppLanguagePicker(context: android.content.Context, buttonModifier: Modifier = Modifier) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for ((code, name, flag) in AppLanguage.options) {
            val on = AppLanguage.current == code
            TextButton({ AppLanguage.set(context, code) },
                       Modifier.weight(1f).then(buttonModifier).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(12.dp))) {
                Text("$flag $name", color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold)
            }
        }
    }
}

/** Settings > Defaults: how new transitions, photos, texts and clips start out (iOS DefaultsSettings). */
@Composable
fun DefaultsSettings() {
    var transition by remember { mutableStateOf(Defaults.transitionLength) }
    var still by remember { mutableStateOf(Defaults.stillLength) }
    var layer by remember { mutableStateOf(Defaults.layerLength) }
    var fill by remember { mutableStateOf(Defaults.fillNewClips) }
    var pitch by remember { mutableStateOf(Defaults.keepPitch) }
    var stick by remember { mutableStateOf(Defaults.stickSpeedCurve) }
    Column(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).padding(vertical = 4.dp)) {
        StepRow("Transition length", transition, 0.1..2.0, 0.1) { transition = it; Defaults.transitionLength = it }
        Line()
        StepRow("Photo length", still, 0.5..10.0, 0.5) { still = it; Defaults.stillLength = it }
        Line()
        StepRow("Text and picture length", layer, 0.5..10.0, 0.5) { layer = it; Defaults.layerLength = it }
        Line()
        Box(Modifier.padding(vertical = 10.dp)) {
            OnOffRow("New clips fill the frame", "Off: they fit inside it, with borders where the shapes differ.", fill) {
                fill = it; Defaults.fillNewClips = it
            }
        }
        Line()
        Box(Modifier.padding(vertical = 10.dp)) {
            OnOffRow("Keep pitch", "For new clips. Sped up or slowed down, voices sound the same.", pitch) {
                pitch = it; Defaults.keepPitch = it
            }
        }
        Line()
        Box(Modifier.padding(vertical = 10.dp)) {
            OnOffRow("Speed curves stick to frames",
                     "Trimming a clip keeps its speed points on their frames. Off: the curve stretches with the clip.", stick) {
                stick = it; Defaults.stickSpeedCurve = it
            }
        }
        Line()
        LogFootageSetting()
    }
}

@Composable
private fun Line() = Box(Modifier.fillMaxWidth().padding(horizontal = 14.dp).height(1.dp).background(Theme.line))

@Composable
private fun StepRow(title: String, value: Double, range: ClosedFloatingPointRange<Double>, step: Double, set: (Double) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
             modifier = Modifier.weight(1f))
        StepButton(Icons.Filled.Remove, value > range.start + 1e-6) { set(Defaults.stepped(value, step, range, up = false)) }
        Text(fmt("%.1f s", value), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
             modifier = Modifier.widthIn(min = 52.dp))
        StepButton(Icons.Filled.Add, value < range.endInclusive - 1e-6) { set(Defaults.stepped(value, step, range, up = true)) }
    }
}

@Composable
private fun StepButton(icon: androidx.compose.ui.graphics.vector.ImageVector, enabled: Boolean, action: () -> Unit) {
    IconButton(action, Modifier.size(34.dp).background(Theme.panel2.copy(alpha = if (enabled) 1f else 0.35f), CircleShape), enabled = enabled) {
        Icon(icon, null, tint = Color.White.copy(alpha = if (enabled) 1f else 0.35f), modifier = Modifier.size(18.dp))
    }
}
