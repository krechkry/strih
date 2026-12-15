// Ported from Bombocut/Editor/StickerSheet.swift + EditorModel.addSticker (iOS 1.5 05): Bombo stickers, our own
// drawings, moving, in a grid. A tap puts one on the video at the playhead (3 s, half size, lime), picked. Its color in
// the Color row while it is picked.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Stickers
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.RGBA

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

@Composable
fun StickerSheet(model: EditorModel, done: () -> Unit) {
    Text(loc("Stickers"), color = Color.White, fontWeight = FontWeight.Black)
    var t by remember { mutableStateOf(0.0) }
    LaunchedEffect(Unit) { val t0 = System.nanoTime(); while (true) { kotlinx.coroutines.delay(66); t = (System.nanoTime() - t0) / 1e9 } }
    LibraryGrid(Stickers.all, columns = 4) { id, mod ->
        Column(mod.background(Theme.panel2, RoundedCornerShape(12.dp)).clickable { model.addSticker(id); done() }.padding(6.dp),
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            val bm = remember(id, (t * 15).toInt()) { Stickers.bitmap(id, RGBA(0.894, 1.0, 0.353), t, 160)?.asImageBitmap() }
            Canvas(Modifier.fillMaxWidth().aspectRatio(1f)) { bm?.let { drawImage(it, dstSize = androidx.compose.ui.unit.IntSize(size.width.toInt(), size.height.toInt())) } }
            Text(loc(Stickers.name(id)), color = Color.White, fontSize = 10.sp, maxLines = 1)
        }
    }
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
