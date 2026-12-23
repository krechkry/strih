// Port of Bombocut/App/WorkSteps.swift: what a longer job is doing right now, as a checklist. One row per step (or per
// clip), each waiting, working (with its progress when known), done or failed, with a short line saying what happens.
package cz.krechler.bombocut.app

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CompletableDeferred

/** Told from any thread. */
class WorkSteps(val title: String, names: List<String>) {
    sealed class State {
        data object Waiting : State()
        data class Working(val progress: Double?) : State()
        data object Done : State()
        data object Failed : State()
    }

    data class Step(val title: String, val detail: String? = null, val state: State = State.Waiting)

    val steps = mutableStateListOf<Step>().apply { addAll(names.map { Step(it) }) }

    /** Step `i` is being worked on: what exactly (null: as before), and how far (null: not known). */
    fun working(i: Int, detail: String? = null, progress: Double? = null) = set(i) { it.copy(detail = detail ?: it.detail, state = State.Working(progress?.coerceIn(0.0, 1.0))) }
    fun done(i: Int, detail: String? = null) = set(i) { it.copy(detail = detail, state = State.Done) }
    fun failed(i: Int, detail: String? = null) = set(i) { it.copy(detail = detail, state = State.Failed) }

    /** Longer reasons why a file was left out, for the message after the job (the card is gone by then). */
    var problems = emptyList<String>()
        private set

    /** Step `i` failed for a reason the user can do something about. */
    fun failed(i: Int, detail: String?, why: String) {
        failed(i, detail)
        problems = problems + ((steps.getOrNull(i)?.let { it.title + ": " } ?: "") + why)
    }

    private fun set(i: Int, f: (Step) -> Step) { if (i in steps.indices) steps[i] = f(steps[i]) }

    val finished: Int get() = steps.count { it.state == State.Done || it.state == State.Failed }

    /** The row in the middle: the one being worked on, else the next waiting one, else the last. */
    val focus: Int get() {
        val c = steps.indexOfFirst { it.state is State.Working }
        if (c >= 0) return c
        val w = steps.indexOfFirst { it.state == State.Waiting }
        return if (w >= 0) w else maxOf(steps.size - 1, 0)
    }

    /** Cancel was tapped: the job stops before its next step (what was already copied is removed). */
    var cancelled by mutableStateOf(false)
        private set

    // The waiting game (importing a new project, ImportWait.kt)

    /** The ball game is on. */
    var playing by mutableStateOf(false)
    /** The ball went into the card ("the island"). */
    var landed by mutableStateOf(false)
        private set
    private val landing = CompletableDeferred<Unit>()

    /** Nothing waits any more and at most one step is still working: the card lights up for the last shot. */
    val nearEnd: Boolean get() = steps.none { it.state == State.Waiting } && steps.count { it.state is State.Working } <= 1

    fun cancel() { cancelled = true; landing.complete(Unit) }
    fun land() { landed = true; landing.complete(Unit) }

    /** The job is done: with the game on, waits until the ball goes into the card (or the card is tapped). */
    suspend fun waitForLanding() { if (playing && !landed) landing.await() }

    companion object {
        /** "3840 × 2160", for a finished clip row. */
        fun clipInfo(w: Int, h: Int): String? = if (w > 0 && h > 0) "$w × $h" else null
    }
}

private val rowHeight = 46.dp

/** The checklist card: a title with "2 of 5", then at most 3 rows, the one being worked on in the middle. `note` goes
 *  under the rows, `lit`: the ball can go in (the waiting game), `tip`: a smaller hint at the bottom. */
@Composable
fun WorkStepsCard(work: WorkSteps, modifier: Modifier = Modifier, note: String? = null, lit: Boolean = false, tip: String? = null, cancel: (() -> Unit)? = null) {
    val shape = RoundedCornerShape(18.dp)
    val glow by animateFloatAsState(if (work.landed) 0.35f else 0f, label = "glow")
    Column(
        modifier.widthIn(max = 340.dp).fillMaxWidth().background(Theme.panel, shape).background(Theme.accent.copy(alpha = glow), shape)
            .border(if (lit) 2.dp else 1.dp, if (lit) Theme.accent else Theme.line, shape).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(loc(work.title), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (work.steps.size > 1) Text(locf("%lld of %lld", work.finished, work.steps.size), color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            // stop: a small red cross in the corner
            if (cancel != null) Box(Modifier.size(28.dp).clip(CircleShape).background(Color(0xFFFF453A)).clickable(onClick = cancel), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, loc("Cancel"), Modifier.size(16.dp), tint = Color.White)
            }
        }
        val n = work.steps.size
        Box(Modifier.height(rowHeight * minOf(3, maxOf(n, 1))).clipToBounds()) {
            if (n <= 3) Column { for (k in 0 until n) StepRow(work.steps[k]) }
            // the rows slide up as the job moves on
            else AnimatedContent(work.focus, label = "steps", transitionSpec = { (slideInVertically { it / 3 } + fadeIn()) togetherWith (slideOutVertically { -it / 3 } + fadeOut()) }) { f ->
                Column { for (k in f - 1..f + 1) if (k in 0 until n) StepRow(work.steps[k]) else Box(Modifier.height(rowHeight)) }
            }
        }
        if (note != null) Text(note, color = if (lit) Theme.accent else Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        if (tip != null) TipBox(tip)
    }
}

/** A tip in its own box, with a light bulb. */
@Composable
fun TipBox(text: String, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp)).padding(10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.Lightbulb, null, Modifier.size(16.dp), tint = Theme.muted)
        Text(text, color = Theme.muted, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
fun StepRow(s: WorkSteps.Step) {
    Row(Modifier.height(rowHeight).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(22.dp), contentAlignment = Alignment.Center) { StepMark(s.state) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(loc(s.title), color = if (s.state == WorkSteps.State.Waiting) Theme.muted else Color.White, fontSize = 15.sp, lineHeight = 20.sp,
                 fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            s.detail?.let {
                Text(it, color = if (s.state == WorkSteps.State.Failed) Color(0xFFFF453A) else Theme.muted, fontSize = 12.sp, lineHeight = 16.sp,
                     fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun StepMark(state: WorkSteps.State) {
    when (state) {
        WorkSteps.State.Waiting -> Box(Modifier.size(20.dp).border(2.dp, Theme.muted.copy(alpha = 0.25f), CircleShape))
        is WorkSteps.State.Working -> {
            val p = state.progress
            if (p == null) CircularProgressIndicator(Modifier.size(18.dp), color = Theme.accent, strokeWidth = 2.5.dp)
            else CircularProgressIndicator({ maxOf(p, 0.03).toFloat() }, Modifier.size(19.dp), color = Theme.accent, strokeWidth = 3.dp,
                                           trackColor = Theme.panel2, strokeCap = StrokeCap.Round, gapSize = 0.dp)
        }
        WorkSteps.State.Done -> Icon(Icons.Filled.CheckCircle, null, Modifier.size(22.dp), tint = Theme.accent)
        WorkSteps.State.Failed -> Icon(Icons.Filled.Cancel, null, Modifier.size(22.dp), tint = Color(0xFFFF453A))
    }
}
