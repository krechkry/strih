// Ported from Bombocut/Editor/SoundLibrarySheet.swift (iOS 3e9075e8): Sound library (Bombo Library), free music and
// sound effects, CC0 or public domain, so they stay in the export. Tabs Music / Sound effects / Liked, categories,
// search. Tap a row to hear it, + puts it at the playhead as a normal sound, the heart keeps it in Liked, (i) shows
// the license. The starter set is in the app; the rest downloads once and then works offline.
package cz.krechler.bombocut.editor

import android.media.MediaPlayer
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.LibraryItem
import cz.krechler.bombocut.engine.LibraryLists
import cz.krechler.bombocut.engine.LibraryLists.Tab
import cz.krechler.bombocut.engine.SoundLibrary
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.util.UUID

/** The whole screen (iOS presents it as a sheet over the editor). */
@Composable
fun SoundLibrarySheet(model: EditorModel, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var tab by remember { mutableStateOf(Tab.music) }
    var category by remember { mutableStateOf<String?>(null) }
    var search by remember { mutableStateOf("") }
    var playingID by remember { mutableStateOf<String?>(null) }
    var loadingID by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<LibraryItem?>(null) }
    val player = remember { arrayOfNulls<MediaPlayer>(1) }
    var job by remember { mutableStateOf<Job?>(null) }

    fun stop() { player[0]?.release(); player[0] = null; playingID = null }
    LaunchedEffect(Unit) { SoundLibrary.load(context); SoundLibrary.refresh(context) }
    DisposableEffect(Unit) { onDispose { stop() } }

    fun preview(item: LibraryItem) {
        if (playingID == item.id) { stop(); return }
        stop(); error = null; loadingID = item.id
        job?.cancel()
        job = scope.launch {
            try {
                val f = SoundLibrary.file(context, item)
                if (loadingID != item.id) return@launch   // another row was tapped meanwhile
                player[0] = MediaPlayer().apply {
                    setDataSource(f.path); prepare(); start()
                    setOnCompletionListener { if (playingID == item.id) stop() }
                }
                playingID = item.id
            } catch (e: kotlinx.coroutines.CancellationException) { throw e
            } catch (e: Exception) { error = e.message
            } finally { if (loadingID == item.id) loadingID = null }
        }
    }

    fun add(item: LibraryItem) {
        stop(); error = null; loadingID = item.id
        scope.launch {
            try {
                // copied into the project like any file, so it's a normal sound (Volume, Fades, Split, Speed) and exports
                val src = SoundLibrary.file(context, item)
                Paths.ensure()
                val dst = Paths.mediaFile(UUID.randomUUID().toString().uppercase() + ".m4a")
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { src.copyTo(dst) }
                val len = SoundImport.length(dst) ?: item.duration
                model.addSound(dst.name, item.title, len)
                close()
            } catch (e: kotlinx.coroutines.CancellationException) { throw e
            } catch (e: Exception) { error = e.message
            } finally { loadingID = null }
        }
    }

    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding().navigationBarsPadding().padding(horizontal = 16.dp)) {
        Box(Modifier.fillMaxWidth().height(52.dp)) {
            Text(loc("Close"), color = Theme.accent, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.align(Alignment.CenterStart).clickable { stop(); close() }.padding(vertical = 8.dp))
            Text(loc("Sound library"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp, modifier = Modifier.align(Alignment.Center))
        }
        // segmented: Music / Sound effects / Liked
        Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(9.dp)).padding(2.dp)) {
            for (t in Tab.entries) {
                val on = t == tab
                Box(Modifier.weight(1f).height(32.dp).background(if (on) Color(0xFF5A5A5E) else Color.Transparent, RoundedCornerShape(7.dp))
                        .clickable { tab = t; category = null }, contentAlignment = Alignment.Center) {
                    Text(loc(t.title), color = Color.White, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal, fontSize = 13.sp, maxLines = 1)
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(Modifier.fillMaxWidth().height(40.dp).background(Theme.panel2, RoundedCornerShape(10.dp)).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.Search, null, tint = Theme.muted, modifier = Modifier.size(18.dp))
            Box(Modifier.weight(1f)) {
                if (search.isEmpty()) Text(loc("Search sounds"), color = Theme.muted)
                BasicTextField(search, { search = it }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 16.sp),
                    cursorBrush = SolidColor(Theme.accent), modifier = Modifier.fillMaxWidth())
            }
            if (search.isNotEmpty()) Text("✕", color = Theme.muted, modifier = Modifier.clickable { search = "" })
        }
        Spacer(Modifier.height(10.dp))
        if (tab != Tab.liked) {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (c in listOf<String?>(null) + LibraryLists.categories(SoundLibrary.items, SoundLibrary.liked, tab)) {
                    val on = category == c
                    Text(loc(c ?: "All"), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp,
                         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                             .clickable { category = c }.padding(horizontal = 12.dp, vertical = 6.dp))
                }
            }
            Spacer(Modifier.height(10.dp))
        }
        error?.let { Text(it, color = Color(0xFFFF9F0A), fontSize = 13.sp, fontWeight = FontWeight.SemiBold); Spacer(Modifier.height(8.dp)) }
        val list = LibraryLists.list(SoundLibrary.items, SoundLibrary.liked, tab, category, search) { loc(it) }
        if (list.isEmpty()) {
            Text(loc(if (tab == Tab.liked) "Tap the heart on a sound to keep it here." else "Nothing found."),
                 color = Theme.muted, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 12.dp))
            if (!SoundLibrary.online && tab != Tab.liked)
                Text(loc("Only the sounds inside the app for now. Connect to the internet for the whole library."),
                     color = Theme.muted, fontSize = 13.sp, modifier = Modifier.padding(top = 8.dp))
        } else LazyColumn(Modifier.fillMaxWidth().weight(1f)) {
            items(list, key = { it.id }) { item ->
                LibraryRow(item, playing = playingID == item.id,
                    busy = loadingID == item.id || item.id in SoundLibrary.downloading,
                    local = SoundLibrary.isLocal(context, item),
                    preview = { preview(item) }, info = { info = item }, add = { add(item) })
            }
            item {
                Text(loc("Every sound here is CC0 or public domain: it can stay in your video, no credits needed."),
                     color = Theme.muted, fontSize = 12.sp, modifier = Modifier.padding(vertical = 16.dp))
            }
        }
    }
    info?.let { item ->
        androidx.compose.ui.window.Dialog({ info = null }) { LibraryInfo(item) }
    }
}

@Composable
private fun LibraryRow(item: LibraryItem, playing: Boolean, busy: Boolean, local: Boolean,
                       preview: () -> Unit, info: () -> Unit, add: () -> Unit) {
    val liked = SoundLibrary.isLiked(item)
    Column {
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(Modifier.weight(1f).clickable(onClick = preview).semantics { contentDescription = item.title },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.size(38.dp).background(Theme.panel2, RoundedCornerShape(8.dp)), contentAlignment = Alignment.Center) {
                    if (busy) CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(16.dp))
                    else Icon(if (playing) Icons.Filled.Stop else Icons.Filled.PlayArrow, loc(if (playing) "Stops the preview" else "Plays a preview"),
                              tint = if (playing) Theme.accent else Color.White, modifier = Modifier.size(18.dp))
                }
                Column(Modifier.weight(1f)) {
                    Text(item.title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("${loc(item.category)} · ${LibraryLists.length(item.duration)}", color = Theme.muted, fontSize = 12.sp)
                        if (!local) Icon(Icons.Filled.CloudDownload, loc("Not downloaded"), tint = Theme.muted, modifier = Modifier.size(13.dp))
                    }
                    if (item.mayGetFlagged)
                        Text("⚠ " + loc("Platforms may flag it by mistake"), color = Color(0xFFFF9F0A), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            Icon(Icons.Outlined.Info, loc("License"), tint = Theme.muted, modifier = Modifier.size(32.dp, 40.dp).clickable(onClick = info).padding(6.dp))
            Icon(if (liked) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, loc(if (liked) "Unlike" else "Like"),
                 tint = if (liked) Theme.accent else Color.White,
                 modifier = Modifier.size(36.dp, 40.dp).clickable { SoundLibrary.toggleLike(item) }.padding(7.dp))
            Icon(Icons.Filled.AddCircle, loc("Add at the playhead"), tint = Theme.accent,
                 modifier = Modifier.size(40.dp).clickable(enabled = !busy, onClick = add).padding(4.dp))
        }
        HorizontalDivider(color = Theme.line, thickness = 1.dp)
    }
}

/** Where a library sound comes from: license, author, source page. */
@Composable
private fun LibraryInfo(item: LibraryItem) {
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    Column(Modifier.fillMaxWidth().background(Theme.bg, RoundedCornerShape(16.dp)).padding(20.dp),
           verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(item.title, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
        @Composable fun line(label: String, value: String) = Row {
            Text(loc(label), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, modifier = Modifier.width(90.dp))
            Text(value, color = Color.White, fontSize = 14.sp)
        }
        line("License", item.licenseName)
        line("Author", item.author)
        item.pack?.let { line("Pack", it) }
        item.checked?.let { line("Checked", it) }
        Text(loc("Source page"), color = Theme.accent, fontWeight = FontWeight.SemiBold, fontSize = 14.sp,
             modifier = Modifier.clickable { runCatching { uri.openUri(item.source) } })
        if (item.mayGetFlagged)
            Text(loc("This piece is public domain, so you may use it. Famous classical music is still sometimes flagged by platform bots (Content ID and similar) by mistake; you can dispute such a claim."),
                 color = Color(0xFFFF9F0A), fontSize = 13.sp)
        Text(loc("CC0 and public domain: free to use in your videos, also commercially, no credits needed."), color = Theme.muted, fontSize = 13.sp)
    }
}
