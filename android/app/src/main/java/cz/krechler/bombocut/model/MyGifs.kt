// Ported from Bombocut/Model/MyGifs.swift (iOS 1.5 26): your own GIFs, the ones you imported (Photos, Files) and the
// ones you made from a video (Create your own, engine/GifMaker.kt). They live outside the projects, in MyGIFs, so they
// are there in every project until you delete them. Each is the animated file itself (GIF, animated PNG or WebP; made
// ones are animated PNG). A GIF put into a project is a copy in the project's media, so deleting it here never breaks
// a project.
package cz.krechler.bombocut.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.File
import java.util.UUID

class MyGifs(val folder: File,
             /** Whether the bytes really are a picture this phone can open (tests have no decoder). */
             private val opens: (ByteArray) -> Boolean = ::decodes) {
    data class Item(val file: File, val added: Long) {
        val id: String get() = file.name
        /** Made in Bombocut (Create your own), not imported. */
        val made: Boolean get() = isMade(id)
    }

    /** Newest first. */
    var items by mutableStateOf<List<Item>>(emptyList())
        private set

    init { reload() }

    fun reload() {
        items = (folder.listFiles() ?: emptyArray()).filter { it.extension.lowercase() in kinds }
            .map { Item(it, it.lastModified()) }.sortedByDescending { it.added }
    }

    /** Keeps `data` (a GIF, PNG, WebP or photo file's bytes). `made`: made in Bombocut. Null when it isn't a picture. */
    @Synchronized
    fun add(data: ByteArray, made: Boolean = false): Item? {
        val ext = kind(data) ?: return null
        if (!opens(data)) return null
        folder.mkdirs()
        val f = File(folder, (if (made) MADE else "gif-") + UUID.randomUUID().toString().uppercase() + "." + ext)
        if (runCatching { f.writeBytes(data) }.isFailure) { f.delete(); return null }
        val item = Item(f, f.lastModified())
        items = listOf(item) + items
        return item
    }

    @Synchronized
    fun delete(item: Item) {
        item.file.delete()
        items = items.filter { it.id != item.id }
    }

    companion object {
        const val MADE = "made-"
        /** What Files offers for Import GIF (animated or still: a still PNG with see-through edges is a fine sticker). */
        val types = arrayOf("image/gif", "image/png", "image/webp", "image/apng")
        /** (a still photo picked from Photos stays in Mine too) */
        private val kinds = setOf("gif", "png", "apng", "webp", "jpg", "heic")

        val shared: MyGifs by lazy { MyGifs(File(Paths.docs, "MyGIFs")) }

        fun isMade(file: String): Boolean = file.startsWith(MADE)

        /** The kind of picture file by its first bytes, as a file ending; null when it is none we know. */
        fun kind(b: ByteArray): String? {
            fun at(i: Int, s: String) = b.size >= i + s.length && s.indices.all { b[i + it] == s[it].code.toByte() }
            return when {
                at(0, "GIF8") -> "gif"
                b.size > 8 && b[0] == 0x89.toByte() && at(1, "PNG") -> "png"
                at(0, "RIFF") && at(8, "WEBP") -> "webp"
                b.size > 3 && b[0] == 0xFF.toByte() && b[1] == 0xD8.toByte() -> "jpg"
                at(4, "ftyp") && listOf("heic", "heix", "mif1", "msf1").any { at(8, it) } -> "heic"
                else -> null
            }
        }

        private fun decodes(b: ByteArray): Boolean {
            val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeByteArray(b, 0, b.size, o)
            if (o.outWidth <= 0 || o.outHeight <= 0) return false
            // really read, small: a broken file can have a fine head
            o.inJustDecodeBounds = false
            while (maxOf(o.outWidth, o.outHeight) / maxOf(1, o.inSampleSize) > 128) o.inSampleSize = maxOf(1, o.inSampleSize) * 2
            return android.graphics.BitmapFactory.decodeByteArray(b, 0, b.size, o)?.also { it.recycle() } != null
        }

        /** A copy in the project media folder (what goes into the project). */
        fun copyToMedia(item: Item): File? {
            Paths.ensure()
            val dest = Paths.mediaFile("mygif-" + UUID.randomUUID().toString().uppercase() + "." + item.file.extension.lowercase())
            return runCatching { item.file.copyTo(dest); dest }.getOrElse { dest.delete(); null }
        }
    }
}
