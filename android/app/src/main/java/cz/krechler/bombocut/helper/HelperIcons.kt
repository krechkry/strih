// The iPhone's symbols named in the guides (HelperGuides, HelperKnowledge) as the Material icons Android has,
// where the app has the same tool, its own icon.
package cz.krechler.bombocut.helper

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.ui.graphics.vector.ImageVector

object HelperIcons {
    private val all: Map<String, ImageVector> by lazy {
        mapOf(
            "arrow.left.and.right" to Icons.Filled.SwapHoriz,
            "arrow.left.and.right.square" to Icons.Filled.SwapHoriz,
            "arrow.up.left.and.arrow.down.right" to Icons.Filled.OpenInFull,
            "arrow.uturn.backward" to Icons.AutoMirrored.Filled.Undo,
            "backward" to Icons.Filled.FastRewind,
            "camera.filters" to Icons.Filled.FilterVintage,
            "captions.bubble" to Icons.Filled.ClosedCaption,
            "captions.bubble.fill" to Icons.Filled.ClosedCaption,
            "chart.line.uptrend.xyaxis" to Icons.AutoMirrored.Filled.ShowChart,
            "checkmark" to Icons.Filled.Check,
            "circle.lefthalf.filled" to Icons.Filled.Contrast,
            "circle.righthalf.filled" to Icons.Filled.Contrast,
            "cpu" to Icons.Filled.Memory,
            "crop" to Icons.Filled.Crop,
            "dial.medium" to Icons.Filled.Tune,
            "diamond" to Icons.Filled.Diamond,
            "eye.slash" to Icons.Filled.VisibilityOff,
            "film" to Icons.Filled.Movie,
            "film.stack" to Icons.Filled.VideoLibrary,
            "gearshape" to Icons.Filled.Settings,
            "globe" to Icons.Filled.Language,
            "hand.draw" to Icons.Filled.Swipe,
            "hand.point.right" to Icons.AutoMirrored.Filled.ArrowForward,
            "hand.point.up.left" to Icons.Filled.TouchApp,
            "hand.tap" to Icons.Filled.TouchApp,
            "hand.tap.fill" to Icons.Filled.TouchApp,
            "hand.wave" to Icons.Filled.WavingHand,
            "hare" to Icons.Filled.Speed,
            "heart" to Icons.Filled.FavoriteBorder,
            "icloud" to Icons.Filled.CloudQueue,
            "internaldrive" to Icons.Filled.Storage,
            "lightbulb" to Icons.Outlined.Lightbulb,
            "magnifyingglass" to Icons.Filled.Search,
            "metronome" to Icons.Filled.Timer,
            "mic.fill" to Icons.Filled.Mic,
            "music.mic" to Icons.Filled.RecordVoiceOver,
            "music.note" to Icons.Filled.MusicNote,
            "music.note.list" to Icons.Filled.LibraryMusic,
            "pause.circle" to Icons.Filled.PauseCircleOutline,
            "photo.on.rectangle" to Icons.Filled.PhotoLibrary,
            "play.fill" to Icons.Filled.PlayArrow,
            "play.rectangle" to Icons.Filled.SmartDisplay,
            "plus" to Icons.Filled.Add,
            "plus.rectangle.on.rectangle" to Icons.Filled.LibraryAdd,
            "plus.square.on.square" to Icons.Filled.LibraryAdd,
            "point.topleft.down.to.point.bottomright.curvepath" to Icons.Filled.Timeline,
            "questionmark.bubble" to Icons.AutoMirrored.Filled.HelpOutline,
            "scissors" to Icons.Filled.ContentCut,
            "scope" to Icons.Filled.CenterFocusStrong,
            "slider.horizontal.3" to Icons.Filled.Tune,
            "slider.horizontal.below.rectangle" to Icons.Filled.Tune,
            "snowflake" to Icons.Filled.AcUnit,
            "sparkles" to Icons.Filled.AutoAwesome,
            "speaker.wave.2" to Icons.AutoMirrored.Filled.VolumeUp,
            "speedometer" to Icons.Filled.Speed,
            "square.and.arrow.up" to Icons.Filled.IosShare,
            "square.on.square.dashed" to Icons.Filled.ContentCopy,
            "sun.max" to Icons.Filled.WbSunny,
            "switch.2" to Icons.Filled.ToggleOn,
            "textformat" to Icons.Filled.TextFields,
            "timer" to Icons.Filled.Timer,
            "trash" to Icons.Filled.DeleteOutline,
            "viewfinder" to Icons.Filled.CenterFocusWeak,
            "wand.and.rays" to Icons.Filled.AutoFixHigh,
            "waveform.path" to Icons.Filled.GraphicEq,
            "waveform.path.badge.minus" to Icons.Filled.GraphicEq,
            "wrench.and.screwdriver" to Icons.Filled.Build,
        )
    }

    /** null: a symbol this list doesn't know (a test keeps it complete). */
    fun find(symbol: String): ImageVector? = all[symbol]
    fun of(symbol: String): ImageVector = all[symbol] ?: Icons.Filled.TouchApp
}
