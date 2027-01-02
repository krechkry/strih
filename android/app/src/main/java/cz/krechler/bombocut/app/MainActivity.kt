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
import cz.krechler.bombocut.helper.HelperHost
import cz.krechler.bombocut.helper.HelperPracticeEditor
import cz.krechler.bombocut.helper.HelperTouch
import cz.krechler.bombocut.helper.HelperVoice
import cz.krechler.bombocut.helper.HelperWelcome
import cz.krechler.bombocut.home.HomeView
import cz.krechler.bombocut.home.Paywall
import cz.krechler.bombocut.home.PaywallMode
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.editableCopy
import cz.krechler.bombocut.model.isSealed
import cz.krechler.bombocut.model.ProjectStore

class MainActivity : ComponentActivity() {
    /** The phone runs short of memory (iOS 47c14e78 / aa768940, 4 GB iPhones): the speech model (about 650 MB) and the
     *  cached thumbnails go when they aren't in use; they load again when needed. */
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level == TRIM_MEMORY_RUNNING_LOW || level == TRIM_MEMORY_RUNNING_CRITICAL || level >= TRIM_MEMORY_BACKGROUND) {
            val freed = cz.krechler.bombocut.engine.Transcriber.Engine.unloadIfIdle()
            cz.krechler.bombocut.engine.ThumbnailCache.clear()
            // heavy effects in the preview: the lightest step for a while (iOS HeavyFX)
            cz.krechler.bombocut.engine.HeavyFX.memoryWarning()
            android.util.Log.i("Bombocut", "memory low ($level): speech model freed $freed, thumbnails cleared")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppLanguage.load(this)
        prepareEngines(this)
        HelperVoice.init(this)
        HelperVoice.askMic = { done -> micAnswer = done; micAsk.launch(android.Manifest.permission.RECORD_AUDIO) }
        cz.krechler.bombocut.helper.Helper.advanced = { cz.krechler.bombocut.app.UIMode.isPro }
        val store = ProjectStore()
        val cache = cacheDir
        kotlin.concurrent.thread(priority = Thread.MIN_PRIORITY) { cz.krechler.bombocut.home.StorageReport.tidyTemp(cache); cz.krechler.bombocut.engine.Proxies.tidy() }
        // debug builds (CI's emulator) skip the paywall unless started with --ez paywall true
        val debuggable = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        Purchases.debugUnlocked = debuggable && !intent.getBooleanExtra("paywall", false)
        // a debug build started by a script (adb): Bombo's hello would sit over its screenshots, unless it asks (--ez bombo true)
        HelperWelcome.allowed = !debuggable || intent.hasCategory(android.content.Intent.CATEGORY_LAUNCHER) || intent.getBooleanExtra("bombo", false)
        Purchases.init(this)
        // the first start, or the first one after the update that brought it: Onboarding. A debug build started by a script (adb) goes straight in, unless it asks (--ez onboarding true)
        cz.krechler.bombocut.home.Onboarding.load(!debuggable || intent.hasCategory(android.content.Intent.CATEGORY_LAUNCHER) || intent.getBooleanExtra("onboarding", false),
            newcomer = store.projects.value.isEmpty())
        // .bbc files this start brought along (not again when the system builds the screen anew)
        if (savedInstanceState == null) cz.krechler.bombocut.home.ProjectInbox.receive(intent)
        // the app is always dark: white clock and battery, also on a phone in light mode
        androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT).let { enableEdgeToEdge(it, it) }
        setContent {
            BombocutTheme {
                var open by rememberSaveable { mutableStateOf<String?>(null) }
                var exportOnly by rememberSaveable { mutableStateOf(false) }
                val projects by store.projects.collectAsState()
                val access by Purchases.access.collectAsState()
                val p = open?.let { id -> projects.firstOrNull { it.id.toString() == id } }
                val expired = access == Purchases.Access.Expired
                val onboarding = cz.krechler.bombocut.home.Onboarding.due
                HelperHost {
                when {
                    onboarding -> cz.krechler.bombocut.home.OnboardingView()
                    // first launch: the free week (or buy right away)
                    access == Purchases.Access.New -> Paywall(PaywallMode.start)
                    // made in a newer BOMBOCUT: only to look at, or a copy without the new parts
                    p != null && p.isSealed -> cz.krechler.bombocut.home.NewerProjectView(p, editCopy = if (expired) null else { {
                        p.editableCopy(locf("%@ copy", p.name))?.let { store.save(it); open = it.id.toString() }
                    } }) { open = null; exportOnly = false }
                    // after the week: buy, or open the project only to export it as it is
                    p != null && expired && !exportOnly -> {
                        androidx.activity.compose.BackHandler { open = null }
                        Paywall(PaywallMode.expired, exportOnly = { exportOnly = true })
                    }
                    // a fresh editor per project: panels, selection and the playhead never carry over from the last one
                    p != null -> androidx.compose.runtime.key(p.id) { EditorView(p, store, exportOnly = expired) { open = null; exportOnly = false } }
                    else -> HomeView(store) { open = it.toString() }
                }
                HelperPracticeEditor()
                }
                // .bbc files being packed or added, over whatever shows (not over the first page: they wait)
                if (access != Purchases.Access.New && !onboarding)
                    cz.krechler.bombocut.home.ProjectTransferLayer(store, busy = Exporting.on) { open = it.id.toString() }
            }
        }
    }

    /** A hardware keyboard: the open editor's shortcuts (editor/TimelineKeys.kt) come first. */
    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean =
        cz.krechler.bombocut.editor.EditorKeys.handle(event, this) || super.dispatchKeyEvent(event)

    /** Files opened in BOMBOCUT while it runs. */
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        cz.krechler.bombocut.home.ProjectInbox.receive(intent)
    }

    /** The microphone for a question to Bombo: the answer goes back to who asked. */
    private var micAnswer: ((Boolean) -> Unit)? = null
    private val micAsk = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { ok ->
        micAnswer?.invoke(ok); micAnswer = null
    }

    /** While a guide runs, touches go through Bombo first (HelperTouch). */
    override fun dispatchTouchEvent(e: android.view.MotionEvent): Boolean =
        HelperTouch.dispatch(e, window.decorView) { super.dispatchTouchEvent(it) }

    override fun onStop() {
        super.onStop()
        HelperVoice.quiet()
    }

    override fun onResume() {
        super.onResume()
        // a day may have passed, or a purchase finished elsewhere
        Purchases.recheck()
        Purchases.refresh()
    }
}

/** What the engine reads from the app (folders, fonts, assets, stored settings), before anything is opened or rendered. */
internal fun prepareEngines(context: android.content.Context) {
    Paths.init(context)
    cz.krechler.bombocut.engine.SpeechCleanup.init(context)
    cz.krechler.bombocut.engine.SubjectMasks.init(context)
    cz.krechler.bombocut.engine.TranslationPacks.init(context)
    cz.krechler.bombocut.engine.SpeechDownload.watch(context)
    cz.krechler.bombocut.engine.PowerSaver.init(context)
    cz.krechler.bombocut.engine.Proxies.init(context)
    cz.krechler.bombocut.engine.Fonts.assets = context.assets
    cz.krechler.bombocut.model.LUTLibrary.assets = context.assets
    // your own fonts (iOS FontLibrary), read once at start
    cz.krechler.bombocut.model.FontLibrary.reload()
    cz.krechler.bombocut.engine.BeatCache.folder = java.io.File(context.cacheDir, "beats")
    cz.krechler.bombocut.engine.Waveforms.folder = java.io.File(context.cacheDir, "waveforms")
    Defaults.store = PrefsSettings(context)
    // Bombo stickers: the iPhone's own art from the assets (engine/Stickers.kt)
    cz.krechler.bombocut.engine.Stickers.source = { runCatching { context.assets.open("stickers/MemeArt.swift").bufferedReader().use { it.readText() } }.getOrNull() }
    cz.krechler.bombocut.engine.BomboDance.open = { name -> runCatching { context.assets.open(name).use { it.readBytes() } }.getOrNull() }
    cz.krechler.bombocut.engine.Stickers.cinemaArt = { runCatching { context.assets.open("stickers/sticker-cinema.png").use { android.graphics.BitmapFactory.decodeStream(it) } }.getOrNull() }
    // each effect starts with the settings it was last used with (iOS FXMemory)
    PrefsSettings(context).let { st -> cz.krechler.bombocut.model.FXMemory.read = { st.string(it) }; cz.krechler.bombocut.model.FXMemory.write = { k, v -> st.set(k, v) } }
    // Bombo, the guide: what he knows comes from the iPhone app's own help file
    cz.krechler.bombocut.helper.HelperKnowledge.source = { runCatching { context.assets.open("helper/Knowledge.json").bufferedReader().use { it.readText() } }.getOrNull() }
}
