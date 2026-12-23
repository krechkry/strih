// Port of Bombocut/Import/CameraVideo.swift: what a camera's video track is made of, read from its codec settings, and
// whether this phone can play it at all. Cameras record formats phones don't shoot (Sony's H.264 4:2:2 10-bit, XAVC S),
// and few phones have a decoder for them: such a clip would sit on the timeline black.
package cz.krechler.bombocut.engine

import android.graphics.ImageFormat
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.util.Log
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.app.phoneWords
import java.io.File
import java.nio.ByteBuffer

/** `codec`: "H.264", "HEVC", "ProRes" (null: another one). `chroma`: 1 = 4:2:0 (what phones shoot), 2 = 4:2:2, 3 = 4:4:4. */
data class CameraVideo(val codec: String? = null, val bits: Int = 8, val chroma: Int = 1) {
    /** The kind of video many phones have no decoder for. */
    val unusual: Boolean get() = chroma > 1 || (codec == "H.264" && bits > 8)

    /** "H.264 4:2:2 10-bit" */
    val title: String get() = if (codec == "ProRes") codec
        else listOf(codec ?: "Video", when (chroma) { 3 -> "4:4:4"; 2 -> "4:2:2"; else -> "4:2:0" }, "$bits-bit").joinToString(" ")

    private val mime: String? get() = when (codec) { "H.264" -> MediaFormat.MIMETYPE_VIDEO_AVC; "HEVC" -> MediaFormat.MIMETYPE_VIDEO_HEVC; else -> null }

    /** The profile a decoder says it can do for this kind (null: Android has no name for it, HEVC 4:2:2 for one). */
    val profile: Int? get() = when {
        codec == "H.264" && chroma == 3 -> CodecProfileLevel.AVCProfileHigh444
        codec == "H.264" && chroma == 2 -> CodecProfileLevel.AVCProfileHigh422
        codec == "H.264" && bits > 8 -> CodecProfileLevel.AVCProfileHigh10
        codec == "HEVC" && chroma == 1 && bits == 10 -> CodecProfileLevel.HEVCProfileMain10
        else -> null
    }

    /**
     * Whether a phone with these decoders plays it. What every phone plays is never tried. 10-bit HEVC (4:2:0) needs a
     * decoder that says it does Main 10; the unusual kinds need one too, when Android has a name for them, and then their
     * first picture is really decoded (`first`, null: it couldn't be tried now, the word of the decoder stands).
     */
    fun plays(profiles: Set<Int>, first: () -> Boolean?): Boolean {
        if (codec == "ProRes") return false
        if (codec == null || !unusual && bits <= 8) return true
        val said = profile?.let { it in profiles }
        return when {
            !unusual -> said == true || first() != false
            said == false -> false
            else -> first() != false
        }
    }

    companion object {
        /** The video track's kind, null when the file doesn't say (another container than MP4 / MOV, another codec). */
        fun read(file: File): CameraVideo? = VideoEntry.read(file).firstNotNullOfOrNull { e ->
            e["avcC"]?.let(::avc) ?: e["hvcC"]?.let(::hevc) ?: if (e.codec in proRes) CameraVideo("ProRes") else null
        }

        private val depths = java.util.concurrent.ConcurrentHashMap<String, Boolean>()
        /** More than 8 bits in plain colors (Sony S-Log3), worth working on in half floats (iOS CameraVideo.deep). HDR
         *  footage isn't meant: Media3 reads that in half floats itself. */
        fun deep(file: File): Boolean = depths.getOrPut(file.path) { (read(file)?.bits ?: 8) > 8 && !HdrExport.isHdr(HdrExport.transferOf(file)) }

        private val proRes = setOf("apco", "apcs", "apcn", "apch", "ap4h", "ap4x")

        /** The H.264 settings (avcC): the profile, and for the High ones the chroma and bit depth after the parameter
         *  sets. */
        fun avc(b: ByteArray): CameraVideo {
            fun u(i: Int) = b[i].toInt() and 0xFF
            if (b.size <= 6) return CameraVideo("H.264")
            val p = u(1)
            val byProfile = when (p) {
                110 -> CameraVideo("H.264", 10)
                122 -> CameraVideo("H.264", 10, 2)
                244 -> CameraVideo("H.264", 10, 3)
                else -> CameraVideo("H.264")
            }
            if (p !in setOf(100, 110, 122, 244)) return byProfile
            var at = 5
            for (mask in intArrayOf(0x1F, 0xFF)) {
                if (at >= b.size) return byProfile
                val count = u(at++) and mask
                repeat(count) {
                    if (at + 2 > b.size) return byProfile
                    at += 2 + (u(at) shl 8) + u(at + 1)
                }
            }
            if (at + 1 >= b.size) return byProfile
            return CameraVideo("H.264", (u(at + 1) and 7) + 8, u(at) and 3)
        }

        /** The HEVC settings (hvcC): chroma and bit depth sit at fixed places. */
        fun hevc(b: ByteArray): CameraVideo =
            if (b.size <= 17) CameraVideo("HEVC") else CameraVideo("HEVC", (b[17].toInt() and 7) + 8, b[16].toInt() and 3)

        /** Why this phone can't show the video at all (null: it can). */
        fun problem(file: File): String? {
            val kind = read(file) ?: return null
            val decoders = kind.mime?.let(::decoders) ?: emptyList()
            val ok = kind.plays(decoders.flatMap { it.second }.toSet()) { firstPicture(file, kind, decoders) }
            if (!ok) Log.i("Bombocut", "no decoder for ${kind.title} in ${decoders.map { it.first }}")
            return if (ok) null else kind.reason
        }

        /** The decoders of a kind of video (name, the profiles it can do), the phone's own order. */
        private fun decoders(mime: String): List<Pair<String, List<Int>>> = runCatching {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { c -> !c.isEncoder && !c.isAlias && c.supportedTypes.any { it.equals(mime, true) } }
                .map { c -> c.name to c.getCapabilitiesForType(mime).profileLevels.map { it.profile } }
        }.getOrDefault(emptyList())

        /**
         * Decodes the first picture for real, the way the player gets it (onto a surface). True when one comes out, false
         * when every decoder gives up, null when they are busy with something else.
         */
        private fun firstPicture(file: File, kind: CameraVideo, decoders: List<Pair<String, List<Int>>>): Boolean? {
            var busy = false
            for ((name, profiles) in decoders) {
                if (kind.unusual && kind.profile != null && kind.profile !in profiles) continue
                try { if (firstPicture(file, name)) return true }
                catch (e: MediaCodec.CodecException) {
                    Log.i("Bombocut", "$name can't decode ${kind.title}: ${e.diagnosticInfo}")
                    if (e.isTransient || e.errorCode == MediaCodec.CodecException.ERROR_INSUFFICIENT_RESOURCE || e.errorCode == MediaCodec.CodecException.ERROR_RECLAIMED) busy = true
                } catch (e: Exception) { Log.i("Bombocut", "$name can't decode ${kind.title}: $e") }
            }
            return if (busy) null else false
        }

        private fun firstPicture(file: File, decoder: String): Boolean {
            val ex = MediaExtractor()
            var codec: MediaCodec? = null
            var to: ImageReader? = null
            try {
                ex.setDataSource(file.path)
                val track = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true } ?: return false
                ex.selectTrack(track)
                val f = ex.getTrackFormat(track)
                to = ImageReader.newInstance(f.getInteger(MediaFormat.KEY_WIDTH), f.getInteger(MediaFormat.KEY_HEIGHT), ImageFormat.PRIVATE, 2)
                codec = MediaCodec.createByCodecName(decoder)
                codec.configure(f, to.surface, null, 0)
                codec.start()
                val info = MediaCodec.BufferInfo()
                val until = System.nanoTime() + 5_000_000_000
                // One piece of video at a time, and the next one (also the first, after the settings that go in by
                // themselves) only when nothing came for a while: a decoder that gives up takes the memory of its buffers
                // away at once, and writing into one then would end the whole app.
                var piece = ByteBuffer.allocateDirect(1 shl 20)
                var over = false
                while (System.nanoTime() < until) {
                    var o = codec.dequeueOutputBuffer(info, 100_000)
                    while (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) o = codec.dequeueOutputBuffer(info, 100_000)
                    if (o >= 0) {
                        codec.releaseOutputBuffer(o, false)
                        if (info.size > 0) return true
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return false
                    }
                    if (over) continue
                    val n = ex.sampleSize
                    over = n < 0
                    if (n > piece.capacity()) piece = ByteBuffer.allocateDirect(n.toInt())
                    val size = if (over) 0 else ex.readSampleData(piece.apply { clear() }, 0)
                    val at = ex.sampleTime
                    ex.advance()
                    val i = codec.dequeueInputBuffer(1_000_000)
                    if (i < 0) return false
                    if (!over) codec.getInputBuffer(i)!!.put(piece.apply { limit(size) })
                    codec.queueInputBuffer(i, 0, size, maxOf(at, 0), if (over) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                }
                return false
            } finally {
                runCatching { codec?.stop() }
                codec?.release(); to?.close(); ex.release()
            }
        }
    }

    /** The unusual kinds have a way out in the camera (the iPhone's words); the others need a computer. */
    val reason: String get() = if (unusual) phoneWords(locf("This iPhone can't play %@ video. In the camera choose HEVC 4:2:0 10-bit (XAVC HS on Sony), it records S-Log3 too, or convert the file on a computer.", title))
        else locf("This phone can't play %@ video. Convert the file to H.264 on a computer.", title)
}
