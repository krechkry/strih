package cz.krechler.bombocut.app

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat

/** Dark only, lime accent, like the iPhone app. */
@Composable
fun BombocutTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Theme.accent,
            onPrimary = Color.Black,
            background = Theme.bg,
            surface = Theme.panel,
            surfaceVariant = Theme.panel2,
            onBackground = Color.White,
            onSurface = Color.White,
        ),
        content = content,
    )
}

/** First in every full screen Dialog: it is a window of its own, and on a phone in light mode its clock and battery
 *  would be dark on our dark page. */
@Composable
fun LightBarIcons() {
    val view = LocalView.current
    SideEffect {
        (view.parent as? DialogWindowProvider)?.window?.let { w ->
            WindowCompat.getInsetsController(w, w.decorView).run { isAppearanceLightStatusBars = false; isAppearanceLightNavigationBars = false }
        }
    }
}
