// Ported from Bombocut/Helper/HelperBubble.swift.
package cz.krechler.bombocut.helper

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import kotlin.math.max
import kotlin.math.min

/**
 * Where the step's card goes: a comic speech bubble coming out of the ball. The ball rests right next to the
 * control it shows, the bubble hangs off the ball with its tail pointing at it, on the side where it fits
 * (small phones too) and never over the control (Krystof 2026-12-15: the bubble must never cover what Bombo
 * talks about). The rules without the screen, so tests can run them. All in dp.
 */
data class HelperBubbleLayout(
    /** Where the ball rests (its centre). */
    val ball: HPoint,
    /** The card, without its tail. */
    val bubble: HRect,
    /** The ball is above the bubble (the tail on the bubble's top edge), else below it. */
    val ballAbove: Boolean,
    /** The tail's x inside the bubble. */
    val tailX: Float,
    /** Short on room: the ball sits on the bubble's corner, no tail (saves the tail and half the ball). */
    val tight: Boolean = false,
) {
    /** How much of the control the bubble covers (0: none, what the rules aim for). */
    fun covers(target: HRect): Float = bubble.intersection(keepClear(target))?.let { it.w * it.h } ?: 0f

    companion object {
        /** How far the tail sticks out of the bubble (it ends at the ball's edge). */
        const val tail = 12f
        /** The ball's radius. */
        const val radius = HelperBall.ballSize / 2
        /** Room to the screen's sides. */
        const val margin = 12f
        /** From the control's outline to the ball. */
        const val gap = HelperBall.pad + 6
        /** From the control's outline to the bubble, when the ball sits on the bubble's corner. */
        const val tightGap = HelperBall.pad + 4
        /** How far the ball sticks out of the bubble's edge past its half (so the bubble never hides him). */
        const val tightLift = radius * 0.6f

        /** The bubble keeps clear of this (the control and its outline). */
        fun keepClear(t: HRect) = t.inset(-HelperBall.pad)

        /**
         * `card`: the bubble's size. `target`: the control the step shows (null: nothing to show here).
         * `keyboardTop`: the keyboard is up, the bubble stays above it.
         * `alsoClear`: where the step's result shows (the clips, for a tool that changes the clip): the pair goes
         * above it too when there's room, so the user sees what the tap does.
         */
        fun make(screenW: Float, screenH: Float, safeTop: Float, safeBottom: Float, cardW: Float, cardH: Float, target: HRect?,
                 keyboardTop: Float? = null, alsoClear: HRect? = null): HelperBubbleLayout {
            val r = radius
            val w = min(cardW, screenW - margin * 2); val h = cardH
            val top = safeTop + 8
            val bottom = (keyboardTop ?: (screenH - safeBottom)) - 8
            // ball, tail and bubble, one above the other
            val unit = r * 2 + tail + h

            fun build(ballX: Float, y: Float, above: Boolean): HelperBubbleLayout {
                val minX = min(max(ballX - w / 2, margin), screenW - margin - w)
                val tailX = min(max(ballX - minX, 26f), w - 26)
                var ballY = y
                var bubbleY = if (above) ballY + r + tail else ballY - r - tail - h
                // never off the screen: the pair moves in together
                val pairTop = if (above) ballY - r else bubbleY
                val pairBottom = if (above) bubbleY + h else ballY + r
                var dy = 0f
                if (pairBottom > bottom) dy = bottom - pairBottom
                if (pairTop + dy < top) dy = top - pairTop
                ballY += dy; bubbleY += dy
                return HelperBubbleLayout(HPoint(minX + tailX, ballY), HRect(minX, bubbleY, w, h), above, tailX)
            }

            /** The bubble right at the control's edge, the ball sitting on its corner nearest the control. */
            fun tightBuild(t: HRect, below: Boolean): HelperBubbleLayout {
                val cx = min(max(t.midX, margin + r), screenW - margin - r)
                val minX = min(max(cx - w / 2, margin), screenW - margin - w)
                val lift = tightLift
                val bubbleY = if (below) max(t.maxY + tightGap + r + lift, top + r + lift) else min(t.minY - tightGap - r - lift - h, bottom - h)
                // the ball on the corner on the control's side, a little in from the edge, mostly out of the bubble
                val bx = min(max(cx, minX + r + 6), minX + w - r - 6)
                val by = if (below) bubbleY - lift else bubbleY + h + lift
                return HelperBubbleLayout(HPoint(bx, by), HRect(minX, bubbleY, w, h), below, bx - minX, tight = true)
            }

            if (keyboardTop != null) {
                // typing: the bubble sits right on the keyboard, the ball on top of it; a panel on the keyboard (the
                // text being typed) stays in view, the bubble goes above it
                val x = target?.midX ?: (screenW / 2)
                var floor: Float = keyboardTop
                if (target != null && target.maxY > floor - h - 8 && target.minY - gap - h - tail - 2 * r >= top) floor = target.minY - gap
                return build(x, floor - 8 - h - tail - r, above = true)
            }
            val t = target ?: run {
                // nothing to point at: the pair waits a little above the middle
                val bubbleY = screenH * 0.42f - h / 2
                return build((screenW - w) / 2 + 44, bubbleY - tail - r, above = true)
            }
            val x = min(max(t.midX, margin + r), screenW - margin - r)
            val roomBelow = bottom - (t.maxY + gap)
            val roomAbove = (t.minY - gap) - top
            val fitsBelow = roomBelow >= unit; val fitsAbove = roomAbove >= unit
            if (fitsBelow && (!fitsAbove || t.midY < screenH * 0.5f)) return build(x, t.maxY + gap + r, above = true)
            if (fitsAbove) {
                val l = build(x, t.minY - gap - r, above = false)
                // the clips sit between the tool and the bubble: the pair goes up over them when it can
                if (alsoClear != null && alsoClear.maxY <= t.minY + 1 && l.bubble.intersects(keepClear(alsoClear)) &&
                    alsoClear.minY - gap - r - r - tail - h >= top) return build(x, alsoClear.minY - gap - r, above = false)
                return l
            }
            // short on room: the ball sits on the bubble's corner, no tail
            val tightBelow = bottom - (t.maxY + tightGap) >= h + r + tightLift
            val tightAbove = (t.minY - tightGap) - top >= h + r + tightLift
            if (tightBelow && (!tightAbove || t.midY < screenH * 0.5f)) return tightBuild(t, below = true)
            if (tightAbove) return tightBuild(t, below = false)
            // a control as big as the screen (a long list): the pair goes over its far end, on the side with more
            // room, so the part near the ball stays clear
            return if (roomBelow >= roomAbove) build(x, bottom - h - tail - r, above = true) else build(x, top + h + tail + r, above = false)
        }
    }
}

/** The card's shape: a rounded box with a tail that points at the ball (`tailX` in dp; null: no tail). The tail
 *  sticks out of the box, like on iOS, so nothing may clip to it. */
class HelperBubbleShape(private val tailX: Float?, private val tailTop: Boolean, private val corner: Float = 14f) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val d = density.density
        val c = min(corner * d, size.height / 2)
        val half = 10 * d; val tail = HelperBubbleLayout.tail * d
        val p = Path()
        val tx = tailX?.let { min(max(it * d, c + half), size.width - c - half) }
        p.moveTo(c, 0f)
        if (tx != null && tailTop) { p.lineTo(tx - half, 0f); p.lineTo(tx, -tail); p.lineTo(tx + half, 0f) }
        p.lineTo(size.width - c, 0f)
        p.arcTo(Rect(Offset(size.width - 2 * c, 0f), Size(2 * c, 2 * c)), -90f, 90f, false)
        p.lineTo(size.width, size.height - c)
        p.arcTo(Rect(Offset(size.width - 2 * c, size.height - 2 * c), Size(2 * c, 2 * c)), 0f, 90f, false)
        if (tx != null && !tailTop) { p.lineTo(tx + half, size.height); p.lineTo(tx, size.height + tail); p.lineTo(tx - half, size.height) }
        p.lineTo(c, size.height)
        p.arcTo(Rect(Offset(0f, size.height - 2 * c), Size(2 * c, 2 * c)), 90f, 90f, false)
        p.lineTo(0f, c)
        p.arcTo(Rect(Offset.Zero, Size(2 * c, 2 * c)), 180f, 90f, false)
        p.close()
        return Outline.Generic(p)
    }
}
