// Ported from Bombocut/Editor/FontPicker.swift: the Font settings (FontMenu: a big bubble with the font's name in
// the font itself, its thickness and italic) and all the fonts (FontBrowser: tabs Liked, Imported, then by look,
// tiles showing your words in each font; tap picks, double tap likes, Add font imports .ttf / .otf from Files, hold
// an imported one to remove it). iOS shows the browser as a layer above the panel; here it takes the panel's place
// until Done. Changes show on the video right away.
package cz.krechler.bombocut.editor

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.FormatItalic
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Fonts
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionFont
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.FontCatalog
import cz.krechler.bombocut.model.FontCatalogData
import cz.krechler.bombocut.model.FontChoice
import cz.krechler.bombocut.model.FontFamily as BomboFamily
import cz.krechler.bombocut.model.FontPicking
import cz.krechler.bombocut.model.FontTab
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** A face as a Compose font family (the phone's own face when the file is missing). */
private fun composeFont(ps: String?, weight: Double?, builtIn: CaptionFont = CaptionFont.heavy): FontFamily =
    FontFamily(ps?.let { Fonts.typeface(it, weight) } ?: TextRenderer.typeface(builtIn))

/**
 * The Font settings. `pick`: a font chosen (one undo step). `browsing` / `setBrowsing`: whether all the fonts show
 * in the panel's place (the panel hides its other rows meanwhile).
 */
@Composable
fun FontMenu(style: CaptionStyle, sample: String, browsing: Boolean, setBrowsing: (Boolean) -> Unit, pick: (FontChoice) -> Unit) {
    if (browsing) { FontBrowser(style, sample, pick) { setBrowsing(false) }; return }
    val cur = FontCatalog.lookup(style.fontName, style.fontWeight)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        // the font's name, written in the font, at its thickness and slant
        val title: String
        val face: FontFamily
        if (cur != null) {
            val (f, w) = cur.family.resolve(cur.weight, cur.italic)
            title = cur.family.title
            face = composeFont(f.ps, w)
        } else {
            title = loc(FontPicking.builtIn.firstOrNull { it.first == style.font }?.second ?: "System")
            face = composeFont(null, null, style.font)
        }
        Row(Modifier.width(158.dp).heightIn(min = 50.dp).background(Theme.panel2, RoundedCornerShape(50)).clickable { setBrowsing(true) }
                .padding(start = 16.dp, end = 12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = Color.White, fontFamily = face, fontSize = 20.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                 modifier = Modifier.weight(1f))
            Text("›", color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 18.sp)
        }
        // thin to heavy: the slider snaps to the weights the font really has
        val ws = cur?.let { it.family.weights(it.italic) } ?: emptyList()
        val usable = cur != null && ws.size > 1
        Column(Modifier.weight(1f)) {
            Text(if (usable) loc(FontPicking.weightName(Fonts.nearestStep(cur!!.weight))) else loc("Thickness"),
                 color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 1)
            var w by remember(style.fontName, style.fontWeight) { mutableStateOf(cur?.let { Fonts.nearest(it.weight, ws) } ?: 0.5) }
            if (usable) {
                BSlider(w, ws.first()..maxOf(ws.last(), ws.first() + 1), { v -> w = Fonts.nearest(v, ws) }) {
                    if (kotlin.math.abs(w - Fonts.nearest(cur!!.weight, ws)) > 0.5) {
                        val (f, aw) = cur.family.resolve(w, cur.italic)
                        pick(FontChoice(style.font, f.ps, aw))
                    }
                }
            } else BSlider(0.5, 0.0..1.0, {}, {})
        }
        if (cur != null && cur.family.hasItalic) {
            Box(Modifier.size(42.dp).background(if (cur.italic) Theme.accent else Theme.panel2, CircleShape)
                    .clickable {
                        val (f, aw) = cur.family.resolve(cur.weight, !cur.italic)
                        pick(FontChoice(style.font, f.ps, aw))
                    },
                contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.FormatItalic, loc("Italic"), tint = if (cur.italic) Color.Black else Color.White)
            }
        }
    }
}

/** All the fonts: tabs (heart Liked, folder Imported, then by look) and tiles showing your words in each font. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun FontBrowser(style: CaptionStyle, sample: String, pick: (FontChoice) -> Unit, done: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var likedRaw by remember { mutableStateOf(Defaults.store.string(FontPicking.likedKey) ?: "") }
    var tab by remember { mutableStateOf(FontTab.of(Defaults.store.string(FontPicking.tabKey) ?: "clean")) }
    var importNote by remember { mutableStateOf<String?>(null) }
    var version by remember { mutableIntStateOf(0) }
    val liked = FontPicking.liked(likedRaw)
    val current = FontCatalog.lookup(style.fontName, style.fontWeight)
    val shown = run {
        val line = sample.lineSequence().firstOrNull()?.trim().orEmpty()
        val t = line.ifEmpty { "Aa" }.let { if (style.caps) it.uppercase() else it }
        if (t.length > 14) t.take(13) + "…" else t
    }
    fun toggleLike(key: String) {
        val l = liked.toMutableList()
        if (key in l) l.remove(key) else l.add(key)
        likedRaw = l.joinToString(",")
        Defaults.store.set(FontPicking.likedKey, likedRaw)
    }
    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            val n = withContext(Dispatchers.IO) { Fonts.add(context, uris) }
            importNote = if (n == 0) loc("No new fonts in those files.") else null
            version++
        }
    }

    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Fonts"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        Box(Modifier.size(36.dp).background(Theme.accent, CircleShape).clickable(onClick = done), contentAlignment = Alignment.Center) {
            Text("✓", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 18.sp)
        }
    }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (t in FontTab.all) {
            val on = t == tab
            Row(Modifier.heightIn(min = 30.dp).background(if (on) Color.White else Theme.panel2, RoundedCornerShape(50))
                    .clickable { tab = t; Defaults.store.set(FontPicking.tabKey, t.key) }.padding(horizontal = 11.dp),
                verticalAlignment = Alignment.CenterVertically) {
                val ink = if (on) Color.Black else Color.White.copy(alpha = 0.85f)
                when (t) {
                    FontTab.Liked -> Icon(Icons.Filled.Favorite, loc("Liked"), tint = ink, modifier = Modifier.size(14.dp))
                    FontTab.Imported -> Icon(Icons.Filled.Folder, loc("Imported"), tint = ink, modifier = Modifier.size(14.dp))
                    is FontTab.Look -> Text(loc(t.title), color = ink, fontWeight = FontWeight.Bold, fontSize = 13.sp, maxLines = 1)
                }
            }
        }
    }

    /** One tile: the words in the font, its name under it; lime edge on the font you have, a heart when liked. */
    @Composable
    fun Tile(face: FontFamily, title: String, key: String, on: Boolean, modifier: Modifier, tap: () -> Unit, hold: (() -> Unit)? = null) {
        val shape = RoundedCornerShape(12.dp)
        Column(modifier.heightIn(min = 64.dp).background(Theme.panel2, shape)
                   .border(if (on) 2.5.dp else 0.dp, if (on) Theme.accent else Color.Transparent, shape)
                   .combinedClickable(onClick = tap, onDoubleClick = { tap(); toggleLike(key) }, onLongClick = hold)
                   .padding(horizontal = 6.dp, vertical = 8.dp),
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(shown, color = Color.White, fontFamily = face, fontSize = 20.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (key in liked) Icon(Icons.Filled.Favorite, null, tint = Theme.accent, modifier = Modifier.size(10.dp).padding(end = 2.dp))
                Text(title, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }

    @Composable
    fun FamilyTile(fam: BomboFamily, weight: Double?, modifier: Modifier, hold: (() -> Unit)? = null) {
        val on = current?.family?.id == fam.id
        val w = if (on) current!!.weight else weight ?: fam.defaultWeight
        val (f, aw) = fam.resolve(w, if (on) current!!.italic else false)
        Tile(composeFont(f.ps, aw), fam.title, fam.id, on, modifier, { pick(FontPicking.pickFamily(style, fam, weight)) }, hold)
    }

    @Composable
    fun BuiltInTile(f: CaptionFont, title: String, modifier: Modifier) {
        Tile(composeFont(null, null, f), loc(title), FontPicking.key(f), style.fontName == null && style.font == f, modifier,
             { pick(FontChoice(f, null, null)) })
    }

    @Composable
    fun Note(text: String) = Text(loc(text), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)

    @Composable
    fun Cell(c: FontCell, m: Modifier) {
        when (c) {
            is FontCell.BuiltIn -> BuiltInTile(c.font, c.title, m)
            is FontCell.Family -> if (!c.removable) FamilyTile(c.family, c.weight, m) else {
                var menu by remember { mutableStateOf(false) }
                Box(m) {
                    FamilyTile(c.family, null, Modifier.fillMaxWidth(), hold = { menu = true })
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem(text = { Text(loc("Remove font"), color = Color(0xFFFF453A)) },
                                         onClick = { menu = false; Fonts.remove(c.family); version++ })
                    }
                }
            }
            FontCell.Add -> Column(m.heightIn(min = 64.dp).background(Theme.panel2, RoundedCornerShape(12.dp))
                                       .clickable { importer.launch(arrayOf("*/*")) }.padding(vertical = 10.dp),
                                   horizontalAlignment = Alignment.CenterHorizontally) {
                Text("+", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 20.sp)
                Text(loc("Add font"), color = Color.White.copy(alpha = 0.7f), fontWeight = FontWeight.SemiBold, fontSize = 11.sp, maxLines = 1)
            }
        }
    }

    /** Three tiles a row. */
    @Composable
    fun Grid(cells: List<FontCell>) {
        cells.chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (c in row) Cell(c, Modifier.weight(1f))
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }

    when (val t = tab) {
        FontTab.Liked -> {
            if (liked.isEmpty()) Note("Double tap the font you have picked: it shows up here for quick access.")
            else Grid(liked.mapNotNull { k ->
                FontPicking.builtIn.firstOrNull { FontPicking.key(it.first) == k }?.let { FontCell.BuiltIn(it.first, it.second) }
                    ?: FontCatalog.families.firstOrNull { it.id == k }?.let { FontCell.Family(it, null) }
            })
        }
        FontTab.Imported -> {
            val imported = remember(version) { FontCatalog.imported }
            Grid(listOf(FontCell.Add) + imported.map { FontCell.Family(it, null, removable = true) })
            importNote?.let { Note(it) }
            Note("Add .ttf or .otf files from Files. Hold an added font to remove it. Use only fonts you have the rights to.")
        }
        is FontTab.Look -> {
            Grid(FontCatalogData.bundled.filter { t.look in it.looks }.map { FontCell.Family(it, FontPicking.previewWeight(it, t.look)) } +
                 FontPicking.builtIn.filter { it.third == t.look }.map { FontCell.BuiltIn(it.first, it.second) })
            Note("Fonts from Google Fonts, free to use in your videos.")
        }
    }
}

/** A tile of the browser: a phone font, a family (at the weight the tab shows), or Add font. */
sealed class FontCell {
    data class BuiltIn(val font: CaptionFont, val title: String) : FontCell()
    data class Family(val family: BomboFamily, val weight: Double?, val removable: Boolean = false) : FontCell()
    object Add : FontCell()
}
