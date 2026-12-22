// Ported from Bombocut/Editor/CaptionAnimTile.swift (iOS 1.4): one caption animation as a small live preview, a
// short line in your caption font and colors playing that animation on a loop (2.2 s), its name underneath.
// The poses are worked out in CaptionAnimPose (tested), the tile only draws them.
package cz.krechler.bombocut.editor

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Fonts
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.RGBA
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** How the tile's line looks at loop position t (0..1), word by word (iOS CaptionAnimTile.preview). */
object CaptionAnimPose {
    const val period = 2.2

    /** One word: shown or not, its size, how far it is lifted (dp), its box (scale, null = none), its color. */
    data class Word(val visible: Boolean = true, val scale: Double = 1.0, val lift: Double = 0.0, val box: Double? = null,
                    val ink: RGBA,
                    /** Word rise: how far up it is (0 under the edge, 1 in place) and how fast it moves (its blur). */
                    val rise: Double? = null, val riseSpeed: Double = 0.0)
    /** The whole line: opacity, size, drop (dp), and for Typewriter how many letters are typed (and the cursor). */
    data class Line(val opacity: Double, val scale: Double = 1.0, val drop: Double = 0.0, val words: List<Word>,
                    val typed: Int? = null, val cursor: Boolean = false, val spoken: Int? = null)

    private fun smooth(x: Double) = x * x * (3 - 2 * x)
    /** Overshoots a little before settling (a pop). */
    fun backOut(x: Double): Double { val c = 1.9; val p = x - 1; return 1 + (c + 1) * p * p * p + c * p * p }
    /** The word box pop: quick growth past full size, then a smooth settle (as on the video). */
    fun boxPop(q: Double): Double = TextRenderer.wordFx(CaptionAnim.highlight, q).second

    /** A word in the style's word colors, else the text color; the spoken word in its own color (Brainrot). */
    fun wordInk(style: CaptionStyle, i: Int, spoken: Int?): RGBA {
        if (i == spoken) style.activeInk(i)?.let { return it }
        val p = style.wordColors?.takeIf { it.isNotEmpty() } ?: return style.text
        return p[i % p.size] ?: style.text
    }

    /** Mixed font: the longest word in the second font, fixed (iOS 27). */
    fun mixIndex(style: CaptionStyle, words: List<String>, spoken: Int?): Int? =
        if (style.mixFontName == null) null else CaptionStyle.mixWord(words)

    fun line(anim: CaptionAnim, style: CaptionStyle, n: Int, t: Double, letters: Int = 0): Line {
        val out = if (t > 0.88) max(0.0, 1 - (t - 0.88) / 0.1) else 1.0
        val inP = min(1.0, t / 0.28)
        // the word being said: one after another (Highlight, Bounce), the newest one (Word by word, Pop words)
        val said = min(n - 1, (t / 0.82 * n).toInt())
        val newest = min(n - 1, (t / 0.2).toInt())
        val spoken = when (anim) {
            CaptionAnim.words, CaptionAnim.popWords, CaptionAnim.wordRise -> newest
            CaptionAnim.highlight, CaptionAnim.bounce -> said
            else -> null
        }
        fun plain(ink: (Int) -> RGBA = { style.text }) = List(n) { Word(ink = ink(it)) }
        fun colored() = List(n) { Word(ink = wordInk(style, it, spoken)) }
        val local = t / 0.82 * n - said
        return when (anim) {
            CaptionAnim.none -> Line(1.0, words = plain())
            CaptionAnim.fade -> Line(smooth(inP) * out, words = plain())
            CaptionAnim.pop -> Line(min(1.0, inP * 2.5) * out, scale = 0.55 + 0.45 * backOut(inP), words = plain())
            CaptionAnim.slide -> Line(smooth(inP) * out, drop = (1 - smooth(inP)) * 16, words = plain())
            CaptionAnim.highlight ->
                if (style.wordBox == true) {
                    // a box pops onto the spoken word, the word pops with it
                    val pop = if (t < 0.82) boxPop(min(1.0, local / 0.45)) else 1.0
                    Line(out, words = List(n) { i ->
                        val on = i == said && t < 0.82
                        Word(scale = if (on) pop else 1.0, box = if (on) pop else null, ink = style.text)
                    }, spoken = spoken)
                } else Line(out, words = List(n) { i ->
                    Word(ink = if (i == said && t < 0.82) style.highlight else wordInk(style, i, spoken))
                }, spoken = spoken)
            CaptionAnim.words -> Line(out, words = colored().mapIndexed { i, w -> w.copy(visible = t >= i * 0.2) }, spoken = spoken)
            CaptionAnim.bounce -> {
                // the spoken word jumps, one after another
                val jump = if (t < 0.82) sin(PI * min(1.0, local / 0.45)) else 0.0
                Line(out, words = colored().mapIndexed { i, w -> if (i == said) w.copy(lift = jump * 7, scale = 1 + 0.12 * jump) else w }, spoken = spoken)
            }
            CaptionAnim.popWords -> Line(out, words = colored().mapIndexed { i, w ->
                // each word pops in when it is said
                val p = (t - i * 0.2) / 0.16
                w.copy(visible = t >= i * 0.2, scale = if (p >= 1) 1.0 else 0.5 + 0.5 * backOut(max(0.0, p)))
            }, spoken = spoken)
            // the whole row pops in at once (Stacked emphasis: one row after another)
            CaptionAnim.popRows -> Line(min(1.0, t / 0.06) * out, scale = 0.5 + 0.5 * backOut(min(1.0, t / 0.16)), words = colored(), spoken = spoken)
            // each word rises into place from under a soft edge when it is said
            CaptionAnim.wordRise -> Line(out, words = colored().mapIndexed { i, w ->
                val u = (t - i * 0.2) * period / TextRenderer.riseTime
                val e = TextRenderer.riseEase(u)
                w.copy(visible = u > 0, rise = e, riseSpeed = e - TextRenderer.riseEase(u - (1.0 / 60) / TextRenderer.riseTime))
            }, spoken = spoken)
            CaptionAnim.typewriter -> Line(out, words = plain(), typed = (min(1.0, t / 0.7) * letters).toInt(),
                                           cursor = t < 0.7 && (t * 12).toInt() % 2 == 0)
        }
    }
}

@Composable
fun CaptionAnimTile(anim: CaptionAnim, style: CaptionStyle, selected: Boolean, modifier: Modifier = Modifier, tap: () -> Unit) {
    val words = loc("Ride with us").split(" ").filter { it.isNotEmpty() }.map { if (style.caps) it.uppercase() else it }
    val loop = rememberInfiniteTransition(label = "captionAnim")
    val t by loop.animateFloat(0f, 1f, infiniteRepeatable(tween((CaptionAnimPose.period * 1000).toInt(), easing = LinearEasing),
                                                          RepeatMode.Restart), label = "t")
    val text = words.joinToString(" ")
    val pose = CaptionAnimPose.line(anim, style, words.size, if (anim == CaptionAnim.none) 0.5 else t.toDouble(), text.length)
    val face = FontFamily(TextRenderer.typeface(style))
    val mixFace = style.mixFontName?.let { Fonts.typeface(it, style.mixFontWeight) }?.let { FontFamily(it) }
    fun ink(c: RGBA) = Color(c.r.toFloat(), c.g.toFloat(), c.b.toFloat())
    val shadow = Shadow(Color.Black.copy(alpha = 0.6f), Offset(0f, 2f), 4f)
    Column(modifier.background(Brush.verticalGradient(listOf(Color(0xFF1C1C1C), Color(0xFF0A0A0A))), RoundedCornerShape(16.dp))
            .border(if (selected) 2.5.dp else 1.dp, if (selected) Theme.accent else Color.White.copy(alpha = 0.08f), RoundedCornerShape(16.dp))
            .clickable(onClick = tap),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.fillMaxWidth().height(64.dp).clipToBounds().padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
            val lineMod = Modifier.graphicsLayer {
                alpha = pose.opacity.toFloat(); scaleX = pose.scale.toFloat(); scaleY = pose.scale.toFloat()
                translationY = pose.drop.toFloat() * density
            }
            if (pose.typed != null) {
                Box(lineMod) {
                    // the whole line in clear keeps it in place while the letters type on
                    Text(text, color = Color.Transparent, fontFamily = face, fontSize = 16.sp, maxLines = 1)
                    Text(text.take(pose.typed) + if (pose.cursor) "▏" else "", color = ink(style.text), fontFamily = face,
                         fontSize = 16.sp, maxLines = 1, style = TextStyle(shadow = shadow))
                }
            } else Row(lineMod, horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                val mix = CaptionAnimPose.mixIndex(style, words, pose.spoken)
                words.forEachIndexed { i, w ->
                    val wp = pose.words[i]
                    val box = wp.box
                    val rise = wp.rise
                    if (rise != null) {
                        // Word rise: the word comes up from under an edge that fades out at the bottom
                        Box(Modifier.graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
                                .drawWithContent {
                                    drawContent()
                                    drawRect(Brush.verticalGradient(0f to Color.White, 0.82f to Color.White, 1f to Color.Transparent),
                                             blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
                                }.padding(vertical = 4.dp)) {
                            Text(w, color = ink(wp.ink), fontSize = if (i == mix) (16 * TextRenderer.mixScale).sp else 16.sp, maxLines = 1,
                                 fontFamily = if (i == mix && mixFace != null) mixFace else face,
                                 fontWeight = if (style.fontName == null) FontWeight.Black else null,
                                 style = TextStyle(shadow = shadow),
                                 modifier = Modifier.blur(min(2.5, wp.riseSpeed * 8).dp, androidx.compose.ui.draw.BlurredEdgeTreatment.Unbounded)
                                     .graphicsLayer { alpha = if (wp.visible) 1f else 0f; translationY = ((1 - rise) * 24).toFloat() * density })
                        }
                        return@forEachIndexed
                    }
                    Text(w, color = ink(wp.ink), fontSize = if (i == mix) (16 * TextRenderer.mixScale).sp else 16.sp, maxLines = 1,
                         fontFamily = if (i == mix && mixFace != null) mixFace else face,
                         fontWeight = if (style.fontName == null) FontWeight.Black else null,
                         style = TextStyle(shadow = shadow),
                         modifier = Modifier.graphicsLayer {
                             alpha = if (wp.visible) 1f else 0f
                             val s = (if (wp.visible) wp.scale else 0.8).toFloat()
                             scaleX = s; scaleY = s
                             translationY = -wp.lift.toFloat() * density
                         }.drawBehind {
                             if (box != null) {
                                 val pad = 3.dp.toPx(); val padY = 1.dp.toPx()
                                 drawRoundRect(ink(style.highlight), Offset(-pad, -padY), Size(size.width + pad * 2, size.height + padY * 2),
                                               CornerRadius(4.dp.toPx()))
                             }
                         })
                }
            }
        }
        Text(loc(anim.title), color = if (selected) Theme.accent else Color.White.copy(alpha = 0.75f), fontWeight = FontWeight.Bold,
             fontSize = 12.sp, maxLines = 1, modifier = Modifier.padding(horizontal = 6.dp).padding(bottom = 10.dp))
    }
}
