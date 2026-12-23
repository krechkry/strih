// Port of Bombocut/Engine/PowerSaver.swift: Battery saver (Settings > Playback, on by itself on phones with less than
// 6.5 GB of memory), a hot phone or the system's battery saver: the preview leaves out smooth slow motion and motion blur
// and draws Lens Blur and Helios lighter. The picture is 720p on Android either way. Exports are never affected.
package cz.krechler.bombocut.engine

import android.app.ActivityManager
import android.content.Context
import android.os.PowerManager
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Project

object PowerSaver {
    const val settingKey = "batterySaver"
    /** Phones with less memory than this start with it on (iOS). */
    const val smallMemory = 6_979_321_856L

    /** The phone's memory, and whether it is hot or saving battery now (set at start). */
    var memory: Long = Long.MAX_VALUE
    var strained: () -> Boolean = { false }

    fun init(context: Context) {
        val app = context.applicationContext
        app.getSystemService(ActivityManager::class.java)?.let { am -> memory = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }.totalMem }
        val power = app.getSystemService(PowerManager::class.java)
        strained = { power != null && (power.isPowerSaveMode || power.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE) }
    }

    var setting: Boolean
        get() = Defaults.store.bool(settingKey) ?: (memory < smallMemory)
        set(v) = Defaults.store.set(settingKey, v)
    val on: Boolean get() = setting || strained()

    /** What the preview plays while saving. */
    fun light(p: Project): Project = if (!on || p.clips.none { it.smoothSlowMo || it.blurAmount > 0.001 }) p else
        p.copy(clips = p.clips.map { it.copy(smoothSlowMo = false, motionBlurOn = false, stackBlur = 0.0) })
}
