package cz.krechler.bombocut.editor

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.*
import androidx.compose.ui.graphics.vector.ImageVector

/** iOS SF Symbols by name as Material icons (the sound library's manifest names its icons that way). A symbol that isn't
 *  here falls back: the subtype's to its category's, that one to a wave or a note. */
object SymbolIcons {
    fun has(name: String): Boolean = name in table
    fun of(name: String): ImageVector = table[name]?.invoke() ?: Icons.Filled.GraphicEq

    val table: Map<String, () -> ImageVector> = mapOf(
        "wind" to { Icons.Filled.Air },
        "hare.fill" to { Icons.Filled.CrueltyFree },
        "tortoise.fill" to { Icons.Filled.SlowMotionVideo },
        "arrow.left.arrow.right" to { Icons.Filled.SwapHoriz },
        "arrow.up.and.down" to { Icons.Filled.SwapVert },
        "arrow.up.right" to { Icons.Filled.NorthEast },
        "arrow.down.right" to { Icons.Filled.SouthEast },
        "burst.fill" to { Icons.Filled.Flare },
        "bolt.fill" to { Icons.Filled.Bolt },
        "bolt.horizontal.fill" to { Icons.Filled.ElectricBolt },
        "hand.tap.fill" to { Icons.Filled.TouchApp },
        "cursorarrow.click" to { Icons.Filled.AdsClick },
        "circle.circle" to { Icons.Filled.RadioButtonChecked },
        "bubbles.and.sparkles.fill" to { Icons.Filled.BubbleChart },
        "bell.fill" to { Icons.Filled.Notifications },
        "keyboard.fill" to { Icons.Filled.Keyboard },
        "gearshape.fill" to { Icons.Filled.Settings },
        "camera.fill" to { Icons.Filled.PhotoCamera },
        "lightswitch.on.fill" to { Icons.Filled.ToggleOn },
        "car.fill" to { Icons.Filled.DirectionsCar },
        "door.left.hand.open" to { Icons.Filled.MeetingRoom },
        "zipper.page" to { Icons.Filled.FolderZip },
        "clock.fill" to { Icons.Filled.WatchLater },
        "film.fill" to { Icons.Filled.Theaters },
        "speaker.wave.3.fill" to { Icons.AutoMirrored.Filled.VolumeUp },
        "waveform" to { Icons.Filled.GraphicEq },
        "waveform.path" to { Icons.Filled.Waves },
        "waveform.path.ecg" to { Icons.Filled.MonitorHeart },
        "exclamationmark.triangle.fill" to { Icons.Filled.Warning },
        "flame.fill" to { Icons.Filled.LocalFireDepartment },
        "theatermasks.fill" to { Icons.Filled.TheaterComedy },
        "sparkles" to { Icons.Filled.AutoAwesome },
        "hand.thumbsdown.fill" to { Icons.Filled.ThumbDown },
        "opticaldisc.fill" to { Icons.Filled.Album },
        "music.quarternote.3" to { Icons.AutoMirrored.Filled.QueueMusic },
        "tv" to { Icons.Filled.Tv },
        "recordingtape" to { Icons.Filled.Voicemail },
        "gamecontroller.fill" to { Icons.Filled.SportsEsports },
        "person.2.fill" to { Icons.Filled.People },
        "person.3.fill" to { Icons.Filled.Groups },
        "face.smiling" to { Icons.Filled.Mood },
        "hands.clap.fill" to { Icons.Filled.SignLanguage },
        "star.bubble.fill" to { Icons.Filled.Reviews },
        "lungs.fill" to { Icons.Filled.Masks },
        "leaf.fill" to { Icons.Filled.Eco },
        "building.2.fill" to { Icons.Filled.LocationCity },
        "tree.fill" to { Icons.Filled.Park },
        "cloud.rain.fill" to { Icons.Filled.WaterDrop },
        "desktopcomputer" to { Icons.Filled.DesktopWindows },
        "briefcase.fill" to { Icons.Filled.BusinessCenter },
        "star.fill" to { Icons.Filled.Star },
        "headphones" to { Icons.Filled.Headphones },
        "hifispeaker.fill" to { Icons.Filled.Speaker },
        "cup.and.saucer.fill" to { Icons.Filled.LocalCafe },
        "guitars.fill" to { Icons.Filled.LibraryMusic },
        "hammer.fill" to { Icons.Filled.Hardware },
        "music.mic" to { Icons.Filled.MicExternalOn },
        "figure.dance" to { Icons.Filled.Nightlife },
        "music.note" to { Icons.Filled.MusicNote },
        "moon.stars.fill" to { Icons.Filled.NightsStay },
        "pianokeys" to { Icons.Filled.Piano },
        "heart.fill" to { Icons.Filled.Favorite },
        "phone.fill" to { Icons.Filled.Phone },
        "airplane" to { Icons.Filled.Flight },
        "drop.fill" to { Icons.Filled.WaterDrop },
        "pawprint.fill" to { Icons.Filled.Pets },
        "party.popper.fill" to { Icons.Filled.Celebration },
        "gift.fill" to { Icons.Filled.CardGiftcard },
    )
}
