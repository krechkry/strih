// Ported from TransitionPreview in Bombocut/Editor/MotionPreview.swift: a tile of the transitions library plays its
// transition between two tiny landscapes, with the same poses as the video (CutTransition.poses).
// Android-obdoba: the glow round the Flash Mask figure is the figure drawn bigger and fainter a few times.
package cz.krechler.bombocut.editor

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.SlideEdge
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** A transition between two clips: clip A, the transition, clip B. */
@Composable
fun TransitionPreview(kind: MotionAnim = MotionAnim.none, style: CutStyleKind? = null, modifier: Modifier = Modifier) =
    LoopPicture(style ?: kind, 2.0, modifier) { r, t ->
        drawRect(Color.Black, r.topLeft, r.size)
        // A for a beat, the transition in the middle half, B for a beat
        val p = ((t - 0.22) / 0.56).coerceIn(0.0, 1.0)
        if (style != null) CutPictures.style(this, style, r, p) else CutPictures.move(this, kind, r, p)
    }

private object CutPictures {
    private fun smoothstep(x: Double): Double { val p = x.coerceIn(0.0, 1.0); return p * p * (3 - 2 * p) }
    private fun DrawScope.fill(r: Rect, c: Color, mode: BlendMode = BlendMode.SrcOver) = drawRect(c, r.topLeft, r.size, blendMode = mode)

    /** Somebody standing at the bottom of the picture, `dx` and `dy` points away. */
    private fun figure(r: Rect, s: Double, dx: Double = 0.0, dy: Double = 0.0) = Path().apply {
        fun box(x: Double, y: Double, w: Double, h: Double) =
            Rect((r.center.x + dx + x).toFloat(), (r.bottom + dy + y).toFloat(), (r.center.x + dx + x + w).toFloat(), (r.bottom + dy + y + h).toFloat())
        addOval(box(-s * 0.1, -s * 0.92, s * 0.2, s * 0.2))
        addRoundRect(RoundRect(box(-s * 0.2, -s * 0.68, s * 0.4, s * 0.7), CornerRadius((s * 0.16).toFloat())))
    }

    fun move(d: DrawScope, kind: MotionAnim, r: Rect, p: Double) = with(MiniScene) { with(d) {
        val (o, i) = CutTransition(kind = kind, duration = 1.0).poses(p, 1.0)
        scene(r, a, o.dx, o.dy, o.scale, opacity = o.opacity)
        scene(r, b, i.dx, i.dy, i.scale, opacity = i.opacity)
    } }

    fun style(d: DrawScope, kind: CutStyleKind, r: Rect, p: Double) = with(MiniScene) { with(d) {
        val w = r.width.toDouble(); val h = r.height.toDouble()
        val now = if (p < 0.5) a else b
        val peak = exp(-((p - 0.5) / 0.13).pow(2))     // 1 right at the cut
        when (kind) {
            CutStyleKind.flash -> { scene(r, now); fill(r, Color.White.copy(alpha = (0.95 * peak).toFloat())) }
            CutStyleKind.shake -> {
                val k = p * 40; val amp = peak * 0.12
                scene(r, now, amp * (sin(k * 1.7) + 0.5 * sin(k * 4.3)) / 1.5, amp * (cos(k * 2.3) + 0.5 * sin(k * 5.1)) / 1.5,
                      scale = 1 + 0.25 * peak, rotation = 0.12 * peak * sin(k * 2.9))
            }
            CutStyleKind.lightLeak -> {
                // the clips blend under a warm glow that sweeps across
                scene(r, a)
                scene(r, b, opacity = smoothstep((p - 0.3) / 0.4))
                val warm = 0.95 * peak + (if (p > 0 && p < 1) 0.15 * (1 - peak) else 0.0)
                drawRect(Brush.radialGradient(listOf(Color(1f, 0.62f, 0.2f, warm.toFloat()), Color(1f, 0.25f, 0.1f, (0.5 * peak).toFloat()), Color(1f, 0.25f, 0.1f, 0f)),
                                              Offset((r.left + w * (-0.3 + 1.6 * p)).toFloat(), r.center.y * 0.8f), (w * 0.7).toFloat()),
                         r.topLeft, r.size, blendMode = BlendMode.Screen)
            }
            CutStyleKind.flashMask -> {
                // a glowing figure of the next clip over the darkened first one, then a flash into it
                val cut = 0.6
                if (p < cut) {
                    val on = min(1.0, p / 0.4).pow(2)
                    scene(r, a)
                    fill(r, Color.Black.copy(alpha = (0.55 * on).toFloat()))
                    val who = figure(r, h * (0.86 + 0.14 * on))
                    for (k in 1..4) drawPath(who, Color.White.copy(alpha = (0.22 * on).toFloat()), style = Stroke((w * 0.03 * k).toFloat()))
                    drawPath(who, Color.White.copy(alpha = on.toFloat()))
                } else {
                    scene(r, b)
                    val q = min(1.0, (p - cut) / 0.25)
                    fill(r, Color.White.copy(alpha = (0.95 * (1 - q) * (1 - q)).toFloat()))
                }
            }
            CutStyleKind.invertFrame -> {
                // A, its last frame red, a short look at the negative of B in the middle, then B (the red one longer than
                // one frame here, so it can be seen on the small tile)
                if (p < 0.38) { scene(r, a); if (p >= 0.3) fill(r, Color.Red, BlendMode.Multiply) }
                else { scene(r, b); if (p < 0.62) fill(r, Color.White, BlendMode.Difference) }
            }
            CutStyleKind.subjectSlideUp, CutStyleKind.subjectSlideDown, CutStyleKind.subjectSlideLeft, CutStyleKind.subjectSlideRight -> {
                // a figure from B slides in from its edge over A (motion blur: a few faded copies), then B fills in
                fun way(q: Double) = CutTransition.snappy(min(1.0, q / 0.6), CutTransition.defaultSnap)
                val e = way(p)
                scene(r, a)
                scene(r, b, opacity = if (p <= 0.6) 0.0 else smoothstep((p - 0.6) / 0.4))
                val edge = kind.slideEdge ?: SlideEdge.right
                val speed = if (p < 0.6) abs(way(p + 0.02) - e) else 0.0
                for (k in 0 until 4) {
                    val far = 1 - e + k * speed * 1.5
                    drawPath(figure(r, h, edge.dx * far * w, edge.dy * far * h), color(b.sun, if (k == 0) 1.0 else 0.25))
                }
            }
            CutStyleKind.glitch -> {
                // slices jump sideways, the picture flickers between the clips, magenta and cyan bars
                val step = (p * 22).toInt()
                val on = peak > 0.2
                val flicker = if (on && step % 3 == 0) (if (p < 0.5) b else a) else now
                val bands = 6
                for (n in 0 until bands) {
                    val top = r.top + h * n / bands
                    clipRect(r.left, top.toFloat(), r.right, (top + h / bands + 0.5).toFloat()) {
                        scene(r, flicker, if (on) sin((step * 7 + n * 13).toDouble()) * 0.18 * peak else 0.0)
                    }
                }
                if (on) for (n in 0 until 3) {
                    val y = r.top + h * (0.5 + 0.45 * sin((step * 5 + n * 11).toDouble()))
                    drawRect(if (n % 2 == 0) Color(1f, 0.1f, 0.9f) else Color(0.1f, 1f, 1f), Offset(r.left, y.toFloat()), Size(r.width, 2.5f), (0.8 * peak).toFloat())
                }
            }
        }
    } }
}
