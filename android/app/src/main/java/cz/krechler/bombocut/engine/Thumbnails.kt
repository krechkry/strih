// Stand-in for Bombocut/Engine/Thumbnails.swift: frames of a clip for Home and (later) the filmstrip.
// Media3's FrameExtractor will replace MediaMetadataRetriever once the editor's filmstrip needs speed.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.util.LruCache
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

object ThumbnailCache {
    private val cache = LruCache<String, Bitmap>(120)

    /** Low memory: the pictures go, they are read again when shown. */
    fun clear() = cache.evictAll()
    /** Frames that could not be read: when to try again and how often it was tried (iOS 1.4.1: a failed read was repeated
     *  on every redraw). 5, 10, 15 s, after four tries it stays empty. */
    private val misses = java.util.concurrent.ConcurrentHashMap<String, Pair<Int, Long>>()
    fun mayTry(key: String, now: Long): Boolean = misses[key]?.let { (n, at) -> n < 4 && now >= at } ?: true
    fun missed(key: String, now: Long) { val n = (misses[key]?.first ?: 0) + 1; misses[key] = n to now + n * 5_000L }

    /** A small frame of `file` at `seconds` (cached), null when it can't be read. */
    suspend fun image(file: String, seconds: Double, maxSide: Int = 240): Bitmap? {
        val key = "$file@${(seconds * 10).toInt()}@$maxSide"
        cache.get(key)?.let { return it }
        if (!mayTry(key, System.currentTimeMillis())) return null
        return withContext(Dispatchers.IO) {
            val got = runCatching {
                val r = MediaMetadataRetriever()
                try {
                    r.setDataSource(Paths.mediaFile(file).path)
                    val us = (seconds * 1_000_000).toLong()
                    val bmp = r.getScaledFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, maxSide, maxSide)
                    bmp?.also { cache.put(key, it) }
                } finally { r.release() }
            }.getOrNull()
            if (got == null) missed(key, System.currentTimeMillis()) else misses.remove(key)
            got
        }
    }
}
