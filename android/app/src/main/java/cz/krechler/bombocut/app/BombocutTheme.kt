package cz.krechler.bombocut.app

import android.content.res.AssetManager
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp

/**
 * The app's own font. iOS uses the system SF Pro, which may not ship on Android (Apple's license), so Android uses
 * Inter (SIL OFL), the closest free one: the variable Inter.ttf the app already carries for captions
 * (Bombocut/Fonts, assets/fonts), every weight from one file.
 */
@OptIn(ExperimentalTextApi::class)
fun interFamily(assets: AssetManager): FontFamily {
    val weights = listOf(FontWeight.Light, FontWeight.Normal, FontWeight.Medium, FontWeight.SemiBold,
                         FontWeight.Bold, FontWeight.ExtraBold, FontWeight.Black)
    return FontFamily(weights.flatMap { w ->
        listOf(
            Font("fonts/Inter.ttf", assets, w, FontStyle.Normal, FontVariation.Settings(FontVariation.weight(w.weight))),
            Font("fonts/Inter-Italic.ttf", assets, w, FontStyle.Italic, FontVariation.Settings(FontVariation.weight(w.weight))),
        )
    })
}

/**
 * The iOS text styles (Dynamic Type at the default size) in Material's slots, so a plain Text looks like iOS body
 * text. Inter runs a little wider than SF Pro, so it gets SF's slightly tight tracking.
 */
private fun iosTypography(f: FontFamily): Typography {
    fun s(size: Int, weight: FontWeight, line: Int) =
        TextStyle(fontFamily = f, fontSize = size.sp, fontWeight = weight, lineHeight = line.sp, letterSpacing = (-0.01).em)
    return Typography(
        displayLarge = s(34, FontWeight.Bold, 41),       // largeTitle (bold, like the home title)
        displayMedium = s(28, FontWeight.Bold, 34),      // title
        displaySmall = s(22, FontWeight.Bold, 28),       // title2
        headlineLarge = s(28, FontWeight.Bold, 34),
        headlineMedium = s(22, FontWeight.Bold, 28),
        headlineSmall = s(20, FontWeight.Bold, 25),      // title3
        titleLarge = s(20, FontWeight.Bold, 25),
        titleMedium = s(17, FontWeight.SemiBold, 22),    // headline
        titleSmall = s(15, FontWeight.SemiBold, 20),     // subheadline
        bodyLarge = s(16, FontWeight.Normal, 21),        // body (a hair smaller: Android text runs bigger)
        bodyMedium = s(15, FontWeight.Normal, 20),       // subheadline
        bodySmall = s(13, FontWeight.Normal, 18),        // footnote
        labelLarge = s(15, FontWeight.SemiBold, 20),     // buttons
        labelMedium = s(12, FontWeight.SemiBold, 16),    // caption
        labelSmall = s(11, FontWeight.SemiBold, 13),     // caption2
    )
}

/** Dark only, lime accent, Inter, like the iPhone app. */
@Composable
fun BombocutTheme(content: @Composable () -> Unit) {
    val assets = LocalContext.current.applicationContext.assets
    val typography = remember(assets) { iosTypography(interFamily(assets)) }
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Theme.accent,
            onPrimary = Color.Black,
            background = Theme.bg,
            surface = Theme.panel,
            surfaceVariant = Theme.panel2,
            surfaceContainer = Theme.panel,
            surfaceContainerHigh = Theme.panel2,
            surfaceContainerHighest = Theme.panel2,
            surfaceContainerLow = Theme.panel,
            onBackground = Color.White,
            onSurface = Color.White,
            onSurfaceVariant = Theme.muted,
            secondaryContainer = Theme.panel2,
            onSecondaryContainer = Color.White,
            outline = Color.White.copy(alpha = 0.16f),
            outlineVariant = Theme.line,
        ),
        typography = typography,
        content = content,
    )
}
