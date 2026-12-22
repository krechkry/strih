// Ported from Bombocut/Editor/StickerSheet.swift + EditorModel.addSticker, addMyGif (iOS 1.5 05, 26, 1.5.2 34): the GIFs
// panel, moving pictures in a grid, in categories with a row of chips on top like Effects. Mine: your own GIFs, imported
// from Photos or Files (MyGifs) or made from a video (Create your own, GifMakerView.kt); Favorites (the heart, or hold a
// GIF); Bombo: the green guy dancing on the beat and our own drawings; Basic: circles, arrows, rays, underlines and marks
// (BasicGifs.kt). A tap puts one on the video at the playhead, picked. A drawing's color is in the Color row then.
package cz.krechler.bombocut.editor

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.HeartBroken
import androidx.compose.material.icons.filled.PersonAddAlt
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Apng
import cz.krechler.bombocut.engine.BasicGif
import cz.krechler.bombocut.engine.BomboDance
import cz.krechler.bombocut.engine.Gifs
import cz.krechler.bombocut.engine.GifVideo
import cz.krechler.bombocut.engine.Stickers
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.GifItem
import cz.krechler.bombocut.model.GifLibrary
import cz.krechler.bombocut.model.LibraryShelf
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.MyGifs
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.RGBA
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

val Overlay.sticker: Pair<String, RGBA>? get() = (kind as? OverlayKind.Unknown)?.let { Stickers.parse(it.raw) }

fun EditorModel.addSticker(id: String) {
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val o = Overlay(kind = OverlayKind.Unknown(Stickers.kind(id, RGBA(0.894, 1.0, 0.353))), start = start,
                    duration = minOf(3.0, maxOf(0.5, duration - start)), aspect = 1.0,
                    transform = cz.krechler.bombocut.model.ClipTransform(scale = 0.5))
    mutate { p -> p.withNewOverlay(o) }
    selectOverlay(o.id)
}

fun EditorModel.setStickerColor(c: RGBA) {
    val o = selectedOverlay ?: return
    val (id, _) = o.sticker ?: return
    changeOverlay(o.id) { it.copy(kind = OverlayKind.Unknown(Stickers.kind(id, c))) }
}

/** Putting a GIF on the video goes on after the panel closed. */
private val gifScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

/** One of your own GIFs at the playhead, as a looping layer (a still one as a picture layer); false when it can't be
 *  opened. The project gets its own copy of the file. */
suspend fun EditorModel.addMyGif(item: MyGifs.Item): Boolean {
    class Ready(val file: File, val aspect: Double, val loop: Double?)
    val r = withContext(Dispatchers.IO) {
        val f = MyGifs.copyToMedia(item) ?: return@withContext null
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) { f.delete(); return@withContext null }
        // (its frames are read here, not in the middle of the first drawing)
        Ready(f, o.outWidth.toDouble() / o.outHeight, Gifs.loop(f.name))
    } ?: return false
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val room = maxOf(0.5, duration - start)
    val usual = minOf(Defaults.layerLength, room)
    val o = Overlay(kind = OverlayKind.Image(r.file.name), start = start, duration = r.loop?.let { GifVideo.startLength(it, usual, room) } ?: usual,
                    aspect = r.aspect, loop = r.loop)
    mutate { p -> p.withNewOverlay(o) }
    selectOverlay(o.id)
    return true
}

@Composable
fun StickerSheet(model: EditorModel, done: () -> Unit) {
    val context = LocalContext.current
    val mine = MyGifs.shared
    fun say(text: String) = android.widget.Toast.makeText(context, loc(text), android.widget.Toast.LENGTH_SHORT).show()
    var deleting by remember { mutableStateOf<MyGifs.Item?>(null) }
    // the video Create your own works on (copied in, gone when it closes)
    var makerVideo by remember { mutableStateOf<File?>(null) }
    // an import is kept in Mine and goes on the video at the playhead (iOS kept)
    fun kept(item: MyGifs.Item?) {
        if (item == null) { say("This picture can't be opened."); return }
        done()
        gifScope.launch { if (!model.addMyGif(item)) say("This picture can't be opened.") }
    }
    fun importGif(uri: android.net.Uri?) {
        uri ?: return
        gifScope.launch {
            kept(withContext(Dispatchers.IO) {
                runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull()?.let { mine.add(it) }
            })
        }
    }
    fun openMaker(uri: android.net.Uri?) {
        uri ?: return
        gifScope.launch { Media.copyIn(context, uri)?.let { makerVideo = it } ?: say("This video can't be opened.") }
    }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { importGif(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { importGif(it) }
    val videoPhotos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { openMaker(it) }
    val videoFiles = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { openMaker(it) }

    Text(loc("GIFs"), color = Color.White, fontWeight = FontWeight.Black)
    val clock = gifClock()
    LibraryShelfView(LibraryShelf.Library.gifs, GifLibrary.categories,
                     "No favorite GIFs yet. Tap the heart on a GIF (or hold it) to keep it here, in every project.",
                     leading = listOf(GifLibrary.mine), showsAll = false, fallback = GifLibrary.FALLBACK) { shelf, favorites, toggle ->
        val items = LibraryShelf.filter(GifLibrary.items(mine.items.map { it.id }), shelf, favorites, { it.id }, { it.categories })
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            GifLibrary.note(shelf)?.let { Text(loc(it), color = Theme.muted, fontSize = 13.sp, lineHeight = 17.sp) }
            // Mine: Import and Create your own first (iOS 1.5 26)
            val actions = if (shelf != GifLibrary.mine.id) emptyList() else listOf<@Composable (Modifier) -> Unit>(
                { m -> ActionTile("Import GIF", Icons.Filled.Download, m, listOf(
                    Triple("From Photos", Icons.Filled.PhotoLibrary) { photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                    Triple("From Files", Icons.Filled.Folder) { files.launch(MyGifs.types) })) },
                // a GIF from a video, its subject cut out
                { m -> ActionTile("Create your own", Icons.Filled.PersonAddAlt, m, listOf(
                    Triple("Video from Photos", Icons.Filled.Videocam) { videoPhotos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly)) },
                    Triple("Video from Files", Icons.Filled.Folder) { videoFiles.launch(arrayOf("video/*")) })) })
            val tiles = actions + items.map<GifItem, @Composable (Modifier) -> Unit> { item ->
                { m ->
                    androidx.compose.runtime.key(item.id) {
                        val own = (item as? GifItem.Mine)?.let { g -> mine.items.firstOrNull { it.id == g.file } }
                        GifTile(item, own, clock, item.id in favorites, m, toggle = { toggle(item.id) }, delete = own?.let { { deleting = it } }) {
                            when (item) {
                                is GifItem.Mine -> kept(own)
                                is GifItem.Dance -> { model.addDance(item.dance, context); done() }
                                is GifItem.Sticker -> { model.addSticker(item.sticker); done() }
                            }
                        }
                    }
                }
            }
            // as many as fit, at least 100 wide (iOS GridItem.adaptive)
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val columns = maxOf(1, ((maxWidth + 12.dp) / 112.dp).toInt())
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (row in tiles.chunked(columns)) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        for (t in row) t(Modifier.weight(1f))
                        repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }
    }

    deleting?.let { d ->
        AlertDialog({ deleting = null }, containerColor = Theme.panel, title = { Text(loc("Delete this GIF?")) },
                    text = { Text(loc("It goes from Mine. Projects that use it keep it.")) },
                    confirmButton = { TextButton({ mine.delete(d); deleting = null }) { Text(loc("Delete"), color = Color(0xFFF2453F), fontWeight = FontWeight.Bold) } },
                    dismissButton = { TextButton({ deleting = null }) { Text(loc("Cancel"), color = Color.White) } })
    }
    makerVideo?.let { v -> GifMakerView(v, close = { makerVideo = null }) { item -> makerVideo = null; kept(item) } }
}

/** Seconds since the panel opened, 30 times a second (iOS TimelineView). Read only while drawing. */
@Composable
private fun gifClock(): State<Double> {
    val t = remember { mutableDoubleStateOf(0.0) }
    LaunchedEffect(Unit) {
        val t0 = withFrameNanos { it }
        while (true) withFrameNanos { now -> val s = (now - t0) / 1e9; if (s - t.doubleValue >= 0.032) t.doubleValue = s }
    }
    return t
}

/** A GIF: playing, its name under it, the heart in the corner. Tap puts it on the video; hold: Favorites (and Delete
 *  for your own). */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GifTile(item: GifItem, own: MyGifs.Item?, clock: State<Double>, liked: Boolean, modifier: Modifier,
                    toggle: () -> Unit, delete: (() -> Unit)?, add: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val name = loc(when (item) {
        is GifItem.Mine -> if (MyGifs.isMade(item.file)) "Your GIF" else "Imported GIF"
        is GifItem.Dance -> item.dance.title
        is GifItem.Sticker -> Stickers.name(item.sticker)
    })
    val like = if (liked) "Remove from Favorites" else "Add to Favorites"
    Box(modifier) {
        Column(Modifier.combinedClickable(onLongClick = { menu = true }, onClick = add), horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.fillMaxWidth().aspectRatio(1f).background(Theme.panel2, RoundedCornerShape(14.dp))
                    .padding(if (item is GifItem.Sticker) 10.dp else 6.dp)) {
                when (item) {
                    is GifItem.Mine -> own?.let { FramesTile(it.id, clock, null) { Gifs.tile(it.file) } }
                    is GifItem.Dance -> FramesTile(item.dance.id, clock, item.dance.loop) { BomboDance.frames(item.dance) }
                    is GifItem.Sticker -> StickerPreview(item.sticker, clock)
                }
            }
            TileName(name)
        }
        LikeHeart(liked, loc(like), Modifier.align(Alignment.TopEnd), toggle)
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text(loc(like)) }, { menu = false; toggle() },
                             leadingIcon = { Icon(if (liked) Icons.Filled.HeartBroken else Icons.Filled.FavoriteBorder, null) })
            if (delete != null) DropdownMenuItem({ Text(loc("Delete"), color = Color(0xFFF2453F)) }, { menu = false; delete() },
                                                 leadingIcon = { Icon(Icons.Filled.Delete, null, tint = Color(0xFFF2453F)) })
        }
    }
}

@Composable
private fun TileName(name: String) = Text(name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)

/** The heart in a library tile's corner: tap keeps it in Favorites (lime when it is there), iOS LikeHeart. */
@Composable
fun LikeHeart(liked: Boolean, label: String, modifier: Modifier = Modifier, toggle: () -> Unit) {
    Box(modifier.padding(4.dp).size(34.dp).clickable(interactionSource = null, indication = null, onClick = toggle)
            .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Box(Modifier.size(22.dp).background(Color.Black.copy(alpha = 0.45f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(if (liked) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, null,
                 tint = if (liked) Theme.accent else Color.White.copy(alpha = 0.8f), modifier = Modifier.size(13.dp))
        }
    }
}

/** Import GIF, Create your own: a big lime mark, a tap opens its menu. */
@Composable
private fun ActionTile(title: String, icon: ImageVector, modifier: Modifier, items: List<Triple<String, ImageVector, () -> Unit>>) {
    var menu by remember { mutableStateOf(false) }
    Box(modifier) {
        Column(Modifier.clickable { menu = true }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.fillMaxWidth().aspectRatio(1f).background(Theme.panel2, RoundedCornerShape(14.dp)), contentAlignment = Alignment.Center) {
                Icon(icon, null, tint = Theme.accent, modifier = Modifier.size(32.dp))
            }
            TileName(loc(title))
        }
        DropdownMenu(menu, { menu = false }) {
            for ((t, i, go) in items) DropdownMenuItem({ Text(loc(t)) }, { menu = false; go() }, leadingIcon = { Icon(i, null) })
        }
    }
}

/** One of our drawings, moving, in lime (held still when animations are turned off on the phone). */
@Composable
private fun StickerPreview(id: String, clock: State<Double>) {
    val resolver = LocalContext.current.contentResolver
    val still = remember { android.provider.Settings.Global.getFloat(resolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    // the basics draw themselves on again every 2.5 s here, so you see how they come in
    val again = BasicGif.of(id) != null
    Canvas(Modifier.fillMaxSize()) {
        val t = if (still) Stickers.stillMoment(id) else if (again) clock.value % 2.5 else clock.value
        clipRect { Stickers.draw(id, RGBA(0.894, 1.0, 0.353), t, drawContext.canvas.nativeCanvas, size.minDimension) }
    }
}

/** An animated picture playing by the clock at its own frame times (or one loop in `loop` seconds), read in the
 *  background. */
@Composable
private fun FramesTile(key: String, clock: State<Double>, loop: Double?, load: () -> Apng?) {
    val pics by produceState<Apng?>(null, key) { value = withContext(Dispatchers.IO) { runCatching(load).getOrNull() } }
    Canvas(Modifier.fillMaxSize()) {
        val a = pics ?: return@Canvas
        val len = loop ?: a.length
        val b = if (a.frames.size < 2 || len <= 0) a.frames[0] else a.at((clock.value % len) / len * a.length)
        drawFitted(b)
    }
}

/** The whole picture in the middle, as big as it fits. */
internal fun DrawScope.drawFitted(b: android.graphics.Bitmap) {
    val k = minOf(size.width / b.width, size.height / b.height)
    val w = (b.width * k).toInt(); val h = (b.height * k).toInt()
    drawImage(b.asImageBitmap(), dstOffset = IntOffset(((size.width - w) / 2).toInt(), ((size.height - h) / 2).toInt()), dstSize = IntSize(w, h))
}

/** A dance at the playhead (on the nearest beat with a tempo), looping, as a picture layer of the animated PNG
 *  (Android-obdoba of iOS's looping video layer: the file is the dance itself). */
fun EditorModel.addDance(d: cz.krechler.bombocut.engine.BomboDance.Dance, context: android.content.Context) {
    val bytes = cz.krechler.bombocut.engine.BomboDance.open?.invoke(d.asset) ?: return
    val name = java.util.UUID.randomUUID().toString().uppercase() + ".apng"
    runCatching { cz.krechler.bombocut.model.Paths.ensure(); cz.krechler.bombocut.model.Paths.mediaFile(name).writeBytes(bytes) }.getOrElse { return }
    var start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    project.tempo?.takeIf { it.on && it.bpm > 0 }?.let { tp ->
        val step = 60.0 / tp.bpm
        val b = tp.offset + Math.round((start - tp.offset) / step) * step
        if (b >= 0 && b < duration - 0.1) start = b
    }
    val speed = cz.krechler.bombocut.engine.BomboDance.speed(project.tempo)
    val loop = d.loop / speed
    val room = maxOf(0.5, duration - start)
    // whole loops, about the usual layer length
    val len = minOf(room, maxOf(loop, Math.round(cz.krechler.bombocut.model.Defaults.layerLength / loop) * loop))
    val o = Overlay(kind = OverlayKind.Image(name), start = start, duration = len, aspect = 1.0, speed = speed, loop = d.loop,
                    transform = cz.krechler.bombocut.model.ClipTransform(scale = 0.6))
    mutate { p -> p.withNewOverlay(o) }
    selectOverlay(o.id)
}

/** A picked sticker's color (iOS: the Color row of its panel). */
@Composable
fun StickerColorSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    val (id, color) = o.sticker ?: return
    Text(loc(Stickers.name(id)), color = Color.White, fontWeight = FontWeight.Black)
    Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Swatches(color) { model.setStickerColor(it) }
}
