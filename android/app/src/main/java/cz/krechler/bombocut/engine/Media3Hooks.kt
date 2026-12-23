// Four spots of Media3 1.11.1 that stand in the way of the iPhone's export, changed while the app is built (Media3Patch in
// app/build.gradle.kts puts these calls into the library). They do nothing unless one of the two switches below is on, so
// every other video goes through the library as it is. After an update of Media3 the build says when a spot isn't there.
//  - an HDR export with several rows (transitions, video layers): "HDR input is not supported"
//  - standard footage in an HDR export: refused
//  - the export's colors go by the first clip, here they are always HLG, like on iOS
//  - footage with more than 8 bits that isn't HDR (Sony S-Log3) came in through an 8-bit picture
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format

object Media3Hooks {
    /** An HDR export is being written. */
    @Volatile var hdr = false
    /** Footage with more than 8 bits plays: the first pictures keep them. */
    @Volatile var deep = false

    val HLG: ColorInfo = ColorInfo.Builder().setColorSpace(C.COLOR_SPACE_BT2020).setColorRange(C.COLOR_RANGE_LIMITED).setColorTransfer(C.COLOR_TRANSFER_HLG).build()

    /** The first clip's format, by which the exporter picks the encoder and the colors. */
    @JvmStatic fun output(f: Format): Format = if (hdr) f.buildUpon().setColorInfo(HLG).build() else f
    /** May these colors go in where those come out? */
    @JvmStatic fun allowed(ok: Boolean): Boolean = ok || hdr
    /** Is it HDR, which several rows can't have? */
    @JvmStatic fun refused(isHdr: Boolean): Boolean = isHdr && !hdr
    /** Half floats for a video's first picture. */
    @JvmStatic fun half(wanted: Boolean): Boolean = wanted || deep
}
