// Ported from Bombocut/Engine/PowerSaver.swift (iOS 1.3.2). Battery saver (Settings > Playback, on by itself for
// phones with less than 6.5 GB of memory), a hot phone or Battery Saver mode: the editor's preview does less work
// (720p picture), so phones heat up less and the battery lasts. Exports are never affected.
package cz.krechler.bombocut.engine

import android.app.ActivityManager
import android.content.Context
import android.os.PowerManager
import cz.krechler.bombocut.model.Defaults

object PowerSaver {
    const val settingKey = "batterySaver"
    /** iOS: 6_979_321_856 bytes (6.5 GB). */
    const val bigPhoneBytes = 6_979_321_856L

    private var app: Context? = null

    fun init(context: Context) { app = context.applicationContext }

    /** 4 to 6 GB phones start with it on. */
    fun defaultOn(totalMemory: Long): Boolean = totalMemory in 1 until bigPhoneBytes

    private val totalMemory: Long get() = runCatching {
        val am = app?.getSystemService(ActivityManager::class.java) ?: return@runCatching 0L
        ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }.totalMem
    }.getOrDefault(0L)

    var setting: Boolean
        get() = Defaults.store.bool(settingKey) ?: defaultOn(totalMemory)
        set(v) = Defaults.store.set(settingKey, v)

    /** The setting, Battery Saver mode or a hot phone. */
    val on: Boolean get() {
        val pm = app?.getSystemService(PowerManager::class.java)
        val lowPower = pm?.isPowerSaveMode == true
        val hot = pm != null && pm.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE
        return setting || lowPower || hot
    }

    /** The preview picture's short side. */
    fun previewShortSide(on: Boolean = this.on): Int = if (on) 720 else 1080
}
