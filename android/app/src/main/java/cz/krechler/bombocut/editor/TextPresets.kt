// Ported from Bombocut/Editor/TextPresets.swift (TextPresetsTab): the Presets tab of a text layer. Tap one to give
// the text its look, Save makes one from the text, hold one to update it with the text's look, rename it or delete
// it. Works like the caption presets (CaptionsPanel PresetsTab). The presets: model/TextPresets.kt.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Fonts
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.TextPreset
import cz.krechler.bombocut.model.TextPresetStore

/** `style`: the text's style now; `set`: the text takes a new style (one undo step). */
@Composable
fun TextPresetsTab(style: CaptionStyle, set: (CaptionStyle) -> Unit) {
    var presets by remember { mutableStateOf(TextPresetStore.load()) }
    var saving by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf<TextPreset?>(null) }
    fun store(list: List<TextPreset>) { presets = list; TextPresetStore.save(list) }
    val cells: List<TextPreset?> = presets + listOf(null)   // null: the Save tile
    cells.chunked(4).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (p in row) Box(Modifier.weight(1f)) {
                if (p == null) SaveTile { saving = true }
                else PresetCard(p, TextPreset.look(p.style) == TextPreset.look(style),
                    apply = { set(TextPreset.applied(p, style)) },
                    update = { store(presets.map { if (it.id == p.id) it.copy(style = style) else it }) },
                    rename = { renaming = p },
                    delete = { store(presets.filter { it.id != p.id }) })
            }
            repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
    Text(loc("A preset holds the whole look of the text: size, spacing, font, colors, outline, shadow and box. Save makes one from this text; hold a preset to update it with the current look, rename it or delete it."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    if (saving || renaming != null) {
        val old = renaming
        var name by remember(old) { mutableStateOf(old?.name ?: "") }
        AlertDialog(
            onDismissRequest = { saving = false; renaming = null },
            title = { Text(loc(if (old == null) "Save preset" else "Rename")) },
            text = { OutlinedTextField(name, { name = it }, singleLine = true, placeholder = { Text(loc("Name")) }) },
            confirmButton = {
                TextButton({
                    val n = name.trim()
                    if (old == null) store(presets + TextPreset(name = n.ifEmpty { "${loc("Preset")} ${presets.size + 1}" }, style = style))
                    else if (n.isNotEmpty()) store(presets.map { if (it.id == old.id) it.copy(name = n) else it })
                    saving = false; renaming = null
                }) { Text(loc("Save")) }
            },
            dismissButton = { TextButton({ saving = false; renaming = null }) { Text(loc("Cancel")) } },
        )
    }
}

@Composable
private fun SaveTile(tap: () -> Unit) {
    Column(Modifier.fillMaxWidth().heightIn(min = 84.dp).background(Theme.panel2, RoundedCornerShape(14.dp)).clickable(onClick = tap)
               .padding(vertical = 14.dp),
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("+", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 22.sp)
        Text(loc("Save"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp)
    }
}

private fun RGBA.ink(alpha: Double = a) = Color(r.toFloat().coerceIn(0f, 1f), g.toFloat().coerceIn(0f, 1f), b.toFloat().coerceIn(0f, 1f),
                                               alpha.toFloat().coerceIn(0f, 1f))

/** "Aa" in the preset's font and colors (on its box), its name under it; hold it for update, rename, delete. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PresetCard(p: TextPreset, selected: Boolean, apply: () -> Unit, update: () -> Unit, rename: () -> Unit, delete: () -> Unit) {
    val st = p.style
    var menu by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    Box {
        Column(
            Modifier.fillMaxWidth().heightIn(min = 84.dp).background(Color.Black, shape)
                .border(if (selected) 2.5.dp else 1.dp, if (selected) Theme.accent else Theme.line, shape)
                .combinedClickable(onClick = apply, onLongClick = { menu = true })
                .padding(vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(if (st.caps) "AA" else "Aa", color = st.text.ink(), fontFamily = FontFamily(Fonts.typeface(st)), fontSize = 22.sp,
                 modifier = Modifier.background(if (st.box) st.boxColor.ink(st.boxOpacity) else Color.Transparent, RoundedCornerShape(6.dp))
                     .padding(horizontal = 8.dp, vertical = 2.dp))
            Text(p.name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp, maxLines = 1,
                 modifier = Modifier.padding(horizontal = 6.dp))
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem(text = { Text(loc("Update with current look")) }, onClick = { menu = false; update() })
            DropdownMenuItem(text = { Text(loc("Rename")) }, onClick = { menu = false; rename() })
            DropdownMenuItem(text = { Text(loc("Delete"), color = Color(0xFFFF453A)) }, onClick = { menu = false; delete() })
        }
    }
}
