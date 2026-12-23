// In Media3's package because taking a row's items out and putting others in isn't public.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package androidx.media3.transformer

import androidx.media3.common.C

/**
 * A row of the preview whose cuts are on whole milliseconds. Until its files are open the player (1.11.1) counts a row's
 * items in whole milliseconds and only then in microseconds: a start in the fraction before a cut, which is where the
 * playhead is after every Split, fell into the next item and as far into it as the start was from the beginning (the
 * picture jumped seconds ahead). Rounded down, the footage's frame exactly at a cut also can't slip in at the end of the
 * clip before it any more. An item that comes that fraction early starts as much earlier in its footage, so every
 * picture and sound keeps its time. `filler`: footage that may as well play longer.
 */
fun EditedMediaItemSequence.onWholeMs(filler: (androidx.media3.common.MediaItem) -> Boolean = { false }): EditedMediaItemSequence {
    var real = 0L; var got = 0L
    return copyWithEditedMediaItems(editedMediaItems.map { i ->
        val early = real - got
        real += i.presentationDurationUs
        val want = real / 1000 * 1000 - got
        (if (want <= 0) i else if (i.isGap) i.buildUpon().setDurationUs(want).build() else i.lasting(want, early, filler(i.mediaItem))).also { got += it.presentationDurationUs }
    })
}

/** The same item playing for `want` microseconds from `early` before its start, never past its end (then it is shorter:
 *  footage used from its first frame to its last has nothing to add). Very slow footage may end just under `want`. */
private fun EditedMediaItem.lasting(want: Long, early: Long, filler: Boolean): EditedMediaItem {
    val clip = mediaItem.clippingConfiguration
    if (clip.endPositionUs == C.TIME_END_OF_SOURCE) return this
    val start = maxOf(0, clip.startPositionUs - Math.round(early * speedParameters.speedProvider.getSpeed(0).toDouble()))
    val end = if (filler) minOf(durationUs, clip.endPositionUs + 1000) else clip.endPositionUs
    val length = { e: Long -> clipped(start, e).presentationDurationUs }
    val whole = length(end)
    val at = if (whole == want) end else shortened(end, whole, if (whole > want) want else maxOf(1, whole - SHY), length)
    return if (at == clip.endPositionUs && start == clip.startPositionUs) this else clipped(start, at)
}

/** Less than the whole footage by this much (microseconds): its times are rounded, a frame right at the end stays out. */
private const val SHY = 3L

private fun EditedMediaItem.clipped(start: Long, end: Long): EditedMediaItem =
    buildUpon().setMediaItem(mediaItem.buildUpon().setClippingConfiguration(
        mediaItem.clippingConfiguration.buildUpon().setStartPositionUs(start).setEndPositionUs(end).build()).build()).build()

/** The end that makes an item of `whole` (with the end `end`) last `want`, no more than that, by asking for the length of
 *  a few; never past `end`. */
internal fun shortened(end: Long, whole: Long, want: Long, length: (Long) -> Long): Long {
    var best = end; var most = Long.MIN_VALUE
    var e = end - (whole - want)
    repeat(12) {
        val d = length(e)
        if (d in (most + 1)..want) { most = d; best = e }
        if (d == want) return e
        val perUs = if (d != whole && e != end) (end - e).toDouble() / (whole - d) else 1.0
        val step = Math.round((d - want) * perUs)
        e = minOf(end, e - if (step != 0L) step else if (d > want) 1 else -1)
    }
    return best
}
