// How much room there is, and whether an error means the disk is full (iOS freeSpace, ProjectFile.Failure.noSpace).
package cz.krechler.bombocut.model

import java.io.File
import java.io.InputStream
import java.io.OutputStream

object DiskSpace {
    /** Kept free on top of what a project file needs (iOS). */
    const val margin = 50_000_000L

    /** Free bytes where `folder` lives; null when the phone doesn't say. */
    fun free(folder: File): Long? {
        var f: File? = folder
        while (f != null && !f.exists()) f = f.parentFile
        return f?.usableSpace?.takeIf { it > 0 }
    }

    /** What is missing to fit `need` bytes, null when it fits. */
    fun short(need: Long, free: Long?): Long? = if (free != null && free < need) need - free else null

    /** A write that failed because nothing fits any more (ENOSPC, or a quota: EDQUOT). */
    fun isFull(e: Throwable?): Boolean {
        var x = e
        var n = 0
        while (x != null && n++ < 8) {
            val m = x.message ?: ""
            if ("ENOSPC" in m || "EDQUOT" in m || "No space left" in m) return true
            x = x.cause
        }
        return false
    }
}

/** How far a file job is and whether it was cancelled (iOS Progress); the job asks between pieces. */
class FileProgress(private val report: (Double) -> Unit = {}) {
    class Cancelled : Exception("cancelled")

    @Volatile var cancelled = false
        private set
    /** Bytes in all, set once they are known. */
    @Volatile var total = 0L
    @Volatile var done = 0L
        private set

    fun cancel() { cancelled = true }
    fun check() { if (cancelled) throw Cancelled() }
    fun add(n: Long) { done += n; if (total > 0) report((done.toDouble() / total).coerceIn(0.0, 1.0)) }
    fun set(f: Double) = report(f.coerceIn(0.0, 1.0))

    /** Copies everything, counting it, in pieces small enough for Cancel to be quick. */
    fun copy(from: InputStream, to: OutputStream) {
        val b = ByteArray(1 shl 18)
        while (true) {
            check()
            val n = from.read(b)
            if (n < 0) return
            to.write(b, 0, n)
            add(n.toLong())
        }
    }
}
