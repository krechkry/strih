// Ported from Bombocut/Editor/SoundLibrarySheet.swift (iOS 1.5 04): Sound library (Bombo Library), free music and sound
// effects, CC0 or public domain, so they stay in the export. A big window over the editor: Music / Sound effects
// switch, search, the heart filter for liked sounds, categories with icons (an overview of tiles first, then the sounds
// grouped by subtype). Tap a row to hear it (that downloads only that one file and keeps it for offline), + puts it at
// the playhead as a normal sound.
package cz.krechler.bombocut.editor

import android.media.MediaPlayer
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.Warning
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.LibraryBook
import cz.krechler.bombocut.engine.LibraryBook.Tab
import cz.krechler.bombocut.engine.LibraryItem
import cz.krechler.bombocut.engine.SoundLibrary
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.util.UUID

private val orange = Color(0xFFFF9F0A)

/** The whole screen (iOS presents it as a big sheet over the editor). */
@Composable
fun SoundLibrarySheet(model: EditorModel, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val library = remember { SoundLibrary.book(context) }
    // remembered like iOS (@AppStorage soundLibrary.tab)
    var tab by remember { mutableStateOf(if (Defaults.store.string("soundLibrary.tab") == Tab.music.name) Tab.music else Tab.sfx) }
    var category by remember { mutableStateOf<String?>(null) }
    var likedOnly by remember { mutableStateOf(false) }
    var search by remember { mutableStateOf("") }
    var playingID by remember { mutableStateOf<String?>(null) }
    var loadingID by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<LibraryItem?>(null) }
    val player = remember { arrayOfNulls<MediaPlayer>(1) }
    var job by remember { mutableStateOf<Job?>(null) }

    fun stop() { player[0]?.release(); player[0] = null; playingID = null }
    LaunchedEffect(Unit) { SoundLibrary.refresh(context) }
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
                model.addSound(dst.name, item.displayTitle, len)
                close()
            } catch (e: kotlinx.coroutines.CancellationException) { throw e
            } catch (e: Exception) { error = e.message
            } finally { loadingID = null }
        }
    }

    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding().navigationBarsPadding().padding(start = 16.dp, end = 16.dp, top = 10.dp),
           verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Sound library"), color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp, modifier = Modifier.weight(1f))
            Box(Modifier.size(32.dp).clip(CircleShape).background(Color(0.82f, 0.82f, 0.82f)).clickable { stop(); close() }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Check, loc("Close"), tint = Theme.bg, modifier = Modifier.size(20.dp))
            }
        }
        // Music or sound effects: two big halves, so it's always clear which library you are in
        Row(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(12.dp)).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for ((t, icon) in listOf(Tab.music to "music.note", Tab.sfx to "waveform")) {
                val on = tab == t
                Row(Modifier.weight(1f).height(38.dp).clip(RoundedCornerShape(9.dp)).background(if (on) Theme.accent else Color.Transparent)
                        .clickable { if (!on) { tab = t; Defaults.store.set("soundLibrary.tab", t.name); category = null } }.semantics { selected = on },
                    horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    val ink = if (on) Color.Black else Color.White.copy(alpha = 0.85f)
                    Icon(SymbolIcons.of(icon), null, tint = ink, modifier = Modifier.size(17.dp))
                    Text(loc(t.title), color = ink, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1, modifier = Modifier.padding(start = 6.dp))
                }
            }
        }
        Row(Modifier.fillMaxWidth().height(40.dp).background(Theme.panel2, RoundedCornerShape(10.dp)).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.Search, null, tint = Theme.muted, modifier = Modifier.size(18.dp))
            Box(Modifier.weight(1f)) {
                if (search.isEmpty()) Text(loc("Search sounds"), color = Theme.muted)
                BasicTextField(search, { search = it }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 16.sp),
                    cursorBrush = SolidColor(Theme.accent), modifier = Modifier.fillMaxWidth())
            }
            if (search.isNotEmpty()) Icon(Icons.Filled.Cancel, loc("Cancel"), tint = Theme.muted, modifier = Modifier.size(20.dp).clickable { search = "" })
        }
        // the heart (only liked sounds), All (the overview), then the categories with their icons
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Chip(likedOnly, if (likedOnly) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, null, 17.dp, loc("Liked")) { likedOnly = !likedOnly }
            Chip(category == null, null, loc("All")) { category = null }
            for (c in library.categories(tab)) Chip(category == c, SymbolIcons.of(library.icon(c, SymbolIcons::has)), library.categoryName(c)) { category = c }
        }
        error?.let { Text(it, color = orange, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }

        val shownCategories = library.categories(tab)
        if (category == null && search.isEmpty() && !likedOnly && shownCategories.isNotEmpty()) {
            // the first look: one tile per category, its icon, name, how many sounds and its subtypes
            LazyVerticalGrid(GridCells.Adaptive(160.dp), Modifier.fillMaxWidth().weight(1f), contentPadding = PaddingValues(bottom = 24.dp),
                             horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(shownCategories, key = { it }) { c ->
                    val subs = library.category(c)?.subtypes?.map { it.displayName } ?: emptyList()
                    val n = locf("Sounds: %lld", library.list(tab, c, "").size)
                    Column(Modifier.fillMaxWidth().heightIn(min = 128.dp).clip(RoundedCornerShape(14.dp)).background(Theme.panel2)
                               .clickable { category = c }.padding(12.dp),
                           verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Icon(SymbolIcons.of(library.icon(c, SymbolIcons::has)), null, tint = Theme.accent, modifier = Modifier.size(28.dp))
                        Text(library.categoryName(c), color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 15.sp, lineHeight = 19.sp, maxLines = 2)
                        Text(if (subs.isEmpty()) n else n + " · " + subs.joinToString(", "), color = Theme.muted, fontWeight = FontWeight.SemiBold,
                             fontSize = 11.sp, lineHeight = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            return@Column
        }
        val list = library.list(tab, category, search, likedOnly)
        val gone = if (likedOnly && search.isEmpty() && category == null) library.goneLiked else emptyList()
        if (list.isEmpty() && gone.isEmpty()) {
            Text(loc(if (likedOnly) "Tap the heart on a sound to keep it here." else "Nothing found."),
                 color = Theme.muted, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 12.dp))
            if (!SoundLibrary.online && !likedOnly)
                Text(loc("Only the sounds inside the app for now. Connect to the internet for the whole library."),
                     color = Theme.muted, fontSize = 13.sp)
            return@Column
        }
        @Composable fun row(item: LibraryItem) = LibraryRow(library, item, playing = playingID == item.id,
            busy = loadingID == item.id || item.id in SoundLibrary.downloading,
            local = SoundLibrary.isLocal(context, item),
            preview = { preview(item) }, info = { info = item }, add = { add(item) })
        LazyColumn(Modifier.fillMaxWidth().weight(1f)) {
            if (likedOnly) {
                items(list, key = { it.id }) { row(it) }
                items(gone, key = { "gone|" + it.first }) { (id, title) -> GoneRow(title) { library.forget(id) } }
            } else library.sections(list, category).forEachIndexed { n, s ->
                s.title?.let { t ->
                    item(key = "section|$n") {
                        Row(Modifier.padding(top = 14.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            // the subtype's icon inside a category, the category's in a search
                            val first = s.items[0]; val sub = first.subtype
                            val icon = if (category != null && sub != null) library.icon(first.category, sub, SymbolIcons::has)
                                       else library.icon(first.category, SymbolIcons::has)
                            icon?.let { Icon(SymbolIcons.of(it), null, tint = Theme.accent, modifier = Modifier.size(14.dp)) }
                            Text(t.uppercase(), color = Theme.muted, fontWeight = FontWeight.ExtraBold, fontSize = 12.sp)
                        }
                    }
                }
                items(s.items, key = { it.id }) { row(it) }
            }
            item(key = "footer") {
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
private fun Chip(on: Boolean, icon: androidx.compose.ui.graphics.vector.ImageVector?, text: String?, iconSize: androidx.compose.ui.unit.Dp = 14.dp,
                 label: String? = null, tap: () -> Unit) {
    val ink = if (on) Color.Black else Color.White
    Row(Modifier.height(30.dp).clip(RoundedCornerShape(50)).background(if (on) Theme.accent else Theme.panel2).clickable(onClick = tap)
            .semantics { selected = on }.padding(horizontal = 11.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        icon?.let { Icon(it, label, tint = ink, modifier = Modifier.size(iconSize)) }
        text?.let { Text(it, color = ink, fontWeight = FontWeight.Bold, fontSize = 13.sp, maxLines = 1) }
    }
}

@Composable
private fun LibraryRow(library: LibraryBook, item: LibraryItem, playing: Boolean, busy: Boolean, local: Boolean,
                       preview: () -> Unit, info: () -> Unit, add: () -> Unit) {
    val liked = library.isLiked(item)
    Column {
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(Modifier.weight(1f).clickable(onClickLabel = loc(if (playing) "Stops the preview" else "Plays a preview"), onClick = preview)
                    .semantics { contentDescription = item.displayTitle },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.size(41.dp)) {
                    Box(Modifier.size(38.dp).background(Theme.panel2, RoundedCornerShape(8.dp)), contentAlignment = Alignment.Center) {
                        if (busy) CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(16.dp))
                        else Icon(if (playing) Icons.Filled.Stop else SymbolIcons.of(library.icon(item, SymbolIcons::has)), null,
                                  tint = if (playing) Theme.accent else Color.White, modifier = Modifier.size(20.dp))
                    }
                    if (!busy && !playing) Box(Modifier.align(Alignment.BottomEnd).size(14.dp).background(Theme.accent, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Filled.PlayArrow, null, tint = Color.Black, modifier = Modifier.size(11.dp))
                    }
                }
                Column(Modifier.weight(1f)) {
                    Text(item.displayTitle, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("${library.subtypeName(item) ?: library.categoryName(item.category)} · ${LibraryBook.length(item.duration)}",
                             color = Theme.muted, fontSize = 12.sp)
                        if (!local) Icon(Icons.Filled.CloudDownload, loc("Not downloaded"), tint = Theme.muted, modifier = Modifier.size(13.dp))
                    }
                    if (item.mayGetFlagged) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        Icon(Icons.Filled.Warning, null, tint = orange, modifier = Modifier.size(12.dp))
                        Text(loc("Platforms may flag it by mistake"), color = orange, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            Icon(Icons.Outlined.Info, loc("License"), tint = Theme.muted, modifier = Modifier.size(32.dp, 40.dp).clickable(onClick = info).padding(6.dp))
            Icon(if (liked) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, loc(if (liked) "Unlike" else "Like"),
                 tint = if (liked) Theme.accent else Color.White,
                 modifier = Modifier.size(36.dp, 40.dp).clickable { library.toggleLike(item) }.padding(7.dp))
            Icon(Icons.Filled.AddCircle, loc("Add at the playhead"), tint = Theme.accent,
                 modifier = Modifier.size(40.dp).clickable(enabled = !busy, onClick = add).padding(4.dp))
        }
        HorizontalDivider(color = Theme.line, thickness = 1.dp)
    }
}

/** A liked sound that left the library: named, can't be played or added, the heart takes it away. */
@Composable
private fun GoneRow(title: String?, forget: () -> Unit) {
    Column {
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(38.dp).background(Theme.panel2, RoundedCornerShape(8.dp)), contentAlignment = Alignment.Center) {
                Icon(Icons.AutoMirrored.Filled.VolumeOff, null, tint = Theme.muted, modifier = Modifier.size(18.dp))
            }
            Column(Modifier.weight(1f)) {
                Text(title ?: loc("Sound"), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(loc("No longer in the library"), color = Theme.muted, fontSize = 12.sp)
            }
            Icon(Icons.Filled.Favorite, loc("Unlike"), tint = Theme.muted,
                 modifier = Modifier.size(36.dp, 40.dp).clickable(onClick = forget).padding(7.dp))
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
        Text(item.displayTitle, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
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
