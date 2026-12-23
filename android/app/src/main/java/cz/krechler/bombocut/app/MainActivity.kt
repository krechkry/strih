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
        val store = ProjectStore()
        // debug builds (CI's emulator) skip the paywall unless started with --ez paywall true
        val debuggable = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        Purchases.debugUnlocked = debuggable && !intent.getBooleanExtra("paywall", false)
        Purchases.init(this)
        enableEdgeToEdge()
        setContent {
            BombocutTheme {
                var open by rememberSaveable { mutableStateOf<String?>(null) }
                var exportOnly by rememberSaveable { mutableStateOf(false) }
                val projects by store.projects.collectAsState()
                val access by Purchases.access.collectAsState()
                val p = open?.let { id -> projects.firstOrNull { it.id.toString() == id } }
                val expired = access == Purchases.Access.Expired
                when {
                    // first launch: the free week (or buy right away)
                    access == Purchases.Access.New -> Paywall(PaywallMode.start)
                    // after the week: buy, or open the project only to export it as it is
                    p != null && expired && !exportOnly -> {
                        androidx.activity.compose.BackHandler { open = null }
                        Paywall(PaywallMode.expired, exportOnly = { exportOnly = true })
                    }
                    // a fresh editor per project: panels, selection and the playhead never carry over from the last one
                    p != null -> androidx.compose.runtime.key(p.id) { EditorView(p, store, exportOnly = expired) { open = null; exportOnly = false } }
                    else -> HomeView(store) { open = it.toString() }
                }
            }
        }
    }

    /** A hardware keyboard: the open editor's shortcuts (editor/TimelineKeys.kt) come first. */
    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean =
        cz.krechler.bombocut.editor.EditorKeys.handle(event, this) || super.dispatchKeyEvent(event)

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
}
