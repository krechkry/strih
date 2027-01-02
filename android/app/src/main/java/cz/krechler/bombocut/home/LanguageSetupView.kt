// Ported from Bombocut/Home/LanguageSetupView.swift: which languages you caption, and the one speech model that covers
// them. First launch and Settings.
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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.AlertDialog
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locPhone
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.SpeechDownload
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.Defaults

/** The page from Settings. */
@Composable
fun LanguageSetupPage(done: () -> Unit) = Dialog(done, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) { cz.krechler.bombocut.app.LightBarIcons(); LanguageSetupView(firstLaunch = false, done) }

@Composable
fun LanguageSetupView(firstLaunch: Boolean, done: () -> Unit) {
    val context = LocalContext.current
    var picked by remember {
        // the first time: English and the language of the country the phone is from
        val none = Defaults.store.string("captionLanguages") == null
        mutableStateOf(if (none) CaptionLanguage.suggestedSet(country(context)) else CaptionLanguage.mine(Defaults.store))
    }
    // yours on top (as they were when the page opened), then the rest
    val order = remember { CaptionLanguage.all.filter { it.code in picked } + CaptionLanguage.all.filter { it.code !in picked } }
    var askMobile by remember { mutableStateOf(false) }
    val state = SpeechDownload.state
    val ready = state == SpeechDownload.State.Ready

    Column(Modifier.fillMaxSize().background(Theme.panel).safeDrawingPadding().padding(22.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc(if (firstLaunch) "Your preferred languages" else "Captions"), color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
            if (!firstLaunch) Box(Modifier.size(36.dp).background(Theme.panel2, CircleShape).clickable(onClick = done), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, loc("Close"), tint = Color.White, modifier = Modifier.size(18.dp))
            }
        }
        Text(locPhone("Pick the languages you speak in your videos. It's only a preference: they come first when you make captions, and you can still use any of the 25. One speech model covers them all, offline on your iPhone."),
             color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(order, key = { it.code }) { o ->
                val on = o.code in picked
                val shape = RoundedCornerShape(14.dp)
                Row(Modifier.fillMaxWidth().height(50.dp).background(Theme.panel2, shape).border(2.dp, if (on) Theme.accent else Color.Transparent, shape)
                        .clickable { if (!on) picked = picked + o.code else if (picked.size > 1) picked = picked - o.code }.padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(o.flag, fontSize = 20.sp)
                    Text(o.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Icon(if (on) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null, tint = if (on) Theme.accent else Theme.muted)
                }
            }
        }
        ModelCard(state, canDelete = !firstLaunch)
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            WideButton(if (ready) "Done" else "Download now") {
                CaptionLanguage.setMine(Defaults.store, picked)
                if (!ready && SpeechDownload.onMobileData(context)) askMobile = true
                else { if (!ready) SpeechDownload.start(); done() }
            }
            if (!ready) WideButton("Later", main = false) { CaptionLanguage.setMine(Defaults.store, picked); done() }
        }
    }
    if (askMobile) AlertDialog({ askMobile = false },
        title = { Text(loc("Download on mobile data?")) }, text = { Text(loc("The speech model is about 650 MB. Wi-Fi is better.")) },
        confirmButton = { TextButton({ askMobile = false; SpeechDownload.start(); done() }) { Text(loc("Download anyway")) } },
        dismissButton = { TextButton({ askMobile = false }) { Text(loc("Cancel")) } })
}

/** The speech model: on the phone, coming, or how much there is to download. */
@Composable
private fun ModelCard(state: SpeechDownload.State, canDelete: Boolean) {
    fun pct(f: Double) = (f * 100).toInt()
    Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(16.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Filled.GraphicEq, null, tint = Theme.accent, modifier = Modifier.size(28.dp))
        Column(Modifier.weight(1f)) {
            Text(loc("Automatic Captions"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
            Text(when (state) {
                     SpeechDownload.State.Ready -> locPhone("On your iPhone")
                     is SpeechDownload.State.Downloading -> locf("Downloading %lld %%", pct(state.fraction))
                     is SpeechDownload.State.Paused -> locf("Paused at %lld %%", pct(state.fraction))
                     is SpeechDownload.State.Failed -> locf("Download failed: %@", state.message)
                     SpeechDownload.State.Missing -> locf("%@, downloaded once. Wi-Fi recommended.", loc("about 650 MB"))
                 }, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        }
        if (canDelete && state == SpeechDownload.State.Ready) IconButton({ SpeechDownload.delete() }) { Icon(Icons.Filled.Delete, loc("Delete"), tint = Color(0xFFFF453A)) }
    }
}

/** The country the phone belongs to: its SIM or network, else the region in its settings (iOS asks the App Store). */
private fun country(context: android.content.Context): String? {
    val tm = context.getSystemService(android.telephony.TelephonyManager::class.java)
    return listOf(tm?.simCountryIso, tm?.networkCountryIso, java.util.Locale.getDefault().country).firstOrNull { CaptionLanguage.language(it) != null }
}
