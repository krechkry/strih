// Port of Bombocut/Editor/FiltersSheet.swift and the filter setters of EditorModel.swift (iOS 1.3.2): filters for the
// selected clip or video layer, tiles showing the frame at the playhead with each look. Tap applies a filter (tap the
// one you have to take it off, double tap it to like it), the sliders button on it opens its menu (strength; Remove
// LUT / Delete filter). Top row: Mine, Liked, All, Apple Log, your categories, Import (.cube LUTs; new ones ask which
// category they go in). Android: hold a filter for its menu (Liked, move it to a category) instead of dragging it.
// Not yet: the film effect sliders of a filter (grain, vignette, halation are not drawn on Android yet), a saved
// filter's own sliders, Pick clips, filters on pictures and adjustment layers.
@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package cz.krechler.bombocut.editor

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.ClipColor
import cz.krechler.bombocut.engine.FilterRenderer
import cz.krechler.bombocut.engine.LookColor
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterDef
import cz.krechler.bombocut.model.FilterFolders
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.MyFilterStore
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

// MARK: The filter setters (EditorModel.swift "Filters")

/** Filters work on the selected clip, video layer or picture (adjustment layers: not drawn on Android yet). */
val EditorModel.filterTarget: Boolean
    get() {
        val o = selectedOverlay
<<<<<<< HEAD
        if (selectedOverlayID != null) return o?.kind is OverlayKind.Video
        return selectedIndex != null || selectedStack != null
=======
        if (selectedOverlayID != null) return o?.kind is OverlayKind.Video || o?.kind is OverlayKind.Image
        return selectedIndex != null
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    }

val EditorModel.editedFilter: LookFilter?
    get() {
<<<<<<< HEAD
        if (selectedOverlayID != null) return selectedOverlay?.takeIf { it.kind is OverlayKind.Video }?.filter
        selectedStack?.let { return it.filter }
=======
        if (selectedOverlayID != null) return selectedOverlay?.takeIf { it.kind is OverlayKind.Video || it.kind is OverlayKind.Image }?.filter
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
        return selectedIndex?.let { project.clips[it].filter }
    }

private fun EditorModel.storeFilter(f: LookFilter?, p: Project): Project {
    val oid = selectedOverlayID
    if (oid != null) return p.copy(overlays = p.overlays.map { if (it.id == oid && it.takesFilter) it.copy(filter = f) else it })
    selectedStackID?.let { sid -> return p.copy(stacks = p.stacks.map { if (it.id == sid) it.copy(filter = f) else it }) }
    val i = selectedIndex ?: return p
    return p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(filter = f) })
}

/** Picks a filter (null removes it): one undo step. */
fun EditorModel.setFilter(f: LookFilter?) {
    if (!filterTarget || editedFilter == f) return
    mutate { p -> storeFilter(f, p) }
}

/** The strength slider let go (one undo step). */
fun EditorModel.setFilterStrength(v: Double) {
    val f = editedFilter ?: return
    setFilter(f.copy(strength = v.coerceIn(0.0, 1.0)))
}

/** The filter's own strength and film effects back (one undo step). */
fun EditorModel.resetFilterSettings() {
    val f = editedFilter ?: return
    setFilter(LookFilter(id = f.id, own = f.own))
}

/** "Apply to": a single clip with others next to it, or a media layer with other layers that take filters. */
val EditorModel.filterApplyAll: String?
    get() {
        if (editedFilter == null) return null
        if (selectedOverlayID != null) return if (project.overlays.count { it.takesFilter } > 1) "All overlays" else null
        // Stacks have no Apply to (iOS)
        if (selectedStackID != null) return null
        return if (selectedIndex != null && project.clips.size > 1) "All clips" else null
    }

/** The selected item's filter on every clip (or every layer that takes one), one undo step (iOS applyToAll). */
fun EditorModel.applyFilterToAll() {
    val f = editedFilter
    if (selectedOverlayID != null) mutate { p -> p.copy(overlays = p.overlays.map { if (it.takesFilter) it.copy(filter = f) else it }) }
    else mutate { p -> p.copy(clips = p.clips.map { it.copy(filter = f) }) }
}

/** The picture the tiles show: the selected clip's (or layer's) frame at the playhead, before any effects. */
fun EditorModel.filterSource(): Pair<String, Double>? {
    if (selectedOverlayID != null) {
        val o = selectedOverlay ?: return null
        (o.kind as? OverlayKind.Image)?.let { return it.file to 0.0 }
        val v = o.kind as? OverlayKind.Video ?: return null
        return v.file to o.sourceTime(currentTime)
    }
    // a Stack: the clip under the playhead in it
    val i = selectedIndex ?: (if (selectedStack != null) project.clipIndex(currentTime)?.first else null) ?: return null
    val c = project.clips[i]
    val local = (currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration)
    return c.mediaFile to c.retime.source(local)
}

// MARK: The panel

/** The Filters panel's remembered choices, under the iOS UserDefaults keys. */
private object FilterPrefs {
    var liked: List<String>
        get() = (Defaults.store.string("likedFilters") ?: "").split(",").filter { it.isNotEmpty() }
        set(v) = Defaults.store.set("likedFilters", v.joinToString(","))
    var tab: String
        get() = Defaults.store.string("filterTab") ?: FilterFolders.all
        set(v) = Defaults.store.set("filterTab", v)
    var folders: Map<String, String>
        get() = FilterFolders.decodeMap(Defaults.store.string(FilterFolders.mapKey) ?: "")
        set(v) = Defaults.store.set(FilterFolders.mapKey, FilterFolders.encode(v))
    var names: List<String>
        get() = FilterFolders.decodeNames(Defaults.store.string(FilterFolders.namesKey) ?: "")
        set(v) = Defaults.store.set(FilterFolders.namesKey, FilterFolders.encode(v))
}

@Composable
fun FiltersSheet(model: EditorModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // the Apple Log looks are read from the app's assets
    remember { ClipColor.attach(context); true }
    var version by remember { mutableIntStateOf(0) }
    var liked by remember { mutableStateOf(FilterPrefs.liked) }
    var tabRaw by remember { mutableStateOf(FilterPrefs.tab) }
    var folders by remember { mutableStateOf(FilterPrefs.folders) }
    var names by remember { mutableStateOf(FilterPrefs.names) }
    var luts by remember { mutableStateOf(LUTLibrary.files()) }
    var mine by remember { mutableStateOf(MyFilterStore.load()) }
    var adjusting by remember { mutableStateOf(false) }
    /** Just imported (or held), waiting for a category. */
    var placing by remember { mutableStateOf<List<String>>(emptyList()) }
    var askName by remember { mutableStateOf(false) }
    var typedName by remember { mutableStateOf("") }
    var renaming by remember { mutableStateOf<String?>(null) }
    var note by remember { mutableStateOf<String?>(null) }
    var thumbs by remember { mutableStateOf<Map<String, ImageBitmap>>(emptyMap()) }
    val logIDs = FilterLibrary.logIDs
    val active = model.editedFilter

    fun saveLiked(l: List<String>) { liked = l; FilterPrefs.liked = l }
    fun saveTab(t: String) { tabRaw = t; FilterPrefs.tab = t }
    fun saveFolders(m: Map<String, String>) { folders = m; FilterPrefs.folders = m }
    fun saveNames(n: List<String>) { names = n; FilterPrefs.names = n }
    fun reload() { luts = LUTLibrary.files(); mine = MyFilterStore.load(); version++ }
    fun toggleLike(id: String) = saveLiked(if (id in liked) liked - id else liked + id)

    // the tab shown ("imported" from before is Mine now; a category that's gone: All)
    val tab = when {
        tabRaw == "imported" -> FilterFolders.mine
        FilterFolders.name(tabRaw)?.let { it !in names } == true -> FilterFolders.all
        else -> tabRaw
    }

    // opening the panel on a clip with a filter: its category (or All)
    LaunchedEffect(Unit) {
        val a = model.editedFilter ?: return@LaunchedEffect
        if (!(tab == FilterFolders.liked && a.id in liked)) saveTab(FilterFolders.folder(a.id, folders, logIDs) ?: FilterFolders.all)
    }

    val source = model.filterSource()
    LaunchedEffect(source?.first, source?.second?.let { (it * 4).roundToInt() }, version) {
        val (file, t) = source ?: run { thumbs = emptyMap(); return@LaunchedEffect }
        val frame = ThumbnailCache.image(file, t, 360) ?: return@LaunchedEffect
        val filters = (FilterLibrary.builtIn + FilterLibrary.appleLog).map { LookFilter(id = it.id) } +
            LUTLibrary.files().map { LookFilter(id = FilterLibrary.lutID(it)) } + MyFilterStore.load().map { LookFilter(id = it.id, own = it) }
        thumbs = withContext(Dispatchers.Default) { FilterThumbs.render(frame, filters) }
    }

    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            val added = withContext(Dispatchers.IO) { uris.mapNotNull { LUTImport.add(context, it) } }
            added.forEach { FilterRenderer.forget(FilterLibrary.lutID(it)) }
            reload()
            if (added.isEmpty()) note = loc("That file isn't a .cube LUT.")
            else { note = null; placing = added.map { FilterLibrary.lutID(it) } }
        }
    }

    if (adjusting && active != null) {
        FilterAdjust(model, active, close = { adjusting = false }, removed = { id ->
            saveLiked(liked - id)
            reload()
            adjusting = false
        })
        return
    }

    // header: the title, and Reset (takes the filter off)
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Filters & LUTs"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        Row(
            Modifier.clip(RoundedCornerShape(50)).background(Theme.panel2)
                .clickable(enabled = active != null) { model.setFilter(null) }
                .padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val tint = if (active == null) Color.White.copy(alpha = 0.35f) else Color.White.copy(alpha = 0.85f)
            Icon(Icons.Filled.Refresh, null, tint = tint, modifier = Modifier.size(14.dp))
            Spacer(Modifier.size(5.dp))
            Text(loc("Reset").uppercase(), color = tint, fontWeight = FontWeight.Black, fontSize = 12.sp)
        }
    }
    if (!model.filterTarget) {
        Text(loc("Select a clip first."), color = Theme.muted)
        return
    }

    // tabs: Mine, Liked, All, Apple Log, your categories, Import
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        TabPill(tab == FilterFolders.mine, { saveTab(FilterFolders.mine) }) {
            Icon(Icons.Filled.Person, loc("Mine"), tint = it, modifier = Modifier.size(16.dp))
        }
        TabPill(tab == FilterFolders.liked, { saveTab(FilterFolders.liked) }) {
            Icon(Icons.Filled.Favorite, loc("Liked"), tint = it, modifier = Modifier.size(16.dp))
        }
        TabPill(tab == FilterFolders.all, { saveTab(FilterFolders.all) }) { TabText(loc("All"), it) }
        TabPill(tab == FilterFolders.log, { saveTab(FilterFolders.log) }) { TabText("Apple Log", it) }
        for (n in names) {
            var menu by remember(n) { mutableStateOf(false) }
            Box {
                TabPill(tab == FilterFolders.key(n), { saveTab(FilterFolders.key(n)) }, onLong = { menu = true }) { TabText(n, it) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(loc("Rename")) }, onClick = { menu = false; renaming = n; typedName = n; askName = true })
                    DropdownMenuItem(text = { Text(loc("Delete"), color = Red) }, onClick = {
                        menu = false
                        val k = FilterFolders.key(n)
                        saveNames(names - n)
                        saveFolders(folders.filterValues { it != k })
                        if (tabRaw == k) saveTab(FilterFolders.all)
                    })
                }
            }
        }
        TabPill(false, { importer.launch(arrayOf("*/*")) }) { tint ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Add, null, tint = tint, modifier = Modifier.size(14.dp))
                Spacer(Modifier.size(4.dp))
                TabText(loc("Import"), tint)
            }
        }
    }
    note?.let { Text(it, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp) }

    // every filter, your own first: your looks, your LUTs, the built-in ones, the Apple Log ones
    val allDefs: List<FilterDef> = mine.map { FilterLibrary.def(it) } + luts.mapNotNull { FilterLibrary.def(FilterLibrary.lutID(it)) } +
        FilterLibrary.builtIn + FilterLibrary.appleLog
    fun inFolder(key: String) = allDefs.filter { FilterFolders.folder(it.id, folders, logIDs) == key }
    fun def(id: String): FilterDef? = if (id.startsWith("my:")) mine.firstOrNull { it.id == id }?.let { FilterLibrary.def(it) } else FilterLibrary.def(id)
    fun pick(id: String): LookFilter {
        if (id.startsWith("my:")) mine.firstOrNull { it.id == id }?.let { return LookFilter(id = id, own = it) }
        return FilterLibrary.pick(id)
    }

    var lastTap by remember { mutableStateOf<Pair<String, Long>?>(null) }
    var pendingRemove by remember { mutableStateOf<Job?>(null) }
    /** Tap: picks it. The one you have: a second tap right after likes it, a single tap takes it off. */
    fun tapped(id: String) {
        val now = System.currentTimeMillis()
        val on = model.editedFilter?.id == id
        val l = lastTap
        if (on && l != null && l.first == id && now - l.second < 400) {
            pendingRemove?.cancel(); pendingRemove = null; lastTap = null
            toggleLike(id)
            return
        }
        lastTap = id to now
        pendingRemove?.cancel()
        if (on) pendingRemove = scope.launch { delay(400); model.setFilter(null) }
        else model.setFilter(pick(id))
    }

    val tileActions = TileActions(
        tapped = ::tapped,
        adjust = { pendingRemove?.cancel(); pendingRemove = null; adjusting = true },
        like = ::toggleLike,
        move = { id, key -> saveFolders(FilterFolders.moving(id, key, folders, logIDs)) },
        newCategory = { id -> placing = listOf(id); renaming = null; typedName = ""; askName = true },
    )
    val tile: @Composable (FilterDef, Modifier) -> Unit = { d, m ->
        FilterTile(d, m, active?.id == d.id, d.id in liked, thumbs[d.id], names, tileActions)
    }

    when (tab) {
        FilterFolders.liked -> {
            val defs = liked.mapNotNull { def(it) }
            if (defs.isEmpty()) Note("Double tap the filter you have picked: it shows up here for quick access.")
            else TileGrid(defs, tile)
        }
        // everything except the Apple Log looks (they only suit log footage): your own first
        FilterFolders.all -> TileGrid(allDefs.filter { it.id !in logIDs }, tile)
        FilterFolders.log -> {
            TileGrid(inFolder(FilterFolders.log), tile)
            Note("For clips shot in ProRes Log (Apple Log) on iPhone 15 Pro and newer: they turn the flat log picture into a finished one. On other clips they look too dark and contrasty.")
        }
        FilterFolders.mine -> {
            val defs = inFolder(FilterFolders.mine)
            if (defs.isEmpty()) Note("Save a look in Adjust with Save as filter, or Import a .cube LUT: they show up here.")
            else TileGrid(defs, tile)
        }
        else -> {
            val defs = inFolder(tab)
            if (defs.isEmpty()) Note("Hold a filter to put it in a category.")
            else TileGrid(defs, tile)
        }
    }

    // with a filter on: All clips / All overlays (Pick: not yet on Android)
    model.filterApplyAll?.let { all ->
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        TextButton({ model.applyFilterToAll() },
                   Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50))) {
            Text(loc(all), color = Color.White, fontWeight = FontWeight.Bold)
        }
    }

    /** The waiting filters go into this category, and its tab opens. */
    fun place(key: String?) {
        var m = folders
        for (id in placing) m = FilterFolders.moving(id, key, m, logIDs)
        saveFolders(m)
        placing = emptyList()
        if (key != null) saveTab(key)
    }

    // new LUTs: which category they go in
    if (placing.isNotEmpty() && !askName) AlertDialog(
        onDismissRequest = { place(FilterFolders.mine) },
        title = { Text(loc("Put it in")) },
        text = {
            Column {
                for ((key, label) in listOf(FilterFolders.mine to loc("Mine"), FilterFolders.log to "Apple Log") + names.map { FilterFolders.key(it) to it }) {
                    TextButton({ place(key) }, Modifier.fillMaxWidth()) { Text(label, color = Color.White, modifier = Modifier.fillMaxWidth()) }
                }
                TextButton({ renaming = null; typedName = ""; askName = true }, Modifier.fillMaxWidth()) {
                    Text(loc("New category"), color = Theme.accent, modifier = Modifier.fillMaxWidth())
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton({ place(FilterFolders.mine) }) { Text(loc("Cancel")) } },
    )

    /** The name typed for a new category (the filters waiting go in it) or a renamed one. */
    fun nameTyped() {
        askName = false
        val old = renaming
        if (old != null) {
            renaming = null
            val n = FilterFolders.cleanName(typedName, names.filter { it != old }) ?: return
            val i = names.indexOf(old).takeIf { it >= 0 } ?: return
            saveNames(names.toMutableList().also { it[i] = n })
            val from = FilterFolders.key(old); val to = FilterFolders.key(n)
            saveFolders(folders.mapValues { if (it.value == from) to else it.value })
            if (tabRaw == from) saveTab(to)
            return
        }
        val n = FilterFolders.cleanName(typedName, names)
        if (n == null) {
            // empty or already there: an existing one with that name, else Mine
            val t = typedName.trim()
            place(names.firstOrNull { it.equals(t, ignoreCase = true) }?.let { FilterFolders.key(it) } ?: FilterFolders.mine)
            return
        }
        saveNames(names + n)
        place(FilterFolders.key(n))
    }

    if (askName) AlertDialog(
        onDismissRequest = { askName = false; if (renaming == null && placing.isNotEmpty()) place(FilterFolders.mine); renaming = null },
        title = { Text(loc(if (renaming == null) "New category" else "Rename")) },
        text = { OutlinedTextField(typedName, { typedName = it }, singleLine = true, placeholder = { Text(loc("Category name")) }) },
        confirmButton = { TextButton(::nameTyped) { Text(loc("OK")) } },
        dismissButton = {
            TextButton({ askName = false; if (renaming == null && placing.isNotEmpty()) place(FilterFolders.mine); renaming = null }) {
                Text(loc("Cancel"))
            }
        },
    )
}

private class TileActions(
    val tapped: (String) -> Unit,
    val adjust: () -> Unit,
    val like: (String) -> Unit,
    /** Moves a filter to a category key (null: out of every category). */
    val move: (String, String?) -> Unit,
    val newCategory: (String) -> Unit,
)

@Composable
private fun TabPill(on: Boolean, tap: () -> Unit, onLong: (() -> Unit)? = null, label: @Composable (Color) -> Unit) {
    val tint = if (on) Color.Black else Color.White.copy(alpha = 0.85f)
    Box(
        Modifier.height(30.dp).clip(RoundedCornerShape(50)).background(if (on) Color.White else Theme.panel2)
            .combinedClickable(onClick = tap, onLongClick = onLong)
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) { label(tint) }
}

@Composable
private fun TabText(s: String, tint: Color) = Text(s, color = tint, fontWeight = FontWeight.Bold, fontSize = 13.sp, maxLines = 1)

@Composable
private fun Note(text: String) = Text(loc(text), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)

/** Three tiles a row (the panel scrolls as a whole). */
@Composable
private fun TileGrid(defs: List<FilterDef>, tile: @Composable (FilterDef, Modifier) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (row in defs.chunked(3)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (d in row) tile(d, Modifier.weight(1f))
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun FilterTile(d: FilterDef, modifier: Modifier, on: Boolean, isLiked: Boolean, thumb: ImageBitmap?, names: List<String>, act: TileActions) {
    var menu by remember(d.id) { mutableStateOf(false) }
    Box(modifier) {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (on) Theme.accent else Theme.panel2)
                .combinedClickable(onClick = { act.tapped(d.id) }, onLongClick = { menu = true })
                .padding(5.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(9.dp)).background(Theme.panel), contentAlignment = Alignment.Center) {
                thumb?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
                if (isLiked) Box(Modifier.align(Alignment.TopEnd).padding(5.dp).size(18.dp).background(Color.Black.copy(alpha = 0.55f), CircleShape),
                                 contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.Favorite, null, tint = Theme.accent, modifier = Modifier.size(10.dp))
                }
                // the one you have: its menu (strength)
                if (on) Box(Modifier.size(38.dp).clip(CircleShape).background(Theme.accent).clickable { act.adjust() },
                            contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.Tune, loc("Adjust"), tint = Color.Black, modifier = Modifier.size(18.dp))
                }
            }
            Spacer(Modifier.size(5.dp))
            Text(loc(d.name), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp,
                 maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        // hold: liked, and which category it is in
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(loc(if (isLiked) "Remove from Liked" else "Add to Liked")) },
                             onClick = { menu = false; act.like(d.id) })
            Text(loc("Put it in"), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.Bold,
                 modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
            val places = listOf<Pair<String?, String>>(FilterFolders.mine to loc("Mine"), FilterFolders.log to "Apple Log") +
                names.map { FilterFolders.key(it) to it } + listOf(null to loc("No category"))
            for ((key, label) in places) {
                DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; act.move(d.id, key) })
            }
            DropdownMenuItem(text = { Text(loc("New category"), color = Theme.accent) }, onClick = { menu = false; act.newCategory(d.id) })
        }
    }
}

/** The filter you have: its strength, and Remove LUT / Delete filter for your own (iOS FilterAdjustMenu). */
@Composable
private fun FilterAdjust(model: EditorModel, f: LookFilter, close: () -> Unit, removed: (String) -> Unit) {
    var confirmDelete by remember { mutableStateOf(false) }
    val name = f.own?.name ?: FilterLibrary.def(f.id)?.let { loc(it.name) } ?: loc("Filters")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(name, color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, maxLines = 1, modifier = Modifier.weight(1f))
        IconButton({ model.resetFilterSettings() }) { Icon(Icons.Filled.Refresh, loc("Reset"), tint = Color.White.copy(alpha = 0.8f)) }
        IconButton(close) { Icon(Icons.Filled.Check, loc("Done"), tint = Theme.accent) }
    }
    var v by remember(f.id, f.strength) { mutableStateOf(f.strength) }
    Row {
        Text(loc("Strength"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(v * 100).roundToInt()} %", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(v, 0.0..1.0, { v = it }, { model.setFilterStrength(v) })
    val lut = f.id.startsWith("lut:")
    if (lut || f.own != null) {
        TextButton({ if (lut) {
            val file = f.id.removePrefix("lut:")
            model.setFilter(null)
            LUTLibrary.remove(file)
            FilterRenderer.forget(f.id)
            removed(f.id)
        } else { confirmDelete = true } }, Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50))) {
            Icon(Icons.Filled.Delete, null, tint = Color.White, modifier = Modifier.size(16.dp))
            Spacer(Modifier.size(6.dp))
            Text(loc(if (lut) "Remove LUT" else "Delete filter"), color = Color.White, fontWeight = FontWeight.Bold)
        }
    }
    if (confirmDelete) AlertDialog(
        onDismissRequest = { confirmDelete = false },
        title = { Text(loc("Are you sure?")) },
        text = { Text(loc("The filter goes from your filters. Clips that use it keep their look.")) },
        confirmButton = {
            TextButton({
                confirmDelete = false
                model.setFilter(null)
                MyFilterStore.remove(f.id)
                removed(f.id)
            }) { Text(loc("Delete"), color = Red) }
        },
        dismissButton = { TextButton({ confirmDelete = false }) { Text(loc("Cancel")) } },
    )
}

/** Imported .cube files: the picked file's text into LUTLibrary under its own name. */
object LUTImport {
    fun add(context: Context, uri: Uri): String? = runCatching {
        val name = context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        } ?: "LUT.cube"
        // a .cube is a few MB at most; anything much bigger isn't one
        val text = context.contentResolver.openInputStream(uri)?.use { input ->
            val bytes = input.readBytes()
            if (bytes.size > 40_000_000) null else String(bytes, Charsets.UTF_8)
        } ?: return null
        LUTLibrary.add(name, text)
    }.getOrNull()
}

/** The gallery's small pictures: the frame with each filter's colors at full strength. */
object FilterThumbs {
    private const val SIDE = 128

    fun render(src: Bitmap, filters: List<LookFilter>): Map<String, ImageBitmap> = runCatching {
        // square, from the middle, so every tile shows the same crop
        val side = minOf(src.width, src.height)
        val sq = Bitmap.createBitmap(src, (src.width - side) / 2, (src.height - side) / 2, side, side)
        val small = Bitmap.createScaledBitmap(sq, SIDE, SIDE, true)
        val px = IntArray(SIDE * SIDE)
        small.getPixels(px, 0, SIDE, 0, 0, SIDE, SIDE)
        val none = Effects()
        val rgb = DoubleArray(3)
        filters.associate { f ->
            val lut = if (f.own == null) FilterRenderer.cube(f.id) else null
            val out = IntArray(px.size)
            for (i in px.indices) {
                val c = px[i]
                rgb[0] = ((c shr 16) and 0xFF) / 255.0; rgb[1] = ((c shr 8) and 0xFF) / 255.0; rgb[2] = (c and 0xFF) / 255.0
                val o = LookColor.pixel(rgb, none, f, lut)
                out[i] = (0xFF shl 24) or ((o[0] * 255).roundToInt() shl 16) or ((o[1] * 255).roundToInt() shl 8) or (o[2] * 255).roundToInt()
            }
            f.id to Bitmap.createBitmap(out, SIDE, SIDE, Bitmap.Config.ARGB_8888).asImageBitmap()
        }
    }.getOrDefault(emptyMap())
}
