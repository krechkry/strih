// Part port of Bombocut/Editor/EditorView.swift (iOS ad3827a): top bar with undo / redo, preview, transport,
// the timeline and the clip toolbar (Split, Delete, Duplicate). Panels come next.
package cz.krechler.bombocut.editor

import androidx.compose.ui.draw.alpha
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import kotlinx.coroutines.flow.first
import cz.krechler.bombocut.model.hasFootage
import cz.krechler.bombocut.model.isGap
import cz.krechler.bombocut.model.AdjustArea
import cz.krechler.bombocut.model.stack

import kotlinx.coroutines.launch
import androidx.compose.material.icons.filled.Compress
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Crop
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material.icons.filled.UnfoldLess
import androidx.compose.material.icons.filled.PersonOutline
import androidx.compose.material.icons.filled.Contrast
import androidx.compose.material.icons.filled.EmojiEmotions
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.VolumeOff

import androidx.activity.compose.BackHandler
import androidx.compose.ui.input.pointer.pointerInput
import kotlinx.coroutines.ensureActive
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.border
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.AspectRatio
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.FilterNone
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.material.icons.filled.NoteAdd
import androidx.compose.material.icons.filled.LayersClear
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.FilterVintage
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.FormatColorFill
import androidx.compose.material.icons.filled.CallMerge
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Brush
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.RecordVoiceOver
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material.icons.filled.Exposure
import androidx.compose.material.icons.filled.ZoomIn
import androidx.compose.material.icons.filled.CenterFocusStrong
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.CropFree
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.Animation
import androidx.compose.material.icons.filled.OpenWith
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.automirrored.filled.ArrowBackIos
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.foundation.combinedClickable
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
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.HelperButton
import cz.krechler.bombocut.helper.HelperGo
import cz.krechler.bombocut.helper.HelperSandbox
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.hasDrawnArea
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore
import cz.krechler.bombocut.model.stackableCount

@Composable
fun EditorView(start: Project, store: ProjectStore, exportOnly: Boolean = false, close: () -> Unit) {
    BackHandler(onBack = close)
    val model = remember(start.id) { EditorModel(start, store) }
    model.locked = exportOnly
    val preview = remember(start.id) { PreviewState() }
    val tl = remember { TimelineState() }
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var exporting by remember { mutableStateOf(false) }
    var freezing by remember { mutableStateOf(false) }
    var reversing by remember { mutableStateOf<Double?>(null) }
    // a second tap on Reverse (or a tap on the percent at the top) stops it (iOS cancelReverse)
    val reverseJobs = remember { arrayOfNulls<kotlinx.coroutines.Job>(2) }
    // a sound's reversed copy being made (iOS reversingAudio)
    var reversingAudio by remember { mutableStateOf<Double?>(null) }
    // Auto Mix listening: how far along (null = not running)
    var mixing by remember { mutableStateOf<Double?>(null) }
    var mixJob by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    fun runAutoMix(target: cz.krechler.bombocut.model.LoudnessTarget) {
        if (mixing != null) return
        preview.player?.pause()
        val inputs = cz.krechler.bombocut.engine.AutoMixAnalyzer.inputs(model.project)
        if (inputs.isEmpty()) { model.toast(loc("There's no sound to mix yet.")); return }
        mixing = 0.0
        mixJob = scope.launch {
            val found = mutableListOf<cz.krechler.bombocut.model.AutoMixSource>()
            for ((n, inp) in inputs.withIndex()) {
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { cz.krechler.bombocut.engine.AutoMixAnalyzer.measure(inp) }?.let { found += it }
                mixing = (n + 1.0) / inputs.size
            }
            mixing = null
            if (found.isEmpty()) model.toast(loc("There's no sound to mix yet."))
            else { model.mixed(found, target); model.toast(loc("Mixed")) }
        }
    }
    // Voiceover mode (iOS AUD-02): the bar replaces the tools until ✕
    val view = androidx.compose.ui.platform.LocalView.current
    val voice = remember(model, preview) { VoiceoverControl(context, view, model, preview, scope) }
    VoiceoverWatch(voice, preview)
    val micAsk = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) voice.open() else model.toast(loc("BOMBOCUT can't use the microphone. Allow it in Settings."))
    }
    // the social layout and the composition guides on the preview
    val lines = remember { ViewGuides() }
    var sheet by remember { mutableStateOf<String?>(null) }
    // the red trash on a caption line asks: this line or the whole track (iOS confirmRemoveCaptions)
    var askCaptions by remember { mutableStateOf(false) }
    // a keyframe added in the Crop panel folds it down to one row, so the timeline shows (iOS 1.4.1 cropKeys)
    var cropKeys by remember { mutableStateOf(false) }
    LaunchedEffect(sheet) { if (sheet != "crop") cropKeys = false }
    val cropFolded = sheet == "crop" && cropKeys
    // a panel taller than what is under the preview: the picture steps up over it and shrinks, so all of it stays in
    // view while you edit, captions near the bottom included (iOS previewLift). Typing: above the keyboard and the
    // small panel
    var previewBottom by remember { mutableStateOf(0f) }
    var panelTop by remember { mutableStateOf(Float.MAX_VALUE) }
    val lift = if (sheet != null && !cropFolded && panelTop < previewBottom)
        with(androidx.compose.ui.platform.LocalDensity.current) { (previewBottom - panelTop).toDp() } else 0.dp
    // files coming in: the checklist card with Cancel, what didn't come in (home/ImportFlow)
    val importClips = cz.krechler.bombocut.home.rememberImportFlow(game = false) { model.addClips(it.clips) }
    val soundPicker = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) importClips.one("Getting the sound…", uri, "This file has no sound.") { SoundImport.add(context, uri, model).also { if (it) sheet = "sound" } }
    }
    // Sound library (Bombo Library): free music and sound effects (iOS showLibrary)
    var showLibrary by remember { mutableStateOf(false) }
    if (showLibrary) androidx.compose.ui.window.Dialog({ showLibrary = false },
        androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        cz.krechler.bombocut.app.LightBarIcons()
        SoundLibrarySheet(model) { showLibrary = false }
    }
    // Add sound > From a video: the video's sound as a sound of its own (iOS showAudioVideo)
    val soundVideoPicker = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) importClips.one("Getting the sound…", uri, "This file has no sound.") { SoundImport.add(context, uri, model).also { if (it) sheet = "sound" } }
    }
    // more clips into the project (iOS: the timeline's big +), in the order they are picked
    val clipPicker = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia(50)) { importClips.photos(it) }
    // + clips > Files: videos and pictures from the Files app (iOS filesForClips)
    val clipFilesPicker = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments()) { importClips.files(it) }
    // Overlay: a picture or a video as a layer (iOS addMediaOverlay)
    val picturePicker = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) importClips.one("Adding a layer", uri, "None of the picked files could be opened as video or picture.") { PictureImport.add(context, uri, model, importClips).also { if (it) sheet = "picture" } }
    }
    // short messages (what Apply to did): the newest one replaces the one before
    val toastShown = remember { arrayOfNulls<android.widget.Toast>(1) }
    LaunchedEffect(model.toastNote?.n) {
        val t = model.toastNote ?: return@LaunchedEffect
        toastShown[0]?.cancel()
        toastShown[0] = android.widget.Toast.makeText(context, t.text, android.widget.Toast.LENGTH_SHORT).also { it.show() }
    }
    // while playing the playhead follows the player
    // (read in flows, not here: the whole editor would be composed again 30 times a second)
    LaunchedEffect(model, preview) {
        androidx.compose.runtime.snapshotFlow { preview.time to preview.playing }.collect { (t, on) -> if (on) model.followPlayer(t) }
    }

    // a finger on an Adjust slider: the preview stops so the change is seen on a still frame (iOS lookEditBegan); an
    // effect's slider changes the picture while it plays (iOS liveEditBegan)
    LaunchedEffect(model.draft != null) { if (model.draft != null && !model.draftPlays) preview.player?.pause() }
    // a clip being swiped up: the picture stands still under its copy (iOS)
    LaunchedEffect(model.clipLift != null) { if (model.clipLift != null) preview.player?.pause() }
    // Mask > Custom: painting stops the player; leaving the Mask panel or picking something else ends it (iOS)
    LaunchedEffect(model.maskPaint) { if (model.maskPaint) preview.player?.pause() }
    LaunchedEffect(sheet) { if (sheet != "mask" && model.maskPaint) model.finishPaint() }
    LaunchedEffect(model.selectedClipID, model.selectedOverlayID, model.selectedStackID) { model.maskPaint = false }

    // the model moved the playhead itself (a new clip, a freeze, Transform's playhead into the clip): the picture follows
    // (also while it plays: Play goes on from where the edit landed, not from where the old video was)
    LaunchedEffect(model, preview) {
        androidx.compose.runtime.snapshotFlow { model.moves }.collect { n ->
            if (kotlin.math.abs(preview.time - model.currentTime) > 0.001) preview.seek(model.currentTime)
            model.movesSeen = n
        }
    }

    /** The panel still fits what is picked. */
    fun fits(open: String?): Boolean = when (open) {
        "text" -> model.selectedOverlay?.isText == true
        "sound" -> model.selectedAudio != null
        "silence" -> model.selectedIndex != null || model.project.clips.isNotEmpty()
        // while picking clips for captions the panel steps aside (it comes back with ✓)
        "captions" -> model.captionPick == null
        "canvas", "guides", "layout", "bpm", "background", "automix", "capexport", "translate" -> true
        "layeranim", "composite", "layervolume", "layerspeed", "overlaytrack" -> model.selectedOverlay != null
        "easing" -> model.selectedIndex != null || model.selectedStack != null || model.selectedOverlay != null
        "slip" -> model.selectedAudio != null || model.selectedIndex != null || model.selectedOverlay?.kind?.isVideo == true
        "stackvolume", "stackspeed" -> model.selectedStack != null
        "transform", "stacktransform" -> model.selectedStack != null || model.selectedIndex != null || model.selectedOverlay?.isAdjustment == false
        "motionblur", "transition" -> model.selectedStack != null || model.selectedIndex != null
        "speech" -> model.selectedAudio != null || model.selectedStack != null || model.selectedIndex != null
        "autotune" -> model.canAutotune
        "picture" -> model.selectedOverlay?.isAdjustment == false
        // Crop on its own (iOS 1.4 3d01d79b): a clip, a Stack, a picture or video layer
        "crop" -> model.selectedIndex != null || model.selectedStack != null || model.cropLayer != null
        "mask", "key" -> model.selectedIndex != null || model.selectedStack != null || model.selectedOverlay?.isMedia == true
        "autozoom" -> model.editsAutoZoom
        "stabilize", "cliptrack" -> model.selectedIndex != null || model.selectedStack != null
        "adjust" -> model.hasAdjustTarget
        "fx" -> model.canFX
        // a part of the picture for an adjustment layer (iOS 1.5.2 28)
        "area" -> model.selectedAdjustment != null
        "stickers" -> true
        "stickercolor" -> model.selectedOverlay?.sticker != null
        "filters" -> model.hasFilterTarget
        null -> false
        else -> model.selectedIndex != null
    }
    // the view of the preview (iOS 1.5.2 30: closer around two fingers), what the fingers move, scrub and tap there
    val stage = remember { PreviewStage() }
    val move = remember(model) { PreviewMove(model) }
    val scrubbing = remember { PreviewScrub() }
    val pulse = remember { PlayPulseState() }
    var fullscreen by remember { mutableStateOf(false) }
    // a subject followed to the clip's ends: its panel (iOS openTrackSheet)
    LaunchedEffect(TrackPick.done) { if (TrackPick.done > 0 && fits("cliptrack")) sheet = "cliptrack" }
    androidx.compose.runtime.DisposableEffect(Unit) { TrackPick.done = 0; onDispose { model.cancelTrackPick() } }
    // the undo above a panel only takes back what was done in it (iOS panelOpened)
    LaunchedEffect(sheet) { if (sheet != null && fits(sheet)) model.panelOpened() else model.panelClosed() }
    val panelOpen = sheet?.let { fits(it) } == true
    // an edge under the finger: the frames it cuts between, on the preview (iOS TrimViewer)
    LaunchedEffect(model) {
        androidx.compose.runtime.snapshotFlow { model.trimView }.collect { v ->
            if (v == null) EdgeViewer.end()
            else EdgeViewer.feed(v.leading, v.roll, v.slip, v.delta, v.left?.let { it.file to it.time }, v.right?.let { it.file to it.time }, hint = !v.precise)
        }
    }
    // a closed panel lets the video play on past the loop (iOS previewScrubs)
    LaunchedEffect(sheet) { if (sheet == null) preview.loop = null }
    // and one that plays round follows its clip's new length (its speed changed)
    val loopNow = model.loopSpan(sheet)
    LaunchedEffect(loopNow) { if (preview.loop != null && loopNow != null) preview.loop = loopNow }

    fun scrub(t: Double) {
        preview.player?.pause()
        model.currentTime = t
        preview.seek(t)
    }

    // nothing tracked yet: straight to picking the subject (iOS openTrack)
    fun openTool(name: String) { if (name == "cliptrack" && model.editedTracking == null && model.startTrackPick()) scrub(model.currentTime) else sheet = name }
    fun reverseSound() {
        // a sound played backwards: a reversed copy is written once (iOS reverseAudio)
        val a = model.selectedAudio
        if (reversingAudio != null) reverseJobs[1]?.cancel()
        else if (a != null) {
            preview.player?.pause()
            if (a.reverse != null) model.unreverseAudio(a.id)
            else {
                reversingAudio = 0.0
                reverseJobs[1] = scope.launch {
                    try {
                    val got = try {
                        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
                            cz.krechler.bombocut.engine.AudioReverser.reverse(a.file) { f -> ensureActive(); scope.launch { if (reversingAudio != null) reversingAudio = f } }
                        }
                    } catch (e: kotlinx.coroutines.CancellationException) { throw e
                    } catch (e: Exception) { android.util.Log.w("Bombocut", "reverse sound failed", e); null }
                    if (got != null) model.setAudioReversed(a.id, got.first, got.second)
                    else android.widget.Toast.makeText(context, loc("This file has no sound."), android.widget.Toast.LENGTH_SHORT).show()
                    } finally { reversingAudio = null }
                }
            }
        }
    }
    fun reverseClip() {
        // plays the picked clip backwards: a reversed copy is written once (iOS reverseSelected)
        val c = model.selectedIndex?.let { model.project.clips[it] }
        if (reversing != null) reverseJobs[0]?.cancel()
        else if (c != null) {
            preview.player?.pause()
            if (c.reversed != null) model.unreverse(c.id)
            else {
                reversing = 0.0
                reverseJobs[0] = scope.launch {
                    try {
                    val out = cz.krechler.bombocut.engine.Reverser.reverse(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint) { f ->
                        scope.launch { if (reversing != null) reversing = f }
                    }
                    if (out != null) {
                        val len = cz.krechler.bombocut.model.Media.probe(out)?.duration ?: (c.outPoint - c.inPoint)
                        model.setReversed(c.id, out.name, len)
                    }
                    } finally { reversing = null }
                }
            }
        }
    }
    fun freezeFrame() {
        // the frame under the playhead held as a still clip (iOS freezeFrame)
        preview.player?.pause()
        val hit = model.project.clipIndex(model.currentTime)
        if (hit != null && !freezing && !model.project.clips[hit.first].isGap) {
            val c = model.project.clips[hit.first]
            val src = c.retime.source(model.currentTime - hit.second).coerceIn(c.inPoint, c.outPoint - 0.001)
            freezing = true
            scope.launch {
                val bmp = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    cz.krechler.bombocut.engine.StillVideo.frame(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile), src)
                }
                val f = bmp?.let { cz.krechler.bombocut.engine.StillVideo.make(context, it) }
                if (f != null && bmp != null) model.insertFreeze(c.id, src,
                    cz.krechler.bombocut.engine.StillVideo.clip(f, bmp.width, bmp.height, cz.krechler.bombocut.engine.StillVideo.defaultDuration))
                freezing = false
            }
        }
    }
    // Bombo opens a screen for his guide ("Take me there"); in the practice project only the practice editor listens
    val practice = cz.krechler.bombocut.helper.LocalHelperPractice.current
    LaunchedEffect(Unit) {
        cz.krechler.bombocut.helper.HelperRouter.requests.collect { go ->
            if (HelperSandbox.session != null && !practice) return@collect
            when (go) {
                HelperGo.Export -> { preview.player?.pause(); exporting = true }
                HelperGo.CloseSheet -> exporting = false
                HelperGo.Home -> close()
                is HelperGo.Panel -> { preview.player?.pause(); sheet = go.name }
                else -> {}
            }
        }
    }
    /** Play, or (a panel open on a clip, a Stack or a transition) just that, round and round (iOS togglePlay). */
    fun togglePlay() {
        if (model.project.clips.isEmpty()) return
        val span = if (sheet != null && fits(sheet)) model.loopSpan(sheet) else null
        if (span != null) preview.playLoop(span) else preview.toggle()
    }
    val haptics = androidx.compose.ui.platform.LocalHapticFeedback.current
    fun tapPicture(at: androidx.compose.ui.geometry.Offset) {
        val q = stage.content(Pt(at.x.toDouble(), at.y.toDouble())); val c = stage.canvas
        val density = context.resources.displayMetrics.density
        if (q.x < 0 || q.y < 0 || q.x > c.w || q.y > c.h) { if (sheet != null) sheet = null; return }
        if (model.textTapped(q, c, 14.0 * density / stage.zoom)) { preview.player?.pause(); haptics.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.SegmentTick); sheet = "text"; return }
        if (model.project.clips.isEmpty()) return
        val on = !preview.playing
        togglePlay()
        haptics.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.ContextClick)
        pulse.show(on)
    }

    LaunchedEffect(model.pauseAsk) { if (model.pauseAsk > 0) preview.player?.pause() }
    // an animation just picked plays once, then the playhead goes back (iOS playOnce); a tap on Pause or a scrub stops it
    LaunchedEffect(model.playOnceAsk) {
        val ask = model.playOnceAsk ?: return@LaunchedEffect
        // a transition that already plays round and round shows its change by itself (iOS previewCut)
        if (ask.unlessLoop && preview.loop != null && preview.isRunning) return@LaunchedEffect
        preview.loop = null
        preview.player?.pause()
        // the new pictures play, not the ones from before the change (iOS waits for its build)
        kotlinx.coroutines.withTimeoutOrNull(2000) { while (preview.shows != model.project) kotlinx.coroutines.delay(15) }
        model.currentTime = ask.from; preview.seek(ask.from)
        preview.start()
        // wait for it to start (a player still building may take a moment), then for the end of the stretch
        kotlinx.coroutines.withTimeoutOrNull(3000) { while (!preview.playing) kotlinx.coroutines.delay(15) } ?: return@LaunchedEffect
        val moves = model.moves
        while (preview.isRunning && preview.loop == null && model.moves == moves && preview.time < ask.to - 0.02) kotlinx.coroutines.delay(15)
        if (model.moves != moves || preview.loop != null) return@LaunchedEffect   // scrubbed or something moved the playhead: leave it there
        preview.player?.pause()
        model.currentTime = ask.back; preview.seek(ask.back)
    }
    // a slider of a transition is held: the transition plays round and round, every change is seen (iOS cutSliderBegan)
    LaunchedEffect(model.cutHeld) {
        if (!model.cutHeld || preview.loop != null && preview.isRunning) return@LaunchedEffect
        val span = model.loopSpan(sheet) ?: return@LaunchedEffect
        preview.player?.pause()
        preview.playLoop(span)
    }
    // the eyedropper waits only while its panel and selection stay (a late tap mustn't color something else)
    LaunchedEffect(sheet, model.selectedClipID, model.selectedOverlayID, model.selectedStackID, model.selectedCue) { model.colorPick = null }
    // the color controls' eyedropper: the next tap (or drag) on the picture picks its color (iOS startEyedropper)
    // (again after Bombo's practice editor, which has its own)
    androidx.compose.runtime.DisposableEffect(HelperSandbox.session) {
        Eyedropper.start = { done -> preview.player?.pause(); model.colorPick = done }
        onDispose { Eyedropper.start = null }
    }

    // Captions > Style > Animation: the first caption plays once to show it, then the playhead goes back to its
    // start (iOS previewCaption)
    LaunchedEffect(model.captionPreviewAsk) {
        if (model.captionPreviewAsk == 0) return@LaunchedEffect
        val cue = model.project.captions?.cues?.firstOrNull() ?: return@LaunchedEffect
        scrub(cue.start)
        preview.player?.play()
        kotlinx.coroutines.withTimeoutOrNull(((cue.end - cue.start) * 1000 + 1500).toLong()) {
            androidx.compose.runtime.snapshotFlow { preview.time }.first { it >= cue.end + 0.05 || !preview.playing && it > cue.start + 0.1 }
        }
        scrub(cue.start)
    }

    androidx.compose.foundation.layout.Box(Modifier.fillMaxSize()) {
    // the keyboard doesn't squeeze the editor: the panel rises above it and the preview steps up over the panel (lift)
    Column(Modifier.fillMaxSize().background(if (fullscreen) Color.Black else Theme.bg)
        .then(if (fullscreen) Modifier else Modifier.windowInsetsPadding(androidx.compose.foundation.layout.WindowInsets.safeDrawing.exclude(androidx.compose.foundation.layout.WindowInsets.ime)))) {
        // (under an open panel its place is gone: what is being worked out shows over the picture)
        if (panelOpen && !fullscreen) AnalysisBar(model)
        Row(Modifier.gone(fullscreen || panelOpen).fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            // an arrow like on iOS (Bombo calls it that), it leaves room for his button and the status
            IconButton(close, Modifier.size(40.dp).helperAnchor(HelperAnchor.editorBack)) {
                Icon(Icons.AutoMirrored.Filled.ArrowBackIos, loc("Projects"), Modifier.size(18.dp), tint = Theme.accent)
            }
            // top-left status while captions are made in the background, you can keep editing (iOS statusPill);
            // it takes the free room of the bar (the spacer steps aside)
            val turning = reversing ?: reversingAudio
            val pillOn = turning == null && sheet != "captions" && (model.captionJob != null || model.captionsReady)
            // a reversed copy being made: just the percent; a tap stops it
            if (turning != null) StatusPill("${Math.round(turning * 100)} %", null, Theme.accent, Modifier.padding(end = 6.dp), icon = Icons.Filled.FastRewind) { reverseJobs.forEach { it?.cancel() } }
            else if (sheet != "captions") model.captionJob?.let { job ->
                val err = job.error
                val (text, f) = when (val ph = job.phase) {
                    is cz.krechler.bombocut.engine.Transcriber.Phase.Downloading -> loc("Downloading voice model") to ph.fraction
                    cz.krechler.bombocut.engine.Transcriber.Phase.PreparingAudio -> loc("Reading audio") to null
                    cz.krechler.bombocut.engine.Transcriber.Phase.LoadingModel -> loc("Setting up voice model") to null
                    is cz.krechler.bombocut.engine.Transcriber.Phase.Listening -> cz.krechler.bombocut.app.locf("Captions %lld %%", (ph.fraction * 100).toInt()) to ph.fraction
                }
                StatusPill(err ?: text, if (err != null) null else f, if (err != null) Color(0xFFFF453A) else Theme.accent, Modifier.weight(1f)) { sheet = "captions" }
            } ?: run {
                if (model.captionsReady) StatusPill(loc("Captions ready"), null, Theme.accent, Modifier.weight(1f), done = true) { model.captionsReady = false; sheet = "captions" }
            }
            // the social layout on the preview (iOS safeZoneMenu): tap opens its panel, hold switches it right here
            if (cz.krechler.bombocut.app.UIMode.isPro && cz.krechler.bombocut.model.SafeZone.fits(model.project.canvas.aspect)) {
                val on = lines.zoneOn
                // a narrow phone: off shows just the icon (iOS ViewThatFits), on shows the app's short name
                Row(Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                        .tapOrHold({ preview.player?.pause(); sheet = if (sheet == "layout") null else "layout" }) { lines.zoneOn = !lines.zoneOn }
                        .padding(horizontal = 9.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.CropFree, loc("Socials overlay"), tint = if (on) Color.Black else Color.White.copy(alpha = 0.85f), modifier = Modifier.size(18.dp))
                    if (on) Text(loc(lines.zone.short), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 13.sp, maxLines = 1,
                                 modifier = Modifier.padding(start = 4.dp))
                }
            }
            // composition guides (iOS guidesMenu): tap opens the Guides panel, hold switches them; lime while on
            if (cz.krechler.bombocut.app.UIMode.isPro) Icon(Icons.Filled.GridOn, loc("Guides"), tint = if (lines.on) Color.Black else Color.White.copy(alpha = 0.85f),
                 modifier = Modifier.padding(start = 6.dp)
                     .background(if (lines.on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .tapOrHold({ preview.player?.pause(); sheet = if (sheet == "guides") null else "guides" }) { lines.on = !lines.on }
                     .padding(horizontal = 9.dp, vertical = 5.dp).size(18.dp))
            if (!pillOn) Spacer(Modifier.weight(1f))
            // undo and redo in one outlined group, the same corner as In / Out (iOS 1.5 20, 22)
            if (!exportOnly) Row(Modifier.padding(end = 8.dp).height(30.dp).helperAnchor(HelperAnchor.editorUndo)
                    .background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(8.dp))
                    .border(1.dp, Color.White.copy(alpha = 0.08f), androidx.compose.foundation.shape.RoundedCornerShape(8.dp))
                    .padding(horizontal = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.AutoMirrored.Filled.Undo, loc("Undo"), tint = if (model.canUndo) Color.White else Theme.muted,
                     modifier = Modifier.clickable(enabled = model.canUndo) { model.undo() }.padding(horizontal = 8.dp, vertical = 5.dp).size(18.dp))
                Icon(Icons.AutoMirrored.Filled.Redo, loc("Redo"), tint = if (model.canRedo) Color.White else Theme.muted,
                     modifier = Modifier.clickable(enabled = model.canRedo) { model.redo() }.padding(horizontal = 8.dp, vertical = 5.dp).size(18.dp))
            }
            HelperButton(HelperAnchor.editorHelp, Modifier.padding(end = 8.dp), small = true) { preview.player?.pause() }
            // picking a captions track: Export steps back (gray, asleep), so it isn't taken for the card's check (iOS 1.4.1)
            val asleep = model.captionTrackPick != null
            TextButton({ preview.player?.pause(); exporting = true }, enabled = !asleep,
                modifier = Modifier.helperAnchor(HelperAnchor.editorExport).background(if (asleep) Theme.panel2 else Theme.accent, androidx.compose.foundation.shape.RoundedCornerShape(50))) {
                Text(loc("Export"), color = if (asleep) Theme.muted else Color.Black, fontWeight = FontWeight.Bold)
            }
        }
        // while exporting the preview's player is let go: phones have only a few video decoders, and a transition's
        // two rolls plus the preview's own ran out of them (emulator, 5 decoders: "Codec exception")
        // (the same under Bombo's practice project, its editor has the decoders)
        if (exporting || HelperSandbox.session != null && !practice) androidx.compose.foundation.layout.Box(Modifier.fillMaxWidth().weight(1f).background(Color.Black))
        else Box(Modifier.fillMaxWidth().weight(1f).onGloballyPositioned { previewBottom = it.positionInRoot().y + it.size.height }) {
          move.safeZone = lines.shownZone
          // a layer's AutoZoom being framed: it shows without it (iOS framingClip; clips and Stacks: KeyView.framing)
          val framed = if (sheet == "autozoom" && !preview.playing) model.autoZoomLayer?.id else null
          val picture = remember(model.shown, preview.comparing, framed, model.pinPick) {
              // picking a spot for a layer: it hides meanwhile (iOS OverlayStore.hidden)
              val p = (if (preview.comparing) model.shown.withoutEffects() else model.shown).let { q -> model.pinPick?.let { id -> q.copy(overlays = q.overlays.filter { it.id != id }) } ?: q }
              if (framed == null) p else p.copy(overlays = p.overlays.map { if (it.id == framed) it.copy(autoZoom = null) else it })
          }
          val picking = model.colorPick != null || model.keyPick || model.isPickingTrack
          val tool = sheet?.takeIf { fits(it) }
          PreviewView(picture, preview, Modifier.fillMaxSize().padding(bottom = lift).helperAnchor(HelperAnchor.editorPreview), stage,
                         touch = PreviewTouch(panel = tool != null, on = !fullscreen && !picking && !model.maskPaint && model.analysis == null,
                             twoFingers = (tool != null || picking) && !model.maskPaint && !model.isPickingTrack && model.analysis == null
                                 // (an ellipse crop takes two fingers to size it)
                                 && !(sheet == "crop" && model.editedCrop?.kind == cz.krechler.bombocut.model.CropKind.ellipse),
                             // AutoZoom: the playhead stays on the frame being framed (Start / End), no scrubbing
                             pans = { stage.zoom > 1.02 || sheet == "autozoom" },
                             tap = { at -> tapPicture(at) }, doubleTap = { if (model.project.clips.isNotEmpty()) { stage.reset(); preview.loop = null; fullscreen = true } },
                             hold = { on -> if (model.project.hasAnyEffects || !on) preview.comparing = on },
                             scrub = { dx, ended -> preview.loop = null; scrubbing.drag(model, dx.toDouble(), stage.canvas.w, ended, ::scrub) },
                             moves = { model.transformTarget.also { if (it) preview.player?.pause() } }, move = move,
                             beside = { at -> stage.zoom < 1.01 && stage.local(Pt(at.x.toDouble(), at.y.toDouble())).let { it.x < 0 || it.y < 0 || it.x > stage.canvas.w || it.y > stage.canvas.h } },
                             close = { sheet = null }),
                         guides = if (fullscreen) null else { {
                             if (lines.on) FrameGuidesLayer(lines.guides, lines.frame)
                             if (lines.zoneOn) PlatformMock(lines.zone, active = move.readout != null, danger = move.danger)
                         } },
                         marks = if (fullscreen) null else { { PreviewMarks(model, preview, move, sheet) } },
                         // what the open panel or a pick draws over the picture (iOS Preview tools), paused only
                         overlay = when {
                             fullscreen -> null
                             model.colorPick != null -> { { EyedropperLayer(preview, { model.colorPick = null }) { c -> model.colorPick?.invoke(c); model.colorPick = null } } }
                             model.keyPick -> { { EyedropperLayer(preview, { model.pickedKeyColor(null) }) { c -> model.pickedKeyColor(c) } } }
                             model.isPickingTrack -> { { TrackPickLayer(model) } }
                             TrackPick.live != null -> { { TrackLiveBox() } }
                             preview.playing || model.analysis != null -> null
                             else -> when (sheet) {
                                 "transform", "picture", "stacktransform" -> if (TransformTab.last == TransformTab.Transform && model.placeOnScreen) { { AnchorCross(model, stage) } } else null
                                 "autozoom" -> { { AutoZoomFrames(model) } }
                                 "mask" -> if (model.maskPaint) { { MaskOutline(model); PaintTools(model) } }
                                           else if (model.editedMask != null) { { MaskOutline(model) } } else null
                                 "cliptrack" -> if (model.editedTracking != null) { { TrackedBox(model) } } else null
                                 // Captions > Style > Layout: drag and pinch the captions on the picture (iOS)
                                 "captions" -> if (model.captionLayoutOpen) { { CaptionDrag(model, stage) } } else null
                                 "crop" -> if (model.editedCrop?.kind != cz.krechler.bombocut.model.CropKind.curve) { { CropEditor(model) } } else null
                                 // Censor: the area drawn on the picture while its settings are open (iOS 1.5 09)
                                 "fx" -> if (CensorView.editing == cz.krechler.bombocut.model.FXKind.censor) { { CensorBoxEditor(model) } } else null
                                 // an adjustment layer's drawn area (iOS 1.5.2 28)
                                 "area" -> { { AreaEditor(model) } }
                                 else -> null
                             }
                         },
                         over = if (fullscreen) null else { {
                             // Crop > Curve: the whole area takes the finger, points can sit beside the canvas
                             if (sheet == "crop" && !picking && !preview.playing && model.analysis == null && model.editedCrop?.kind == cz.krechler.bombocut.model.CropKind.curve) CurveEditor(model, stage)
                             MoveReadout(move)
                             ScrubBar(scrubbing, model, stage)
                             PlayPulse(pulse)
                             if (model.project.hasAnyEffects) CompareEye(preview.comparing) { preview.comparing = it }
                         } },
                         // Mask > Custom: painting over the objects (iOS paintOverlay)
                         onDraw = if (model.maskPaint && model.analysis == null && !preview.playing) { path -> model.addStroke(path) } else null,
                         brush = if (model.maskPaint) (if (model.paintAdds) Theme.accent else RemoveTint) else null,
                         live = model.draft != null)
        }
        // the Crop panel is open: what the crop leaves out stays faintly visible (iOS cropEditClip)
        androidx.compose.runtime.LaunchedEffect(sheet, model.selectedStackID, model.selectedClipID, model.selectedOverlayID, HelperSandbox.session) {
            cz.krechler.bombocut.engine.KeyView.cropping = if (sheet == "crop") model.selectedStackID ?: model.selectedOverlayID ?: model.selectedClipID else null
        }
        androidx.compose.runtime.DisposableEffect(Unit) { onDispose { cz.krechler.bombocut.engine.KeyView.cropping = null } }
        // AutoZoom being framed: the picture shows without it while its panel is open and paused (iOS updateFraming)
        androidx.compose.runtime.LaunchedEffect(sheet, preview.playing, model.selectedStackID, model.selectedClipID, model.editedAutoZoom != null, HelperSandbox.session) {
            cz.krechler.bombocut.engine.KeyView.framing =
                if (sheet == "autozoom" && !preview.playing && model.editedAutoZoom != null) model.selectedStackID ?: model.selectedClipID else null
        }
        Row(
            Modifier.gone(fullscreen).fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // iOS transport: play, the keyframe diamond and Easing on the left, the time in the middle
            IconButton({ togglePlay() }, Modifier.size(44.dp).helperAnchor(HelperAnchor.editorPlay)) {
                Icon(if (preview.playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (preview.playing) "Pause" else "Play", tint = Color.White)
            }
            // the diamond and Easing: a clip, a Stack or a layer (iOS)
            val keyed = cz.krechler.bombocut.app.UIMode.isPro && (model.selectedIndex != null || model.selectedStack != null || model.selectedOverlay != null)
            if (keyed) KeyButtons(model, easing = sheet == "easing", key = { preview.player?.pause(); model.toggleKeyframe() }) { preview.player?.pause(); sheet = "easing" }
            // export part (iOS 1.5 08): start and end marks when nothing is selected
            val ranged = !keyed && !exportOnly && model.showsRangeButtons
            if (ranged) RangeButtons(model)
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                TransportTime(model)
            }
            Spacer(Modifier.width(if (keyed) 124.dp else if (ranged) 110.dp else 44.dp))
        }
        // the + column left of the timeline (iOS addIsland): captions marks, + Text, + Overlay, + clips, + sound
        Box(Modifier.gone(fullscreen)) {
        TimelineView(model, tl, ::scrub, Modifier.helperAnchor(HelperAnchor.editorTimeline), islandHidden = cropFolded, pick = { preview.player?.pause(); sheet = it }, island = if (exportOnly) null else AddIsland(
            text = { preview.player?.pause(); model.addText(); sheet = "text" },
            overlay = { preview.player?.pause(); picturePicker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
            clipItems = AddIsland.clipItems(
                { preview.player?.pause(); clipPicker.launch(cz.krechler.bombocut.home.pickClips()) },
                { preview.player?.pause(); clipFilesPicker.launch(arrayOf("video/*", "image/*")) }),
            soundItems = SoundBar.laneItems(
                { preview.player?.pause(); soundPicker.launch("audio/*") },
                { preview.player?.pause(); soundVideoPicker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.VideoOnly)) },
                { preview.player?.pause(); showLibrary = true }),
            captionsOpen = sheet == "captions",
            overlayItems = listOf(
                "Photo or video" to { preview.player?.pause(); picturePicker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
                "GIFs" to { preview.player?.pause(); sheet = "stickers" })),
            quick = { a -> preview.player?.pause(); model.performQuick(a, open = ::openTool, freeze = ::freezeFrame, reverse = ::reverseClip) })
        // folded Crop panel: the timeline is only to look at and scrub
        if (cropFolded) TimelineViewOnly(model, tl, ::scrub, Modifier.matchParentSize())
        }
        // the free week is over: the project can still be exported as it is, the tools wait for the purchase
        if (fullscreen) Unit
        else if (exportOnly) Text(loc("Your 7 free days are over"), color = Theme.muted, fontWeight = FontWeight.Bold,
                             modifier = Modifier.padding(horizontal = 16.dp, vertical = 24.dp))
        else if (model.voiceover != null) VoiceoverBar(model.voiceover!!, voice)
        else if (model.isPickingTrack) TrackPickBar(model) { sheet = "cliptrack" }
        else ToolRow(model, importClips, { askCaptions = true }, voiceover = { micAsk.launch(android.Manifest.permission.RECORD_AUDIO) },
                     soundOut = { preview.player?.pause(); scope.launch { model.takeSoundOut(context) } },
                     addSound = { preview.player?.pause(); soundPicker.launch("audio/*") },
                     soundLibrary = { preview.player?.pause(); showLibrary = true },
                     addSoundVideo = { preview.player?.pause(); soundVideoPicker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.VideoOnly)) },
                     addPicture = { preview.player?.pause(); picturePicker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
                     reversing = reversing,
                     reversingAudio = reversingAudio,
                     reverseAudio = ::reverseSound,
                     reverse = ::reverseClip,
                     freeze = ::freezeFrame) { preview.player?.pause(); openTool(it) }
        if (!fullscreen) preview.error?.let { Text(it, color = Color(0xFFFF453A), modifier = Modifier.padding(12.dp)) }
        if (!fullscreen && !panelOpen) AnalysisBar(model)
    }
    if (fullscreen) FullscreenPlayer(model, preview, ::scrub) { fullscreen = false }
    // captions for one clip end when their panels close (iOS closeClipCaptions)
    LaunchedEffect(sheet, model.captionPick != null) {
        if (sheet != "captions" && model.captionPick == null) { model.closeClipCaptions(); model.captionsGenerator = false }
    }
    // a panel covers the bottom, the preview stays in view (iOS Panel)
    val open = sheet
    if (open != null && fits(open)) {
        androidx.compose.foundation.layout.Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.BottomCenter) {
            if (cropFolded) {
                BackHandler { sheet = null }
                CropKeysRow(model, ::scrub, unfold = { cropKeys = false }) { sheet = null }
            } else Box(Modifier.onGloballyPositioned { panelTop = it.positionInRoot().y }) {
                // gone (closed, or stepped aside while picking): the preview takes its full size back
                androidx.compose.runtime.DisposableEffect(Unit) { onDispose { panelTop = Float.MAX_VALUE } }
                // undo / redo for what was done in this panel (Speed has its own, for the curve)
                if (open != "speed") PanelUndoBar(model, Modifier.align(Alignment.TopEnd).offset(y = (-52).dp).padding(end = 14.dp))
                Panel(when (open) { "speed" -> 560.dp; "adjust" -> 520.dp; "text" -> 560.dp; "sound" -> 460.dp; "picture" -> 560.dp; "silence" -> 600.dp; "captions" -> if (model.project.captionTracks.isEmpty()) 400.dp else 600.dp; "canvas" -> 150.dp; "transform" -> 560.dp; "crop" -> 440.dp; "transition" -> 560.dp; "guides" -> 440.dp; "layout" -> 270.dp; "bpm" -> 520.dp; "background" -> 260.dp; "filters" -> 520.dp; "fx" -> 480.dp; "automix" -> 520.dp; "capexport" -> 150.dp; "stacktransform" -> 560.dp; "stackspeed" -> 300.dp; "layeranim" -> 400.dp; "easing" -> 370.dp; "speech" -> 380.dp; "autotune" -> 470.dp; "stackvolume" -> 330.dp; "composite" -> 300.dp; "motionblur" -> 300.dp; "stabilize" -> 440.dp; "mask" -> 520.dp; "key" -> 480.dp; "stickers" -> 520.dp; "stickercolor" -> 200.dp; "cliptrack" -> 420.dp; "translate" -> 560.dp; "autozoom" -> 560.dp; "overlaytrack" -> 330.dp; "area" -> 440.dp; "layervolume" -> 150.dp; "layerspeed" -> 320.dp; else -> 380.dp }, close = { sheet = null }) {
                androidx.compose.runtime.CompositionLocalProvider(LocalClosePanel provides { sheet = null }, LocalEditor provides model) {
                when (open) {
                    "text" -> TextSheet(model)
                    "sound" -> SoundSheet(model)
                    "silence" -> SilenceSheet(model)
                    "captions" -> CaptionsSheet(model, ::scrub)
                    "adjust" -> AdjustSheet(model)
                    "speed" -> SpeedSheet(model, ::scrub, preview.playing, ::togglePlay)
                    "volume" -> VolumeSheet(model)
                    "canvas" -> CanvasSheet(model) { sheet = null }
                    "transform", "picture", "stacktransform" -> TransformPanel(model, ::scrub)
                    "crop" -> CropSheet(model, ::scrub) { cropKeys = true }
                    "easing" -> EasingSheet(model, ::scrub)
                    "transition" -> TransitionSheet(model)
                    "bpm" -> BeatsSheet(model)
                    "background" -> BackgroundSheet(model)
                    "filters" -> FiltersSheet(model)
                    "fx" -> FXSheet(model)
                    "area" -> AreaSheet(model)
                    "capexport" -> CaptionExportSheet(model)
                    "stackspeed" -> StackSpeedSheet(model)
                    "automix" -> AutoMixSheet(model, mixing, ::runAutoMix) { mixJob?.cancel(); mixing = null }
                    "layeranim" -> LayerAnimSheet(model)
                    "speech" -> SpeechSheet(model)
                    "autotune" -> AutotuneSheet(model)
                    "stackvolume" -> StackVolumeSheet(model)
                    "composite" -> CompositeSheet(model)
                    "motionblur" -> MotionBlurSheet(model)
                    "stabilize" -> StabilizeSheet(model) { sheet = null }
                    "mask" -> MaskSheet(model)
                    "key" -> KeySection(model)
                    "stickers" -> StickerSheet(model) { sheet = null }
                    "stickercolor" -> StickerColorSheet(model)
                    "cliptrack" -> ClipTrackSheet(model) {
                        if (model.startTrackPick()) { preview.player?.pause(); scrub(model.currentTime); sheet = null }
                    }
                    "translate" -> TranslateSheet(model)
                    "autozoom" -> AutoZoomSheet(model, ::scrub, preview.playing, ::togglePlay)
                    "overlaytrack" -> OverlayTrackSheet(model) {
                        if (model.startPinPick()) { preview.player?.pause(); scrub(model.currentTime); sheet = null }
                        else android.widget.Toast.makeText(context, loc(if (model.selectedOverlay?.isAdjustment == true) "Put the adjustment layer over a video clip to track it" else "Put the overlay over a video clip to track it"), android.widget.Toast.LENGTH_SHORT).show()
                    }
                    "layervolume" -> LayerVolumeSheet(model)
                    "layerspeed" -> LayerSpeedSheet(model)
                    "guides" -> GuidesSheet(lines)
                    "layout" -> LayoutSheet(lines)
                }
                }
            } }
        }
    }
    // picking the captions track: a card over the picture, the timeline in view (iOS CaptionTrackPicker)
    if (model.captionTrackPick != null) {
        LaunchedEffect(Unit) { preview.player?.pause(); sheet = null }
        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(top = 64.dp), contentAlignment = Alignment.TopCenter) {
            CaptionTrackPicker(model) { model.confirmCaptionTrackPick()?.let { preview.player?.pause(); sheet = it } }
        }
    }
    if (model.voiceover?.busy == true)
        VoiceoverStatusView(model, Modifier.align(Alignment.TopCenter).safeDrawingPadding().padding(top = 70.dp))
    if (model.audioBusy) AudioBusyOverlay()
    if (askCaptions) DeleteCaptions(model) { askCaptions = false }
    // an edge is held: a second finger anywhere on the screen asks for the length (iOS)
    if (model.holdsEdge) Box(Modifier.fillMaxSize().pointerInput(Unit) { awaitPointerEventScope { while (true) if (awaitPointerEvent().changes.any { it.pressed }) model.openPreciseTrim() } })
    model.preciseTrim?.let { PreciseTrimPopup(model, it) }
    EditorKeyHandler(model, tl, enabled = !exporting && !showLibrary && !askCaptions, sheet = sheet, toggle = { preview.toggle() }, scrub = ::scrub, openSheet = { sheet = it },
                     delete = pinnedDelete(model) { askCaptions = true }, fullscreen = fullscreen,
                     setFullscreen = { on -> if (on) { stage.reset(); preview.loop = null }; fullscreen = on }, export = { preview.player?.pause(); exporting = true })
    if (exporting) ExportSheet(model.project) { exporting = false }
    EditorProxies(model, preview)
    EditorAwake(model, preview, busy = reversing != null || reversingAudio != null || mixing != null || freezing || model.voiceover?.busy == true)
    cz.krechler.bombocut.home.ImportLayer(importClips)
    }
}

/** The time under the preview: a piece of its own, so playback composes only it again, not the whole editor. */
@Composable
private fun TransportTime(model: EditorModel) =
    Text(Fmt.time(model.currentTime) + " / " + Fmt.time(model.duration), color = Color.White, fontSize = 14.sp)

/** The keyframe diamond and Easing next to Play (they change with the playhead: a piece of their own, too). */
@Composable
private fun KeyButtons(model: EditorModel, easing: Boolean, key: () -> Unit, ease: () -> Unit) {
    val here = model.anyKeyframeHere
    Box(Modifier.size(40.dp).helperAnchor(HelperAnchor.editorKey).helperAnchor(HelperAnchor.editorKeyHere, on = here)
            .helperAnchor(HelperAnchor.editorKeyTwo, on = (model.keySet?.times?.size ?: 0) >= 2)
            .clickable(onClick = key).semantics { contentDescription = loc(if (here) "Delete keyframe" else "Add keyframe") },
        contentAlignment = Alignment.Center) {
        Box(Modifier.size(15.dp).graphicsLayer { rotationZ = 45f }
            .background(if (here) Theme.accent else Color.Transparent)
            .border(2.dp, if (here) Theme.accent else Color.White))
    }
    Text("∿", color = if (easing) Theme.accent else Color.White.copy(alpha = if (model.canEase) 1f else 0.4f),
         fontSize = 24.sp, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
         modifier = Modifier.size(40.dp).clickable(onClick = ease).semantics { contentDescription = loc("Easing") }.padding(top = 2.dp))
}

/** What the pinned button on the right deletes (iOS pinnedDelete): a clip, a text or picture, a sound; a caption line asks
 *  whether the whole track goes (`askCaptions`). */
private fun pinnedDelete(model: EditorModel, askCaptions: () -> Unit): (() -> Unit)? = when {
    // picking something (clips, layers, a subject, a color) or slipping: no delete button over the check
    model.locked || model.pickKind != null || model.slip != null || model.keyPick || model.pinPick != null || model.trackPick != null ||
        model.stackTrackPick != null || model.colorPick != null -> null
    model.selectedStackID != null -> { { model.deleteSelectedStack() } }
    model.selectedAudioID != null -> { { model.deleteAudio(model.selectedAudioID!!) } }
    model.selectedOverlayID != null -> { { model.deleteOverlay(model.selectedOverlayID!!) } }
    model.selectedCue != null -> askCaptions
    model.selectedIndex != null -> { { model.deleteSelected() } }
    model.canCloseGap -> { { model.closeSelectedGap() } }
    else -> null
}

/** Delete on a caption line: this line or its whole track. */
@Composable
private fun DeleteCaptions(model: EditorModel, close: () -> Unit) {
    val (track, id) = model.selectedCue ?: run { close(); return }
    androidx.compose.material3.AlertDialog(close, containerColor = Theme.panel, title = { Text(loc("Delete"), color = Color.White, fontWeight = FontWeight.Black) },
        text = {
            Column(Modifier.fillMaxWidth()) {
                TextButton({ close(); model.deleteCue(track, id) }) { Text(loc("Delete one line"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold) }
                TextButton({ close(); model.deleteCaptionTrack(track) }) { Text(loc("Delete the whole track"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold) }
            }
        },
        confirmButton = { TextButton(close) { Text(loc("Cancel"), color = Theme.accent) } })
}

@Composable
private fun ToolRow(model: EditorModel, flow: cz.krechler.bombocut.home.ImportFlow, askCaptions: () -> Unit, voiceover: () -> Unit = {}, soundOut: () -> Unit = {}, addSound: () -> Unit, addSoundVideo: () -> Unit = {}, soundLibrary: () -> Unit = {}, addPicture: () -> Unit, freeze: () -> Unit = {},
                    reverse: () -> Unit = {}, reversing: Double? = null,
                    reverseAudio: () -> Unit = {}, reversingAudio: Double? = null, open: (String) -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val srtPick = rememberSrtPicker(model)
    // Slip is done on the timeline itself: a drag anywhere slides the footage (SlipMode.kt)
    fun slip() { if (!model.startSlip()) model.toast(loc("Slip slides the footage inside a trimmed clip. This clip plays all of it: trim it first.")) }
    val delete: (() -> Unit)? = pinnedDelete(model, askCaptions)
    // slipping: what it does, and the check (iOS slipBar)
    if (model.slip != null) { SlipBar(model); return }
    // picking clips, cuts or layers: what to do, All, and the check with a count (iOS pickBar)
    if (model.pickKind != null) {
        PickBar(model, cancel = { model.cancelPick { open("captions") } }) { model.finishPick { open("captions") } }
        return
    }
    // nothing picked and nothing being picked: something just copied can be pasted there
    val nothingPicked = delete == null && model.stackPick == null && model.captionPick == null && model.applyPick == null && model.stackLayersPick == null &&
        !model.keyPick && !model.isPickingTrack && model.colorPick == null && model.captionTrackPick == null
    Row(Modifier.fillMaxWidth().height(76.dp), verticalAlignment = Alignment.CenterVertically) {
    Row(
        Modifier.weight(1f).fillMaxHeight().helperAnchor(HelperAnchor.editorTools).horizontalScroll(rememberScrollState()).padding(horizontal = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
    // iOS 28: tools of one color sit together, groups in the same order in every state of the bar
    GroupedToolRow(BasicMode.hidden(model)) {
        val audio = model.selectedAudio
        val overlay = model.selectedOverlay
        val cue = model.selectedCue
        val i = model.selectedIndex
        val stack = model.selectedStack
        when {
            // Chroma key: the eyedropper (iOS eyedropper hint)
            model.keyPick -> {
                Text(loc("Drag on the video to pick a color"), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
                     modifier = Modifier.align(Alignment.CenterVertically).padding(end = 12.dp))
                ToolButton(Icons.Filled.Close, "Cancel") { model.pickedKeyColor(null) }
            }
            // a color control's eyedropper is waiting: say so, and Cancel (iOS eyedropper hint)
            model.colorPick != null -> {
                Text(loc("Drag on the video to pick a color"), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
                     modifier = Modifier.align(Alignment.CenterVertically).padding(end = 12.dp))
                ToolButton(Icons.Filled.Close, "Cancel") { model.colorPick = null }
            }
            // a Stack of layers only (iOS 1.5 24 layerStackTools): no tools that need clips
            stack != null && stack.isLayersOnly -> {
                ToolButton(Icons.Filled.UnfoldMore, "Open group") { model.toggleStackOpen(stack.id) }
                ToolButton(Icons.Filled.Layers, "Layers", tint = Theme.accent) { model.startStackLayersPick() }
                ToolButton(Icons.Filled.Tune, "Adjust", tint = if (stack.effects.hasColor || stack.effects.hasCanvasFX) Theme.accent else Color.White) { open("adjust") }
                ToolButton(Icons.Filled.FilterVintage, "Filters", tint = if (stack.filter != null) Theme.accent else Color.White) { open("filters") }
                // iOS 1.5 24: effects on the Stack's layers
                ToolButton(Icons.Filled.AutoAwesome, "Effects", tint = if (stack.shownFXs.isNotEmpty()) Theme.accent else Color.White) { model.playheadIntoSelected(); open("fx") }
                ToolButton(Icons.Filled.Crop, "Crop", tint = if (stack.crop != null || stack.cropMoves) Theme.accent else Color.White) { model.playheadIntoSelected(); open("crop") }
                ToolButton(Icons.Filled.OpenWith, "Transform") { model.playheadIntoSelected(); open("transform") }
                ToolButton(Icons.Filled.ZoomIn, "AutoZoom", tint = if (stack.autoZoom != null) Theme.accent else Color.White) { open("autozoom") }
                if (model.stackTransformNow?.isIdentity == false) ToolButton(Icons.Filled.RestartAlt, "Reset") { model.resetStackTransform() }
                ToolButton(Icons.Filled.LayersClear, "Ungroup") { model.unstackSelected() }
            }
            // a Stack (iOS stackTools)
            stack != null -> {
                ToolButton(Icons.Filled.UnfoldMore, "Open group") { model.toggleStackOpen(stack.id) }
                ToolButton(Icons.Filled.ContentCut, "Split") {
                    if (!model.splitStack()) android.widget.Toast.makeText(context, loc("Move the playhead inside the group."), android.widget.Toast.LENGTH_SHORT).show()
                }
                // captions right after Split, like iOS 1.4 (11)
                ToolButton(Icons.Filled.ClosedCaption, "Captions") { model.openClipCaptions(stack.id)?.let(open) }
                ToolButton(Icons.Filled.Layers, "Layers", tint = if (stack.layerIDs.isEmpty()) Color.White else Theme.accent) { model.startStackLayersPick() }
                ToolButton(Icons.Filled.Tune, "Adjust", tint = if (stack.effects.hasColor || stack.effects.hasCanvasFX) Theme.accent else Color.White) { open("adjust") }
                ToolButton(Icons.Filled.FilterVintage, "Filters", tint = if (stack.filter != null) Theme.accent else Color.White) { open("filters") }
                // iOS 1.5 24: effects on the Stack's picture
                ToolButton(Icons.Filled.AutoAwesome, "Effects", tint = if (stack.shownFXs.isNotEmpty()) Theme.accent else Color.White) { model.playheadIntoSelected(); open("fx") }
                ToolButton(Icons.Filled.Speed, "Speed", tint = if (kotlin.math.abs(stack.speed - 1) > 1e-6) Theme.accent else Color.White) { open("stackspeed") }
                ToolButton(Icons.Filled.Crop, "Crop", tint = if (stack.crop != null || stack.cropMoves) Theme.accent else Color.White) { model.playheadIntoSelected(); open("crop") }
                ToolButton(Icons.Filled.OpenWith, "Transform") { model.playheadIntoSelected(); open("transform") }
                ToolButton(Icons.Filled.ZoomIn, "AutoZoom", tint = if (stack.autoZoom != null) Theme.accent else Color.White) { open("autozoom") }
                ToolButton(Icons.Filled.CenterFocusStrong, "Track", tint = if (stack.tracking != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("cliptrack") }
                ToolButton(Icons.Filled.PersonOutline, "Mask", tint = if (stack.mask != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("mask") }
                ToolButton(Icons.Filled.Contrast, "Chroma Key", tint = if (model.editedKey != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("key") }
                ToolButton(Icons.Filled.Vibration, "Stabilize", tint = if (stack.stabilization != null) Theme.accent else Color.White) { open("stabilize") }
                ToolButton(Icons.Filled.Air, "Motion blur", tint = if (stack.motionBlurOn) Theme.accent else Color.White) { open("motionblur") }
                ToolButton(Icons.Filled.Animation, "Transition", tint = if (stack.anim.isNone) Color.White else Theme.accent) { model.openTransitionForSelection(); open("transition") }
                ToolButton(Icons.Filled.AcUnit, "Freeze") { freeze() }
                ToolButton(Icons.Filled.OpenInFull, "Fill", menu = listOf("Fill all clips" to { model.fitStack(fill = true) },
                                                                    "Fit all clips" to { model.fitStack(fill = false) })) { model.fitStack(fill = true) }
                if (model.stackTransformNow?.isIdentity == false) ToolButton(Icons.Filled.RestartAlt, "Reset") { model.resetStackTransform() }
                ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateStack() }
                ToolButton(Icons.Filled.LibraryMusic, "Sound from video") { soundOut() }
                ToolButton(Icons.Filled.RecordVoiceOver, "Speech") { open("speech") }
                ToolButton(Icons.Filled.Mic, "Autotune", tint = if (model.editedAutotune != null) Theme.accent else Color.White) { open("autotune") }
                ToolButton(Icons.AutoMirrored.Filled.VolumeUp, "Volume", tint = if (kotlin.math.abs(stack.volume - 1) > 1e-6) Theme.accent else Color.White) { open("stackvolume") }
                ToolButton(Icons.Filled.LayersClear, "Ungroup") { model.unstackSelected() }
            }
            // a sound (iOS soundTools)
            audio != null -> {
                ToolButton(Icons.Filled.ContentCut, "Split") { model.splitAudio() }
                ToolButton(Icons.AutoMirrored.Filled.VolumeUp, "Volume") { open("sound") }
                ToolButton(Icons.Filled.GraphicEq, "Fades",
                    tint = if ((audio.fadeIn ?: 0.0) > 0 || (audio.fadeOut ?: 0.0) > 0) Theme.accent else Color.White) { open("sound") }
                ToolButton(Icons.Filled.Speed, "Speed", tint = if (kotlin.math.abs(audio.speed - 1) > 1e-3) Theme.accent else Color.White) { open("sound") }
                ToolButton(Icons.Filled.RecordVoiceOver, "Speech", tint = if (audio.speech != null) Theme.accent else Color.White) { open("speech") }
                ToolButton(Icons.Filled.Mic, "Autotune", tint = if (model.editedAutotune != null) Theme.accent else Color.White) { open("autotune") }
                ToolButton(Icons.Filled.Timer, "Beats", tint = if (audio.beatsOn == true) Theme.accent else Color.White) { model.setBeats(true); open("bpm") }
                if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { slip() }
                ToolButton(Icons.Filled.FastRewind, if (reversingAudio != null) "${Math.round(reversingAudio * 100)} %" else if (audio.reverse == null) "Reverse" else "Forward",
                           tint = if (audio.reverse != null) Theme.accent else Color.White) { reverseAudio() }
                ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateAudio(audio.id) }
            }
            // a text, a picture or a video layer (iOS overlay tools)
            overlay != null -> {
                model.project.stack(ofLayer = overlay.id)?.takeIf { it.open }?.let { st -> ToolButton(Icons.Filled.UnfoldLess, "Close group", tint = Theme.accent) { model.toggleStackOpen(st.id) } }
                ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
                if (overlay.isText) ToolButton(Icons.Filled.TextFields, "Edit") { open("text") }
                ToolButton(Icons.Filled.Animation, "Transition", tint = if (overlay.anim.isNone) Color.White else Theme.accent) { open("layeranim") }
                // an adjustment layer: "Opacity" (iOS adjustmentTools), the rest "Composite"
                ToolButton(Icons.Filled.Layers, if (overlay.isAdjustment) "Opacity" else "Composite",
                           tint = if (overlay.blend != cz.krechler.bombocut.model.BlendMode.normal || overlay.opacity < 0.999) Theme.accent else Color.White) { open("composite") }
                if (overlay.kind.isVideo) {
                    ToolButton(if (overlay.volume < 0.01) Icons.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, "Volume") { open("layervolume") }
                    ToolButton(Icons.Filled.Speed, "Speed", tint = if (overlay.isCurved || kotlin.math.abs(overlay.speed - 1) > 1e-3) Theme.accent else Color.White) { open("layerspeed") }
                    if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { slip() }
                }
                // a Bombo sticker: its color (iOS 1.5 05)
                if (overlay.sticker != null) ToolButton(Icons.Filled.Palette, "Color") { open("stickercolor") }
                // Adjust on texts too (iOS 1.5), Filters only on pictures and videos
                if (overlay.takesFilter || overlay.isText) ToolButton(Icons.Filled.Tune, "Adjust", tint = if (overlay.effects.hasColor) Theme.accent else Color.White) { open("adjust") }
                if (overlay.takesFilter) ToolButton(Icons.Filled.FilterVintage, "Filters", tint = if (overlay.filter != null) Theme.accent else Color.White) { open("filters") }
                ToolButton(Icons.Filled.AutoAwesome, "Effects", tint = if (overlay.shownFXs.isNotEmpty()) Theme.accent else Color.White) { model.playheadIntoSelected(); open("fx") }
                if (overlay.isMedia) ToolButton(Icons.Filled.Crop, "Crop", tint = if (overlay.crop != null || overlay.cropMoves) Theme.accent else Color.White) { open("crop") }
                // Transform for texts and stickers too (iOS: every layer but an adjustment layer)
                if (!overlay.isAdjustment) ToolButton(Icons.Filled.OpenWith, "Transform") { model.playheadIntoSelected(); open("transform") }
                // AutoZoom on layers too, like on a clip (iOS 1.5 26)
                if (!overlay.isAdjustment) ToolButton(Icons.Filled.ZoomIn, "AutoZoom", tint = if (overlay.autoZoom != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("autozoom") }
                if (overlay.isMedia) ToolButton(Icons.Filled.PersonOutline, "Mask", tint = if (overlay.mask != null) Theme.accent else Color.White) { open("mask") }
                if (overlay.isMedia) ToolButton(Icons.Filled.Contrast, "Chroma Key", tint = if (overlay.key != null) Theme.accent else Color.White) { open("key") }
                // an adjustment layer: a part of the picture only, followed, keyframed (iOS 1.5.2 28)
                if (overlay.isAdjustment) {
                    ToolButton((overlay.area?.shape ?: AdjustArea.Shape.rect).icon, "Area", tint = if (overlay.area != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("area") }
                }
                ToolButton(Icons.Filled.CenterFocusStrong, "Track", tint = if (overlay.pin != null) Theme.accent else Color.White) {
                    if (overlay.isAdjustment) {
                        model.playheadIntoSelected()
                        // Track moves a drawn area: one is made first
                        if (!overlay.hasDrawnArea) { model.setAreaShape(AdjustArea.Shape.rect); model.toast(loc("Place the area, then pick the point it should follow.")) }
                    }
                    open("overlaytrack")
                }
                // a picture, video or GIF over the whole frame, like Fill on a clip (iOS 1.5 26)
                if (overlay.isMedia && overlay.sticker == null) ToolButton(Icons.Filled.OpenInFull, "Fill") { model.fillOverlay() }
                ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(overlay.id) }
            }
            // a caption line (iOS caption tools)
            cue != null -> {
                // grey when they can't (one word, no neighbour); Merge lime while it waits for the neighbour (iOS)
                ToolButton(Icons.Filled.ContentCut, "Split", enabled = model.canSplitCaption) { model.splitCaption() }
                ToolButton(Icons.Filled.CallMerge, "Merge", tint = if (model.mergePick != null) Theme.accent else Color.White,
                           enabled = model.canMergeCaption) { model.mergeCaption() }
                // the captions panel on this line's track, at the tab the tool names (iOS captionTab)
                fun tab(i: Int) { model.setActiveCaption(cue.first); model.captionsGenerator = false; model.captionTab = i; open("captions") }
                ToolButton(Icons.Filled.TextFields, "Edit text") { model.captionFocus = cue.second; tab(0) }
                ToolButton(Icons.Filled.Brush, "Style") { tab(1) }
                ToolButton(Icons.Filled.Translate, "Translate") { tab(3) }
                ToolButton(Icons.Filled.GridView, "Presets") { tab(4) }
                // the generate page for the whole track (one line again: the arrow beside it in Text)
                ToolButton(Icons.Filled.Refresh, "Regenerate") { model.setActiveCaption(cue.first); model.captionsGenerator = true; open("captions") }
                // subtitles made elsewhere into this track (iOS CaptionImportButton, a menu)
                val k = cue.first
                ToolButton(Icons.Filled.NoteAdd, "Import SRT", tapMenu = true, menu = listOf(
                    "Replace the captions in this track" to { model.setActiveCaption(k); srtPick(cz.krechler.bombocut.model.CaptionImport.Mode.Replace(k)) },
                    "Add to this track" to { model.setActiveCaption(k); srtPick(cz.krechler.bombocut.model.CaptionImport.Mode.Add(k)) })) {}
                // Export (iOS CaptionExportButton): a menu, Share file (SRT) and Copy as text (per track when several)
                ToolButton(Icons.Filled.IosShare, "Export", tapMenu = true, menu = model.captionExportItems(context)) {}
                // captions moved off the middle or turned: back (iOS resetCaptionPlacement)
                if (model.captionsMoved(cue.first)) ToolButton(Icons.Filled.RestartAlt, "Reset") { model.resetCaptionPlacement(cue.first) }
            }
            // a clip (iOS clip tools, in the same order)
            i != null -> {
                val clip = model.project.clips[i]
                // a clip of an open Stack: Close stack first (iOS)
                model.project.stack(clip.id)?.takeIf { it.open }?.let { st -> ToolButton(Icons.Filled.UnfoldLess, "Close group", tint = Theme.accent) { model.toggleStackOpen(st.id) } }
                ToolButton(Icons.Filled.ContentCut, "Split") { model.split() }
                // Captions on a clip: this clip only, onto a track you pick or a new one (iOS openClipCaptions), right after Split
                if (!clip.still) ToolButton(Icons.Filled.ClosedCaption, "Captions") { model.openClipCaptions(clip.id)?.let(open) }
                ToolButton(Icons.Filled.Tune, "Adjust") { open("adjust") }
                ToolButton(Icons.Filled.FilterVintage, "Filters", tint = if (clip.filter != null) Theme.accent else Color.White) { open("filters") }
                ToolButton(Icons.Filled.AutoAwesome, "Effects", tint = if (clip.fxs.isNotEmpty()) Theme.accent else Color.White) { model.playheadIntoSelected(); open("fx") }
                // a clip holding an old-style Stack inside it: its clips back on the timeline (iOS)
                if (!clip.stack.isNullOrEmpty()) ToolButton(Icons.Filled.LayersClear, "Ungroup") { model.unstackSelected() }
                ToolButton(Icons.Filled.Speed, "Speed") { open("speed") }
                if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { slip() }
                ToolButton(Icons.Filled.Crop, "Crop", tint = if (clip.crop != null || clip.cropMoves) Theme.accent else Color.White) { model.playheadIntoSelected(); open("crop") }
                ToolButton(Icons.Filled.OpenWith, "Transform") { model.playheadIntoSelected(); open("transform") }
                ToolButton(Icons.Filled.ZoomIn, "AutoZoom", tint = if (clip.autoZoom != null) Theme.accent else Color.White) { open("autozoom") }
                ToolButton(Icons.Filled.CenterFocusStrong, "Track", tint = if (clip.tracking != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("cliptrack") }
                ToolButton(Icons.Filled.PersonOutline, "Mask", tint = if (clip.mask != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("mask") }
                ToolButton(Icons.Filled.Contrast, "Chroma Key", tint = if (model.editedKey != null) Theme.accent else Color.White) { model.playheadIntoSelected(); open("key") }
                if (!clip.still) ToolButton(Icons.Filled.Vibration, "Stabilize", tint = if (clip.stabilization != null) Theme.accent else Color.White) { open("stabilize") }
                if (!clip.still) ToolButton(Icons.Filled.Air, "Motion blur", tint = if (clip.motionBlurOn) Theme.accent else Color.White) { open("motionblur") }
                ToolButton(Icons.Filled.Animation, "Transition", tint = if (clip.anim.isNone) Color.White else Theme.accent) { model.openTransitionForSelection(); open("transition") }
                if (!clip.still) {
                    ToolButton(Icons.Filled.AcUnit, "Freeze") { freeze() }
                    // (the pill at the top says how far along it is, and stops it)
                    ToolButton(Icons.Filled.FastRewind, if (clip.reversed == null) "Reverse" else "Forward",
                               tint = if (clip.reversed != null) Theme.accent else Color.White, enabled = reversing == null) { reverse() }
                }
                ToolButton(Icons.Filled.OpenInFull, "Fill", menu = listOf("Fill all clips" to { model.fitAll(fill = true) },
                                                                    "Fit all clips" to { model.fitAll(fill = false) })) { model.fitClip(fill = true) }
                if (clip.fill || model.editedTransform?.isIdentity == false) ToolButton(Icons.Filled.RestartAlt, "Reset") { model.resetTransform() }
                ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateSelected() }
                ToolButton(Icons.Filled.FilterNone, "Copy as overlay") { model.copyClipAsOverlay() }
                if (!clip.still) ToolButton(Icons.Filled.LibraryMusic, "Sound from video") { soundOut() }
                if (!clip.still) {
                    ToolButton(Icons.Filled.RecordVoiceOver, "Speech", tint = if (clip.speech != null) Theme.accent else Color.White) { open("speech") }
                    ToolButton(Icons.Filled.Mic, "Autotune", tint = if (model.editedAutotune != null) Theme.accent else Color.White) { open("autotune") }
                    ToolButton(Icons.AutoMirrored.Filled.VolumeUp, "Volume") { open("volume") }
                    ToolButton(Icons.Filled.VolumeOff, "Remove silence") { open("silence") }
                }
            }
            // an empty place on the main track (iOS gapTools, 1.6 05): it closes, or something goes over it
            model.selectedGap != null -> {
                if (model.canCloseGap) ToolButton(Icons.Filled.Compress, "Close gap") { model.closeSelectedGap() }
                ToolButton(Icons.Filled.TextFields, "Text") { model.addText(); open("text") }
                ToolButton(Icons.Filled.Image, "Overlay") { addPicture() }
                ToolButton(Icons.Filled.EmojiEmotions, "GIFs") { open("stickers") }
            }
            // nothing picked: everything under the playhead, adding things, the project (iOS order)
            else -> {
                ToolButton(Icons.Filled.ContentCut, "Split") { model.splitAll() }
                if (model.project.clips.isNotEmpty()) ToolButton(Icons.Filled.Exposure, "Adjustment") { model.addAdjustment(); open("adjust") }
                ToolButton(Icons.Filled.TextFields, "Text") { model.addText(); open("text") }
                if (model.project.stackableCount > 1) ToolButton(Icons.Filled.Layers, "Group") {
                    model.selectedClipID = null; model.stackPick = emptySet()
                }
                ToolButton(Icons.Filled.Image, "Overlay") { addPicture() }
                // GIFs (iOS 1.5 05, 26): your own, the dances, our drawings
                ToolButton(Icons.Filled.EmojiEmotions, "GIFs") { open("stickers") }
                // Krystof 2026-12-03 (iOS b33f26f7): "Add sound" instead of one Audio menu; a tap opens its menu
                // (Music, the robo songs, is off in 1.4 and Android never had it)
                androidx.compose.foundation.layout.Box {
                    var soundMenu by remember { mutableStateOf(false) }
                    ToolButton(Icons.Filled.MusicNote, "Add sound") { soundMenu = true }
                    androidx.compose.material3.DropdownMenu(soundMenu, { soundMenu = false }) {
                        for ((t, a) in SoundBar.addSoundItems(addSound, addSoundVideo))
                            androidx.compose.material3.DropdownMenuItem({ Text(loc(t)) }, { soundMenu = false; a() })
                    }
                }
                if (SoundLibraryFeature.on) ToolButton(Icons.Filled.LibraryMusic, "Sound library") { soundLibrary() }
                if (model.project.clips.isNotEmpty()) {
                    ToolButton(Icons.Filled.Mic, "Voiceover") { voiceover() }
                    ToolButton(Icons.Filled.Equalizer, "Auto Mix", tint = if (model.project.autoMix != null) Theme.accent else Color.White) { open("automix") }
                }
                ToolButton(Icons.Filled.Timer, "BPM", tint = if (model.project.tempo?.on == true) Theme.accent else Color.White) { open("bpm") }
                // captions made already: pick the track to edit or a new one first (iOS startCaptionTrackPick)
                ToolButton(Icons.Filled.ClosedCaption, "Captions") {
                    model.closeClipCaptions()
                    if (model.project.captionTracks.isEmpty()) { model.captionClips = null; open("captions") } else model.startCaptionTrackPick()
                }
                if (model.project.hasFootage) ToolButton(Icons.Filled.VolumeOff, "Remove silence") { open("silence") }
                ToolButton(Icons.Filled.AspectRatio, "Aspect") { open("canvas") }
                ToolButton(Icons.Filled.FormatColorFill, "Background") { open("background") }
            }
        }
        // Disable / Enable at the end of every picked thing's tools (iOS disableButton)
        model.selectionOff?.let { off ->
            ToolButton(if (off) Icons.Filled.Visibility else Icons.Filled.VisibilityOff, if (off) "Enable" else "Disable",
                       tint = if (off) Theme.accent else Color.White) { model.toggleDisabled() }
        }
    }
    }
    // the pinned red trash on the right while something is picked (iOS DoneCheck "Delete")
    if (delete != null) {
        Box(Modifier.padding(start = 6.dp, end = 14.dp).size(44.dp).helperAnchor(HelperAnchor.editorDelete)
                .background(Color(0xFFF2453F), androidx.compose.foundation.shape.CircleShape)
                .clickable(onClick = delete),
            contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Delete, loc("Delete"), tint = Color.White, modifier = Modifier.size(22.dp))
        }
    } else if (nothingPicked) PasteButton(model, flow)
    }
}

/** Bombocut's ToolButton: icon over a small label, 66 x 60. */
@Composable
fun ToolButton(icon: ImageVector, label: String, tint: Color = Color.White,
               /** Hold: a small menu (iOS contextMenu), e.g. Fill all clips / Fit all clips. */
               menu: List<Pair<String, () -> Unit>>? = null,
               /** The menu opens on a tap (iOS Menu button), not a hold. */
               tapMenu: Boolean = false, enabled: Boolean = true, action: () -> Unit) {
    if (label in LocalHiddenTools.current) return   // the Basic interface
    var open by remember { mutableStateOf(false) }
    // the whole 66 wide box for the label (a TextButton's own side padding cut "Duplicate" to "Duplicat");
    // like iOS ToolLabel: icon in a fixed box at the top, the label hangs below it on up to two lines
    val group = Modifier.layoutId(ToolGroup.of(label))
    if (menu != null) androidx.compose.foundation.layout.Box(Modifier.then(group)) {
        androidx.compose.material3.DropdownMenu(open, { open = false }) {
            for ((t, a) in menu) androidx.compose.material3.DropdownMenuItem({ Text(loc(t)) }, { open = false; a() })
        }
    }
    Column(
        Modifier.then(group).width(66.dp).height(72.dp).helperAnchor(HelperAnchor.tool(label)).alpha(if (enabled) 1f else 0.35f)
            .then(if (!enabled) Modifier else if (menu == null) Modifier.clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = action)
                  else if (tapMenu) Modifier.clickable(role = androidx.compose.ui.semantics.Role.Button) { open = true }
                  else Modifier.combinedClickable(role = androidx.compose.ui.semantics.Role.Button, onLongClick = { open = true }, onClick = action))
            .padding(top = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // a soft color of the tool's group on the icon, unless the tool shows its own (lime = on)
        Icon(icon, null, tint = ToolGroup.iconTint(label, tint), modifier = Modifier.size(22.dp))
        Text(loc(label), color = tint, fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center, maxLines = 2)
    }
}

/** The sound tools (iOS b33f26f7 addSoundItems): what Add sound offers, in iOS order. Music (robo songs) only with
 *  MusicFeature.robo, which is off in 1.4. */
object SoundBar {
    fun addSoundItems(files: () -> Unit, video: () -> Unit): List<Pair<String, () -> Unit>> =
        listOf("From Files" to files, "From a video in Photos" to video)

    /** The + beside the timeline's sound row (iOS addIsland): Add sound's items, then Sound library. */
    fun laneItems(files: () -> Unit, video: () -> Unit, library: () -> Unit): List<Pair<String, () -> Unit>> =
        addSoundItems(files, video) + (if (SoundLibraryFeature.on) listOf("Sound library" to library) else emptyList())
}

/** A small status in the top bar (iOS pillView): a spinner or a check, the text, a bar when the progress is known. */
@Composable
private fun StatusPill(text: String, progress: Double?, tint: Color, modifier: Modifier = Modifier, done: Boolean = false, icon: ImageVector? = null, tap: () -> Unit) {
    // takes only the room the top bar has left: Export and the other buttons keep their size
    Column(modifier.padding(start = 2.dp).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(10.dp))
            .clickable(onClick = tap).padding(horizontal = 10.dp, vertical = 6.dp).widthIn(max = 170.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (done) Text("✓", color = tint, fontWeight = FontWeight.Black, fontSize = 12.sp)
            else if (icon != null) Icon(icon, null, tint = tint, modifier = Modifier.size(13.dp))
            else if (progress == null && tint == Theme.accent) androidx.compose.material3.CircularProgressIndicator(color = tint, strokeWidth = 2.dp, modifier = Modifier.size(11.dp))
            Text(text, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 1,
                 overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.padding(start = 6.dp))
        }
        if (progress != null) androidx.compose.material3.LinearProgressIndicator(progress = { progress.toFloat() }, color = tint,
            trackColor = Color.White.copy(alpha = 0.16f), modifier = Modifier.padding(top = 4.dp).widthIn(max = 120.dp))
    }
}
