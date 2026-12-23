// The memes on the export pages (iOS MemeView, MascotConfetti): the sticker art drawn live, the green guy smiling with
// the export's progress, and confetti out of the one on the done page.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.rotateRad
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.Dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.engine.Stickers
import cz.krechler.bombocut.model.RGBA
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/** One of the memes in lime, moving. `mood` 0...1: how much the green guy smiles. */
@Composable
fun MemeView(meme: String, size: Dp, modifier: Modifier = Modifier, mood: Double = 0.0) {
    val side = with(LocalDensity.current) { size.toPx() }.roundToInt()
    var picture by remember(meme) { mutableStateOf<ImageBitmap?>(null) }
    val moodNow by rememberUpdatedState(mood)
    LaunchedEffect(meme, side) {
        val start = System.nanoTime()
        while (true) {
            val t = (System.nanoTime() - start) / 1e9
            picture = withContext(Dispatchers.Default) { Stickers.bitmap("meme.$meme", RGBA(0.894, 1.0, 0.353), t, minOf(side, 640), moodNow) }?.asImageBitmap()
            delay(60)
        }
    }
    Box(modifier.size(size)) { picture?.let { Image(it, null, Modifier.fillMaxSize()) } }
}

/** Export progress to how much the green guy smiles: flat until 30 %, by 70 % about a quarter, the rest near the end. */
fun exportSmile(p: Double): Double = ((p - 0.3) / 0.7).coerceIn(0.0, 1.0).pow(2.5)

/** Confetti popping out of the mascot: the more of the editor went into the project, the more pieces and pops. */
@Composable
fun MascotConfetti(origin: Rect, effort: Double, modifier: Modifier = Modifier) {
    val density = LocalDensity.current.density
    val haptic = LocalHapticFeedback.current
    val plan = remember { Confetti.plan(effort) }
    var start by remember { mutableLongStateOf(0L) }
    var now by remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) {
        // let the done page land first
        delay(250)
        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
        withFrameNanos { start = it; now = it }
        val end = Confetti.popGap * (plan.first - 1) + Confetti.life + 0.2
        while ((now - start) / 1e9 < end) withFrameNanos { now = it }
        start = 0
    }
    Canvas(modifier.fillMaxSize()) {
        if (start == 0L) return@Canvas
        val t = (now - start) / 1e9
        for (b in plan.second) {
            val s = b.at(t, Rect(origin.left / density, origin.top / density, origin.right / density, origin.bottom / density)) ?: continue
            translate(s.x * density, s.y * density) {
                rotateRad(s.turn, Offset.Zero) {
                    val w = s.w * density; val h = s.h * density
                    val c = b.color.copy(alpha = b.color.alpha * s.alpha)
                    if (b.round) drawCircle(c, w / 2, Offset.Zero)
                    else drawRoundRect(c, Offset(-w / 2, -h / 2), Size(w, h), CornerRadius(1.5f * density))
                }
            }
        }
    }
}

object Confetti {
    const val popGap = 0.32
    const val life = 2.6
    private val colors = listOf(Theme.accent, Theme.accent, Color.White, Color(0.62f, 0.75f, 0.16f), Theme.accent.copy(alpha = 0.7f))

    /** How many pops, and the pieces: 1 pop of 14 for the least effort, up to 5 pops and about 230. */
    fun plan(effort: Double, r: Random = Random.Default): Pair<Int, List<Bit>> {
        val e = effort.coerceIn(0.0, 1.0)
        val pops = 1 + (e * 4).roundToInt()
        return pops to List(14 + (e * 216).roundToInt()) { i ->
            Bit((i % pops) * popGap, r.nextDouble(-1.25, 1.25), r.nextDouble(380.0, 900.0) * (0.75 + 0.25 * e), r.nextDouble(0.3, 0.7), r.nextDouble(0.25, 0.6),
                r.nextDouble(5.0, 9.0), r.nextDouble(8.0, 14.0), r.nextDouble() < 0.25, r.nextDouble(-9.0, 9.0), r.nextDouble(0.0, 2 * PI), colors.random(r))
        }
    }

    class Now(val x: Float, val y: Float, val turn: Float, val w: Float, val h: Float, val alpha: Float)

    /** One piece. Its whole flight is worked out from the time (no state per frame). `angle` 0 is straight up. */
    class Bit(val delay: Double, val angle: Double, val speed: Double, val sx: Double, val sy: Double, val w: Double, val h: Double,
              val round: Boolean, val spin: Double, val wobble: Double, val color: Color) {
        /** Where it is `t` seconds after the first pop: thrown out of the mascot, slowed by the air, falling and fluttering. */
        fun at(t: Double, r: Rect): Now? {
            val a = t - delay
            if (a <= 0 || a >= life) return null
            val drag = 3.2; val g = 520.0
            val fall = (1 - exp(-drag * a)) / drag
            val x = r.left + sx * r.width + sin(angle) * speed * fall + sin(a * 5 + wobble) * 12
            val y = r.top + sy * r.height - cos(angle) * speed * fall + g / drag * (a - fall)
            val fade = if (a > life - 0.6) (life - a) / 0.6 else 1.0
            val grow = minOf(1.0, a / 0.12)
            // a flat piece turning over in the air: it gets thin and wide again
            val flip = if (round) 1.0 else maxOf(abs(cos(a * 7 + wobble)), 0.15)
            return Now(x.toFloat(), y.toFloat(), (spin * a + wobble).toFloat(), (w * grow).toFloat(), (h * grow * flip).toFloat(), fade.toFloat())
        }
    }
}
