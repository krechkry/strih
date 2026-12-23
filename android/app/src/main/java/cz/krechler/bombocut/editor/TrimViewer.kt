// The trim viewer (iOS TrimTwoUp, SlipTwoUp): while an edge is dragged the preview shows the clip's new first or last
// frame and how much changed; a roll shows both sides of the cut, a slip the new first and last frame. Whoever drags
// feeds `EdgeViewer`; the preview only draws it.
package cz.krechler.bombocut.editor

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.withContext

/** What the viewer shows. `left` is a clip's last frame, `right` a first one (a slip: the new first and last). */
data class TrimEdge(
    val leading: Boolean, val roll: Boolean = false, val slip: Boolean = false,
    val left: Bitmap? = null, val right: Bitmap? = null, val delta: Double = 0.0,
    /** The pencil's hint is of use here (off once the exact length is being typed). */
    val hint: Boolean = false,
)

/** Which frames: a media file and its time for each side. */
data class TrimFrames(val left: Pair<String, Double>? = null, val right: Pair<String, Double>? = null)

/** Fed by whoever drags an edge: `begin`, `show` on every move, `end`. The viewer reads the frames itself. */
object EdgeViewer {
    var now by mutableStateOf<TrimEdge?>(null)
        private set
    internal var frames by mutableStateOf(TrimFrames())
        private set

    fun begin(leading: Boolean, roll: Boolean = false, slip: Boolean = false, hint: Boolean = false) {
        frames = TrimFrames()
        now = TrimEdge(leading, roll, slip, hint = hint)
    }

    /** How much changed (seconds) and the frames to show. */
    fun show(delta: Double, left: Pair<String, Double>? = null, right: Pair<String, Double>? = null) {
        now = now?.copy(delta = delta) ?: return
        frames = TrimFrames(left, right)
    }

    /** A video layer's edge under the finger: its own frame there (iOS laneTrimBegan, showLayerEdge). */
    fun layer(o: Overlay, was: Overlay, leading: Boolean) {
        val v = o.kind as? OverlayKind.Video ?: return
        if (now?.leading != leading) begin(leading)
        val at = v.file to o.sourceTime(if (leading) o.start else maxOf(o.start, o.end - 1.0 / 30))
        show(o.duration - was.duration, left = at.takeIf { !leading }, right = at.takeIf { leading })
    }

    /** The footage slid inside a clip or a video layer: `file` plays from `from` to `to` now (iOS slipView). */
    fun slip(file: String, from: Double, to: Double, delta: Double) {
        if (now?.slip != true) begin(leading = false, slip = true)
        show(delta, left = file to from, right = file to maxOf(from, to - 0.04))
    }

    /** All of it at once, for a state that holds what is at the edge (null frames: that side has none). */
    fun feed(leading: Boolean, roll: Boolean, slip: Boolean, delta: Double, left: Pair<String, Double>?, right: Pair<String, Double>?, hint: Boolean = false) {
        val n = now
        if (n == null || n.leading != leading || n.roll != roll || n.slip != slip) begin(leading, roll, slip, hint)
        show(delta, left, right)
    }

    internal fun got(side: Boolean, b: Bitmap) { now = now?.let { if (side) it.copy(right = b) else it.copy(left = b) } }

    fun end() { now = null }
}

/** The timeline's thumbnail at once, then the frame itself; a finger faster than the decoder skips frames. */
private suspend fun load(file: String, t: Double, first: Boolean, set: (Bitmap) -> Unit) {
    if (first) ThumbnailCache.image(file, t)?.let(set)
    withContext(Dispatchers.IO) {
        runCatching {
            val r = MediaMetadataRetriever()
            try {
                r.setDataSource(Paths.mediaFile(file).path)
                r.getScaledFrameAtTime((maxOf(0.0, t) * 1_000_000).toLong(), MediaMetadataRetriever.OPTION_CLOSEST, 960, 960)
            } finally { r.release() }
        }.getOrNull()
    }?.let(set)
}

@Composable
fun TrimViewer(tall: Boolean) {
    val v = EdgeViewer.now ?: return
    LaunchedEffect(Unit) {
        snapshotFlow { EdgeViewer.frames }.conflate().collect { w ->
            w.left?.let { (f, t) -> load(f, t, EdgeViewer.now?.left == null) { EdgeViewer.got(false, it) } }
            w.right?.let { (f, t) -> load(f, t, EdgeViewer.now?.right == null) { EdgeViewer.got(true, it) } }
        }
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        when {
            v.slip && tall -> Column(Modifier.fillMaxSize().padding(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Side(v.left, "Start", Modifier.weight(1f).fillMaxWidth()); Side(v.right, "End", Modifier.weight(1f).fillMaxWidth())
            }
            v.slip -> Row(Modifier.fillMaxSize().padding(6.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Side(v.left, "Start", Modifier.weight(1f).fillMaxHeight()); Side(v.right, "End", Modifier.weight(1f).fillMaxHeight())
            }
            // a roll: the left clip's last frame and the right clip's first, side by side
            v.roll -> Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                Side(v.left, null, Modifier.weight(1f).fillMaxHeight()); Side(v.right, null, Modifier.weight(1f).fillMaxHeight())
            }
            else -> Side(if (v.leading) v.right else v.left, null, Modifier.fillMaxSize())
        }
        Column(Modifier.align(Alignment.TopCenter).padding(top = 10.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(Fmt.delta(v.delta), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 15.sp,
                 modifier = Modifier.background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 12.dp, vertical = 5.dp))
            if (v.hint && !v.roll && !v.slip) Row(Modifier.background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(50)).padding(horizontal = 10.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(Icons.Filled.Edit, null, tint = Color.White, modifier = Modifier.size(12.dp))
                Text(loc("Tap anywhere while holding for precise trim"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp)
            }
        }
    }
}

@Composable
private fun Side(b: Bitmap?, label: String?, m: Modifier) {
    Box(m.clip(RoundedCornerShape(if (label == null) 0.dp else 6.dp)).background(if (label == null) Color.Black else Color(0xFF141414))) {
        if (b != null) Image(b.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
        if (label != null) Text(loc(label).uppercase(), color = Color.Black, fontWeight = FontWeight.Black, fontSize = 11.sp,
            modifier = Modifier.align(Alignment.BottomStart).padding(8.dp).background(Color.White, RoundedCornerShape(50)).padding(horizontal = 8.dp, vertical = 3.dp))
    }
}
