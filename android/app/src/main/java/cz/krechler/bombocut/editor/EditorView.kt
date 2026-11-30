// Part port of Bombocut/Editor/EditorView.swift: top bar with undo / redo, preview, transport, the timeline, the
// toolbar for what is picked (Toolbars.kt) and the bottom panels (SheetRoutes.kt).
package cz.krechler.bombocut.editor

import kotlinx.coroutines.launch
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.VolumeOff

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.ui.text.withStyle
import androidx.compose.material.icons.automirrored.filled.ArrowBackIos
import androidx.compose.material.icons.filled.Diamond
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore

@Composable
fun EditorView(start: Project, store: ProjectStore, exportOnly: Boolean = false, close: () -> Unit) {
    BackHandler(onBack = close)
    val model = remember(start.id) { EditorModel(start, store) }
    model.locked = exportOnly
    val preview = remember(start.id) { PreviewState() }
    val tl = remember { TimelineState() }
    var exporting by remember { mutableStateOf(false) }
    var sheet by remember { mutableStateOf<String?>(null) }
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val soundPicker = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) scope.launch {
            if (SoundImport.add(context, uri, model)) sheet = "sound"
        }
    }
    val picturePicker = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) scope.launch {
            if (PictureImport.add(context, uri, model)) sheet = "picture"
        }
    }
    // Voiceover: the mic is asked for once, then the editor goes into recording mode
    val micAsk = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) model.openVoiceover(context) else model.layerUi.note = loc("BOMBOCUT can't use the microphone. Allow it in Settings.")
    }
    fun openVoiceover() {
        preview.player?.pause(); sheet = null
        val granted = androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        if (granted) model.openVoiceover(context) else micAsk.launch(android.Manifest.permission.RECORD_AUDIO)
    }
    // playback stopped while recording (the end, a pause): the take ends there
    LaunchedEffect(preview.playing) { if (!preview.playing) model.voiceoverPlaybackStopped(preview) }
    // the video's end ends the take too (the player can stop there without saying it stopped playing)
    LaunchedEffect(preview.time) {
        if (model.voiceUi.state?.recording == true && preview.time >= model.duration - 0.03) model.voiceoverPlaybackStopped(preview)
    }
    // leaving the app ends a take (what was recorded stays)
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(lifecycle) {
        val obs = androidx.lifecycle.LifecycleEventObserver { _, e ->
            if (e == androidx.lifecycle.Lifecycle.Event.ON_PAUSE && model.voiceUi.state?.busy == true) model.stopVoiceover(preview, keep = true)
        }
        lifecycle.lifecycle.addObserver(obs)
        onDispose { lifecycle.lifecycle.removeObserver(obs); model.closeVoiceover(preview) }
    }
    // Speech: what the project plays now is wanted, older work is dropped; whatever is missing gets made (iOS rebuild)
    LaunchedEffect(model.project) {
        cz.krechler.bombocut.engine.SpeechCleanup.wanted = { cz.krechler.bombocut.engine.SpeechCleanup.keys(model.project) }
        val missing = cz.krechler.bombocut.engine.SpeechCleanup.missing(model.project)
        if (missing.isNotEmpty()) cz.krechler.bombocut.engine.SpeechCleanup.process(missing)
    }
    // a voice change is being made: playback waits too
    LaunchedEffect(model.speechUi.wait) { if (model.speechUi.wait != null) preview.player?.pause() }
    // while playing the playhead follows the player
    LaunchedEffect(preview.time, preview.playing) { if (preview.playing) model.currentTime = preview.time }

    fun scrub(t: Double) {
        preview.player?.pause()
        model.currentTime = t
        preview.seek(t)
    }

    androidx.compose.foundation.layout.Box(Modifier.fillMaxSize()) {
    Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            // iOS: a chevron back to the projects
            IconButton(close) { Icon(Icons.AutoMirrored.Filled.ArrowBackIos, loc("Projects"), tint = Color.White, modifier = Modifier.size(20.dp)) }
            Spacer(Modifier.weight(1f))
            if (!exportOnly) IconButton({ model.undo() }, enabled = model.canUndo) {
                Icon(Icons.AutoMirrored.Filled.Undo, loc("Undo"), tint = if (model.canUndo) Color.White else Theme.muted)
            }
            if (!exportOnly) IconButton({ model.redo() }, enabled = model.canRedo) {
                Icon(Icons.AutoMirrored.Filled.Redo, loc("Redo"), tint = if (model.canRedo) Color.White else Theme.muted)
            }
            // iOS: a small lime capsule (footnote bold), with a full size touch area around it
            Box(Modifier.clip(RoundedCornerShape(50)).clickable { preview.player?.pause(); exporting = true }.padding(vertical = 8.dp, horizontal = 4.dp)) {
                Text(loc("Export"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 14.sp,
                     modifier = Modifier.background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 13.dp, vertical = 6.dp))
            }
        }
        // AutoZoom panel open and paused: the clip unzoomed with its framings to drag (AutoZoomFrames.kt)
        val framing = sheet == "autoZoom" && !preview.playing && model.framesAutoZoom
        PreviewView(model.previewProject(framing), preview, Modifier.fillMaxWidth().weight(1f)) {
            // picking the subject to track: the fingers draw its box (MotionPanels.kt)
            if (model.motionUi.picking) TrackPickLayer(model)
            else if (framing) AutoZoomFrames(model, ::scrub)
            else PreviewTouch(model, preview) { sheet = "text" }
            // voiceover: 3-2-1, then REC with the take's length
            if (model.voiceUi.state?.busy == true) androidx.compose.foundation.layout.Box(Modifier.fillMaxSize().padding(12.dp),
                contentAlignment = if (model.voiceUi.state?.recording == true) Alignment.TopCenter else Alignment.Center) {
                VoiceoverStatus(model, model.currentTime)
            }
        }
        // iOS transport: play and the keyframe on the left, the time in the middle (footnote, semibold, even digits)
        Box(Modifier.fillMaxWidth().height(44.dp).padding(horizontal = 12.dp)) {
            Row(Modifier.align(Alignment.CenterStart), verticalAlignment = Alignment.CenterVertically) {
                IconButton({ preview.toggle() }, Modifier.size(40.dp)) {
                    Icon(if (preview.playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (preview.playing) "Pause" else "Play",
                         tint = Color.White, modifier = Modifier.size(26.dp))
                }
                // iOS keyframeButton (1.4, STK-02): a keyframe of the picked clip or Stack at the playhead, added or
                // removed; while a panel is open its own keyframe row does it
                if (sheet == null && !exportOnly && (model.selectedStack != null || model.selectedIndex != null)) {
                    val here = model.transformKeyed
                    IconButton({ preview.player?.pause(); model.playheadIntoSelected(::scrub); model.toggleKeyframe() }, Modifier.size(40.dp)) {
                        Icon(Icons.Filled.Diamond, loc(if (here) "Delete keyframe" else "Add keyframe"),
                             tint = if (here) Theme.accent else Color.White, modifier = Modifier.size(18.dp))
                    }
                }
            }
            Text(
                androidx.compose.ui.text.buildAnnotatedString {
                    append(Fmt.time(model.currentTime))
                    withStyle(androidx.compose.ui.text.SpanStyle(color = Theme.muted)) { append(" / " + Fmt.time(model.duration)) }
                },
                color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                style = androidx.compose.material3.LocalTextStyle.current.copy(fontFeatureSettings = "tnum"),
                modifier = Modifier.align(Alignment.Center),
            )
        }
        TimelineView(model, tl, ::scrub, pick = { preview.player?.pause(); sheet = it })
        // the free week is over: the project can still be exported as it is, the tools wait for the purchase
        if (exportOnly) Text(loc("Your 7 free days are over"), color = Theme.muted, fontWeight = FontWeight.Bold,
                             modifier = Modifier.padding(horizontal = 16.dp, vertical = 24.dp))
        else if (model.voiceUi.state != null) VoiceoverBar(model, preview)
        else ToolRow(model, ToolActions(open = { preview.player?.pause(); sheet = it }, pause = { preview.player?.pause() },
                                         voiceover = ::openVoiceover,
                                         addSound = { preview.player?.pause(); soundPicker.launch("audio/*") },
                                         addPicture = { preview.player?.pause(); picturePicker.launch("image/*") },
                                         scrub = ::scrub))
        preview.error?.let { Text(it, color = Color(0xFFFF453A), modifier = Modifier.padding(12.dp)) }
        ReverseJob.error?.let { Text(it, color = Color(0xFFFF453A), modifier = Modifier.padding(12.dp)) }
        model.speechUi.audioError?.let { Text(it, color = Color(0xFFFF453A), modifier = Modifier.padding(12.dp)) }
    }
    // a panel covers the bottom, the preview stays in view (iOS Panel)
    val open = sheet
    val route = open?.let { sheetRoutes[it] }
    if (route != null && route.fits(model)) {
        androidx.compose.foundation.layout.Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.BottomCenter) {
            Panel(route.height, close = { sheet = null }) { route.content(model, ::scrub) }
        }
    }
    // a voice change being made covers everything (Stop undoes it)
    SpeechWaitCard(model)
    // the Mask panel: the preview outlines the subject it found (never in an export)
    LaunchedEffect(sheet, exporting, model.selectedClipID) {
        cz.krechler.bombocut.engine.SubjectMaskEffect.outlineClip = if (sheet == "mask" && !exporting) model.selectedClipID else null
    }
    if (exporting) ExportSheet(model.project) { exporting = false }
    }
}

/**
 * Bombocut's ToolButton (iOS ToolLabel): an outlined icon in a 24 high box over a small semibold label, the icons
 * in one row whatever the labels do. A little wider than iOS (66): Android labels run longer.
 */
@Composable
fun ToolButton(icon: ImageVector, label: String, tint: Color = Color.White, action: () -> Unit) {
    Column(
        Modifier.width(70.dp).height(62.dp).clip(RoundedCornerShape(12.dp)).clickable(onClick = action).padding(top = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(Modifier.height(24.dp), contentAlignment = Alignment.Center) { Icon(icon, null, tint = tint, modifier = Modifier.size(23.dp)) }
        Text(loc(label), color = tint, fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 2)
    }
}
