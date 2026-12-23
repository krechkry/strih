package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme

/** Double tap on a slider: back to its default (iOS doubleTapReset); the panel around it provides it. */
val LocalSliderReset = androidx.compose.runtime.compositionLocalOf<(() -> Unit)?> { null }

/** The value is keyframed at the playhead: the handle is lime inside (iOS BSlider.keyed). */
val LocalSliderKeyed = androidx.compose.runtime.compositionLocalOf { false }

/** The sliders in `content` go back to their default on a double tap (iOS `.doubleTapReset`). */
@Composable
fun SliderReset(reset: () -> Unit, content: @Composable () -> Unit) =
    androidx.compose.runtime.CompositionLocalProvider(LocalSliderReset provides reset, content = content)

/** Double tap on a value's number: back to its default (iOS `.doubleTapNumberReset`). */
@Composable
fun Modifier.doubleTapNumberReset(reset: () -> Unit): Modifier {
    val now by rememberUpdatedState(reset)
    return pointerInput(Unit) { detectTapGestures(onDoubleTap = { now() }) }
}

/**
 * The app's slider, a copy of iOS `BSlider.swift`: a round white handle (28) with a soft shadow on a thin
 * track (4, white 16 %) filled with the accent up to the handle. Material's slider draws a line handle instead.
 * Dragging is relative like on iOS: a touch never makes the value jump, only sideways movement changes it,
 * and an up / down swipe is left to the panel so it still scrolls.
 */
@Composable
fun RoundSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier,
    valueRange: ClosedFloatingPointRange<Float> = 0f..1f,
    onValueChangeFinished: () -> Unit = {},
    color: Color = Theme.accent,
    enabled: Boolean = true,
    /** A track that shows what each position gives (a color slider's hues), 8 high, instead of the fill (iOS track). */
    trackColors: List<Color>? = null,
) {
    val change by rememberUpdatedState(onValueChange)
    val finished by rememberUpdatedState(onValueChangeFinished)
    val current by rememberUpdatedState(value)
    val range by rememberUpdatedState(valueRange)
    var editing by remember { mutableStateOf(false) }
    val reset by rememberUpdatedState(LocalSliderReset.current)
    val keyed = LocalSliderKeyed.current
    // turned off while a finger is on it: the edit ends like a lift (one undo step, the live preview stops)
    androidx.compose.runtime.LaunchedEffect(enabled) { if (!enabled && editing) { editing = false; finished() } }
    val span = maxOf(valueRange.endInclusive - valueRange.start, 1e-9f)
    val f = ((value.coerceIn(valueRange.start, valueRange.endInclusive) - valueRange.start) / span).coerceIn(0f, 1f)

    Box(
        modifier
            .fillMaxWidth()
            .height(34.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .semantics {
                progressBarRangeInfo = ProgressBarRangeInfo(value, valueRange)
                if (enabled) setProgress { v -> change(v.coerceIn(range.start, range.endInclusive)); finished(); true }
                else disabled()
            }
            // a double tap resets it (when the panel says to what)
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                detectTapGestures(onDoubleTap = { reset?.invoke() })
            }
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                var start = 0f
                var moved = 0f
                detectHorizontalDragGestures(
                    // a value outside the range (an old project, a typed-in number) starts from the nearest end
                    onDragStart = { start = current.coerceIn(range.start, range.endInclusive); moved = 0f; editing = true },
                    onDragEnd = { editing = false; finished() },
                    onDragCancel = { editing = false; finished() },
                ) { ch, dx ->
                    ch.consume()
                    moved += dx
                    val thumb = 28.dp.toPx()
                    val w = maxOf(1f, size.width - thumb)
                    val s = maxOf(range.endInclusive - range.start, 1e-9f)
                    change((start + moved / w * s).coerceIn(range.start, range.endInclusive))
                }
            },
    ) {
        Canvas(Modifier.fillMaxWidth().height(34.dp)) {
            val thumb = 28.dp.toPx() * (if (editing) 1.08f else 1f)
            val base = 28.dp.toPx()
            val w = maxOf(1f, size.width - base)
            val cy = size.height / 2
            val x = base / 2 + f * w
            val th = 4.dp.toPx()
            if (trackColors != null && trackColors.size >= 2) {
                val tt = 8.dp.toPx()
                drawRoundRect(androidx.compose.ui.graphics.Brush.horizontalGradient(trackColors, startX = base / 2, endX = base / 2 + w),
                              Offset(base / 2, cy - tt / 2), Size(w, tt), CornerRadius(tt / 2))
            } else drawRoundRect(Color.White.copy(alpha = 0.16f), Offset(base / 2, cy - th / 2), Size(w, th), CornerRadius(th / 2))
            if (trackColors == null && x > base / 2) drawRoundRect(color, Offset(base / 2, cy - th / 2), Size(x - base / 2, th), CornerRadius(th / 2))
            // soft shadow under the handle, like iOS (black 25 %, radius 3, y 1)
            for (i in 3 downTo 1) {
                drawCircle(Color.Black.copy(alpha = 0.07f), radius = thumb / 2 + i.dp.toPx(), center = Offset(x, cy + 1.dp.toPx()))
            }
            drawCircle(Color.White, radius = thumb / 2, center = Offset(x, cy))
            if (keyed) drawCircle(Theme.accent, radius = thumb / 2 - 4.dp.toPx(), center = Offset(x, cy))
        }
    }
}
