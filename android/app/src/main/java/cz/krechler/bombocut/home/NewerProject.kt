// Port of Bombocut/Home/NewerProject.swift (iOS 1.5.2 41).
package cz.krechler.bombocut.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.editor.PreviewState
import cz.krechler.bombocut.editor.PreviewView
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore

/**
 * A project with something this version doesn't know (made in a newer BOMBOCUT, see ProjectFormat): it plays here, but
 * nothing on this screen changes it. Editing goes into a copy without the new parts. `editCopy` null: no new projects
 * (the free week is over).
 */
@Composable
fun NewerProjectView(project: Project, editCopy: (() -> Unit)?, close: () -> Unit) {
    BackHandler(onBack = close)
    val preview = remember(project.id) { PreviewState() }
    val shown = remember(project) { project.normalizeOverlays() }
    val total = shown.duration
    Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            IconButton(close, Modifier.size(44.dp)) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, loc("Back"), tint = Color.White) }
            Text(project.name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Column(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Outlined.Visibility, null, Modifier.size(18.dp), tint = Theme.accent)
                Text(loc("Made in a newer BOMBOCUT"), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 15.sp)
            }
            Text(loc("This project uses something this version doesn't know yet, so here you can only look at it. Update the app to edit it, or edit a copy without the new parts. The original stays as it is."),
                 color = Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Medium, fontSize = 13.sp, lineHeight = 18.sp)
        }
        Box(Modifier.fillMaxWidth().weight(1f).clip(RoundedCornerShape(6.dp))) {
            PreviewView(shown, preview, Modifier.fillMaxSize())
            Box(Modifier.fillMaxSize().clickable(interactionSource = null, indication = null, role = Role.Button,
                                                 onClickLabel = loc(if (preview.playing) "Pause" else "Play")) { preview.toggle() },
                contentAlignment = Alignment.Center) {
                if (!preview.playing) Box(Modifier.size(68.dp).background(Color.Black.copy(alpha = 0.55f), CircleShape), contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.PlayArrow, loc("Play"), Modifier.size(34.dp), tint = Color.White)
                }
            }
        }
        Column {
            Slider(preview.time.coerceIn(0.0, total).toFloat(), { preview.player?.pause(); preview.time = it.toDouble(); preview.seek(it.toDouble()) },
                   valueRange = 0f..maxOf(total, 0.1).toFloat(),
                   colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Theme.accent, inactiveTrackColor = Theme.panel2))
            Row {
                Text(Fmt.time(preview.time), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                Spacer(Modifier.weight(1f))
                Text(Fmt.time(total), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            }
        }
        if (editCopy != null) Box(
            Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(RoundedCornerShape(50)).background(Theme.accent)
                .clickable(role = Role.Button) { preview.player?.pause(); editCopy() }.padding(vertical = 12.dp),
            contentAlignment = Alignment.Center,
        ) { Text(loc("Edit a copy"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp, textAlign = TextAlign.Center) }
    }
}

/** A project file this version can't read at all: said on Home instead of vanishing. It and the videos it mentions stay
 *  until you delete it. */
@Composable
fun UnreadableRow(u: ProjectStore.Unreadable, delete: () -> Unit) {
    var asking by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(14.dp)).padding(10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(56.dp, 72.dp).background(Theme.panel2, RoundedCornerShape(8.dp)), contentAlignment = Alignment.Center) {
            Text("?", color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 20.sp)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(u.name ?: loc("Project"), color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(loc("This version can't open it. Update BOMBOCUT and look again. Until then the project and its videos stay here."), color = Theme.muted, fontSize = 13.sp, lineHeight = 17.sp)
        }
        IconButton({ asking = true }, Modifier.size(44.dp)) { Icon(Icons.Outlined.Delete, loc("Delete"), tint = Theme.muted) }
    }
    if (asking) AlertDialog(
        onDismissRequest = { asking = false },
        title = { Text(loc("Delete this project?")) },
        text = { Text(loc("It disappears forever, together with its imported videos. There is no trash bin. Your originals in the gallery stay.")) },
        confirmButton = { TextButton({ asking = false; delete() }) { Text(loc("Delete forever"), color = Color(0xFFFF453A)) } },
        dismissButton = { TextButton({ asking = false }) { Text(loc("Cancel")) } },
    )
}
