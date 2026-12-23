// Ported from Bombocut/Helper/HelperBall.swift: Bombo himself, drawn by the app (there is no picture file, the same
// numbers draw the same ball as on the iPhone). The drawing is reserved like the rest of the app's art (TRADEMARK.md).
package cz.krechler.bombocut.helper

import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import cz.krechler.bombocut.app.Theme
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** Where the ball wants to be this frame. */
sealed class BallGoal {
    /** A ball resting at a point (bobbing a little). */
    data class Ball(val p: HPoint) : BallGoal()

    /** Wrapped around a control as its outline. */
    data class Outline(val r: HRect) : BallGoal()

    /** Gone (shrinks away at this point). */
    data class Gone(val p: HPoint) : BallGoal()
}

/**
 * The Helper's lime ball, all springs: it never jumps, it always flies. On the way it stretches along its
 * direction (squash and stretch); when it stops the stretch overshoots into a squash, a little splat.
 * Everything in dp; `draw` runs in a scope scaled to dp. Times are seconds (`Helper.now`).
 */
class HelperBall {
    var x = -100f; private set
    var y = -100f; private set
    private var vx = 0f
    private var vy = 0f
    private var w = 0f
    private var h = 0f
    private var vw = 0f
    private var vh = 0f
    private var corner = 0f
    private var vCorner = 0f
    /** 1: a filled ball, 0: just the outline. */
    private var fill = 1f
    private var vFill = 0f
    /** How much it's stretched along `angle` (below 0: squashed). */
    private var stretch = 0f
    private var vStretch = 0f
    private var angle = 0f
    /** Where the eyes look (unit-ish vector). */
    private var lookX = 0f
    private var lookY = 0.4f
    private var placed = false
    private var last: Double? = null

    /** The lime outline around the control the step shows (the ball itself rests next to it, by its bubble). */
    private var light: HRect? = null
    private var lightAlpha = 0f
    private var vLight = 0f
    /** Tap and hold: the outline presses in. */
    private var lightPress = 0f
    private var vPress = 0f
    private var lightLast: Double? = null

    /** Which opening of the Helper it last came out for (`Helper.appearance`). */
    var appearance = -1
    /** The last cheer and nudge it reacted to (`Helper.cheerStart`, `Helper.nudgedAt`). */
    var cheered = 0.0
    var nudged = 0.0
    /** Happy eyes (^ ^) while it cheers. */
    var happy = false

    /** A little jump for joy: it shoots up, the springs bring it back down with a squash. */
    fun hop() { vy -= 620f; vStretch += 6f }

    /** Shakes its head: a tap went somewhere the Helper doesn't show. */
    fun shake() { vx += 520f }

    /** Starts from nothing at this point (the help button), then grows and flies to its goal. */
    fun appear(p: HPoint) {
        x = p.x; y = p.y; vx = 0f; vy = 0f
        w = 0f; h = 0f; vw = 0f; vh = 0f
        corner = 0f; vCorner = 0f
        fill = 1f; vFill = 0f
        stretch = 0f; vStretch = 0f
        placed = true
    }

    /** One spring for one frame's little step: the new value and speed, in `s`. */
    private val s = FloatArray(2)
    private fun spring(x: Float, v: Float, to: Float, k: Float, zeta: Float, h: Float) {
        val c = 2 * zeta * sqrt(k)
        val nv = v + (-(x - to) * k - v * c) * h
        s[1] = nv; s[0] = x + nv * h
    }

    /** Moves everything one frame towards the goal. */
    fun step(now: Double, goal: BallGoal) {
        val dt = min(1.0 / 30, max(0.0, now - (last ?: now))).toFloat()
        last = now
        val wantX: Float; val wantY: Float; val wantW: Float; val wantH: Float; val wantCorner: Float; val wantFill: Float
        when (goal) {
            is BallGoal.Ball -> {
                // a gentle float while waiting
                wantX = goal.p.x; wantY = goal.p.y + sin(now * 2.2).toFloat() * 3
                wantW = ballSize; wantH = ballSize; wantCorner = ballSize / 2; wantFill = 1f
            }
            is BallGoal.Gone -> { wantX = goal.p.x; wantY = goal.p.y; wantW = 0f; wantH = 0f; wantCorner = 0f; wantFill = 1f }
            is BallGoal.Outline -> {
                val c = HPoint(goal.r.midX, goal.r.midY)
                if (hypot(c.x - x, c.y - y) > 36) {
                    // big outline elsewhere: shrink back into a ball first, then fly
                    val big = w > ballSize * 1.6f || h > ballSize * 1.6f
                    wantX = if (big) x else c.x; wantY = if (big) y else c.y
                    wantW = ballSize; wantH = ballSize; wantCorner = ballSize / 2; wantFill = 1f
                } else {
                    wantX = c.x; wantY = c.y
                    wantW = goal.r.w + pad * 2; wantH = goal.r.h + pad * 2
                    wantCorner = min(16f, wantH / 2); wantFill = 0f
                }
            }
        }
        if (!placed) {
            // first frame: appear where it should be, from nothing
            placed = true
            x = wantX; y = wantY; w = 0f; h = 0f
        }
        // springs, a few small steps for stability
        val d = dt / 3
        repeat(3) {
            spring(x, vx, wantX, 95f, 0.72f, d); x = s[0]; vx = s[1]
            spring(y, vy, wantY, 95f, 0.72f, d); y = s[0]; vy = s[1]
            spring(w, vw, wantW, 260f, 0.62f, d); w = s[0]; vw = s[1]
            spring(h, vh, wantH, 260f, 0.62f, d); h = s[0]; vh = s[1]
            spring(corner, vCorner, wantCorner, 260f, 0.9f, d); corner = s[0]; vCorner = s[1]
            spring(fill, vFill, wantFill, 220f, 1f, d); fill = s[0]; vFill = s[1]
            // stretch follows speed; it's a loose spring, so a sudden stop overshoots into a squash
            spring(stretch, vStretch, min(0.55f, hypot(vx, vy) / 1900), 300f, 0.22f, d); stretch = s[0]; vStretch = s[1]
        }
        w = max(0f, w); h = max(0f, h)
        fill = fill.coerceIn(0f, 1f)
        stretch = stretch.coerceIn(-0.35f, 0.7f)
        val speed = hypot(vx, vy)
        if (speed > 40) {
            angle = atan2(vy, vx)
            lookX = vx / speed; lookY = vy / speed
        } else {
            // resting: look a little down, at the card
            lookX *= 0.9f; lookY = lookY * 0.9f + 0.04f
        }
    }

    /** Moves the outline one frame towards the control (null: it fades). `press`: tap or hold acted out on it. */
    fun light(now: Double, around: HRect?, press: Float) {
        val dt = min(1.0 / 30, max(0.0, now - (lightLast ?: now))).toFloat()
        lightLast = now
        if (around != null) {
            val want = around.inset(-pad)
            val l = light
            light = if (l == null || lightAlpha < 0.05f) want else {
                val k = min(1f, dt * 14)
                HRect(l.x + (want.x - l.x) * k, l.y + (want.y - l.y) * k, l.w + (want.w - l.w) * k, l.h + (want.h - l.h) * k)
            }
        }
        val d = dt / 3
        repeat(3) {
            spring(lightAlpha, vLight, if (around == null) 0f else 1f, 160f, 1f, d); lightAlpha = s[0]; vLight = s[1]
            spring(lightPress, vPress, press, 500f, 0.8f, d); lightPress = s[0]; vPress = s[1]
        }
        lightAlpha = lightAlpha.coerceIn(0f, 1f)
        lightPress = lightPress.coerceIn(0f, 1f)
    }

    private fun rounded(r: HRect, corner: Float) = Path().apply {
        addRoundRect(RoundRect(Rect(Offset(r.x, r.y), Size(r.w, r.h)), CornerRadius(corner)))
    }

    private fun lightPath(): Path? = light?.let { l ->
        val r = l.inset(min(5f, min(l.w * 0.1f, l.h * 0.1f)) * lightPress)
        rounded(r, min(16f, r.h / 2))
    }

    /** The deformation: stretched along `angle`, squeezed across. Outlines bend less than the ball. */
    private fun transform(): Matrix {
        val s = stretch * (0.3f + 0.7f * fill)
        val deg = (angle * 180 / PI).toFloat()
        return Matrix().apply {
            translate(x, y); rotateZ(deg); scale(1 + s, 1 / (1 + s)); rotateZ(-deg)
        }
    }

    private fun shape() = rounded(HRect(-w / 2, -h / 2, w, h), min(corner, min(w / 2, h / 2))).apply { transform(transform()) }

    val visible get() = w > 0.5f && h > 0.5f

    /** The dimmed screen with a hole where the ball and the outline are, and the outline itself. */
    fun drawScreen(ctx: DrawScope, dim: Float, holeForBall: Boolean) = with(ctx) {
        val lit = if (lightAlpha > 0.01f) lightPath() else null
        if (dim > 0.001f) {
            drawRect(Color.Black.copy(alpha = 0.58f * dim))
            lit?.let { drawPath(it, Color.Black.copy(alpha = lightAlpha), blendMode = BlendMode.DstOut) }
            if (visible && holeForBall) drawPath(shape(), Color.Black, blendMode = BlendMode.DstOut)
        }
        if (lit != null) {
            val lime = Theme.accent
            drawPath(lit, lime.copy(alpha = 0.22f * lightAlpha), style = Stroke(10f))
            drawPath(lit, lime.copy(alpha = 0.95f * lightAlpha), style = Stroke(2.5f))
            if (lightPress > 0.01f) drawPath(lit, lime.copy(alpha = 0.3f * lightPress * lightAlpha))
        }
    }

    /** The ball with its eyes. */
    fun drawBall(ctx: DrawScope, now: Double) = with(ctx) {
        if (!visible) return@with
        val lime = Theme.accent
        val shape = shape()
        // a soft glow, then the line, then the filled ball
        drawPath(shape, lime.copy(alpha = 0.22f * (1 - fill)), style = Stroke(10f))
        drawPath(shape, lime.copy(alpha = 0.95f), style = Stroke(2.5f))
        if (fill > 0.01f) drawPath(shape, lime.copy(alpha = fill))
        // the eyes, only on the ball
        if (fill <= 0.45f || w <= 14) return@with
        val a = min(1f, (fill - 0.45f) / 0.4f)
        // a blink every few seconds
        val blink = if (now % 3.7 < 0.13) 0.15f else 1f
        val k = w / ballSize
        val m = transform()
        for (side in listOf(-1f, 1f)) {
            val ex = side * 5.5f * k + lookX * 3.5f * k
            val ey = -2 * k + lookY * 3 * k
            val eye = Path()
            if (happy) {
                // ^ ^
                eye.moveTo(ex - 2.6f * k, ey + 1.4f * k)
                eye.quadraticTo(ex, ey - 3.4f * k, ex + 2.6f * k, ey + 1.4f * k)
                eye.transform(m)
                drawPath(eye, Color.Black.copy(alpha = 0.85f * a), style = Stroke(1.8f * k, cap = StrokeCap.Round))
            } else {
                val ew = 4.2f * k; val eh = 6.2f * k * blink
                eye.addOval(Rect(Offset(ex - ew / 2, ey - eh / 2), Size(ew, eh)))
                eye.transform(m)
                drawPath(eye, Color.Black.copy(alpha = 0.85f * a))
            }
        }
    }

    companion object {
        const val ballSize = 34f
        /** Room between a control and its outline. */
        const val pad = 6f
    }
}

/** The dimmed screen fades in and out on its own. */
class HelperDimmer {
    private var value = 0f
    private var last: Double? = null

    fun step(now: Double, to: Float): Float {
        val dt = min(1.0 / 30, max(0.0, now - (last ?: now))).toFloat()
        last = now
        value += (to - value) * min(1f, dt * 9)
        return value
    }
}
