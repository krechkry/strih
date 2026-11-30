package cz.krechler.bombocut.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.editor.EditorView
import cz.krechler.bombocut.home.HomeView
import cz.krechler.bombocut.home.Paywall
import cz.krechler.bombocut.home.PaywallMode
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.ProjectStore

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppLanguage.load(this)
        Paths.init(this)
        cz.krechler.bombocut.engine.BeatCache.folder = java.io.File(cacheDir, "beats")
        cz.krechler.bombocut.engine.WaveformCache.folder = java.io.File(cacheDir, "Waveforms")
        cz.krechler.bombocut.engine.SpeechCleanup.init(this)
        Defaults.store = PrefsSettings(this)
        cz.krechler.bombocut.engine.PowerSaver.init(this)
        cz.krechler.bombocut.engine.Fonts.attach(this)
        val store = ProjectStore()
        // debug builds (CI's emulator) skip the paywall unless started with --ez paywall true; --ez trial true shows
        // the free week (Home's trial pill); --ez onboarding true the first start pages
        val debuggable = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val trial = debuggable && intent.getBooleanExtra("trial", false)
        Purchases.debugUnlocked = debuggable && !intent.getBooleanExtra("paywall", false) && !trial
        Purchases.debugTrialDays = if (trial) 5 else null
        Purchases.init(this)
        val skipOnboarding = debuggable && !intent.getBooleanExtra("onboarding", false)
        enableEdgeToEdge()
        setContent {
            BombocutTheme {
                var open by rememberSaveable { mutableStateOf<String?>(null) }
                var exportOnly by rememberSaveable { mutableStateOf(false) }
                // iOS @AppStorage("onboarded"): the first start pages once
                var onboarded by rememberSaveable { mutableStateOf(skipOnboarding || Defaults.store.bool("onboarded") == true) }
                val projects by store.projects.collectAsState()
                val access by Purchases.access.collectAsState()
                val p = open?.let { id -> projects.firstOrNull { it.id.toString() == id } }
                val expired = access == Purchases.Access.Expired
                when {
                    // first start: welcome and app language, the caption languages (home/Onboarding.kt)
                    !onboarded -> cz.krechler.bombocut.home.Onboarding { Defaults.store.set("onboarded", true); onboarded = true }
                    // first launch: the free week (or buy right away)
                    access == Purchases.Access.New -> Paywall(PaywallMode.start)
                    // after the week: buy, or open the project only to export it as it is
                    p != null && expired && !exportOnly -> {
                        androidx.activity.compose.BackHandler { open = null }
                        Paywall(PaywallMode.expired, exportOnly = { exportOnly = true })
                    }
                    p != null -> EditorView(p, store, exportOnly = expired) { open = null; exportOnly = false }
                    else -> HomeView(store) { open = it.toString() }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        // a day may have passed, or a purchase finished elsewhere
        Purchases.recheck()
        Purchases.refresh()
    }
}
