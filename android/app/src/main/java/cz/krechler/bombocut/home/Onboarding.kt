// Ported from OnboardingView in Bombocut/Home/Onboarding.swift and Bombocut/Home/LanguageSetupView.swift (iOS 1.3.2):
// first start: welcome + app language, then the caption languages and the speech model (Download now or Later),
// then the free week (Paywall, from MainActivity). iOS also asks Basic / Advanced and iCloud: not on Android yet.
package cz.krechler.bombocut.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.SpeechDownload
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.Prefs
import cz.krechler.bombocut.model.suggestedSet

/** Welcome + app language, then the caption languages. `done`: first start is over (the free week comes next). */
@Composable
fun Onboarding(done: () -> Unit) {
    var step by rememberSaveable { mutableStateOf(0) }
    if (step == 0) Welcome { step = 1 }
    else {
        BackHandler { step = 0 }
        LanguageSetupView(firstLaunch = true, onDone = done)
    }
}

@Composable
private fun Welcome(next: () -> Unit) {
    val context = LocalContext.current
    // the language shown is the one kept (iOS sets it on appear when nothing was picked)
    LaunchedEffect(Unit) {
        if (context.getSharedPreferences("bombocut", android.content.Context.MODE_PRIVATE).getString(AppLanguage.KEY, null) == null)
            AppLanguage.set(context, AppLanguage.current)
    }
    Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding().padding(22.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        Spacer(Modifier.weight(1f))
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("BOMBOCUT", color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black, maxLines = 1)
            Text(loc("Automatic subtitles in 25 languages. And all the other features you would expect."),
                 color = Color.White.copy(alpha = 0.8f), fontSize = 20.sp, fontWeight = FontWeight.SemiBold, lineHeight = 26.sp)
            Text(loc("Everything runs offline, on your phone. No cloud, no account, no data collection."),
                 color = Color.White.copy(alpha = 0.8f), fontSize = 20.sp, fontWeight = FontWeight.SemiBold, lineHeight = 26.sp)
            Text(loc("Made by a filmmaker in Czechia."), color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.padding(top = 6.dp))
        }
        Spacer(Modifier.weight(1f))
        Text(loc("App language").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        AppLanguagePicker(context, Modifier.heightIn(min = 52.dp))
        TextButton(next, Modifier.fillMaxWidth().heightIn(min = 54.dp).background(Theme.accent, RoundedCornerShape(16.dp))) {
            Text(loc("Continue"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp)
        }
    }
}

/**
 * First start (and Settings > Subtitles): which languages you caption, and the one speech model that covers them.
 * `onDone`: Done / Download now / Later (and the close button outside the first start).
 */
@Composable
fun LanguageSetupView(firstLaunch: Boolean, onDone: () -> Unit) {
    val context = LocalContext.current
    var picked by remember { mutableStateOf(Prefs.languages) }
    // your languages on top (as they were when the screen opened), then the rest
    var order by remember {
        val mine = Prefs.languages
        mutableStateOf(CaptionLanguage.all.filter { it.code in mine } + CaptionLanguage.all.filter { it.code !in mine })
    }
    var askCellular by remember { mutableStateOf(false) }
    val download = SpeechDownload.state
    val ready = download == SpeechDownload.State.Ready
    LaunchedEffect(Unit) {
        // first time: English + the language of the phone's country
        if (Prefs.picked) return@LaunchedEffect
        val s = CaptionLanguage.suggestedSet(java.util.Locale.getDefault().country)
        picked = s
        order = CaptionLanguage.all.filter { it.code in s } + CaptionLanguage.all.filter { it.code !in s }
    }
    Column(Modifier.fillMaxSize().background(Theme.panel).safeDrawingPadding().padding(22.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc(if (firstLaunch) "Your preferred languages" else "Captions"), color = Color.White, fontSize = 24.sp,
                 fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
            if (!firstLaunch) IconButton(onDone, Modifier.size(36.dp).background(Theme.panel2, CircleShape)) {
                Icon(Icons.Filled.Close, loc("Close"), tint = Color.White)
            }
        }
        Text(loc("Pick the languages you speak in your videos. It's only a preference: they come first when you make captions, and you can still use any of the 25. One speech model covers them all, offline on your phone."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
        LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(order, key = { it.code }) { o ->
                val on = o.code in picked
                val shape = RoundedCornerShape(14.dp)
                Row(
                    Modifier.fillMaxWidth().height(50.dp).background(Theme.panel2, shape)
                        .border(2.dp, if (on) Theme.accent else Color.Transparent, shape)
                        .clickable { picked = if (on) (if (picked.size > 1) picked - o.code else picked) else picked + o.code }
                        .padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(o.flag, fontSize = 20.sp)
                    Text(o.name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp, modifier = Modifier.weight(1f))
                    Icon(if (on) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null,
                         tint = if (on) Theme.accent else Theme.muted)
                }
            }
        }
        ModelCard(download)
        TextButton({
            Prefs.languages = picked
            if (!ready && SpeechDownload.onMobileData(context)) askCellular = true
            else { if (!ready) SpeechDownload.start(); onDone() }
        }, Modifier.fillMaxWidth().heightIn(min = 54.dp).background(Theme.accent, RoundedCornerShape(16.dp))) {
            Text(loc(if (ready) "Done" else "Download now"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp)
        }
        if (!ready) TextButton({ Prefs.languages = picked; onDone() },
                               Modifier.fillMaxWidth().heightIn(min = 50.dp).background(Theme.panel2, RoundedCornerShape(16.dp))) {
            Text(loc("Later"), color = Color.White.copy(alpha = 0.75f), fontWeight = FontWeight.Bold, fontSize = 17.sp)
        }
    }
    if (askCellular) AlertDialog(
        onDismissRequest = { askCellular = false },
        title = { Text(loc("Download on mobile data?")) },
        text = { Text(loc("The speech model is about 650 MB. Wi-Fi is better.")) },
        confirmButton = { TextButton({ askCellular = false; SpeechDownload.start(); onDone() }) { Text(loc("Download anyway")) } },
        dismissButton = { TextButton({ askCellular = false }) { Text(loc("Cancel")) } },
    )
}

/** The speech model: on the phone, downloading, paused, failed or not yet (iOS modelCard). */
@Composable
private fun ModelCard(download: SpeechDownload.State) {
    Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Filled.GraphicEq, null, tint = Theme.accent, modifier = Modifier.size(28.dp))
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(loc("Automatic Captions"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
            Text(when (download) {
                SpeechDownload.State.Ready -> loc("On your phone")
                is SpeechDownload.State.Downloading -> locf("Downloading %lld %%", (download.fraction * 100).toInt())
                is SpeechDownload.State.Paused -> locf("Paused at %lld %%", (download.fraction * 100).toInt())
                is SpeechDownload.State.Failed -> locf("Download failed: %@", download.message)
                SpeechDownload.State.Missing -> locf("%@, downloaded once. Wi-Fi recommended.", loc("about 650 MB"))
            }, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        }
    }
}
