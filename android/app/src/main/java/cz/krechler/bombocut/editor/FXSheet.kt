// The Effects panel (iOS FXSheet.swift): what it works on, the library of effects and every effect's settings.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BlurOn
import androidx.compose.material.icons.filled.CallToAction
import androidx.compose.material.icons.filled.Camera
import androidx.compose.material.icons.filled.Casino
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Contrast
import androidx.compose.material.icons.filled.Cyclone
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.FlipToBack
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.IndeterminateCheckBox
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LensBlur
import androidx.compose.material.icons.filled.RemoveCircle
import androidx.compose.material.icons.filled.Theaters
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.Waves
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.BokehBlades
import cz.krechler.bombocut.model.BokehSubject
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ContactShadowFX
import cz.krechler.bombocut.model.CopyProp
import cz.krechler.bombocut.model.DadcamColor
import cz.krechler.bombocut.model.DadcamResolution
import cz.krechler.bombocut.model.FXFavoriteStacks
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FXStack
import cz.krechler.bombocut.model.GaussianBlurFX
import cz.krechler.bombocut.model.HoldFrames
import cz.krechler.bombocut.model.LibraryShelf
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.SavedFXStack
import cz.krechler.bombocut.model.ShakeStyle
import cz.krechler.bombocut.model.StopMotionFX
import cz.krechler.bombocut.model.VHSText

// MARK: Effects (iOS FXSheet, iOS 1.5 13): effects stack. A tap puts an effect on top of the others, a tap on one that
// is on takes it off; with two or more each tile shows its number and Order changes the order. Settings behind Fine-tune.

/** What the Effects panel works on: the picked text, picture, video or adjustment layer, else a Stack, else the clip. */
val EditorModel.fxLayer: Overlay? get() = selectedOverlay
/** iOS 1.5 24: a Stack takes the whole frame effects and the shadows on its picture. */
val EditorModel.fxStack: ClipStack? get() = if (selectedOverlay == null) selectedStack else null
/** On an adjustment layer: its effects go on the whole frame under it. */
val EditorModel.fxOnAdjustment: Boolean get() = fxLayer?.isAdjustment == true
val EditorModel.canFX: Boolean get() = selectedOverlay != null || selectedStack != null || selectedIndex != null
/** The effects the picked clip, layer or Stack can take (a text no VHS or Dadcam, an adjustment layer and a Stack only
 *  the ones that work on a whole picture, see `FXKind.fits` and `FXKind.fitsStack`). */
fun EditorModel.fxFits(kind: FXKind): Boolean = fxLayer?.let { kind.fits(it) } ?: if (fxStack != null) kind.fitsStack else true
/** Every effect on the picked clip or layer, in order. */
val EditorModel.editedFXs: List<ClipFX>
    get() = if (selectedOverlay != null) fxLayer?.fxs ?: emptyList() else fxStack?.fxs ?: selectedIndex?.let { project.clips[it].fxs } ?: emptyList()
val EditorModel.editedFX: ClipFX? get() = editedFXs.firstOrNull()

/** The whole stack, one undo step. */
fun EditorModel.setFXs(all: List<ClipFX>) {
    selectedOverlay?.let { o ->
        val fit = all.filter { it.kind.fits(o) }
        if (fit != o.fxs) changeOverlay(o.id) { it.withFXs(fit) }
        return
    }
    fxStack?.let { st ->
        val fit = all.filter { it.kind.fitsStack }
        if (fit != st.fxs) changeStack { it.withFXs(fit) }
        return
    }
    val i = selectedIndex ?: return
    if (project.clips[i].fxs == all) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].withFXs(all) }) }
}

/** One effect changed in the stack (its kind stays), remembered for next time (iOS FXMemory). */
fun EditorModel.setFX(fx: ClipFX) {
    val all = editedFXs
    val j = all.indexOfFirst { it.kind == fx.kind }
    if (j < 0) return
    setFXs(all.toMutableList().also { it[j] = fx })
    fx.remember()
}

/** A tap on a tile: on top of the others, or off when it is on; a short note when it doesn't go well with the rest. */
fun EditorModel.toggleFX(kind: FXKind) {
    val all = editedFXs.toMutableList()
    val j = all.indexOfFirst { it.kind == kind }
    if (j >= 0) { all.removeAt(j); setFXs(all); return }
    if (!fxFits(kind)) return
    val before = FXStack.warning(all)
    all.add(ClipFX.remembered(kind))
    FXStack.warning(all)?.let { if (it != before) toast(loc(it)) }
    setFXs(all)
}

/**
 * A saved stack of effects (iOS 1.5.2 37): its effects instead of the ones on, in its order with its settings, one undo
 * step (a preset: tapped twice it stays the same). The ones that don't work here are left out (a text takes no VHS, a
 * Stack no Censor), with a short note.
 */
fun EditorModel.applyFXStack(s: SavedFXStack) {
    if (!canFX) return
    val fitting = s.fitting { fxFits(it) }
    if (fitting.isEmpty()) { toast(loc("None of these effects work here.")); return }
    setFXs(fitting)
    if (fitting.size < s.effects.size) toast(loc("Some effects of this stack don't work here and were left out."))
}

/** The effect's little sign in the Order list (iOS FXKind.icon). */
val FXKind.icon: ImageVector get() = when (this) {
    FXKind.cameraShake -> Icons.Filled.Vibration
    FXKind.censor -> Icons.Filled.VisibilityOff
    FXKind.censorBar -> Icons.Filled.IndeterminateCheckBox
    FXKind.vhs -> Icons.Filled.Tv
    FXKind.dropShadow -> Icons.Filled.FlipToBack
    FXKind.stopMotion -> Icons.Filled.Theaters
    FXKind.slowShutter -> Icons.Filled.Camera
    FXKind.dadcam -> Icons.Filled.Videocam
    FXKind.contactShadow -> Icons.Filled.CallToAction
    FXKind.lowQuality -> Icons.Filled.GridOn
    FXKind.lensBlur -> Icons.Filled.LensBlur
    FXKind.helios -> Icons.Filled.Cyclone
    FXKind.gaussianBlur -> Icons.Filled.BlurOn
    FXKind.invertColor -> Icons.Filled.Contrast
    FXKind.wiggle -> Icons.Filled.Waves
}

@Composable
fun FXSheet(model: EditorModel) {
    if (!model.canFX) { Text(loc("Effects"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp); return }
    val on = model.editedFXs
    val picked = listOf(model.selectedClipID, model.selectedOverlayID, model.selectedStackID)
    // the effect whose settings are open (Fine-tune) instead of the library
    var focus by remember(picked) { mutableStateOf<FXKind?>(null) }
    var ordering by remember(picked) { mutableStateOf(false) }
    val haptic = LocalHapticFeedback.current
    LaunchedEffect(on.size) { if (on.size < 2) ordering = false }
    if (ordering && on.size > 1) PanelMenu({ ordering = false }) { FXOrderList(model) { ordering = false } }
    val fx = focus?.let { k -> on.firstOrNull { it.kind == k } }
    if (fx != null) {
        AdjustHeader(fx.kind.title) { focus = null }
        FXSettings(model, fx)
        FXButton("Reset") { model.setFX(ClipFX.factory(fx.kind)) }
        AnyApplyRow(model, CopyProp.fx)
        return
    }
    fun pick(k: FXKind) { model.toggleFX(k); haptic.performHapticFeedback(HapticFeedbackType.SegmentTick) }
    /** Puts the effect on (if it isn't yet) and opens its settings. */
    fun open(k: FXKind) { if (on.none { it.kind == k }) pick(k); focus = k }
    Row(Modifier.fillMaxWidth().height(30.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Effects"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        if (on.size > 1) Row(Modifier.height(30.dp).background(Theme.panel2, RoundedCornerShape(50)).clickable { ordering = true }.padding(horizontal = 12.dp),
                             verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Icon(Icons.Filled.Layers, null, tint = Color.White.copy(alpha = 0.9f), modifier = Modifier.size(14.dp))
            Text(loc("Order").uppercase(), color = Color.White.copy(alpha = 0.9f), fontWeight = FontWeight.Black, fontSize = 13.sp, maxLines = 1)
        }
    }
    val offered = LibraryShelf.fxLibrary.filter { model.fxFits(it) }
    // the saved stacks with something that works on what is picked, first in Favorites
    val stacks = FXFavoriteStacks.shared.all.filter { st -> st.fitting { model.fxFits(it) }.isNotEmpty() }
    var renaming by remember { mutableStateOf<SavedFXStack?>(null) }
    renaming?.let { RenameStack(it) { renaming = null } }
    // Favorites, All and the categories on top (iOS 1.4 31)
    LibraryShelfView(LibraryShelf.Library.effects, LibraryShelf.used(LibraryShelf.fxCategories, offered.map { LibraryShelf.categories(it) }),
                     "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.",
                     moreFavorites = stacks.isNotEmpty()) { shelf, favorites, toggle ->
        if (shelf == LibraryShelf.FAVORITES && stacks.isNotEmpty()) LibraryGrid(stacks) { st, mod ->
            FXStackCard(st, st.matches(on), mod, rename = { renaming = st }, delete = { FXFavoriteStacks.shared.delete(st.id) }) {
                model.applyFXStack(st); haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
            }
        }
        val kinds = LibraryShelf.filter(offered, shelf, favorites, { LibraryShelf.favoriteID(it) }, { LibraryShelf.categories(it) })
        LibraryGrid(kinds) { k, mod ->
            val n = on.indexOfFirst { it.kind == k }.takeIf { it >= 0 }
            val fid = LibraryShelf.favoriteID(k)
            // Censor Bar opens its settings right away when it goes on, which starts finding the eyes: on its own it
            // shows nothing until they are found
            LibraryTile(k.title, n != null, mod, pick = { if (k == FXKind.censorBar && n == null) open(k) else pick(k) }, adjust = { open(k) },
                        badge = if (on.size > 1) n?.plus(1) else null, liked = fid in favorites, toggleLike = { toggle(fid) }) { FXPreview(k, it) }
        }
    }
    FXStack.warning(on)?.let { WarningNote(it) }
    if (model.fxOnAdjustment) FXNote(if (model.fxLayer?.area == null) "On everything under this layer, for as long as it runs."
                                     else "On the layer's area (Area tool), for as long as it runs.")
    else if (model.fxStack != null) FXNote("On the whole Stack. Censor, Stop Motion and Slow Shutter go on the clips inside (Open stack).")
    // the effects with their settings on others: clips, layers that take them, Stacks (iOS ApplyRow .fx / .overlayFX)
    if (on.isNotEmpty()) AnyApplyRow(model, CopyProp.fx)
}

// MARK: Parts of an effect's settings

/** One line that gets smaller when it doesn't fit (iOS minimumScaleFactor 0.7). */
@Composable
fun FitText(text: String, color: Color, size: TextUnit, weight: FontWeight = FontWeight.Bold, modifier: Modifier = Modifier) =
    BasicText(text, modifier, TextStyle(color = color, fontSize = size, fontWeight = weight, textAlign = TextAlign.Center), maxLines = 1, softWrap = false,
              autoSize = TextAutoSize.StepBased(size * 0.7f, size, 0.5.sp))

/** A gray title over a row of choices or a color. */
@Composable
fun FXLabel(text: String) = Text(loc(text), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp)

/** A short orange note (iOS warningNote): nothing is blocked. */
@Composable
fun WarningNote(text: String) {
    val orange = Color(0xFFFF9F0A)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.Warning, null, tint = orange, modifier = Modifier.padding(top = 1.dp).size(15.dp))
        Text(loc(text), color = orange, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)
    }
}

/** A gray line under an effect's settings. */
@Composable
fun FXNote(text: String) = Text(loc(text), color = Theme.muted, fontSize = 13.sp, lineHeight = 17.sp)

/** A capsule as wide as its room: a choice (lime when on) or a button. */
@Composable
private fun Capsule(title: String, on: Boolean, height: Int, modifier: Modifier = Modifier, weight: FontWeight = FontWeight.Bold, icon: ImageVector? = null, tap: () -> Unit) {
    val ink = if (on) Color.Black else Color.White
    Row(modifier.height(height.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable(onClick = tap)
            .semantics { selected = on }.padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
        if (icon != null) Icon(icon, null, tint = ink, modifier = Modifier.size(17.dp))
        FitText(title, ink, 15.sp, weight)
    }
}

/** A button over the whole width (Reset, Shuffle, Analyze). */
@Composable
fun FXButton(title: String, icon: ImageVector? = null, on: Boolean = false, enabled: Boolean = true, tap: () -> Unit) =
    Capsule(loc(title), on, 40, Modifier.fillMaxWidth(), FontWeight.SemiBold, icon) { if (enabled) tap() }

/** A row of choices, one is on (iOS segment / FXChoiceRow); `title`: what it is about, over them. */
@Composable
fun <T> FXChoices(title: String?, options: List<T>, current: T, name: (T) -> String, pick: (T) -> Unit) =
    FXChoiceRow(title, options, { it == current }, name, pick)

/** The same where more of them can be on (Invert Color's channels). */
@Composable
fun <T> FXChoiceRow(title: String?, options: List<T>, on: (T) -> Boolean, name: (T) -> String, pick: (T) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (title != null) FXLabel(title)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (o in options) Capsule(loc(name(o)), on(o), 36, Modifier.weight(1f)) { pick(o) }
        }
    }
}

/** One setting on a slider, its number on the right. While it moves the picture shows it live (iOS editFX), the lifted
 *  finger saves it. */
@Composable
fun FXSlider(label: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, degrees: Boolean = false, set: (Double) -> Unit) {
    var v by remember(label, value) { mutableStateOf(value) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row {
            Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
            Text(if (degrees) "${Math.round(v)}°" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        }
        LiveSlider(v.coerceIn(range), range, { v = it }, set)
    }
}

/** A color of an effect: a tap sets it, a slider in the color menu shows it live. */
@Composable
fun FXColor(title: String, current: RGBA, set: (RGBA) -> Unit) {
    val model = LocalEditor.current
    val last = remember { arrayOfNulls<RGBA>(1) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FXLabel(title)
        ColorControl(current, set, live = { c -> last[0] = c; model?.tryLive { set(c) } }, ended = { model?.tryEnded(); last[0]?.let(set); last[0] = null })
    }
}

// MARK: Order

/** The Order list (iOS 1.5 13): the effects on the clip or layer, the top one goes on last (on top of the others), like
 *  layers. Drag to change the order, the minus takes one off. Each keeps the number its tile shows. */
@Composable
private fun FXOrderList(model: EditorModel, done: () -> Unit) {
    val all = model.editedFXs
    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Order"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
            Box(Modifier.size(32.dp).background(Theme.accent, CircleShape).clickable(onClick = done), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Check, loc("Done"), tint = Theme.bg, modifier = Modifier.size(18.dp))
            }
        }
        Text(loc("Drag to change the order. The top one goes on last, on top of the others."), color = Theme.muted, fontWeight = FontWeight.SemiBold,
             fontSize = 13.sp, lineHeight = 17.sp)
        OrderRows(all.reversed()) { model.setFXs(it.reversed()) }
        // the whole stack, in this order with every setting, under the effects' names (hold it in Favorites to rename it)
        val saved = FXFavoriteStacks.shared.all.any { it.matches(all) }
        FXButton(if (saved) "In Favorites" else "Save to Favorites", if (saved) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, on = saved, enabled = !saved) {
            if (FXFavoriteStacks.shared.add(all) { loc(it.title) } != null) model.toast(loc("Saved to Favorites in Effects"))
        }
        FXNote("The order changes how the picture looks mix (VHS, Dadcam) and the two shadows. Censor, Camera Shake, Stop Motion and Slow Shutter always work at their own step.")
        FXStack.warning(all)?.let { WarningNote(it) }
    }
}

/** The rows of the Order list, top to bottom; `set` gets the new order. */
@Composable
private fun OrderRows(shown: List<ClipFX>, set: (List<ClipFX>) -> Unit) {
    val rowDp = 48.dp
    val row = with(LocalDensity.current) { rowDp.toPx() }
    val haptic = LocalHapticFeedback.current
    // the row under the finger, how far it went and the place it would land on
    var held by remember { mutableStateOf<FXKind?>(null) }
    var moved by remember { mutableFloatStateOf(0f) }
    val from = shown.indexOfFirst { it.kind == held }
    val to = if (from < 0) -1 else (from + Math.round(moved / row)).coerceIn(shown.indices)
    LaunchedEffect(to) { if (from >= 0 && to != from) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick) }
    val now by rememberUpdatedState(shown)
    val drop by rememberUpdatedState {
        if (from >= 0 && to != from) set(shown.toMutableList().also { it.add(to, it.removeAt(from)) })
        held = null; moved = 0f
    }
    Column(Modifier.background(Theme.panel2, RoundedCornerShape(12.dp))) {
        for ((i, f) in shown.withIndex()) key(f.kind) {
            val mine = i == from
            // the others make room
            val shift = if (from < 0 || mine) 0 else if (i in (from + 1)..to) -1 else if (i in to until from) 1 else 0
            val y = if (mine) moved.coerceIn(-from * row, (shown.size - 1 - from) * row) else shift * row
            Row(Modifier.fillMaxWidth().zIndex(if (mine) 1f else 0f).offset { IntOffset(0, Math.round(y)) }.height(rowDp)
                    .background(if (mine) Color(0.2f, 0.21f, 0.23f) else Color.Transparent, RoundedCornerShape(12.dp)),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(44.dp, rowDp).clickable { set(now.filter { it.kind != f.kind }) }, contentAlignment = Alignment.CenterEnd) {
                    Icon(Icons.Filled.RemoveCircle, loc("Remove"), tint = Color(0xFFFF453A), modifier = Modifier.size(22.dp))
                }
                Text("${shown.size - i}", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 12.sp, lineHeight = 22.sp, textAlign = TextAlign.Center,
                     modifier = Modifier.size(22.dp).background(Theme.accent, CircleShape))
                Icon(f.kind.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
                Text(loc(f.kind.title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1, modifier = Modifier.weight(1f))
                Box(Modifier.size(52.dp, rowDp).pointerInput(f.kind) {
                        detectVerticalDragGestures(onDragStart = { held = f.kind; moved = 0f }, onDragEnd = { drop() }, onDragCancel = { held = null; moved = 0f }) { ch, d ->
                            ch.consume(); moved += d
                        }
                    }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.DragHandle, null, tint = Theme.muted, modifier = Modifier.size(22.dp))
                }
            }
        }
    }
}

// MARK: Saved stacks

/** A saved stack's new name (iOS: the Rename alert). */
@Composable
private fun RenameStack(st: SavedFXStack, close: () -> Unit) {
    var name by remember(st.id) { mutableStateOf(st.name) }
    AlertDialog(close, title = { Text(loc("Rename")) },
        text = { OutlinedTextField(name, { name = it }, singleLine = true, label = { Text(loc("Name")) }) },
        confirmButton = { TextButton({ FXFavoriteStacks.shared.rename(st.id, name); close() }) { Text(loc("Save")) } },
        dismissButton = { TextButton(close) { Text(loc("Cancel")) } })
}

/**
 * A saved stack of effects in Favorites (iOS 1.5.2 37): its effect cards lying on each other like a little deck (the
 * first effect on top, at most three shown, "+2" for more), still pictures, its name under it. Tap puts it on; a lime
 * frame when it is what is on; holding it offers Rename and Delete.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FXStackCard(stack: SavedFXStack, on: Boolean, modifier: Modifier, rename: () -> Unit, delete: () -> Unit, apply: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(12.dp)
    val shown = stack.effects.take(3)
    val more = stack.effects.size - shown.size
    val red = Color(0xFFF2453F)
    Box(modifier) {
        Column(Modifier.fillMaxWidth().background(Theme.panel2, shape).border(2.5.dp, if (on) Theme.accent else Color.Transparent, shape)
                   .combinedClickable(onClickLabel = loc("Saved stack of effects"), onLongClick = { menu = true }, onClick = apply).semantics { selected = on }.padding(6.dp),
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.fillMaxWidth().height(78.dp)) {
                Box(Modifier.align(Alignment.Center).offset((-6).dp, 6.dp), contentAlignment = Alignment.Center) {
                    // back to front: the last shown card lies at the back, turned and moved up a little
                    for ((k, f) in shown.withIndex().reversed()) Column(
                        Modifier.offset((9 * k).dp, (-6 * k).dp).rotate(6f * k).width(74.dp).shadow(3.dp, RoundedCornerShape(9.dp))
                            .background(Theme.bg, RoundedCornerShape(9.dp)).border(1.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(9.dp)).padding(4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        FXPreview(f.kind, Modifier.fillMaxWidth().height(40.dp).clip(RoundedCornerShape(6.dp)), still = 0.3)
                        FitText(loc(f.kind.title), Color.White.copy(alpha = 0.85f), 8.sp)
                    }
                }
                if (more > 0) Box(Modifier.align(Alignment.TopEnd).height(18.dp).background(Theme.accent, CircleShape).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
                    Text("+$more", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 11.sp, lineHeight = 13.sp)
                }
            }
            Box(Modifier.height(30.dp), contentAlignment = Alignment.Center) {
                Text(stack.name, color = if (on) Theme.accent else Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp, lineHeight = 13.sp,
                     letterSpacing = 0.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
            }
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text(loc("Rename")) }, { menu = false; rename() }, leadingIcon = { Icon(Icons.Filled.Edit, null) })
            DropdownMenuItem({ Text(loc("Delete"), color = red) }, { menu = false; delete() }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = red) })
        }
    }
}

// MARK: Settings

/** One effect's settings (iOS FXSheet, Dadcam / LowQuality / BokehControls.swift). */
@Composable
private fun FXSettings(model: EditorModel, fx: ClipFX) {
    val set = { n: ClipFX -> model.setFX(n) }
    when (fx.kind) {
        FXKind.cameraShake -> {
            val s = fx.shakeSettings
            FXChoices(null, ShakeStyle.entries, s.style, { it.title }) { set(fx.copy(shake = s.copy(style = it))) }
            FXSlider("Intensity", s.intensity) { set(fx.copy(shake = s.copy(intensity = it))) }
            FXSlider("Speed", s.frequency) { set(fx.copy(shake = s.copy(frequency = it))) }
            FXSlider("Rotation", s.rotation) { set(fx.copy(shake = s.copy(rotation = it))) }
            FXSlider("Motion blur", s.shutter, 0.0..360.0, degrees = true) { set(fx.copy(shake = s.copy(shutter = Math.round(it).toDouble()))) }
            // a layer's edges show anyway: it shakes without zooming
            if (model.fxLayer == null || model.fxOnAdjustment)
                OnOffRow("Hide edges", "Zooms in just enough that the frame's edges never show", s.autoZoom) { set(fx.copy(shake = s.copy(autoZoom = it))) }
            FXButton("Shuffle", Icons.Filled.Casino) { set(fx.copy(shake = s.copy(seed = s.seed + 1))) }
        }
        FXKind.censor, FXKind.censorBar -> CensorSettings(model, fx)
        FXKind.vhs -> {
            val v = fx.vhsSettings
            FXSlider("Intensity", v.intensity) { set(fx.copy(vhs = v.copy(intensity = it))) }
            FXSlider("Softness", v.softness) { set(fx.copy(vhs = v.copy(softness = it))) }
            FXSlider("Color bleed", v.bleed) { set(fx.copy(vhs = v.copy(bleed = it))) }
            FXSlider("Jitter", v.jitter) { set(fx.copy(vhs = v.copy(jitter = it))) }
            FXSlider("Noise", v.noise) { set(fx.copy(vhs = v.copy(noise = it))) }
            FXSlider("Dropouts", v.dropouts) { set(fx.copy(vhs = v.copy(dropouts = it))) }
            FXSlider("Scanlines", v.scanlines) { set(fx.copy(vhs = v.copy(scanlines = it))) }
            OnOffRow("Tracking band", "The noisy, torn strip near the bottom of the picture", v.tracking) { set(fx.copy(vhs = v.copy(tracking = it))) }
            if (v.tracking) FXSlider("Tracking", v.trackingAmount) { set(fx.copy(vhs = v.copy(trackingAmount = it))) }
            OnOffRow("Torn bottom", "The noisy strip at the very bottom, like a VCR's head switching", v.bottomNoise) { set(fx.copy(vhs = v.copy(bottomNoise = it))) }
            OnOffRow("Dark edges", "Ragged black edges left and right, like a tape on a TV", v.edges) { set(fx.copy(vhs = v.copy(edges = it))) }
            FXChoices("Screen text", VHSText.entries, v.text, { it.title }) { set(fx.copy(vhs = v.copy(text = it))) }
            OnOffRow("Clock", "When the clip was shot, under SP, like 3:48 PM", v.time) { set(fx.copy(vhs = v.copy(time = it))) }
            OnOffRow("Date stamp", "The day the clip was shot, bottom right, like a camcorder", v.date) { set(fx.copy(vhs = v.copy(date = it))) }
            OnOffRow("Timecode", "A running timecode in a black box", v.timecode) { set(fx.copy(vhs = v.copy(timecode = it))) }
        }
        FXKind.dropShadow -> {
            val s = fx.shadowSettings
            FXNote("Shows where the picture doesn't fill the frame: cropped, zoomed out or moving.")
            FXColor("Shadow color", s.color) { set(fx.copy(shadow = s.copy(color = it))) }
            FXSlider("Shadow opacity", s.opacity) { set(fx.copy(shadow = s.copy(opacity = it))) }
            FXSlider("Shadow blur", s.blur) { set(fx.copy(shadow = s.copy(blur = it))) }
            FXSlider("Shadow distance", s.distance) { set(fx.copy(shadow = s.copy(distance = it))) }
            FXSlider("Shadow angle", s.angle, 0.0..360.0, degrees = true) { set(fx.copy(shadow = s.copy(angle = Math.round(it).toDouble()))) }
        }
        FXKind.contactShadow -> {
            val s = fx.contactSettings
            FXNote("The picture stands on its bottom edge. Follows a cut-out, a GIF or a crop.")
            FXChoices("Shadow direction", listOf(false, true), s.behind, { if (it) "Behind" else "In front" }) { set(fx.copy(contact = s.copy(behind = it))) }
            FXSlider("Shadow angle", s.angle, ContactShadowFX.angles, degrees = true) { set(fx.copy(contact = s.copy(angle = Math.round(it).toDouble()))) }
            FXSlider("Shadow length", s.length) { set(fx.copy(contact = s.copy(length = it))) }
            FXSlider("Shadow opacity", s.opacity) { set(fx.copy(contact = s.copy(opacity = it))) }
            FXSlider("Shadow blur", s.blur) { set(fx.copy(contact = s.copy(blur = it))) }
            FXSlider("Shadow fade", s.fade) { set(fx.copy(contact = s.copy(fade = it))) }
        }
        FXKind.stopMotion -> {
            val m = fx.stopMotionSettings
            FXNote("Each picture is held, the keyframes step with it. Nothing slows down.")
            RateButtons(m.fps) { set(fx.copy(stopMotion = m.copy(fps = it))) }
        }
        FXKind.slowShutter -> {
            val m = fx.slowShutterSettings
            FXNote("A long exposure for every picture, then held like stop motion.")
            RateButtons(m.fps) { set(fx.copy(slowShutter = m.copy(fps = it))) }
            FXSlider("Exposure", m.shutter, 0.1..1.0) { set(fx.copy(slowShutter = m.copy(shutter = it))) }
        }
        FXKind.dadcam -> {
            val d = fx.dadcamSettings
            FXSlider("Strength", d.strength) { set(fx.copy(dadcam = d.copy(strength = it))) }
            ResolutionSlider(d.resolution) { set(fx.copy(dadcam = d.copy(resolution = it))) }
            FXSlider("Glow", d.glow) { set(fx.copy(dadcam = d.copy(glow = it))) }
            FXSlider("Stars", d.stars) { set(fx.copy(dadcam = d.copy(stars = it))) }
            FXSlider("Lens dirt", d.dirt) { set(fx.copy(dadcam = d.copy(dirt = it))) }
            FXSlider("Sharpening", d.sharpen) { set(fx.copy(dadcam = d.copy(sharpen = it))) }
            FXChoices("Color", DadcamColor.entries, d.color, { it.title }) { set(fx.copy(dadcam = d.copy(color = it))) }
        }
        FXKind.lowQuality -> {
            val q = fx.lowQualitySettings
            FXSlider("Pixelation", q.pixelation) { set(fx.copy(lowQuality = q.copy(pixelation = it))) }
            FXSlider("Color loss", q.colorLoss) { set(fx.copy(lowQuality = q.copy(colorLoss = it))) }
            FXSlider("Sharpness loss", q.blur) { set(fx.copy(lowQuality = q.copy(blur = it))) }
            FXSlider("Sharpening", q.sharpen) { set(fx.copy(lowQuality = q.copy(sharpen = it))) }
            FXSlider("Noise", q.noise) { set(fx.copy(lowQuality = q.copy(noise = it))) }
            FXNote("Put the same Low Quality on a text or a GIF over the clip: it gets the same blocks, so it matches.")
        }
        FXKind.lensBlur -> {
            val l = fx.lensSettings
            FXSlider("Amount", l.amount) { set(fx.copy(lens = l.copy(amount = it))) }
            FXChoices("Blades", BokehBlades.entries, l.blades, { it.title }) { set(fx.copy(lens = l.copy(blades = it))) }
            FXSlider("Imperfections", l.imperfections) { set(fx.copy(lens = l.copy(imperfections = it))) }
            FXSlider("Highlights", l.highlights) { set(fx.copy(lens = l.copy(highlights = it))) }
            OnOffRow("Use subject", "The subject stays sharp, only the background blurs, like a shallow focus", l.useSubject) { set(fx.copy(lens = l.copy(useSubject = it))) }
            if (l.useSubject) FXChoices("Subject", BokehSubject.entries, l.subject, { it.title }) { set(fx.copy(lens = l.copy(subject = it))) }
        }
        FXKind.helios -> {
            val h = fx.heliosSettings
            FXSlider("Amount", h.amount) { set(fx.copy(helios = h.copy(amount = it))) }
            FXSlider("Swirl", h.swirl) { set(fx.copy(helios = h.copy(swirl = it))) }
            FXSlider("Sharp area", h.sharpArea) { set(fx.copy(helios = h.copy(sharpArea = it))) }
            FXSlider("Highlights", h.highlights) { set(fx.copy(helios = h.copy(highlights = it))) }
            OnOffRow("Keep the subject sharp", "The subject stays sharp anywhere in the frame, not only in the middle", h.useSubject) { set(fx.copy(helios = h.copy(useSubject = it))) }
            if (h.useSubject) FXChoices("Subject", BokehSubject.entries, h.subject, { it.title }) { set(fx.copy(helios = h.copy(subject = it))) }
        }
        FXKind.gaussianBlur -> {
            FXSlider("Amount", fx.gaussianSettings.amount) { set(fx.copy(gaussian = GaussianBlurFX(it))) }
            FXNote("Softens the whole picture. On a GIF, a cut-out or a text its edge blurs too.")
        }
        FXKind.invertColor -> {
            val v = fx.invertSettings
            FXChoiceRow("Channels", listOf("R", "G", "B"), { if (it == "R") v.red else if (it == "G") v.green else v.blue }, { it }) {
                set(fx.copy(invert = when (it) { "R" -> v.copy(red = !v.red); "G" -> v.copy(green = !v.green); else -> v.copy(blue = !v.blue) }))
            }
            FXNote("Turns the colors to their negative. Switch R, G or B off to keep that channel as it is. On a GIF, a cut-out or a text the see-through parts stay see-through.")
        }
        FXKind.wiggle -> {
            val w = fx.wiggleSettings
            FXSlider("Amount", w.amount) { set(fx.copy(wiggle = w.copy(amount = it))) }
            FXSlider("Size", w.size) { set(fx.copy(wiggle = w.copy(size = it))) }
            HoldFramesSlider(w.hold, "Smooth") { set(fx.copy(wiggle = w.copy(hold = it))) }
            if (w.isSmooth) FXSlider("Speed", w.speed) { set(fx.copy(wiggle = w.copy(speed = it))) }
            FXNote("Moves the picture a little, like a hand drawn animation. Hold frames is how long one drawing stays before it jumps to the next, all the way left it flows smoothly. On a GIF, a cut-out or a text the edge wobbles too.")
        }
    }
}

/** The frame rates as buttons (a new rate builds the video again, so no slider). */
@Composable
private fun RateButtons(fps: Double, set: (Double) -> Unit) =
    FXChoiceRow("Frame rate", StopMotionFX.rates, { Math.abs(fps - it) < 0.01 }, { "${it.toInt()} fps" }, set)

/** Hold frames (iOS 1.5.2 45): how many frames one drawing of an effect stands, a light tick on each. All the way left
 *  (0) it is off, called `off` there. */
@Composable
private fun HoldFramesSlider(current: Int, off: String, set: (Int) -> Unit) {
    var n by remember(current) { mutableStateOf(current.coerceIn(0, HoldFrames.most)) }
    val haptic = LocalHapticFeedback.current
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row {
            Text(loc("Hold frames"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
            Text(if (n <= 0) loc(off) else "$n", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        }
        LiveSlider(n.toDouble(), 0.0..HoldFrames.most.toDouble(), { x ->
            val k = Math.round(x).toInt()
            if (k != n) { haptic.performHapticFeedback(HapticFeedbackType.SegmentTick); n = k }
        }) { set(Math.round(it).toInt()) }
        Row {
            Text(loc(off), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 11.sp, modifier = Modifier.weight(1f))
            Text("${HoldFrames.most}", color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 11.sp)
        }
    }
}

/** Dadcam's resolution (iOS 1.5 18): one slider from 144p to 720p that snaps to the standard qualities, a light tick on
 *  each. */
@Composable
private fun ResolutionSlider(current: DadcamResolution, set: (DadcamResolution) -> Unit) {
    var r by remember(current) { mutableStateOf(current) }
    val haptic = LocalHapticFeedback.current
    val all = DadcamResolution.entries
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row {
            Text(loc("Resolution"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
            Text(r.title, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        }
        LiveSlider(r.step.toDouble(), 0.0..(all.size - 1).toDouble(), { x ->
            val n = DadcamResolution.snapped(x)
            if (n != r) { haptic.performHapticFeedback(HapticFeedbackType.SegmentTick); r = n }
        }) { set(DadcamResolution.snapped(it)) }
        Row {
            Text(all.first().title, color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 11.sp, modifier = Modifier.weight(1f))
            Text(all.last().title, color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 11.sp)
        }
    }
}
