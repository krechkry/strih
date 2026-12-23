// Port of UIMode in Bombocut/Home/UIMode.swift: how much of the editor shows. Basic: the few things most people do (cut,
// text, music, subtitles, speed, export). Advanced: everything.
package cz.krechler.bombocut.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.Defaults

/** "Advanced", not "Pro": nothing here is a paid tier, it's only how much of the editor shows (saved as iOS saves it). */
enum class UIMode(val title: String, val summary: String) {
    basic("Basic", "Cut and arrange clips, add text and music, automatic subtitles, speed, volume and the video shape. Nothing else in the way."),
    pro("Advanced", "Everything: keyframes, transitions, overlays and blend modes, masks, tracking, stabilization, motion blur, speed curves, animations and social layouts.");

    companion object {
        const val key = "uiMode"
        // picked while the app runs; what shows it is drawn again
        private var picked by mutableStateOf<UIMode?>(null)

        /** Existing users had everything, so Advanced is the default until someone picks. */
        var current: UIMode
            get() = picked ?: entries.firstOrNull { it.name == Defaults.store.string(key) } ?: pro
            set(v) { picked = v; Defaults.store.set(key, v.name) }
        val isPro: Boolean get() = current == pro
        /** Nobody has picked yet (Onboarding starts a newcomer from Basic). */
        val unset: Boolean get() = picked == null && Defaults.store.string(key) == null

        /** Reads the setting again (tests swap the store). */
        internal fun forget() { picked = null }
    }
}
