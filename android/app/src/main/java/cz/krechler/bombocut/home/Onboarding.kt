// Ported from OnboardingView in Bombocut/Home/Onboarding.swift: welcome and the app's language, Basic or Advanced, the
// caption languages; then the free week (Paywall). No iCloud page (iPhone only).
package cz.krechler.bombocut.home

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.UIMode
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locPhone
import cz.krechler.bombocut.editor.MemeView
import cz.krechler.bombocut.model.Defaults

object Onboarding {
    const val key = "onboarded"
    /** Still to be shown: once to everybody, on the first start or, to those who had the app before these pages came, after
     *  the update (Krystof, 2026-12-23). A debug build started by a script skips it (MainActivity). */
    var due by mutableStateOf(false)
        private set
    /** Nobody with projects yet: only such a start may begin from Basic. */
    private var newcomer = true

    fun load(allowed: Boolean, newcomer: Boolean) { this.newcomer = newcomer; due = allowed && Defaults.store.bool(key) != true }
    /** What the Basic / Advanced page starts from: Basic, but who has projects had the whole editor and keeps it. */
    fun startMode() { if (UIMode.unset) UIMode.current = if (newcomer) UIMode.basic else UIMode.pro }
    fun finish() { Defaults.store.set(key, true); due = false }
}

@Composable
fun OnboardingView() {
    var step by rememberSaveable { mutableIntStateOf(0) }
    BackHandler(step > 0) { step-- }
    Box(Modifier.fillMaxSize().background(Theme.bg)) {
        AnimatedContent(step, transitionSpec = {
            val ahead = targetState > initialState
            (slideInHorizontally { if (ahead) it else -it } + fadeIn()) togetherWith (slideOutHorizontally { if (ahead) -it else it } + fadeOut())
        }, label = "step") { s ->
            when (s) {
                0 -> Welcome { step = 1 }
                1 -> ModePicker { step = 2 }
                else -> LanguageSetupView(firstLaunch = true) { Onboarding.finish() }
            }
        }
    }
}

@Composable
private fun Welcome(next: () -> Unit) {
    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(22.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(22.dp, Alignment.CenterVertically)) {
            MemeView("cameraGrin", 84.dp)
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text("BOMBOCUT", color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black, maxLines = 1)
                for (t in listOf(loc("Automatic subtitles in 25 languages. And all the other features you would expect."),
                                 locPhone("Everything runs offline, on your iPhone. No cloud, no account, no data collection.")))
                    Text(t, color = Color.White.copy(alpha = 0.8f), fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold)
                Text(loc("Made by a filmmaker in Czechia."), color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        PageGroup("App language") { AppLanguagePicker(height = 52) }
        WideButton("Continue", action = next)
    }
}

/** Basic or Advanced, while a small editor above shows what you get (iOS ModePickerView). */
@Composable
private fun ModePicker(done: () -> Unit) {
    // a first choice is made here
    LaunchedEffect(Unit) { Onboarding.startMode() }
    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 22.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(loc("How much do you want to see?"), color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Black)
            Text(loc("You can switch any time in Settings."), color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        }
        Box(Modifier.weight(1f).align(Alignment.CenterHorizontally).widthIn(max = 420.dp).padding(horizontal = 18.dp)) { EditorMock(UIMode.isPro) }
        UIModeSwitch()
        Text(loc(UIMode.current.summary), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.heightIn(min = 62.dp))
        WideButton("Continue", action = done)
        Spacer(Modifier)
    }
}
