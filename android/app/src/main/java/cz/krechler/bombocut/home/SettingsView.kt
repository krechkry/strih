// Ported from SettingsView in Bombocut/Home/UIMode.swift and DefaultsSettings.swift: interface, app language, defaults,
// playback, sound, subtitle languages. No iCloud here (iPhone only).
package cz.krechler.bombocut.home

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Tune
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.UIMode
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.editor.OnOffRow
import cz.krechler.bombocut.editor.TwoSideToggle
import cz.krechler.bombocut.engine.AudioMix
import cz.krechler.bombocut.engine.LogFootage
import cz.krechler.bombocut.engine.PowerSaver
import cz.krechler.bombocut.engine.Proxies
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.ProjectStore
import kotlin.math.round

/** Basic | Advanced as one sliding switch, the way Captions > Translate picks Add as a new track | Replace. */
@Composable
fun UIModeSwitch() = TwoSideToggle("Basic" to Icons.Filled.GridView, "Advanced" to Icons.Filled.Tune, leftOn = !UIMode.isPro, modifier = Modifier.fillMaxWidth()) {
    UIMode.current = if (it) UIMode.basic else UIMode.pro
}

@Composable
fun SettingsView(store: ProjectStore, done: () -> Unit) {
    var languages by remember { mutableStateOf(false) }
    var storage by remember { mutableStateOf(false) }
    var about by remember { mutableStateOf(false) }
    FullPage("Settings", done, HelperAnchor.settingsDone) {
        PageGroup("Interface", HelperAnchor.settingsMode) {
            UIModeSwitch()
            Text(loc(UIMode.current.summary), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        PageGroup("App language", HelperAnchor.settingsLanguage) { AppLanguagePicker() }
        PageGroup("Defaults", HelperAnchor.settingsDefaults) { DefaultsSettings() }
        PageGroup("Quick menu") { cz.krechler.bombocut.editor.QuickMenuSettings() }
        PageGroup("Playback") {
            var smooth by remember { mutableStateOf(Proxies.enabled) }
            var saver by remember { mutableStateOf(PowerSaver.setting) }
            Card { Spaced { OnOffRow("Smooth playback", "4K, 10-bit (S-Log) and ProRes clips play from a light HD copy while you edit, made once in the background. Exports always use your originals.",
                                     smooth) { smooth = it; Proxies.enabled = it } } }
            Card { Spaced { OnOffRow("Battery saver", "A lighter preview: 720p, and smooth slow motion and motion blur show only in the export. Less heat, longer battery. It also turns on by itself when the phone is hot or in Low Power Mode. Exports are always full quality.",
                                     saver) { saver = it; PowerSaver.setting = it } } }
        }
        PageGroup("Sound") {
            var mix by remember { mutableStateOf(AudioMix.on) }
            Card { Spaced { OnOffRow("Keep music from other apps playing", "Spotify, Apple Music and others keep playing while you edit. The editor's sound plays on top.",
                                     mix) { mix = it; AudioMix.on = it } } }
        }
        PageGroup("Subtitles", HelperAnchor.settingsSubtitles) {
            val mine = remember(languages) { CaptionLanguage.mine(Defaults.store) }
            Card { NavRow("Subtitle languages", mine.sorted().joinToString(", ") { CaptionLanguage.name(it) }) { languages = true } }
        }
        Card {
            NavRow("Storage") { storage = true }
            CardLine()
            NavRow("About") { about = true }
        }
    }
    if (storage) StorageView(store) { storage = false }
    if (about) AboutView { about = false }
    if (languages) LanguageSetupPage { languages = false }
}

/** A row that opens another page. */
@Composable
private fun NavRow(title: String, detail: String? = null, open: () -> Unit) =
    Row(Modifier.clickable(onClick = open).heightIn(min = 52.dp).padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
            detail?.let { Text(it, color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Theme.muted)
    }

/** How new transitions, photos, texts and clips start out (iOS DefaultsSettings). */
@Composable
private fun DefaultsSettings() = Card {
    var transition by remember { mutableStateOf(Defaults.transitionLength) }
    var still by remember { mutableStateOf(Defaults.stillLength) }
    var layer by remember { mutableStateOf(Defaults.layerLength) }
    var fill by remember { mutableStateOf(Defaults.fillNewClips) }
    var pitch by remember { mutableStateOf(Defaults.keepPitch) }
    var stick by remember { mutableStateOf(Defaults.stickSpeedCurve) }
    StepRow("Transition length", transition, 0.1..2.0, 0.1) { transition = it; Defaults.transitionLength = it }
    CardLine()
    StepRow("Photo length", still, 0.5..10.0, 0.5) { still = it; Defaults.stillLength = it }
    CardLine()
    StepRow("Text and picture length", layer, 0.5..10.0, 0.5) { layer = it; Defaults.layerLength = it }
    CardLine()
    Spaced { OnOffRow("New clips fill the frame", "Off: they fit inside it, with borders where the shapes differ.", fill) { fill = it; Defaults.fillNewClips = it } }
    CardLine()
    Spaced { OnOffRow("Keep pitch", "For new clips. Sped up or slowed down, voices sound the same.", pitch) { pitch = it; Defaults.keepPitch = it } }
    CardLine()
    Spaced { OnOffRow("Speed curves stick to frames", "Trimming a clip keeps its speed points on their frames. Off: the curve stretches with the clip.", stick) { stick = it; Defaults.stickSpeedCurve = it } }
    CardLine()
    LogFootageRow()
}

@Composable
fun Spaced(content: @Composable () -> Unit) = Box(Modifier.padding(vertical = 10.dp)) { content() }

object Steps {
    /** One step up or down, on the step's own grid, inside the range. */
    fun next(v: Double, step: Double, range: ClosedFloatingPointRange<Double>): Double =
        (round((v + step) / kotlin.math.abs(step)) * kotlin.math.abs(step)).coerceIn(range)
}

/** A length with - and + (iOS stepRow). */
@Composable
private fun StepRow(title: String, value: Double, range: ClosedFloatingPointRange<Double>, step: Double, set: (Double) -> Unit) =
    Row(Modifier.padding(horizontal = 14.dp).heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, modifier = Modifier.weight(1f))
        StepButton(false, title, value > range.start + 1e-6) { set(Steps.next(value, -step, range)) }
        Text(Fmt.cFixed(value, 1) + " s", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp, textAlign = TextAlign.Center, modifier = Modifier.widthIn(min = 64.dp))
        StepButton(true, title, value < range.endInclusive - 1e-6) { set(Steps.next(value, step, range)) }
    }

@Composable
private fun StepButton(up: Boolean, title: String, enabled: Boolean, action: () -> Unit) =
    Box(Modifier.alpha(if (enabled) 1f else 0.35f).size(34.dp).background(Theme.panel2, CircleShape).clickable(enabled = enabled, onClick = action)
            .semantics { contentDescription = loc(title) + if (up) " +" else " -" },
        contentAlignment = Alignment.Center) { Icon(if (up) Icons.Filled.Add else Icons.Filled.Remove, null, tint = Color.White, modifier = Modifier.size(16.dp)) }

/** What happens to LOG clips on import (iOS LogFootageSetting). */
@Composable
private fun LogFootageRow() {
    var choice by remember { mutableStateOf(LogFootage.choice) }
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(loc("LOG footage"), color = Color.White, fontWeight = FontWeight.SemiBold)
            Text(loc("Clips shot in Apple Log (also from the Blackmagic Camera app) or Sony S-Log3. Converting puts the filter made for that log on them."),
                 color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
        Box {
            Row(Modifier.clickable { menu = true }.padding(start = 10.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(loc(choice.title), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
                Icon(Icons.Filled.UnfoldMore, null, tint = Theme.accent, modifier = Modifier.size(16.dp))
            }
            DropdownMenu(menu, { menu = false }) {
                for (c in LogFootage.Choice.entries) DropdownMenuItem({ Text((if (c == choice) "✓ " else "") + loc(c.title)) }, { choice = c; LogFootage.choice = c; menu = false })
            }
        }
    }
}
