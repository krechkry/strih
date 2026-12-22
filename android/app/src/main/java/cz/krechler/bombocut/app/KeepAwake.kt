// The screen stays on while something long runs (iOS isIdleTimerDisabled: export, captions, tracking, playback).
package cz.krechler.bombocut.app

import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect

/** How many places want the screen on right now: it may go dark again only after the last one is done. */
object KeepAwake {
    private var holders = 0
    val on: Boolean get() = holders > 0
    /** True when this changed whether the screen has to stay on. */
    fun hold(): Boolean = ++holders == 1
    fun release(): Boolean { if (holders == 0) return false; return --holders == 0 }
}

@Composable
fun KeepScreenOn(on: Boolean) {
    val window = LocalActivity.current?.window
    DisposableEffect(on, window) {
        if (on && KeepAwake.hold()) window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { if (on && KeepAwake.release()) window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }
}
