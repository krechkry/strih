// Ported from Bombocut/Helper/HelperOverlay.swift (the ball, the step's bubble). On iOS the Helper has a window of its
// own over the app, here it is drawn on top of the app's content in the same window (HelperHost).
package cz.krechler.bombocut.helper

import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateOffsetAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SubdirectoryArrowRight
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogWindowProvider
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** The help button's look: a magnifying glass, on the home screen a plain icon, in the editor a small capsule. */
@Composable
fun HelperButton(anchor: String, modifier: Modifier = Modifier, small: Boolean = false, before: () -> Unit = {}) {
    Box(modifier.helperAnchor(anchor)
            .then(if (small) Modifier.size(width = 34.dp, height = 28.dp).background(Theme.panel2, CircleShape) else Modifier.size(40.dp))
            .clickable(onClickLabel = null) { before(); Helper.open(anchor) }
            .semantics { contentDescription = loc("Bombo") },
        contentAlignment = Alignment.Center) {
        Icon(Icons.Filled.Search, null, Modifier.size(if (small) 18.dp else 24.dp), tint = Color.White)
    }
}

/** Wraps everything a window of the app shows, so the Helper can draw over it: the main window, or a full-screen dialog
 *  (`dialog`, with `close` doing what its Done does). The one on top draws. */
@Composable
fun HelperHost(dialog: Boolean = false, close: (() -> Unit)? = null, content: @Composable () -> Unit) {
    val view = LocalView.current
    val done by rememberUpdatedState(close)
    val window = remember(view) { HelperWindow(view, dialog, if (close != null) ({ done?.invoke() }) else null) }
    DisposableEffect(window) {
        Helper.attach(window)
        // a dialog's touches never go through the activity
        val unwatch = (view.parent as? DialogWindowProvider)?.window?.let(HelperTouch::watch)
        onDispose { unwatch?.invoke(); Helper.detach(window) }
    }
    Box(Modifier.fillMaxSize()) {
        content()
        if (Helper.top === window && (Helper.shown || HelperSandbox.active)) HelperOverlay()
    }
}

/** What the overlay moves every frame, outside the composition: Bombo, the dimmed screen, where the bubble goes. */
@Stable
private class HelperStage {
    val ball = HelperBall()
    private val dimmer = HelperDimmer()
    /** The time of this frame: everything drawn reads it. */
    var tick by mutableDoubleStateOf(Helper.now()); private set
    var dim = 0f; private set
    /** Where the bubble goes; null when none shows. */
    var lay by mutableStateOf<HelperBubbleLayout?>(null); private set
    /** Where Bombo floats while he's aside. */
    var spot by mutableStateOf(HPoint(0f, 0f)); private set
    var murmur by mutableStateOf(0f); private set
    var acting: Triple<HRect, HelperGesture, HelperMimePose>? = null; private set
    var still: Pair<HRect, HelperGesture>? = null; private set

    /** Set by the overlay: the screen, its bars, the bubble's measured height (it depends on the text). */
    var safeTop = 0f
    var safeBottom = 0f
    var cardH = 150f
    var calm = false
    var mirrored = false; private set
    /** Where the ball last rested by its bubble (it waits there while a step changes the screen). */
    private var rest: HPoint? = null

    fun frame() {
        val now = Helper.now()
        val screen = Helper.screen
        if (ball.appearance != Helper.appearance) {
            // it always comes out of the help button that was tapped
            ball.appearance = Helper.appearance
            ball.appear(Helper.home ?: HPoint(screen.w - 40, 80f))
        }
        if (ball.cheered != Helper.cheerStart && Helper.cheering) { ball.cheered = Helper.cheerStart; ball.hop() }
        if (ball.nudged != Helper.nudgedAt) { ball.nudged = Helper.nudgedAt; ball.shake() }
        val lit = lit(screen)
        val l = layout(screen, lit)
        if (l != lay) lay = l
        // Bombo stays by his bubble; fingertips act the swipe or pinch out on the control (the ball flying onto it
        // and splitting in two read as a broken ball, Krystof 2026-12-16)
        ball.step(now, goal(screen, l))
        ball.happy = Helper.cheering || now - Helper.cheerStart < HelperFlow.happyFor || (Helper.tucked && Helper.played)
        val s = still()
        still = s
        val since = now - Helper.stepStart
        acting = if (calm || s == null || (s.second != HelperGesture.SWIPE && s.second != HelperGesture.PINCH)) null
                 else HelperMime.round(s.second, since)?.let { Triple(s.first, s.second, it) }
        // a tap or hold: the outline presses in, the way a finger would
        val press = if (calm || s == null || (s.second != HelperGesture.TAP && s.second != HelperGesture.HOLD)) 0f
                    else HelperMime.pose(s.second, since - HelperMime.lead).press
        ball.light(now, lit, press)
        dim = dimmer.step(now, if (dims(lit)) 1f else 0f)
        murmur = if (Helper.tucked && Helper.played) murmur(now - Helper.tuckedAt) else 0f
        tick = now
    }

    /** The control the step shows, outlined (nothing while paused or between screens). */
    private fun lit(screen: HRect): HRect? {
        if (Helper.guide == null || Helper.panelOpen || Helper.systemUp || Helper.offScreen || Helper.tucked) return null
        return when (val t = Helper.target) {
            is HelperTarget.Rect -> headOf(t.r, screen.h)
            is HelperTarget.Covered -> headOf(t.r, screen.h)
            else -> null
        }
    }

    /** Where the bubble and the ball go now; null when no bubble shows (another screen, a system screen). */
    private fun layout(screen: HRect, lit: HRect?): HelperBubbleLayout? {
        val s = Helper.step ?: return null
        if (Helper.systemUp || Helper.panelOpen || Helper.tucked || Helper.passing || (Helper.offScreen && Helper.cheering)) return null
        return HelperBubbleLayout.make(screen.w, screen.h, safeTop, safeBottom, min(340f, screen.w - 32), max(60f, cardH),
            target = lit ?: avoid(s), keyboardTop = Helper.keyboardTop,
            alsoClear = if (s.anchor?.startsWith("tool.") == true) Helper.visibleRect(HelperAnchor.editorClips) else null)
    }

    /** Nothing outlined, but the user works on this: the bubble stays off it too (the timeline to swipe to a
     *  clip's edge, the tools the ball swipes along). */
    private fun avoid(s: HelperStep): HRect? = when {
        Helper.offScreen -> null
        Helper.target == HelperTarget.Offscreen -> Helper.visibleRect(HelperAnchor.editorTools)
        else -> s.seek?.let(Helper::visibleRect)
    }

    /** The screen dims around what the ball shows (and behind the list, and while a step waits for Next). */
    private fun dims(lit: HRect?): Boolean {
        if (Helper.panelOpen) return true
        if (Helper.guide == null || Helper.systemUp || Helper.tucked) return false
        return Helper.paused || lit != null || Helper.step?.waits == false
    }

    /** The gesture the step wants and the control it's on, without the timing. */
    private fun still(): Pair<HRect, HelperGesture>? {
        val s = Helper.step ?: return null
        if (Helper.panelOpen || Helper.cheering || Helper.systemUp || Helper.offScreen || Helper.tucked || Helper.keyboardTop != null) return null
        val t = Helper.target
        val along = Helper.further(s)
        mirrored = along != null && s.anchor?.let(HelperAnchors::rect)?.let { it.midX < along.midX } == true
        val off = t == HelperTarget.Offscreen || along != null
        val rect = (t as? HelperTarget.Rect)?.r ?: along ?: (if (off) Helper.visibleRect(HelperAnchor.editorTools) else null) ?: return null
        return HelperMime.gesture(s, offscreen = off, done = Helper.gestured)?.let { rect to it }
    }

    /** Where the ball goes this frame: on the list, or resting by its bubble. */
    private fun goal(screen: HRect, l: HelperBubbleLayout?): BallGoal {
        // Bombo sits in the list's header, in front of his name
        if (Helper.panelOpen) return BallGoal.Ball(Helper.panelSeat ?: Helper.home ?: HPoint(screen.w - 40, 80f))
        // the big Bombo on the curtain takes over
        if (HelperSandbox.phase == HelperSandbox.Phase.ENTERING) return BallGoal.Gone(HelperSandbox.origin)
        if (HelperSandbox.phase == HelperSandbox.Phase.LEAVING) return BallGoal.Gone(HPoint(ball.x, ball.y))
        // a system screen is on top: the ball waits small at the side, out of the way
        if (Helper.systemUp && Helper.guide != null) return BallGoal.Gone(HPoint(screen.w - 24, screen.h * 0.5f))
        if (Helper.step != null) {
            if (Helper.tucked) { spot = tuckSpot(screen); return BallGoal.Ball(spot) }
            if (l != null) rest = l.ball
            return BallGoal.Ball(l?.ball ?: rest ?: HPoint(screen.w / 2, screen.h * 0.45f))
        }
        return BallGoal.Gone(Helper.home ?: HPoint(ball.x, ball.y))
    }

    /** Where Bombo floats while he's aside, never over the video: on an open panel's top edge, between its
     *  grabber and its check, or else over the timeline's right end (not needed while watching). */
    private fun tuckSpot(screen: HRect): HPoint {
        val r = HelperBubbleLayout.radius
        Helper.visibleRect(HelperAnchor.editorPanel)?.let { return HPoint(it.maxX - 90, it.minY + 20) }
        Helper.visibleRect(HelperAnchor.editorTimeline)?.let { return HPoint(it.maxX - HelperBubbleLayout.margin - r, it.minY + r + 6) }
        return HPoint(screen.w - HelperBubbleLayout.margin - r, screen.h - safeBottom - 60)
    }
}

/** A section taller than most of the screen (a long list in Settings on a small phone): Bombo shows its top, where
 *  its title is, so the bubble has room below it without covering what he talks about. */
internal fun headOf(r: HRect, screenH: Float): HRect =
    if (r.h <= screenH * 0.6f) r else r.copy(h = min(r.h, max(150f, screenH * 0.22f)))

/** The line after Play: first after a few seconds, then now and then, fading in and out (0...1). */
internal fun murmur(t: Double): Float {
    if (t <= 4) return 0f
    val k = (t - 4) % 18
    val show = 5.0; val fade = 0.4
    return if (k >= show) 0f else min(1.0, min(k / fade, (show - k) / fade)).toFloat()
}

/** Everything the Helper draws over the app: the dimmed screen with the ball, the list of guides (with search) and
 *  the speech bubble for each step, always coming out of the ball. */
@Composable
private fun HelperOverlay() {
    val stage = remember { HelperStage() }
    val view = LocalView.current
    val density = LocalDensity.current
    val d = density.density
    val bars = WindowInsets.systemBars.union(WindowInsets.displayCutout)
    val ime = WindowInsets.ime.getBottom(density)
    // this window's own place on the screen (everything here is in screen dp)
    val at = remember { IntArray(2) }
    view.getLocationOnScreen(at)
    val left = at[0] / d; val top = at[1] / d
    stage.safeTop = max(24f, bars.getTop(density) / d)
    stage.safeBottom = bars.getBottom(density) / d
    stage.calm = remember { Settings.Global.getFloat(view.context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    LaunchedEffect(ime) { Helper.keyboardTop = if (ime / d > 100) Helper.screen.h - ime / d else null }
    LaunchedEffect(Unit) { while (true) withFrameNanos { stage.frame() } }

    fun DrawScope.onScreen(block: DrawScope.() -> Unit) =
        scale(d, d, Offset.Zero) { translate(-left, -top) { block() } }

    Box(Modifier.fillMaxSize()) {
        // in a layer of its own: the outlined control and the ball are holes in the dimmed screen
        Canvas(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }) {
            stage.tick
            onScreen { stage.ball.drawScreen(this, stage.dim, holeForBall = !Helper.panelOpen) }
        }
        val badge = if (stage.calm) stage.still else null
        Canvas(Modifier.fillMaxSize()) {
            val now = stage.tick
            onScreen {
                stage.acting?.let { (r, g, p) ->
                    // to something further left the finger slides the other way
                    scale(if (stage.mirrored) -1f else 1f, 1f, Offset(r.midX, r.midY)) { fingers(r, g, p) }
                }
                if (!Helper.panelOpen) stage.ball.drawBall(this, now)
            }
        }
        if (badge != null) Badge(badge.second, badge.first, left, top)
        if (HelperSandbox.phase == HelperSandbox.Phase.ON && Helper.shown) PracticeFrame()
        if (Helper.tucked && Helper.guide != null && !Helper.systemUp && !Helper.panelOpen) Tucked(stage, left, top)

        val g = Helper.guide; val s = Helper.step; val lay = stage.lay
        if (g != null && s != null && !Helper.systemUp && lay != null) {
            // back ends the guide, but a step that wants something closed lets it do its usual thing
            if (s.untilGone == null) key(Helper.stepIndex, Helper.place, HelperSandbox.phase) { BackHandler { Helper.close() } }
            Bubble(stage, g, s, lay, left, top)
        }
        AnimatedVisibility(Helper.panelOpen, enter = fadeIn() + scaleIn(initialScale = 0.9f, transformOrigin = TransformOrigin(1f, 0f)),
                           exit = fadeOut() + scaleOut(targetScale = 0.9f, transformOrigin = TransformOrigin(1f, 0f))) {
            Box(Modifier.fillMaxSize()) {
                // a tap next to the list closes it
                Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { Helper.close() } })
                HelperPanel(stage.safeTop, stage.safeBottom, top)
                BackHandler { Helper.close() }
            }
        }
        // Bombo himself, in his seat in the list's header
        if (Helper.panelOpen) Canvas(Modifier.fillMaxSize()) {
            val now = stage.tick
            onScreen { stage.ball.drawBall(this, now) }
        }
        // over everything, the list too; it draws nothing while it's down
        if (HelperSandbox.phase == HelperSandbox.Phase.ENTERING || HelperSandbox.phase == HelperSandbox.Phase.LEAVING) BackHandler {}
        HelperCurtain()
    }
}

/** A swipe or pinch acted out by fingertips over the control: white dots with a lime ring. A swipe slides
 *  one from right to left with a fading trail; a pinch moves two apart and back along a diagonal. */
private fun DrawScope.fingers(r: HRect, g: HelperGesture, p: HelperMimePose) {
    val c = Offset(r.midX, r.midY)
    val lime = Theme.accent
    fun tip(at: Offset) {
        drawCircle(lime.copy(alpha = 0.22f), 20f, at)
        drawCircle(Color.White.copy(alpha = 0.92f), 13f, at)
        drawCircle(lime, 13f, at, style = Stroke(3f))
    }
    when (g) {
        HelperGesture.SWIPE -> {
            if (p.lift >= 0.5f) return   // the finger is up, on its way back
            val span = min(max(r.w - 40, 40f), 200f)
            val x0 = c.x + span / 2
            val x = x0 - span * p.along
            if (p.along > 0.02f) drawLine(Brush.horizontalGradient(listOf(lime.copy(alpha = 0.7f), lime.copy(alpha = 0f)), x, x0),
                Offset(x0, c.y), Offset(x, c.y), strokeWidth = 8f, cap = StrokeCap.Round)
            tip(Offset(x, c.y))
        }
        HelperGesture.PINCH -> {
            val reach = min(max(min(r.w, r.h * 2) * 0.3f, 30f), 90f)
            val gap = 16 + reach * p.split
            val k = 0.7071f
            tip(Offset(c.x - gap * k, c.y + gap * k * 0.6f))
            tip(Offset(c.x + gap * k, c.y - gap * k * 0.6f))
        }
        else -> {}
    }
}

/** Animations off on the phone: no acting, a still sign at the control's corner says which gesture it wants. */
@Composable
private fun Badge(g: HelperGesture, r: HRect, left: Float, top: Float) {
    val icon = when (g) {
        HelperGesture.TAP -> return   // the outline already says "tap here"
        HelperGesture.HOLD -> Icons.Filled.TouchApp
        HelperGesture.SWIPE -> Icons.Filled.SwapHoriz
        HelperGesture.PINCH -> Icons.Filled.OpenInFull
    }
    Box(Modifier.offset((r.maxX + HelperBall.pad - 2 - 14 - left).dp, (r.minY - HelperBall.pad + 2 - 14 - top).dp)
            .size(28.dp).background(Theme.accent, CircleShape), contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size(18.dp), tint = Color.Black)
    }
}

/** A soft lime line around the screen while Bombo's practice project is up (the curtain said where you are; a tag
 *  on it got in the way of the tools and panels at the bottom, round 2 of the review). */
@Composable
private fun PracticeFrame() {
    // said by TalkBack from a small spot: a description as big as the screen would hide the editor under it from TalkBack
    Box(Modifier.size(24.dp).semantics { contentDescription = loc("Bombo's practice project") })
    Canvas(Modifier.fillMaxSize()) {
        // softer and thinner than the outline around what Bombo shows, so that one still stands out
        fun line(inset: Float, width: Float, alpha: Float) = drawRoundRect(Theme.accent.copy(alpha = alpha), Offset(inset, inset),
            Size(size.width - 2 * inset, size.height - 2 * inset), androidx.compose.ui.geometry.CornerRadius(36.dp.toPx() - inset), Stroke(width))
        line(4.dp.toPx(), 12.dp.toPx(), 0.12f)
        line(1.5.dp.toPx(), 1.5.dp.toPx(), 0.45f)
    }
}

/** The tap spot on Bombo while he's aside, and after Play his line now and then: "tap me when you're done". */
@Composable
private fun Tucked(stage: HelperStage, left: Float, top: Float) {
    val spot = stage.spot
    Helper.tuckRect = HRect(spot.x - 28, spot.y - 28, 56f, 56f)
    val line = loc("Tap me when you're done and we'll carry on.")
    Box(Modifier.offset((spot.x - 28 - left).dp, (spot.y - 28 - top).dp).size(56.dp)
            .clickable(interactionSource = null, indication = null, onClickLabel = line) { Helper.untuck() }
            .semantics { contentDescription = loc("Bombo") })
    if (Helper.played && stage.murmur > 0.01f) {
        val right = spot.x - HelperBubbleLayout.radius - 8
        val width = max(120f, right - HelperBubbleLayout.margin)
        Box(Modifier.offset((right - width - left).dp, (spot.y - 26 - top).dp).size(width.dp, 52.dp).alpha(stage.murmur), contentAlignment = Alignment.CenterEnd) {
            Text(line, color = Color.White, fontSize = 12.sp, lineHeight = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.background(Theme.panel2, CircleShape).border(1.5.dp, Theme.accent, CircleShape).padding(horizontal = 12.dp, vertical = 8.dp))
        }
    }
}

// MARK: The bubble

@Composable
private fun Bubble(stage: HelperStage, g: HelperGuide, s: HelperStep, lay: HelperBubbleLayout, left: Float, top: Float) {
    val d = LocalDensity.current.density
    key(g.id, Helper.stepIndex, Helper.paused) {
        // slides to its new place when the control moves, a new step's bubble just fades in at its own
        val at by animateOffsetAsState(Offset(lay.bubble.x - left, lay.bubble.y - top), spring(dampingRatio = 0.86f, stiffness = 330f), label = "bubble")
        val shown = remember { MutableTransitionState(false) }.apply { targetState = true }
        AnimatedVisibility(shown, Modifier.offset { IntOffset((at.x * d).roundToInt(), (at.y * d).roundToInt()) }.width(lay.bubble.w.dp),
                           enter = fadeIn(spring(stiffness = Spring.StiffnessMediumLow)) +
                               scaleIn(spring(stiffness = Spring.StiffnessMediumLow), initialScale = 0.9f, transformOrigin = TransformOrigin(0.5f, if (lay.ballAbove) 0f else 1f)),
                           exit = fadeOut()) {
            Box(Modifier.onSizeChanged {
                stage.cardH = it.height / d
                Helper.cardRect = HRect(lay.bubble.x, lay.bubble.y, it.width / d, it.height / d)
            }) {
                StepCard(g, s, note = if (Helper.paused) null else Helper.note(s), compact = Helper.keyboardTop != null, lay = lay)
            }
        }
        Helper.cardRect = lay.bubble
    }
}

/** The speech bubble: what to do now, said by the ball. A step the user does (a tap, a gesture) has no Next:
 *  doing it moves the guide on. On another screen it only says how to get back. `compact`: the keyboard is up, just
 *  the words, small, so the card covers as little as it can. */
@Composable
private fun StepCard(guide: HelperGuide, step: HelperStep, note: String?, compact: Boolean, lay: HelperBubbleLayout) {
    val last = Helper.stepIndex + 1 >= guide.steps.size
    val paused = Helper.paused
    val way = Helper.way(step)
    val on = !Helper.cheering
    // a comic bubble out of the ball, with a lime outline so it never melts into dark lists
    val shape = HelperBubbleShape(if (lay.tight) null else lay.tailX, tailTop = lay.ballAbove)
    Column(Modifier.fillMaxWidth()
               .shadow(14.dp, shape, clip = false)
               .background(Theme.panel2, shape).border(2.dp, Theme.accent, shape)
               // the card is in front: a tap on its words never reaches the app
               .clickable(interactionSource = null, indication = null) {}
               .padding(12.dp),
           verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(if (paused) HelperIcons.of("pause.circle") else HelperIcons.of(step.icon), null, Modifier.size(18.dp), tint = Theme.accent)
            Text(when {
                     paused -> loc(if (way == null) "This step is on another screen. Go back there and we'll carry on."
                                   else "This step is on another screen. Tap Take me back and we'll carry on.")
                     Helper.played -> loc("Play it again as often as you like. Ready? Tap Next and we'll carry on.")
                     else -> step.display
                 }, color = Color.White, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            // leaving the guide is always possible
            Box(Modifier.size(28.dp, 24.dp).clickable(enabled = on) { Helper.close() }.semantics { contentDescription = loc("End the guide") }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, null, Modifier.size(16.dp), tint = Color.White.copy(alpha = 0.75f))
            }
        }
        if (note != null) Label("hand.point.right", note)
        // the Helper can open the screen where this step happens (it never edits for the user)
        if (!compact && way != null) Pill(loc(if (paused) "Take me back" else "Take me there"), icon = Icons.Filled.SubdirectoryArrowRight, enabled = on) { Helper.takeThere() }
        if (!compact && !paused) Row(Modifier.fillMaxWidth().heightIn(min = 30.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            // the practice project is open already: its "open a project" step doesn't count
            val skip = if (guide.practice && guide.steps.firstOrNull()?.anchor == HelperAnchor.homeProjects) 1 else 0
            Text("${Helper.stepIndex + 1 - skip} / ${guide.steps.size - skip}", color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            if (guide.skippable && !last) Pill(loc("Skip"), Color.Transparent, Theme.muted, enabled = on) { Helper.close() }
            Spacer(Modifier.weight(1f))
            if (Helper.backIndex != null) Pill(loc("Back"), Theme.panel, Color.White, enabled = on) { Helper.back() }
            if (HelperFlow.showsNext(step, Helper.target) || Helper.played) Pill(loc(if (last) "Done" else "Next"), enabled = on) { Helper.next() }
        }
    }
}

/** A small round button, 30 points high (28 in the list). */
@Composable
internal fun Pill(text: String, fill: Color = Theme.accent, ink: Color = Color.Black, icon: ImageVector? = null, enabled: Boolean = true,
                  high: Dp = 30.dp, font: TextUnit = 13.sp, action: () -> Unit) {
    Row(Modifier.heightIn(min = high).background(fill, CircleShape).clickable(enabled = enabled, onClick = action).padding(horizontal = 14.dp, vertical = 4.dp),
        Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.size(16.dp), tint = ink)
        Text(text, color = ink, fontSize = font, fontWeight = FontWeight.Bold)
    }
}

/** A small gray line with an icon in front. */
@Composable
internal fun Label(symbol: String, text: String, modifier: Modifier = Modifier, tint: Color = Theme.muted) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(HelperIcons.of(symbol), null, Modifier.size(16.dp), tint = tint)
        Text(text, color = Theme.muted, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
    }
}
