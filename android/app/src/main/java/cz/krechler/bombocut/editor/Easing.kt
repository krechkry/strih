// The keyframe diamond next to Play and the Easing panel (iOS EasingSheet, EditorModel easeKeyIndex / setEasing /
// stepKeyframe) for a picked clip: how the change runs from the keyframe at (or before) the playhead to the next one.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.model.Ease
import cz.krechler.bombocut.model.EaseDir
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc

/** The keyframe whose easing the panel edits: the one under the playhead, or the one the playhead moves away from. */
val EditorModel.easeKeyIndex: Int?
    get() {
        val i = selectedIndex ?: return null
        val c = project.clips[i]
        if (c.keyframes.size < 2) return null
        val last = c.keyframes.size - 2
        keyframeHere?.let { h -> return minOf(c.keyframes.indexOfFirst { it.id == h.id }, last) }
        val s = selectedSource ?: return null
        return (c.keyframes.indexOfLast { it.t <= s }).coerceIn(0, last)
    }

val EditorModel.canEase: Boolean get() = easeKeyIndex != null

val EditorModel.currentEase: Pair<Ease, EaseDir>?
    get() {
        val k = easeKeyIndex ?: return null
        val key = project.clips[selectedIndex!!].keyframes[k]
        return key.ease to (key.easeDir ?: EaseDir.both)
    }

/** The easing from the current keyframe to the next (or between all of the clip's keyframes), one undo step. */
fun EditorModel.setEasing(e: Ease, dir: EaseDir, all: Boolean = false) {
    val k = easeKeyIndex ?: return
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val keys = c.keyframes.mapIndexed { j, key -> if (all || j == k) key.copy(ease = e, easeDir = if (dir == EaseDir.both) null else dir) else key }
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(keyframes = keys) }) }
}

/** The picked clip's keyframes on the timeline (seconds). */
val EditorModel.selectedKeyframeTimes: List<Double>
    get() {
        val i = selectedIndex ?: return emptyList()
        val c = project.clips[i]
        val start = project.clipStarts[i]
        return c.keyframes.map { start + c.retime.local(it.t) }.sorted()
    }

/** The previous / next keyframe's time (iOS stepKeyframe), null when there is none that way. */
fun EditorModel.keyframeStep(dir: Int): Double? {
    val times = selectedKeyframeTimes
    return if (dir > 0) times.firstOrNull { it > currentTime + 0.03 } else times.lastOrNull { it < currentTime - 0.03 }
}

/** A little graph of an easing curve (time across, change up). */
@Composable
private fun EaseGraph(e: Ease, dir: EaseDir, color: Color) {
    Canvas(Modifier.size(40.dp, 34.dp)) {
        val p = Path()
        for (n in 0..32) {
            val x = n / 32.0
            val y = e.apply(x, dir)
            val px = (size.width * x).toFloat(); val py = (size.height * (1 - y)).toFloat()
            if (n == 0) p.moveTo(px, py) else p.lineTo(px, py)
        }
        drawPath(p, color, style = Stroke(width = 2.5.dp.toPx(), cap = StrokeCap.Round))
    }
}

/** The curve tiles (Linear, Ease, Quad, Bezier) and In / Out / Both. */
@Composable
fun EaseGrid(ease: Ease, dir: EaseDir, set: (Ease, EaseDir) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (e in Ease.entries) {
                val on = ease == e
                Column(Modifier.weight(1f).height(78.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
                    .clickable { set(e, dir) }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    EaseGraph(e, dir, if (on) Color.Black else Color.White)
                    Text(loc(e.title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 1)
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (d in listOf(EaseDir.`in`, EaseDir.out, EaseDir.both)) {
                val lin = ease == Ease.linear
                val on = dir == d && !lin
                Text(loc(d.title), color = if (on) Color.Black else Color.White.copy(alpha = if (lin) 0.4f else 1f), fontWeight = FontWeight.Bold,
                     textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                     modifier = Modifier.weight(1f).background(if (on) Color.White else Theme.panel2, RoundedCornerShape(50))
                         .clickable(enabled = !lin) { set(ease, d) }.padding(vertical = 9.dp))
            }
        }
    }
}

@Composable
fun EasingSheet(model: EditorModel, seek: (Double) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Easing"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        for ((icon, d) in listOf("‹" to -1, "›" to 1)) {
            Text(icon, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 22.sp,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.padding(start = 6.dp).size(38.dp).background(Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.keyframeStep(d)?.let(seek) })
        }
    }
    val cur = model.currentEase
    if (cur != null) {
        EaseGrid(cur.first, cur.second) { e, d -> model.setEasing(e, d) }
        Text(loc("From this keyframe to the next one."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        Text(loc("Use for all keyframes"), color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50))
                 .clickable { model.setEasing(cur.first, cur.second, all = true) }.padding(vertical = 10.dp))
    } else {
        Text(loc("Easing works between two keyframes. Add at least two with the diamond."), color = Theme.muted, fontWeight = FontWeight.SemiBold)
    }
}
