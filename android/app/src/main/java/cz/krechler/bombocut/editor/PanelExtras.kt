// Around an open panel (iOS EditorView.swift Panel grab, PanelUndoBar) and the lime Paste button (iOS PasteControl.swift):
// pull the panel down to close it, undo / redo for what was done in it, a copied picture, video or text as a layer.
package cz.krechler.bombocut.editor

import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.home.ImportFlow
import cz.krechler.bombocut.model.Defaults
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: Pull a panel down

/** How far a panel is pulled down; let go far enough (or thrown) it closes, else it goes back. */
class PanelPull {
    val y = Animatable(0f)
    companion object {
        /** In points: the pull, and the speed when let go (points a second). */
        fun closes(pull: Float, speed: Float) = pull > 60 || pull + speed * 0.3f > 150
    }
}

/** The panel moves with the pull. */
fun Modifier.pulled(p: PanelPull): Modifier = offset { IntOffset(0, p.y.value.toInt()) }

/** The part of the panel to pull it by (its top row). */
@Composable
fun Modifier.panelGrab(p: PanelPull, close: () -> Unit): Modifier {
    val out by rememberUpdatedState(close)
    val scope = rememberCoroutineScope()
    return pointerInput(p) {
        var pull = 0f
        val speed = VelocityTracker()
        fun back() { scope.launch { p.y.animateTo(0f, spring(dampingRatio = 0.85f, stiffness = 500f)) } }
        detectVerticalDragGestures(
            onDragStart = { pull = 0f; speed.resetTracking() },
            onDragEnd = { if (PanelPull.closes(pull / density, speed.calculateVelocity().y / density)) out() else back() },
            onDragCancel = { back() }) { ch, dy ->
            ch.consume()
            pull += dy
            speed.addPosition(ch.uptimeMillis, androidx.compose.ui.geometry.Offset(0f, pull))
            scope.launch { p.y.snapTo(maxOf(0f, pull)) }
        }
    }
}

// MARK: Sliders that show their change while they move

/** The project the panels work on, for controls that don't get it handed. */
val LocalEditor = androidx.compose.runtime.staticCompositionLocalOf<EditorModel?> { null }

/** A slider with a change that saves itself: the video shows it as the finger moves, `set` counts when it lifts (one
 *  undo step). `shown` gets the value under the finger for the number beside it. */
@Composable
fun LiveSlider(value: Double, range: ClosedFloatingPointRange<Double>, shown: (Double) -> Unit, set: (Double) -> Unit) {
    val model = LocalEditor.current
    val last = remember { arrayOf<Double?>(null) }
    BSlider(value, range, { last[0] = it; shown(it); model?.tryLive { set(it) } }, { model?.tryEnded(); last[0]?.let(set); last[0] = null })
}

// MARK: Undo at the panel

/** Undo / redo floating above an open panel: only the steps made while it is open. */
@Composable
fun PanelUndoBar(model: EditorModel, modifier: Modifier = Modifier) {
    val ime = WindowInsets.ime
    if (ime.getBottom(LocalDensity.current) > 0) return   // typing
    @Composable
    fun button(icon: ImageVector, label: String, on: Boolean, tap: () -> Unit) =
        Box(Modifier.size(40.dp).background(Color(0xFF1C1D20).copy(alpha = 0.75f), CircleShape).clickable(enabled = on, onClick = tap), contentAlignment = Alignment.Center) {
            Icon(icon, loc(label), tint = Color.White.copy(alpha = if (on) 1f else 0.35f), modifier = Modifier.size(19.dp))
        }
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        button(Icons.AutoMirrored.Filled.Undo, "Undo", model.panelCanUndo) { model.panelUndo() }
        button(Icons.AutoMirrored.Filled.Redo, "Redo", model.panelCanRedo) { model.panelRedo() }
    }
}

// MARK: Paste

/** What is on the clipboard, found without reading it (its description never brings up Android's "pasted" note). The
 *  last copied thing stays there for long, so Paste only shows for something copied in the last few minutes that
 *  hasn't been pasted yet (iOS ClipboardWatch). */
object ClipboardWatch {
    /** How long something copied counts as "just copied" (ms). */
    const val fresh = 10 * 60 * 1000L

    fun usable(copiedAt: Long, now: Long, pastedAt: Long, types: List<String>): Boolean =
        copiedAt > 0 && now - copiedAt < fresh && copiedAt != pastedAt && types.any { it.startsWith("text/") || it.startsWith("image/") || it.startsWith("video/") }

    private fun types(d: ClipDescription) = (0 until d.mimeTypeCount).map { d.getMimeType(it) }

    /** How long (ms) the clipboard still offers itself, null when it doesn't. */
    fun left(context: Context): Long? {
        val d = context.getSystemService(ClipboardManager::class.java)?.primaryClipDescription ?: return null
        val now = System.currentTimeMillis()
        return if (usable(d.timestamp, now, Defaults.pastedAt, types(d))) fresh - (now - d.timestamp) else null
    }

    /** Pasted: the same clipboard doesn't offer itself again. */
    fun used(context: Context) { context.getSystemService(ClipboardManager::class.java)?.primaryClipDescription?.let { Defaults.pastedAt = it.timestamp } }

    /** Everything on it as layers at the playhead: videos and pictures from their files, text as a text (iOS paste). */
    suspend fun paste(context: Context, model: EditorModel, flow: ImportFlow): Boolean {
        val clip = context.getSystemService(ClipboardManager::class.java)?.primaryClip ?: return false
        var any = false
        for (i in 0 until clip.itemCount) {
            val it = clip.getItemAt(i)
            val type = it.uri?.let { u -> runCatching { context.contentResolver.getType(u) }.getOrNull() }.orEmpty()
            if (type.startsWith("image/") || type.startsWith("video/")) {
                val came = try { PictureImport.add(context, it.uri, model, flow) } catch (e: ImportFlow.Unplayable) {
                    flow.trouble = loc("Import failed") to (e.message ?: ""); continue
                }
                if (came) { any = true; continue }
            }
            val text = withContext(Dispatchers.IO) { runCatching { (it.text ?: it.coerceToText(context))?.toString() }.getOrNull() }?.trim()?.take(1000)
            if (!text.isNullOrEmpty()) { model.addText(text); any = true }
        }
        return any
    }
}

/** The lime round Paste button at the end of the toolbar, only while there is something just copied. */
@Composable
fun PasteButton(model: EditorModel, flow: ImportFlow) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var on by remember { mutableStateOf(false) }
    var tick by remember { mutableStateOf(0) }
    // the clipboard can only be looked at while the app is in front
    val focused = LocalWindowInfo.current.isWindowFocused
    DisposableEffect(Unit) {
        val cm = context.getSystemService(ClipboardManager::class.java)
        val changed = ClipboardManager.OnPrimaryClipChangedListener { tick++ }
        cm?.addPrimaryClipChangedListener(changed)
        onDispose { cm?.removePrimaryClipChangedListener(changed) }
    }
    LaunchedEffect(focused, tick) {
        if (!focused) return@LaunchedEffect
        val left = ClipboardWatch.left(context)
        on = left != null
        if (left != null) { delay(left); on = false }   // hides by itself when it's no longer new
    }
    if (!on || model.project.clips.isEmpty()) return
    Box(Modifier.padding(start = 6.dp, end = 14.dp).size(44.dp).background(Theme.accent, CircleShape)
            .clickable { on = false; model.pauseAsk++; scope.launch { ClipboardWatch.paste(context, model, flow); ClipboardWatch.used(context) } }, contentAlignment = Alignment.Center) {
        Icon(Icons.Filled.ContentPaste, loc("Paste"), tint = Color.Black, modifier = Modifier.size(20.dp))
    }
}
