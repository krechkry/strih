// Ported from Bombocut/Editor/EditorModel.swift (iOS ad3827a). Part 1: undo / redo, mutate + commit, split,
// clipHalves, delete, duplicate, move, trim. Same names and the same rules; Compose state instead of @Published.
package cz.krechler.bombocut.editor

import kotlinx.coroutines.launch
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.GAP_LENGTH
import cz.krechler.bombocut.model.hasFootage
import cz.krechler.bombocut.model.isGap
import cz.krechler.bombocut.model.settleGaps
import cz.krechler.bombocut.model.closeGap
import cz.krechler.bombocut.model.remapped
import cz.krechler.bombocut.model.replacingWords
import cz.krechler.bombocut.model.timingKey
import cz.krechler.bombocut.model.CaptionCutter
import cz.krechler.bombocut.model.CaptionScope
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.CaptionTemplate
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.AppleDate
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore
import cz.krechler.bombocut.model.followFootage
import cz.krechler.bombocut.model.pruneStackLayers
import cz.krechler.bombocut.model.pinStackLayers
import cz.krechler.bombocut.model.GifLoop
import cz.krechler.bombocut.model.TimelineSnap
import cz.krechler.bombocut.model.clipEdgeTimes
import cz.krechler.bombocut.model.gifLoop
import java.util.UUID

class EditorModel(start: Project, private val store: ProjectStore?) {
    // robo songs of older projects leave (iOS MusicFeature.opening), every layer gets its row
    var project by mutableStateOf(cz.krechler.bombocut.engine.MusicFeature.opening(start).normalizeOverlays())
        internal set
    /** The free week is over and nothing is bought: the project only exports as it is, every edit is ignored. */
    var locked = false
    private var playhead by mutableStateOf(0.0)
    /** Where the playhead is. Setting it is a move of its own (a scrub, an edit landing on its cut): the player goes there
     *  too, also while it plays (iOS resumeTime: a deleted clip's cut wins over where playback was). */
    var currentTime: Double
        get() = playhead
        set(v) { if (v != playhead) { playhead = v; moves++ } }
    /** How many times the playhead was put somewhere (not by playback). */
    var moves by mutableStateOf(0)
        private set
    /** The move the player already went to: until then its own clock is an old one. */
    var movesSeen = 0
    /** Playback's own step: the playhead follows the player, unless it was just put somewhere else. */
    fun followPlayer(t: Double) { if (moves == movesSeen) playhead = t }
    var selectedClipID by mutableStateOf<UUID?>(null)
    /** A text / layer or a sound picked in its lane (picking one lets go of the others, like iOS). */
    var selectedOverlayID by mutableStateOf<UUID?>(null)
    var selectedAudioID by mutableStateOf<UUID?>(null)
    /** A caption line picked in its lane (track, line). */
    var selectedCue by mutableStateOf<Pair<Int, UUID>?>(null)
    /** Merging caption lines (iOS mergePick): the picked line, waiting for a tap on its neighbour. */
    var mergePick by mutableStateOf<UUID?>(null)
    /** A Stack picked (a tap on one of its clips picks the whole Stack, like iOS). */
    var selectedStackID by mutableStateOf<UUID?>(null)
    /** Stack: the clips picked so far while choosing what to stack (null = not choosing). */
    var stackPick by mutableStateOf<Set<UUID>?>(null)
    /** Captions: the clips they listen to (null = all clips, iOS captionClips). */
    var captionClips by mutableStateOf<Set<UUID>?>(null)
    /** Picking the clips captions listen to (taps add or take away, ✓ ends; iOS PickSession .captions). */
    var captionPick by mutableStateOf<Set<UUID>?>(null)
    /** Captions opened from a clip's (or Stack's) tools: the panel listens to that clip only (iOS captionScope). */
    var captionScope by mutableStateOf<UUID?>(null)
    /** The generate page makes a new captions track instead of working on the active one (iOS captionsNewTrack). */
    var captionsNewTrack by mutableStateOf(false)
    /** Picking where captions go when there are captions already (iOS CaptionTrackPick, CaptionTrackPicker.kt). */
    var captionTrackPick by mutableStateOf<CaptionTrackPick?>(null)
    /** The captions panel shows its generate page although there are captions ("Regenerate", iOS captionsGenerator). */
    var captionsGenerator by mutableStateOf(false)
    /** The tab the captions panel opens on (0 Text, 1 Style, 3 Translate, 4 Presets; iOS captionTab), taken once. */
    var captionTab by mutableStateOf<Int?>(null)
    /** The line the Text tab scrolls to and types in (iOS captionFocus), taken once. */
    var captionFocus by mutableStateOf<UUID?>(null)
    /** A text just added: its panel opens typing (iOS focusNewText), read once when the panel opens. */
    var focusNewText by mutableStateOf(false)
    /** Plays the first caption once to show its animation (iOS previewCaption); the editor's player does it. */
    var captionPreviewAsk by mutableStateOf(0)
    /** Captions > Style > Layout is open: the captions can be dragged and pinched in the preview (iOS captionLayoutOpen). */
    var captionLayoutOpen by mutableStateOf(false)
    /** A color control's eyedropper is waiting for a tap on the picture (iOS startEyedropper). */
    var colorPick by mutableStateOf<((cz.krechler.bombocut.model.RGBA) -> Unit)?>(null)
    /** Captions > Style switched sections: the playhead goes to a caption shown in full. */
    var captionStyleSectionChanged by mutableStateOf(0)
    /** Stops playback (iOS pause()), e.g. when captions start: the player and the speech model shouldn't fight for memory. */
    var pauseAsk by mutableStateOf(0)
    /** Play a stretch once and go back (iOS playOnce): EditorView runs it on the player. */
    var playOnceAsk by mutableStateOf<PlayOnce?>(null)
    /** A finger is on a slider of a transition (see [tryCut]). */
    var cutHeld by mutableStateOf(false)
    /** The picked clips that still exist (null when listening to all of them). */
    val captionClipsLive: Set<UUID>?
        get() { val ids = captionClips ?: return null; val live = ids.intersect(project.clips.map { it.id }.toSet()); return live.ifEmpty { null } }
    var canUndo by mutableStateOf(false)
        private set
    var canRedo by mutableStateOf(false)
        private set

    private val undoStack = ArrayDeque<Project>()
    private val redoStack = ArrayDeque<Project>()

    val duration: Double get() = project.duration
    val selectedIndex: Int? get() = selectedClipID?.let { id -> project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } }
    /** The empty place on the main track that was tapped (iOS 1.6 05). Never in `selectedClipID`: no clip tool works on it. */
    internal var gapID by mutableStateOf<UUID?>(null)
    /** The picked empty place: nothing else is picked meanwhile. */
    val selectedGap: Clip? get() = gapID?.takeIf { selectedClipID == null && selectedOverlayID == null && selectedAudioID == null && selectedCue == null && selectedStackID == null }
        ?.let { id -> project.clips.firstOrNull { it.id == id && it.isGap } }

    // MARK: Captions (iOS EditorModel.startCaptions)

    /** Translating captions (iOS TranslateJob): how far, or what went wrong. */
    data class TranslateJob(val progress: Double, val error: String? = null)
    var translateJob by mutableStateOf<TranslateJob?>(null)
    internal var translateTask: kotlinx.coroutines.Job? = null

    /** A caption run: what it is doing, or what went wrong (shown in the Captions panel). */
    data class CaptionJob(val phase: cz.krechler.bombocut.engine.Transcriber.Phase, val error: String? = null)
    var captionJob by mutableStateOf<CaptionJob?>(null)
    /** Set when a run finished (the panel shows "Captions ready"). */
    var captionsReady by mutableStateOf(false)
    /** Captions were just made: the captions panel's Translate tab glows once (iOS hintTranslate). */
    var hintTranslate by mutableStateOf(false)
    private var captionTask: kotlinx.coroutines.Job? = null
    private val scope = kotlinx.coroutines.MainScope()

    /**
     * Listens to the whole timeline and makes captions: the active track again (its style kept), or a new track
     * with a look no other track uses. The editor stays usable meanwhile: if the timeline changed, the captions
     * are moved onto it as it is now. One undo step.
     */
    fun startCaptions(context: android.content.Context, language: String, newTrack: Boolean, names: String = "") {
        if (locked || captionJob?.error == null && captionJob != null) return
        // playback stops (iOS: the player and the speech model shouldn't fight for memory)
        pauseAsk += 1
        captionTask?.cancel()
        captionsReady = false
        cueNote = null
        // tapping Generate is the go-ahead: a paused download continues
        if (cz.krechler.bombocut.engine.SpeechDownload.state is cz.krechler.bombocut.engine.SpeechDownload.State.Paused)
            cz.krechler.bombocut.engine.SpeechDownload.start()
        captionJob = CaptionJob(cz.krechler.bombocut.engine.Transcriber.Phase.PreparingAudio)
        val snapshot = project
        // listening to some clips only: the others (and the music) are silent for the speech model, but a picked
        // clip's own voice taken out onto the sound lane (Sound from video) is still heard (iOS)
        val only = captionClipsLive
        val heard = cz.krechler.bombocut.engine.Transcriber.heard(snapshot, only)
        val ranges = only?.let { CaptionScope.ranges(it, snapshot) }
        val adding = newTrack || snapshot.captionTracks.isEmpty()
        val used = snapshot.captionTracks.mapNotNull { it.templateID }.toSet()
        // iOS newTrackTemplate: a look no other track uses, else the second preset
        val fresh = if (adding) CaptionTemplate.builtIns.firstOrNull { it.id !in used } ?: CaptionTemplate.builtIns[minOf(1, CaptionTemplate.builtIns.size - 1)] else null
        val old = if (adding) null else snapshot.captions
        // a brand new track: your remembered text settings, one short line on a tall canvas (iOS CaptionPrefs.forNewTrack)
        var style = old?.style ?: cz.krechler.bombocut.model.CaptionPrefs.forNewTrack(fresh!!.style, snapshot.canvas, cz.krechler.bombocut.app.PrefsSettings(context))
        val other = snapshot.captions
        if (adding && only == null && other != null && kotlin.math.abs(other.style.y - style.y) < 0.12) {
            // the whole video: it would sit right on the other captions, so it goes a line above them (iOS)
            style = style.copy(y = maxOf(0.08, other.style.y - maxOf(0.08, other.style.size * other.style.lines * 1.35)))
        }
        val tid = old?.templateID ?: fresh?.id
        // some clips only: just the stretch of the timeline they cover is read and heard, so a short clip is ready in a moment
        val span = ranges?.takeIf { it.isNotEmpty() }?.let { r -> r.minOf { it.start }..r.maxOf { it.endInclusive } }
        captionRun += 1
        val run = captionRun
        captionTask = scope.launch {
            try {
                var words = cz.krechler.bombocut.engine.Transcriber.run(context, heard, span, language = language, names = names) { if (run == captionRun) captionJob = CaptionJob(it) }
                if (run != captionRun) return@launch
                // each word inside the clip it was heard in (one stamped a hair before the clip's start used to be dropped)
                if (ranges != null) words = cz.krechler.bombocut.model.CaptionFit.words(words, ranges)
                if (words.isEmpty()) { captionJob = CaptionJob(cz.krechler.bombocut.engine.Transcriber.Phase.PreparingAudio, loc("No speech found.")); return@launch }
                var caps = Captions(language, words, CaptionCutter.cues(words, style), style, tid)
                // the lines end with their clips (the readable tail used to run past a short clip's end)
                if (ranges != null) caps = caps.copy(cues = cz.krechler.bombocut.model.CaptionFit.cues(caps.cues, ranges))
                // picked clips only: the captions on the other clips stay as they were (with your edits)
                if (ranges != null && old != null) caps = CaptionScope.merged(old, caps, ranges)
                // you kept editing meanwhile: the captions go onto the timeline as it is now
                if (snapshot.timingKey != project.timingKey) caps = caps.remapped(snapshot, project)
                val made = caps
                mutate { p ->
                    if (adding) p.copy(captionTracks = p.captionTracks + made, activeCaption = p.captionTracks.size)
                    else p.copy(captionTracks = p.captionTracks.toMutableList().also { it[p.activeCaption.coerceIn(0, it.size - 1)] = made })
                }
                captionJob = null
                captionsReady = true
                hintTranslate = true
            } catch (e: kotlinx.coroutines.CancellationException) {
                // a run stopped a while ago never touches the card of the one after it
                if (run == captionRun) captionJob = null
            } catch (e: Exception) {
                if (run != captionRun) return@launch
                android.util.Log.w("Bombocut", "captions failed", e)
                captionJob = CaptionJob(cz.krechler.bombocut.engine.Transcriber.Phase.PreparingAudio,
                    e.message?.takeIf { it.isNotBlank() } ?: loc("Download failed"))
            }
        }
    }

    /** Stops the run; while it was still downloading the model, the download pauses too (no data used behind your back). */
    fun cancelCaptions() {
        if (captionJob?.phase is cz.krechler.bombocut.engine.Transcriber.Phase.Downloading) cz.krechler.bombocut.engine.SpeechDownload.pause()
        captionRun += 1
        captionTask?.cancel(); captionTask = null; captionJob = null
    }
    /** Which caption run the card shows: only that one may change it. */
    private var captionRun = 0

    /** The line being heard again (its Regenerate button spins). */
    var regeneratingCue by mutableStateOf<UUID?>(null)
        private set
    /** What went wrong for a line heard again (shown under it until the next try). */
    data class CueNote(val id: UUID, val text: String)
    var cueNote by mutableStateOf<CueNote?>(null)

    /**
     * iOS regenerateCue: listens to one caption line again (a little before and after it, for context) and puts what
     * it heard into that line only. One undo step. Needs the model on the phone (no download from here).
     */
    fun regenerateCue(context: android.content.Context, track: Int, id: UUID) {
        if (locked || regeneratingCue != null || captionJob != null && captionJob?.error == null) return
        val caps = project.captionTracks.getOrNull(track) ?: return
        val cue = caps.cues.firstOrNull { it.id == id } ?: return
        if (!cz.krechler.bombocut.engine.SpeechModel.isReady) { cueNote = CueNote(id, loc("The speech model isn't downloaded yet.")); return }
        regeneratingCue = id
        cueNote = null
        val snapshot = project
        val lo = maxOf(0.0, cue.start - 0.6)
        val hi = minOf(maxOf(snapshot.duration, cue.end), cue.end + 0.6)
        scope.launch {
            try {
                // the typed names (Captions panel) and the track's language, like a whole run
                val names = cz.krechler.bombocut.app.PrefsSettings(context).string("captionNames") ?: ""
                val heard = cz.krechler.bombocut.engine.Transcriber.run(context, snapshot, lo..hi, language = caps.language, names = names) {}
                // the timeline moved meanwhile: the times would be off, leave the line alone
                if (project.timingKey != snapshot.timingKey) return@launch
                val now = project.captionTracks.getOrNull(track) ?: return@launch
                val fixed = now.replacingWords(id, heard)
                if (fixed == null) { cueNote = CueNote(id, loc("No speech found.")); return@launch }
                mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { if (track < it.size) it[track] = fixed }) }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                android.util.Log.w("Bombocut", "line again failed", e)
                cueNote = CueNote(id, e.message?.takeIf { it.isNotBlank() } ?: loc("No speech found."))
            } finally {
                regeneratingCue = null
            }
        }
    }

    // MARK: Analysis (stabilization, tracking): iOS AnalysisState

    /** A running stabilization / tracking analysis (shown on the preview with its progress and a Cancel). */
    data class Analysis(val title: String, val progress: Double)
    var analysis by mutableStateOf<Analysis?>(null)
    internal var analysisJob: kotlinx.coroutines.Job? = null
    /** A message about an analysis that didn't work (iOS showNote). */
    var note by mutableStateOf<String?>(null)
    internal val editorScope get() = scope

    /** A short message over the editor (iOS showToast); `n` goes up with each one, so the same text shows again. */
    data class ToastNote(val n: Int, val text: String)
    var toastNote by mutableStateOf<ToastNote?>(null)
        private set
    fun toast(text: String) { toastNote = ToastNote((toastNote?.n ?: 0) + 1, text) }

    /** Sound from video being written out: the editor waits (iOS audioBusy). */
    var audioBusy by mutableStateOf(false)

    /** Voiceover mode (Voiceover.kt); null when it's closed. */
    var voiceover by mutableStateOf<VoiceoverState?>(null)
    /** The loudness of the take being recorded (0...1), read by its block on the timeline. */
    val voiceLevels = ArrayList<Float>()

    /** Track on a layer: picking the spot in the clip it sticks to (a tap on the preview), the layer hidden meanwhile. */
    var pinPick by mutableStateOf<UUID?>(null)
    /** Track on a clip: picking the subject (a tap on the preview) for this clip. */
    var trackPick by mutableStateOf<UUID?>(null)
    /** AutoZoom panel: the last frame's framing is being set (false: the first's). */
    var autoZoomEditsEnd by mutableStateOf(false)
    /** Layers of a Stack: the Stack and the layers picked so far (null = not choosing). */
    var stackLayersPick by mutableStateOf<Pair<UUID, Set<UUID>>?>(null)
    /** Track on a Stack: picking its subject (a tap on the preview). */
    var stackTrackPick by mutableStateOf<UUID?>(null)
    /** Apply to > Pick clips: the clips tapped so far get the picked clip's setting on ✓ (iOS PickSession). */
    var applyPick by mutableStateOf<ApplyPick?>(null)
    /** Transition panel: the picked clip's (or Stack's) start is shown, else its end (iOS transitionAtStart). */
    var transitionAtStart by mutableStateOf(false)
    /** The Transition panel opened from a half button on the video's start (true) or end (false): only that way in /
     *  out, against black (iOS 19 transitionEdge). */
    var transitionEdge by mutableStateOf<Boolean?>(null)
    /** Chroma key: the eyedropper is picking the key color (a tap on the preview). */
    var keyPick by mutableStateOf(false)
    /** Mask > Custom: fingers paint over the objects on the preview instead of scrubbing (iOS maskPaint). */
    var maskPaint by mutableStateOf(false)
    /** Painting keeps (true) or removes what it touches (iOS paintAdds). */
    var paintAdds by mutableStateOf(true)

    /** Remove silence: the loudness of clips read so far (iOS silenceLevels, SilenceSheet.kt). */
    internal val silence by lazy { SilenceReader(scope) }
    /** Says how it went once a sound's beats are found (BeatsSheet.kt). */
    internal fun beatsWait(file: String) { scope.launch { while (cz.krechler.bombocut.engine.BeatCache.reading(file)) kotlinx.coroutines.delay(150); beatsFound(cz.krechler.bombocut.engine.BeatCache.known(file) ?: emptyList(), file) } }

    fun cancelAnalysis() {
        analysisJob?.cancel(); analysisJob = null; analysis = null
    }

    // MARK: Undo

    /** One undo step: the change, then captions / overlays / sounds follow their footage, then commit. */
    fun mutate(change: (Project) -> Project) = mutate(change, null)

    /** `after`: one more change in the same undo step, made after the layers followed their footage (new layers
     *  placed on the new timeline, like a duplicated Stack's). `held`: clips played the other way, see `followFootage`. */
    fun mutate(change: (Project) -> Project, after: ((Project) -> Project)?, held: Set<UUID> = emptySet()) {
        if (locked) return
        if (trying) { tried = change(tried ?: project); return }
        val before = project
        pushUndo(before)
        project = change(before).followFootage(before, held = held).let { after?.invoke(it) ?: it }
        commit()
    }

    /** A change while a finger is still on a slider (iOS editLook): the preview shows it, nothing is saved and no
     *  undo step is made until [liveEnded]. */
    var draft by mutableStateOf<Project?>(null)
        private set
    /** What the panels and the preview show: the change under the finger, or the project. */
    val shown: Project get() = draft ?: project

    /** The change under the finger is a [tryLive] one (an effect, the mask, the key): playback goes on and shows it
     *  (iOS liveEditBegan). An [editLive] one (Adjust, Transform) is set on a still frame (iOS lookEditBegan). */
    var draftPlays = false
        private set

    fun editLive(change: (Project) -> Project) {
        if (locked) return
        draftPlays = false
        draft = change(draft ?: project)
    }

    private var trying = false
    private var tried: Project? = null

    /** A change that saves itself (`setKey`, `setFX`...), only shown while the finger is still on its slider: every
     *  call starts again from the project. [tryEnded], then the same change for real. */
    fun tryLive(change: () -> Unit) {
        if (locked) return
        tried = null; trying = true
        try { change() } finally { trying = false }
        draftPlays = true
        draft = tried
    }
    fun tryEnded() { draft = null }

    /** The finger is up: the live change becomes one undo step. */
    fun liveEnded() {
        val d = draft ?: return
        draft = null
        if (d != project) mutate { d }
    }

    internal fun pushUndo(p: Project) {
        undoStack.addLast(p)
        if (undoStack.size > 200) { undoStack.removeFirst(); panelUndoBase = panelUndoBase?.let { maxOf(0, it - 1) } }
        redoStack.clear()
    }

    fun undo() {
        val p = undoStack.removeLastOrNull() ?: return
        redoStack.addLast(project)
        project = p
        settled = p   // as it was: nothing to settle
        commit()
    }

    fun redo() {
        val p = redoStack.removeLastOrNull() ?: return
        undoStack.addLast(project)
        project = p
        settled = p
        commit()
    }

    /** The captions track the panels work on, saved without an undo step (iOS: store.save after activeCaption). */
    fun setActiveCaption(k: Int) {
        if (locked || k == project.activeCaption || k !in project.captionTracks.indices) return
        project = project.copy(activeCaption = k)
        store?.save(project)
    }

    // Panel undo (iOS): the buttons above an open panel only step through what was done in it
    var panelCanUndo by mutableStateOf(false)
        private set
    var panelCanRedo by mutableStateOf(false)
        private set
    private var panelUndoBase: Int? = null
    private var panelRedoBase = 0
    fun panelOpened() { panelUndoBase = undoStack.size; panelRedoBase = redoStack.size; updatePanelUndo() }
    fun panelClosed() { panelUndoBase = null; updatePanelUndo() }
    fun panelUndo() { if (panelCanUndo) undo() }
    fun panelRedo() { if (panelCanRedo) redo() }
    private fun updatePanelUndo() {
        val b = panelUndoBase
        panelRedoBase = minOf(panelRedoBase, redoStack.size)
        panelCanUndo = b != null && undoStack.size > b
        panelCanRedo = b != null && redoStack.size > panelRedoBase
    }

    /** The project as it was last saved: what an edit changed is worked out against it (`Project.settleGaps`). */
    private var settled: Project = project

    internal fun commit() {
        // the empty places at the ends (and under titles between clips) follow the layers over them (iOS 1.6 05); the
        // playhead stays on the same moment
        val s = project.settleGaps(settled)
        project = s.project
        if (kotlin.math.abs(s.shift) > 1e-9) currentTime = maxOf(0.0, currentTime + s.shift)
        project = project.normalizeOverlays().cleanStacks().pruneStackLayers().copy(modified = AppleDate.now())
        settled = project
        store?.save(project)
        canUndo = undoStack.isNotEmpty()
        canRedo = redoStack.isNotEmpty()
        updatePanelUndo()
        if (selectedClipID != null && project.clips.none { it.id == selectedClipID }) selectedClipID = null
        currentTime = minOf(currentTime, duration)
    }

    // MARK: Clips

    fun split() {
        val t = currentTime
        val hit = project.clipIndex(t)?.takeIf { !project.clips[it.first].isGap } ?: return
        val i = hit.first
        val c = project.clips[i]
        val src = c.retime.source(t - hit.second)
        val (a, b) = clipHalves(c, src) ?: return
        mutate { p ->
            p.copy(clips = p.clips.toMutableList().also { it[i] = a; it.add(i + 1, b) }).joinStack(b.id, c.id)
        }
        selectedClipID = b.id
    }

    /** New clips go into the cut nearest the playhead (or the start / end); everything after them moves on, with
     *  the text, overlays, sound and captions that belong to it (iOS addClips). */
    fun addClips(clips: List<Clip>) {
        if (clips.isEmpty()) return
        // the first clip of a video that began with a text or a GIF: after it (iOS 1.6 05)
        val k = if (project.hasFootage) nearestCut(currentTime) else project.clips.size
        mutate { p -> p.copy(clips = p.clips.toMutableList().also { it.addAll(k, clips) }) }
        selectedClipID = clips[0].id
        currentTime = project.clipStarts[k]
    }

    /** Index of the cut closest to time t: 0 = before the first clip, clips.size = after the last. */
    fun nearestCut(t: Double): Int {
        val starts = project.clipStarts
        var best = 0; var gap = kotlin.math.abs(t)
        for (k in 1..project.clips.size) {
            val at = if (k < project.clips.size) starts[k] else duration
            if (kotlin.math.abs(at - t) < gap) { gap = kotlin.math.abs(at - t); best = k }
        }
        return best
    }

    /** Freeze (iOS freezeFrame, after the still video is made): the frame at source time `src` of the clip `id`
     *  held as `still`, cut in where it was (or before / after the clip at its very ends). Looks like the frame it
     *  came from; one undo step; the still is picked. */
    fun insertFreeze(id: UUID, src: Double, still: Clip) {
        val k = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        val cur = project.clips[k]
        val held = still.copy(fill = cur.fill, volume = 0.0, mask = cur.mask).withStaticLook(cur.look(src))
        val cutHere = src - cur.inPoint > 0.05 && cur.outPoint - src > 0.05
        var a = cur; var b = cur
        if (cutHere) {
            a = cur.copy(outPoint = src, anim = cur.anim.copy(outAnim = cz.krechler.bombocut.model.MotionAnim.none))
            b = cur.copy(id = UUID.randomUUID(), inPoint = src, cut = null, anim = cur.anim.copy(inAnim = cz.krechler.bombocut.model.MotionAnim.none))
            if (cur.hasCurve) {
                val u = (src - cur.inPoint) / (cur.outPoint - cur.inPoint)
                a = a.copy(speedCurve = cur.subCurve(0.0, u)); b = b.copy(speedCurve = cur.subCurve(u, 1.0))
            }
        }
        val atEnd = !cutHere && src - cur.inPoint > 0.05
        // in a Stack: its keyframes after the frozen frame stay with their footage (iOS insertTime)
        val stackOf = project.stacks.firstOrNull { cur.id in it.clipIDs }
        val stackAt = stackOf?.let { project.stackTime(it) }?.let { currentTime - it.first }
        mutate { p ->
            val list = p.clips.toMutableList()
            if (cutHere) { list[k] = a; list.add(k + 1, held); list.add(k + 2, b) }
            else list.add(if (atEnd) k + 1 else k, held)
            var q = p.copy(clips = list)
            if (cutHere) q = q.joinStack(b.id, cur.id)
            q = q.joinStack(held.id, cur.id)
            if (stackOf != null && stackAt != null) q = q.copy(stacks = q.stacks.map { if (it.id == stackOf.id) it.insertTime(stackAt, held.duration) else it })
            q
        }
        // (a picked Stack stays picked: the frozen frame is part of it)
        if (selectedStackID == null) selectedClipID = held.id
        project.clips.indexOfFirst { it.id == held.id }.takeIf { it >= 0 }?.let { currentTime = project.clipStarts[it] }
    }

    /** Reverse (iOS reverseSelected, after the reversed copy is made): the clip `id` plays backwards from `file`. */
    fun setReversed(id: UUID, file: String, length: Double) {
        val k = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        turn(k, project.clips[k].reversing(file, length))
    }

    /** Clip `k` played the other way: the same place and length, so what sits on it stays where it is (the times of the
     *  turned file mean something else, following them would move the captions and layers of a trimmed clip). */
    private fun turn(k: Int, to: Clip) =
        mutate({ p -> p.copy(clips = p.clips.toMutableList().also { it[k] = to }) }, null, held = setOf(to.id))

    /** Forward again: back to the original footage (one undo step). */
    fun unreverse(id: UUID) {
        val k = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        if (project.clips[k].reversed == null) return
        turn(k, project.clips[k].unreversed())
    }

    /** A tap on a clip in the timeline: picks it, then its quick menu, then lets go (iOS tapClip). Reads the selection at
     *  tap time (a value remembered when the clip was first drawn went stale after a split). */
    fun tapClip(id: UUID) {
        // picking: a tap adds or takes away (any kind of target: a clip of a closed Stack picks the Stack, iOS 1.5 24)
        if (pickKind != null) {
            val any = applyPick?.target == PickTarget.any
            if (picksClips && pickKind != PickKind.cuts) togglePick(if (any) project.stack(id)?.takeIf { !it.open }?.id ?: id else id)
            return
        }
        // a clip in a Stack: the Stack is picked; an open Stack lets its clips be picked
        project.stack(id)?.takeIf { !it.open }?.let { st ->
            if (selectedStackID == st.id) {
                if (quickMenu == st.id || locked) { selectedStackID = null; quickMenu = null } else quickMenu = st.id
            } else { selectedStackID = st.id; selectedClipID = null; selectedOverlayID = null; selectedAudioID = null; selectedCue = null; quickMenu = null }
            return
        }
        // an empty place: picked, a second tap lets it go
        if (project.clips.any { it.id == id && it.isGap }) {
            val on = selectedGap?.id == id
            selectNothing()
            if (!on) gapID = id
            return
        }
        // tap 1 selects, tap 2 opens its quick tools, tap 3 lets go
        if (selectedClipID == id) {
            if (quickMenu == id || locked) { selectedClipID = null; quickMenu = null } else quickMenu = id
            return
        }
        quickMenu = null
        selectedClipID = id
        run { selectedOverlayID = null; selectedAudioID = null; selectedCue = null; selectedStackID = null }
    }

    fun deleteSelected() {
        val i = selectedIndex ?: return
        mutate { p -> p.copy(clips = p.clips.toMutableList().also { it.removeAt(i) }) }
        selectedClipID = null
        val cut = if (i < project.clips.size) project.clipStarts[i] else duration
        currentTime = cut.coerceIn(0.0, duration)
    }

    /** An empty place can close while there is a clip in the video (a video of layers only is as long as they are). */
    val canCloseGap: Boolean get() = selectedGap != null && project.hasFootage && !locked

    /** The picked empty place goes: what comes after it moves up, the layers over it stay (iOS closeSelectedGap). */
    fun closeSelectedGap() {
        val g = selectedGap?.takeIf { canCloseGap } ?: return
        val from = project.clipStarts[project.clips.indexOfFirst { it.id == g.id }]
        val now = currentTime
        pushUndo(project)
        project = project.closeGap(g.id)
        gapID = null
        if (now > from) currentTime = maxOf(from, now - g.duration)
        commit()
        currentTime = frameTime(currentTime)
    }

    fun duplicateSelected() {
        val i = selectedIndex ?: return
        val from = project.clips[i]
        val copy = from.copy(id = UUID.randomUUID(), cut = null)
        mutate { p -> p.copy(clips = p.clips.toMutableList().also { it.add(i + 1, copy) }).joinStack(copy.id, from.id) }
        selectedClipID = copy.id
    }

    /** Hold-and-drag reorder finished: clip moves from index `from` to `to` (captions go with it). */
    fun moveClip(from: Int, to: Int) {
        if (from == to || from !in project.clips.indices || to !in project.clips.indices) return
        val id = project.clips[from].id
        mutate { p ->
            val list = p.clips.toMutableList()
            val c = list.removeAt(from)
            list.add(to, c)
            p.copy(clips = list).leaveStackIfMovedAway(c.id)
        }
        selectedClipID = id
        project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 }?.let { currentTime = project.clipStarts[it] }
    }

    /** Hold-and-drag of a whole closed Stack (or one clip): the block lands at index `to` among the other clips. */
    fun moveClips(ids: List<UUID>, to: Int) {
        if (ids.size == 1) { moveClip(project.clips.indexOfFirst { it.id == ids[0] }, to); return }
        val set = ids.toSet()
        val block = project.clips.filter { it.id in set }
        if (block.isEmpty()) return
        mutate { p ->
            val rest = p.clips.filter { it.id !in set }.toMutableList()
            rest.addAll(to.coerceIn(0, rest.size), block)
            p.copy(clips = rest)
        }
    }

    // MARK: Timeline: what the finger is doing there (TimelineEdits.kt has the functions)

    /** The timeline's zoom (dp per second), kept by TimelineView: how far edges snap. */
    var pxPerSec = 60.0
    /** A small knock in the finger (iOS haptics); the timeline plays it. */
    var tick: (Tick) -> Unit = {}
    /** The clip or Stack whose quick menu is open (its second tap): it shows while that one stays selected. */
    var quickMenu by mutableStateOf<UUID?>(null)
    /** Slip: the clip, sound or video layer whose footage the finger slides (SlipMode.kt), null when not. */
    var slip by mutableStateOf<SlipState?>(null)
        internal set
    internal var slipSnapshot: Project? = null
    /** Where the edge under the finger snapped (a lime line down the whole timeline), null when it didn't. */
    var snapTime by mutableStateOf<Double?>(null)
        internal set
    /** A clip's edge being trimmed. */
    var trim by mutableStateOf<TrimState?>(null)
        internal set
    /** A cut being rolled (a clip's edge held still first). */
    var roll by mutableStateOf<RollState?>(null)
        internal set
    /** The frames at the edge being trimmed, rolled or slipped, for the preview (iOS TrimView); null: nothing is. */
    var trimView by mutableStateOf<TrimView?>(null)
        internal set
    /** A layer's edge being trimmed (the layer, its start). */
    var laneTrim by mutableStateOf<Pair<UUID, Boolean>?>(null)
        internal set
    /** The length typed in the popup (a second finger tapped while an edge was held). */
    var preciseTrim by mutableStateOf<PreciseTrimState?>(null)
        internal set
    internal var preciseSnapshot: Project? = null

    // MARK: Trim (ripple, like DaVinci's trim mode: clips stay glued)

    internal var trimOriginal: Clip? = null
    internal var trimSnapshot: Project? = null

    fun trimBegan(id: UUID, leading: Boolean = false) {
        if (locked || preciseTrim != null) return
        val c = project.clips.firstOrNull { it.id == id } ?: return
        trimSnapshot = project
        trimOriginal = c
        // a closed Stack's outer edge: the Stack stays selected
        if (project.stack(id)?.open != false) selectedClipID = id
        trim = TrimState(id, leading, c.duration)
        trimView = TrimView.of(c, leading, 0.0)
    }

    /** delta = seconds of timeline movement of the dragged edge since the drag began. */
    fun trimChanged(id: UUID, leading: Boolean, delta0: Double, reach: Double = 0.0) {
        if (locked) return
        val o = trimOriginal ?: return
        val s = trimSnapshot ?: return
        val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        // the dragged edge snaps to the playhead, beats and the edges of texts, pictures, videos, sounds and captions
        // (iOS); a GIF: to the end of a whole loop first
        val start = s.clipStarts[i]
        val edge0 = start + if (leading) 0.0 else o.duration
        var hit = if (reach > 0) clipEdgeSnap(edge0 + delta0, reach) else null
        o.gifLoop?.let { l ->
            if (reach > 0) GifLoop.snap(edge0 + delta0, start - o.inPoint / o.rate, l, o.rate, reach * TimelineSnap.loopReachPoints / TimelineSnap.reachPoints)?.let { hit = it }
        }
        val delta = hit?.let { it - edge0 } ?: delta0
        setSnap(hit)
        var c = project.clips[i]
        val rt = o.retime
        val limit: Boolean
        c = if (leading) {
            val target = o.inPoint + delta * rt.speed(0.0)
            limit = target < -1e-9
            c.copy(inPoint = target.coerceIn(0.0, o.outPoint - 0.1))
        } else {
            val target = o.outPoint + delta * rt.speed(rt.outDuration)
            limit = target > o.sourceDuration + 1e-9
            c.copy(outPoint = maxOf(minOf(o.sourceDuration, target), o.inPoint + 0.1))
        }
        if (o.hasCurve && o.sticksCurve) c = c.copy(speedCurve = c.stuckCurve(o))
        var p = project.copy(clips = project.clips.toMutableList().also { it[i] = c })
        // a Stack's layers ride on its footage while the edge moves (from where they were, then pinned again)
        if (s.stack(id)?.layerIDs?.isEmpty() == false) p = p.copy(overlays = s.overlays).pinStackLayers(s)
        project = p
        if (limit && trim?.atLimit == false) tick(Tick.rigid)
        trim = trim?.copy(leading = leading, atLimit = limit, snapped = hit != null)
        trimView = TrimView.of(c, leading, c.duration - o.duration)
    }

    fun trimEnded() {
        val tr = trim ?: return   // the precise popup took it over, or it already ended
        val s = trimSnapshot
        if (s != null && s != project) {
            pushUndo(s)
            // a Stack's layers stay on their frames, cut with its footage (iOS followFootage trimmed)
            project = project.copy(overlays = s.overlays).followFootage(s, trimmed = true)
        }
        trimSnapshot = null
        trimOriginal = null
        trim = null
        trimView = null
        setSnap(null)
        // the playhead goes to the trimmed edge
        val i = project.clips.indexOfFirst { it.id == tr.id }
        if (i >= 0) {
            val start = project.clipStarts[i]
            currentTime = if (tr.leading) start else maxOf(0.0, start + project.clips[i].duration - 0.001)
        }
        if (s != null && s != project) commit()
    }

    // MARK: Live lane drags (one undo step when the finger lifts)

    internal var laneSnapshot: Project? = null
    /** The edges a dragged block can land on, worked out once per drag. */
    internal var laneTargets: Pair<UUID, List<TimelineSnap.Target>>? = null

    fun laneDragBegan() { if (laneSnapshot == null) { laneSnapshot = project; laneTargets = null } }

    /** `change` gets the project as it was when the drag began (so a drag never adds up rounding). */
    fun laneDragChanged(change: (Project) -> Project) {
        if (locked) return
        val s = laneSnapshot ?: return
        project = change(s)
    }

    fun laneDragEnded() {
        laneTargets = null
        setSnap(null)
        val s = laneSnapshot ?: return
        laneSnapshot = null
        EdgeViewer.end()
        if (s != project) { pushUndo(s); commit() }
    }

    // MARK: A picked clip swiped up (iOS liftBegin / liftMove / liftEnd): the same as Copy as overlay, the copy under the finger

    var clipLift by mutableStateOf<ClipLift?>(null)
        private set

    fun liftBegin(id: UUID): Boolean {
        if (locked || clipLift != null) return false
        val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return false
        val o = project.overlayCopy(project.clips[i], project.clipStarts[i]) ?: return false
        laneTargets = null
        clipLift = ClipLift(o, project)
        placeLift(o.start)
        return true
    }

    /** The finger moved `dt` seconds sideways since the swipe began: the copy's start, snapped. */
    fun liftMove(dt: Double, reach: Double = 0.0) {
        val l = clipLift ?: return
        val to = TimelineSnap.past(l.overlay.start + dt, l.overlay.duration, l.base.duration, endHold(reach))
        placeLift(snapMove(to, l.overlay.duration, l.overlay.id, l.base, reach))
    }

    /** Let go (`keep`: the copy stays, one undo step) or back down (nothing happened). */
    fun liftEnd(keep: Boolean) {
        val l = clipLift ?: return
        clipLift = null
        laneTargets = null
        setSnap(null)
        if (!keep) { project = l.base; return }
        pushUndo(l.base)
        commit()
        selectOverlay(l.overlay.id)
    }

    /** Worked out from the project without the copy every time, so the other overlays' rows follow it live. */
    private fun placeLift(start: Double) {
        val l = clipLift ?: return
        // exactly on a clip edge it landed on, else on a whole frame (iOS 1.5.2 36)
        val at = TimelineSnap.place(start, l.overlay.duration, l.base.clipEdgeTimes, lowest = -GAP_LENGTH)
        project = l.base.withNewOverlay(l.overlay.copy(start = at)).normalizeOverlays()
    }

    companion object {
        /** A clip cut in two at source time `src` (nil when either piece would be too short). */
        fun clipHalves(c: Clip, src: Double): Pair<Clip, Clip>? {
            if (src - c.inPoint <= 0.05 || c.outPoint - src <= 0.05) return null
            var a = c.copy(outPoint = src)
            var b = c.copy(id = UUID.randomUUID(), inPoint = src)
            // the cut in stays with the first piece; the clip's in / out animations stay at its ends
            b = b.copy(cut = null, anim = b.anim.copy(inAnim = MotionAnim.none), fadeIn = 0.0)
            a = a.copy(anim = a.anim.copy(outAnim = MotionAnim.none), fadeOut = 0.0)
            if (c.hasCurve) {
                val u = (src - c.inPoint) / (c.outPoint - c.inPoint)
                a = a.copy(speedCurve = c.subCurve(0.0, u))
                b = b.copy(speedCurve = c.subCurve(u, 1.0))
            }
            return a to b
        }
    }
}

// MARK: Speed, volume, fades (EditorModel.swift)

fun EditorModel.setSpeed(v0: Double) {
    val i = selectedIndex ?: return
    val v = v0.coerceIn(0.1, 100.0)
    val c = project.clips[i]
    if (!c.hasCurve && kotlin.math.abs(c.speed - v) <= 1e-6) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(speed = v, speedCurve = null) }) }
}

fun EditorModel.setCurve(pts: List<cz.krechler.bombocut.model.SpeedPoint>) {
    val i = selectedIndex ?: return
    if (project.clips[i].speedCurve == pts) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(speedCurve = pts) }) }
}

/** Also remembered for new clips (Settings > Defaults). */
fun EditorModel.setPitch(on: Boolean) {
    cz.krechler.bombocut.model.Defaults.keepPitch = on
    val i = selectedIndex ?: return
    if (project.clips[i].pitchCorrect == on) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(pitchCorrect = on) }) }
}

/** iOS setSmoothSlowMo: new frames between the source frames when the clip is slowed down. */
fun EditorModel.setSmoothSlowMo(on: Boolean) {
    val i = selectedIndex ?: return
    if (project.clips[i].smoothSlowMo == on) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(smoothSlowMo = on) }) }
}

fun EditorModel.setCurveSticks(on: Boolean) {
    cz.krechler.bombocut.model.Defaults.stickSpeedCurve = on
    val i = selectedIndex ?: return
    val c = project.clips[i]
    if (c.sticksCurve == on && c.curveSticks != null) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(curveSticks = on) }) }
}

fun EditorModel.setVolume(v: Double) {
    val i = selectedIndex ?: return
    if (project.clips[i].volume == v) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(volume = v.coerceIn(0.0, cz.krechler.bombocut.model.Gain.max)) }) }
}

fun EditorModel.setClipFade(fadeIn: Double? = null, fadeOut: Double? = null) {
    val i = selectedIndex ?: return
    val c = project.clips[i]
    // under 0.05 s is no fade (iOS)
    fun fit(v: Double) = if (v < 0.05) 0.0 else v
    val n = c.copy(fadeIn = fadeIn?.let(::fit) ?: c.fadeIn, fadeOut = fadeOut?.let(::fit) ?: c.fadeOut)
    if (n == c) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

/** Selecting something away from the playhead puts the playhead on it, on the edge nearer to where it was: its start
 *  when it was before, its last frame when it was after (iOS nearestEdge, Krystof 2026-12-13: clips, layers, sounds,
 *  captions and Stacks alike). null: the playhead is already on it. `lead`: a little way in from the start. */
fun nearestEdge(now: Double, start: Double, end: Double, lead: Double = 0.0): Double? {
    if (now >= start && now < end) return null
    val first = start + minOf(lead, maxOf(0.0, end - start) / 2)
    val last = maxOf(first, end - 1.0 / 30)
    return if (kotlin.math.abs(now - start) <= kotlin.math.abs(now - end)) first else last
}

/** [nearestEdge] for what was just picked: playback stops and the playhead goes onto it. */
fun EditorModel.bringPlayhead(start: Double, end: Double, lead: Double = 0.0) {
    val t = nearestEdge(currentTime, start, end, lead) ?: return
    pauseAsk += 1
    currentTime = t.coerceIn(0.0, duration)
}

/** After a tap on a clip: the picked clip, or the picked Stack (its span), gets the playhead. */
fun EditorModel.bringPlayheadToPick() {
    val starts = project.clipStarts
    selectedClipID?.let { id ->
        val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        bringPlayhead(starts[i], starts[i] + project.clips[i].duration); return
    }
    selectedStackID?.let { sid ->
        // the Stack's own span, layers-only Stacks too (iOS selectStack: stackTime)
        val st = project.stacks.firstOrNull { it.id == sid } ?: return
        project.stackTime(st)?.let { (a, b) -> bringPlayhead(a, b, 0.01) }
    }
}

/** A stretch to play once and the spot to go back to after it (iOS playOnce). `n`: a new ask each time. */
data class PlayOnce(val from: Double, val to: Double, val back: Double, val n: Int, val unlessLoop: Boolean = false)

/** Plays a stretch once so a just picked In / Out animation shows, then goes back (iOS playOnce). */
fun EditorModel.playOnce(from: Double, to: Double, back: Double, unlessLoop: Boolean = false) {
    if (to - from < 0.05) return
    playOnceAsk = PlayOnce(from, to, back.coerceIn(from, to), (playOnceAsk?.n ?: 0) + 1, unlessLoop)
}

/** The transition at cut k once after a change, with a little before and after (iOS previewCut); one that already
 *  plays round and round shows it by itself. */
fun EditorModel.previewCut(k: Int) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val sh = project.cutShape(k + 1)
    val from = project.clipStarts[k + 1] - sh.head; val len = sh.head + sh.shrink + sh.tail
    playOnce(maxOf(0.0, from - 0.6), minOf(duration, from + len + 0.6), from + len / 2, unlessLoop = true)
}

/** A slider of a transition moves: the change shows while the transition plays round (iOS cutSliderBegan). */
fun EditorModel.tryCut(change: () -> Unit) { cutHeld = true; tryLive(change) }
/** The finger is up: the same change for real, one undo step (iOS cutDurationEnded). */
fun EditorModel.cutDone(k: Int, change: () -> Unit) { tryEnded(); change(); cutHeld = false; previewCut(k) }

/** The selected layer once from its start (iOS previewOverlayAnim). */
fun EditorModel.previewOverlayAnim() { selectedOverlay?.let { playOnce(it.start, it.end, currentTime) } }

/** The selected clip or Stack once (iOS previewClipAnim). */
fun EditorModel.previewClipAnim() { selectedSpan?.let { (a, b) -> playOnce(a, b, currentTime) } }

/** The way in from black (start) or out to black of the selection (iOS previewEdge); nothing for None. */
fun EditorModel.previewEdge(start: Boolean) {
    val (a, b) = selectedSpan ?: return
    val anim = selectedStack?.anim ?: selectedIndex?.let { project.clips[it].anim } ?: return
    if ((if (start) anim.inAnim else anim.outAnim) == cz.krechler.bombocut.model.MotionAnim.none) return
    val len = (if (start) anim.inDur else anim.outDur) + 0.8
    if (start) playOnce(a, minOf(b, a + len), a) else playOnce(maxOf(a, b - len), b, maxOf(a, b - 1.0 / 30))
}
