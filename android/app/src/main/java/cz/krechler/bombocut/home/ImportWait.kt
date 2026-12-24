// Port of Bombocut/Home/ImportWait.swift. Importing a new project: the checklist card, with a line saying to keep
// BOMBOCUT open, and after 5 s a tip under it (a new one every 8 s). Only after 20 s the card moves to the top ("the
// island") and a little ball game starts below it. Once the import is nearly done the card lights up lime, the next hit
// shoots the ball into it; then the project gets its name (WorkSteps.waitForLanding). A tap on the lit card does the same.
package cz.krechler.bombocut.home

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.TipBox
import cz.krechler.bombocut.app.WorkSteps
import cz.krechler.bombocut.app.WorkStepsCard
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.Defaults
import kotlinx.coroutines.delay
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** When the import's extras come up (seconds): tips from 5 s in (export shows them right away), the game only from 20 s. */
object WaitTiming {
    const val tipsAfter = 5.0
    const val gameAfter = 20.0
    const val tipEvery = 8.0
}

/** The card's line: a note, or a tip in its own box. */
private data class CardText(val note: String? = null, val tip: String? = null)

@Composable
fun ImportWaitView(work: WorkSteps, cancel: () -> Unit) {
    val density = LocalDensity.current.density
    val haptic = LocalHapticFeedback.current
    val game = remember(work) { BallGame() }
    val tips = remember(work) { ImportTips.all.shuffled() }
    var island by remember(work) { mutableStateOf(Rect.Zero) }
    // where the game's canvas sits (the card is measured in the same space, then moved into the canvas's own)
    var field by remember(work) { mutableStateOf(Rect.Zero) }
    // what the card says now: changed only while the ball is well away from the card, so it never grows into the ball
    var shown by remember(work) { mutableStateOf(CardText(note = loc("Keep BOMBOCUT open until it's done"))) }
    val lit = work.playing && work.nearEnd && !work.landed

    LaunchedEffect(work) {
        game.onLand = { work.land() }
        game.onHit = { haptic.performHapticFeedback(HapticFeedbackType.LongPress) }
        val opened = System.nanoTime()
        var playingFrom = 0.0
        while (true) {
            delay(250)
            val t = (System.nanoTime() - opened) / 1e9
            if (!work.playing && t >= WaitTiming.gameAfter) { work.playing = true; playingFrom = t }
            val tip = if (t >= WaitTiming.tipsAfter) tips[((t - WaitTiming.tipsAfter) / WaitTiming.tipEvery).toInt() % tips.size] else null
            val next = when {
                work.landed -> CardText(note = loc("Nice one!"))
                work.playing && work.nearEnd -> CardText(note = loc("Almost done! Shoot the ball in here"))
                // the game just came up: say so for a few seconds, then only the tips
                work.playing && (t - playingFrom < 6 || tip == null) -> CardText(note = loc("This is taking pretty long, let's play a game"))
                work.playing -> CardText(tip = tip)
                else -> CardText(note = loc("Keep BOMBOCUT open until it's done"), tip = tip)
            }
            if (next != shown && (!work.playing || game.clear((island.bottom - field.top) / density, 170f))) shown = next
        }
    }

    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = if (work.playing) 0.85f else 0.45f)).clickable(interactionSource = null, indication = null) {}) {
        if (work.playing) GameField(game, { island.translate(-field.left, -field.top) }, lit) { field = it }
        WorkStepsCard(
            work,
            Modifier.align(if (work.playing) Alignment.TopCenter else Alignment.Center).safeDrawingPadding().padding(if (work.playing) 8.dp else 24.dp)
                .onGloballyPositioned { island = it.boundsInRoot() }
                .clickable(interactionSource = null, indication = null) { if (lit) work.land() }.animateContentSize(),
            note = shown.note, lit = lit, tip = shown.tip?.let { loc(it) }, cancel = if (work.landed) null else cancel,
        )
    }
}

@Composable
private fun GameField(game: BallGame, island: () -> Rect, lit: Boolean, placed: (Rect) -> Unit) {
    val density = LocalDensity.current.density
    var frame by remember { mutableLongStateOf(0L) }
    val litNow by androidx.compose.runtime.rememberUpdatedState(lit)
    val measure = rememberTextMeasurer()
    LaunchedEffect(game) { while (true) withFrameNanos { frame = it } }
    Canvas(Modifier.fillMaxSize().onGloballyPositioned { placed(it.boundsInRoot()) }.pointerInput(game) {
        awaitEachGesture {
            game.aim(awaitFirstDown().position.x / density)
            do { val e = awaitPointerEvent(); e.changes.firstOrNull { it.pressed }?.let { game.aim(it.position.x / density); it.consume() } } while (e.changes.any { it.pressed })
        }
    }) {
        val r = island()
        val s = Size(size.width / density, size.height / density)
        game.step(frame / 1e9, s, Rect(r.left / density, r.top / density, r.right / density, r.bottom / density), litNow)
        draw(game, s, measure)
    }
}

private fun DrawScope.draw(g: BallGame, s: Size, measure: androidx.compose.ui.text.TextMeasurer) {
    val d = density
    fun text(t: String, sp: Int, w: FontWeight, alpha: Float, x: Float, y: Float) {
        val m = measure.measure(t, TextStyle(color = Color.White.copy(alpha = alpha), fontSize = sp.sp, fontWeight = w))
        drawText(m, topLeft = Offset(x * d - m.size.width / 2f, y * d - m.size.height / 2f))
    }
    // the count, big and faint in the middle, the best one under it
    text("${g.score}", 120, FontWeight.Bold, 0.12f, s.width / 2, s.height * 0.55f)
    if (g.best > 0) text(locf("Best %lld", g.best), 15, FontWeight.Bold, 0.3f, s.width / 2, s.height * 0.55f + 80)
    drawRoundRect(Theme.accent, Offset((g.paddleX - BallGame.paddleW / 2) * d, (g.paddleY - BallGame.paddleH / 2) * d),
                  Size(BallGame.paddleW * d, BallGame.paddleH * d), CornerRadius(BallGame.paddleH / 2 * d))
    if (!g.touched) text(loc("Drag to move"), 13, FontWeight.SemiBold, 0.45f, s.width / 2, g.paddleY + 30)
    val (p, r) = g.ball ?: return
    drawCircle(Color.White, r * d, Offset(p.x * d, p.y * d))
}

/** A tip under the export progress: right away, then a new one every 8 s, in a random order. */
@Composable
fun RotatingTip(modifier: Modifier = Modifier) {
    val tips = remember { ImportTips.all.shuffled() }
    var i by remember { mutableStateOf(0) }
    LaunchedEffect(Unit) { while (true) { delay((WaitTiming.tipEvery * 1000).toLong()); i++ } }
    androidx.compose.animation.Crossfade(i, modifier.widthIn(max = 340.dp), label = "tip") { TipBox(loc(tips[it % tips.size])) }
}

/** Tips about BOMBOCUT shown while importing and exporting (English keys, translated when shown). The ones about iCloud,
 *  the iPad's keyboard and converting old camera files are only on iOS. */
object ImportTips {
    val all = listOf(
        "Tip: tap a clip to select it, then hold it to move it somewhere else on the timeline.",
        "Tip: a caption line too long? Split cuts it in two, Merge joins it with the line before or after.",
        "Tip: Captions > Translate works offline. Download a language once and translate as often as you like.",
        "Tip: one caption style for most clips and another for a few? Give those clips their own caption track.",
        "Tip: Natural line breaks (Captions > Layout) end caption lines where sentences end.",
        "Tip: shot on a green screen? Chroma Key in the tools takes the background out.",
        "Tip: Track has two trackers: Fast for people and things that turn, Precise for flat, textured things like signs and screens.",
        "Tip: when tracking loses the subject it stops there. Select it again, frame by frame if needed, and Continue.",
        "Tip: bring your own look: import a .cube LUT in Filters.",
        "Tip: turn on HDR Export on the export page for 10-bit HDR video.",
        "Tip: Speech > Enhance voice cleans up noisy talking.",
        "Tip: double-tap a slider to set it back to its default.",
        "Tip: Socials overlay shows where TikTok and Instagram buttons will cover your video.",
        "Tip: share a whole project as a .bbc file and open it in BOMBOCUT on another device.",
        "Tip: select a song and tap Beats. Clip edges, texts and captions snap to its beats.",
        "Tip: Remove silence cuts the pauses out of talking clips in one step. Red shows what goes before you tap.",
        "Tip: holding a trim handle? Tap anywhere with another finger and type the clip's exact length.",
        "Tip: in Speed, tap the new length and type it. The speed works itself out.",
        "Tip: hold a clip's edge handle still for a moment, then drag: the cut between two clips slides and the video keeps its length.",
        "Tip: Speed > Curve lets you draw your own speed ramp. Tap the line to add a point.",
        "Tip: Smooth slow motion in Speed invents the in-between frames, so slowed clips don't stutter.",
        "Tip: Keep pitch in Speed stops sped-up voices from sounding like chipmunks.",
        "Tip: an Adjustment layer changes the look of everything under it on the timeline, and it can fade in and out.",
        "Tip: like a look you made in Adjust? Save it as your own filter and find it in the Mine tab.",
        "Tip: drag a text or GIF in front of your first clip or past the last one, and the video starts or ends with it.",
        "Tip: select a few clips and Stack them. Speed, Mask, Track and keyframes then work on all of them at once.",
        "Tip: flip a clip left to right or upside down with Mirror, at the top of the Crop panel.",
        "Tip: Guides next to Socials overlay show thirds, the center, the golden ratio and frames for other shapes.",
        "Tip: set up your Quick menu by holding and dragging the tools you use most.",
        "Tip: swipe a selected clip up to copy it as an overlay, picture in picture. The clip itself stays where it is.",
        "Tip: copied a picture, a video or some text? The Paste button drops it straight into your project.",
        "Tip: the diamond button adds a keyframe at the playhead. Change a value somewhere else and it moves between the two.",
        "Tip: Retain size in Track keeps a tracked subject the same size, even when it walks toward the camera.",
        "Tip: shaky footage? Stabilize smooths it right on your phone.",
        "Tip: Motion blur makes fast moves and speed ramps look like they were filmed that way.",
        "Tip: wind or traffic behind your voice? Speech > Remove noise takes it out.",
        "Tip: sounds fade in and out, and you can split, speed up or reverse them just like clips.",
        "Tip: made a text look you like? Save it as a preset and give it to any other text in one tap.",
        "Tip: add your own fonts, any weight or italic, and use them in every text and in captions.",
        "Tip: the eyedropper in the color menu picks any color straight from your video.",
        "Tip: Crop isn't just a rectangle. Try Ellipse or draw your own Curve, with a soft edge.",
        "Tip: one caption line came out wrong? Generate just that line again, the rest stays as it is.",
        "Tip: filmed in ProRes Log on an iPhone or in S-Log3 on a Sony? The LOG tab in Filters turns it into a finished look.",
        "Tip: pinch the preview with nothing selected to look closer at the details.",
        "Tip: the export presets are made for Instagram and YouTube, so there are no settings to figure out.",
        "Tip: the BOMBOCUT end card can be switched off on the export page.",
        "Tip: everything can be undone, so go ahead and try things out.",
        "Tip: hold Reset in Adjust to set every slider back at once.",
        "Tip: Freeze holds a frame as a still picture, great for a dramatic pause.",
        "Tip: clips and texts can get an In and an Out animation in Animation.",
    )
}

/**
 * The ball game (dp of the view it runs in). No gravity: the ball flies straight and bounces off the sides, the top and
 * the card; the lime paddle at the bottom follows the finger and sends it back up (where it hits the paddle and how fast
 * the paddle moves set the angle). Every paddle bounce makes it faster. It falls through the bottom: the count starts
 * again (the best count is remembered).
 */
class BallGame(private val random: kotlin.random.Random = kotlin.random.Random.Default) {
    var onLand: (() -> Unit)? = null
    /** A paddle hit, a lost ball or the last shot: the phone taps back. */
    var onHit: (() -> Unit)? = null
    var best = (Defaults.store.double(bestKey) ?: 0.0).toInt()
        private set
    var score = 0
        private set
    var touched = false
        private set
    var paddleX = 0f
        private set
    val paddleY: Float get() = size.height - 90
    /** Where the ball is and how big (shrinking into the card when it went in); null while there is none. */
    val ball: Pair<Offset, Float>? get() {
        if (gone || respawnAt != null) return null
        val a = absorbed ?: return pos to radius
        val k = ((last ?: 0.0) - a.second).div(0.45).coerceIn(0.0, 1.0).toFloat()
        return (Offset(a.first.x, a.first.y - 30 * k) to radius * (1 - k)).takeIf { it.second > 0.3f }
    }

    private var size = Size.Zero
    private var pos = Offset.Zero
    private var dir = Offset(0f, -1f)   // unit
    private var speed = startSpeed
    private var target: Float? = null
    private var paddleVel = 0f
    private var last: Double? = null
    private var respawnAt: Double? = null
    private var absorbed: Pair<Offset, Double>? = null
    private var gone = false

    fun aim(x: Float) { target = x; touched = true }

    /** The ball is far enough below `y` (more so the faster it goes) for the card to change size safely. */
    fun clear(below: Float, margin: Float): Boolean {
        if (size == Size.Zero || gone || absorbed != null || respawnAt != null) return true
        return pos.y - radius > below + margin + speed * 0.35f
    }

    fun step(now: Double, size: Size, island: Rect, lit: Boolean) {
        val new = this.size == Size.Zero
        this.size = size
        if (new) { paddleX = size.width / 2; spawn() }
        val l = last
        last = now
        if (l == null) return
        val dt = (now - l).coerceIn(0.0, 1.0 / 30).toFloat()

        // the paddle glides to the finger
        val nx = (paddleX + ((target ?: paddleX) - paddleX) * minOf(1f, dt * 22)).coerceIn(paddleW / 2 + 8, maxOf(paddleW / 2 + 8, size.width - paddleW / 2 - 8))
        paddleVel = (nx - paddleX) / maxOf(dt, 0.001f)
        paddleX = nx

        if (gone) return
        absorbed?.let { a ->
            if (now - a.second > 0.45) { gone = true; onLand?.invoke() }
            return
        }
        respawnAt?.let { if (now < it) return; respawnAt = null; spawn() }

        // small steps, so a fast ball can't jump through the paddle or the card
        val travel = speed * dt
        val parts = maxOf(1, ceil(travel / (radius * 0.5f)).toInt())
        val h = travel / parts
        repeat(parts) {
            val before = pos
            pos += dir * h
            // sides and top
            if (pos.x < radius) { pos = pos.copy(x = radius); dir = dir.copy(x = abs(dir.x)) }
            if (pos.x > size.width - radius) { pos = pos.copy(x = size.width - radius); dir = dir.copy(x = -abs(dir.x)) }
            if (pos.y < radius) { pos = pos.copy(y = radius); dir = dir.copy(y = abs(dir.y)) }
            // the card ("the island"): a wall on every side, or (lit) the ball goes in
            if (island != Rect.Zero && island.inflate(radius).contains(pos)) {
                if (lit) { absorbed = pos to now; onHit?.invoke(); return }
                bounce(island.inflate(radius), before)
            }
            // the paddle
            val top = paddleY - paddleH / 2
            if (dir.y > 0 && pos.y + radius >= top && pos.y + radius <= top + paddleH + h && abs(pos.x - paddleX) <= paddleW / 2 + radius * 0.6f) hit(island, lit)
            // through the bottom: the count starts again, a new ball comes
            if (pos.y - radius > size.height) {
                score = 0; speed = startSpeed; respawnAt = now + 0.8; onHit?.invoke()
                return
            }
        }
    }

    /** Back out of the card through the edge it came in by, that direction flipped (already inside: out through the bottom). */
    private fun bounce(e: Rect, before: Offset) {
        when {
            before.y >= e.bottom -> { pos = pos.copy(y = e.bottom); dir = dir.copy(y = abs(dir.y)) }
            before.y <= e.top -> { pos = pos.copy(y = e.top); dir = dir.copy(y = -abs(dir.y)) }
            before.x <= e.left -> { pos = pos.copy(x = e.left); dir = dir.copy(x = -abs(dir.x)) }
            before.x >= e.right -> { pos = pos.copy(x = e.right); dir = dir.copy(x = abs(dir.x)) }
            else -> { pos = pos.copy(y = e.bottom); dir = dir.copy(y = abs(dir.y)) }
        }
    }

    /** A new ball just above the paddle, going up at a slant. */
    private fun spawn() {
        pos = Offset(paddleX, paddleY - 60)
        val a = (0.35f + random.nextFloat() * 0.25f) * (if (random.nextBoolean()) 1 else -1)
        dir = Offset(sin(a), -cos(a))
    }

    private fun hit(island: Rect, lit: Boolean) {
        pos = pos.copy(y = paddleY - paddleH / 2 - radius)
        score += 1
        if (score > best) { best = score; Defaults.store.set(bestKey, best.toDouble()) }
        speed = minOf(speed * 1.07f, 1500f)
        onHit?.invoke()
        if (lit && island != Rect.Zero) {
            // the last shot goes straight into the card
            val v = island.center - pos
            dir = v / maxOf(sqrt(v.x * v.x + v.y * v.y), 1f)
            return
        }
        // where it hit (and the paddle's swing) sets the angle: the middle sends it straight up, the ends up to 65 degrees
        val a = ((pos.x - paddleX) / (paddleW / 2) + paddleVel / 2500).coerceIn(-1f, 1f) * 1.13f
        dir = Offset(sin(a), -cos(a))
    }

    companion object {
        const val bestKey = "ballGameBest"
        const val startSpeed = 340f
        const val radius = 11f
        const val paddleW = 96f
        const val paddleH = 14f
    }
}
