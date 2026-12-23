// Ported from Bombocut/Model/Models.swift (Project), Overlay.swift (rows) and Stack.swift (Project extension),
// iOS ad3827a. Immutable: every Swift `mutating func` returns the changed Project here.
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.util.UUID

/** A video left out of a light .bbc file, to fetch from iCloud Photos (iPhone only; kept and passed on). */
@KeepGeneratedSerializer @Serializable(with = PhotosRefKeep::class)
data class PhotosRef(val file: String, val cloud: String, val size: Long, override val extra: Extra? = null) : Keeps

/** A cut's shape: seconds the clips overlap, the clip before plays on (tail), clip k starts early (head). */
data class CutShape(val shrink: Double, val tail: Double, val head: Double) {
    companion object { val none = CutShape(0.0, 0.0, 0.0) }
}

@Serializable(with = ProjectSerializer::class)
data class Project(
    val id: UUID = UUID.randomUUID(),
    val name: String,
    /** Seconds since 1 Jan 2001, like Swift's Date in JSON. */
    val created: Double = AppleDate.now(),
    val modified: Double = AppleDate.now(),
    val canvas: Canvas = Canvas(),
    val clips: List<Clip> = emptyList(),
    val captionTracks: List<Captions> = emptyList(),
    val activeCaption: Int = 0,
    val overlays: List<Overlay> = emptyList(),
    val audio: List<AudioItem> = emptyList(),
    val stacks: List<ClipStack> = emptyList(),
    val background: List<Double>? = null,
    val cloudPhotos: List<PhotosRef>? = null,
    /** The project's own tempo (typed-in BPM, first beat, beats in a bar); null until someone sets one (iOS 1.4). */
    val tempo: ProjectTempo? = null,
    /** What Auto Mix heard and set (iOS 1.4 AUD-05); null until it ran. */
    val autoMix: AutoMixState? = null,
    /** Export part of the timeline (iOS 1.5 08): In and Out; null exports the whole video. */
    val exportRange: ExportRange? = null,
    override val extra: Extra? = null,
    /** Set when this version can't edit the project (ProjectFormat): what was in its file, saved back as it was. */
    val sealed: Sealed? = null,
) : Keeps {
    /** The part to export when one is set and still inside the video. */
    val exportPart: ExportRange? get() = exportRange?.clamped(duration)

    /** The caption track being edited. */
    val captions: Captions?
        get() = captionTracks.getOrNull(activeCaption) ?: captionTracks.firstOrNull()

    /** Setting nil removes the active track (Swift's `captions` setter). */
    fun withCaptions(v: Captions?): Project {
        if (v != null) {
            return if (activeCaption in captionTracks.indices) copy(captionTracks = captionTracks.toMutableList().also { it[activeCaption] = v })
            else copy(captionTracks = captionTracks + v, activeCaption = captionTracks.size)
        }
        if (activeCaption !in captionTracks.indices) return this
        val left = captionTracks.toMutableList().also { it.removeAt(activeCaption) }
        return copy(captionTracks = left, activeCaption = maxOf(0, minOf(activeCaption, left.size - 1)))
    }

    /** Length of the whole video: clips one after another, minus the overlaps of transitions. */
    val duration: Double
        get() {
            val d = clips.map { it.duration }
            if (d.isEmpty()) return 0.0
            val s = starts(clips, d)
            return s.last() + d.last()
        }

    fun overlap(k: Int): Double = cutShape(k).shrink

    fun cutShape(k: Int): CutShape = if (k <= 0 || k >= clips.size) CutShape.none else cutShape(clips[k].cut, clips[k - 1], clips[k])

    /** Timeline start time of each clip. */
    val clipStarts: List<Double> get() = starts(clips, clips.map { it.duration })

    /** Index of the clip under timeline time t and its start (inside a transition: the earlier until the middle). */
    fun clipIndex(t: Double): Pair<Int, Double>? {
        val d = clips.map { it.duration }
        if (d.isEmpty()) return null
        val st = starts(clips, d)
        for (i in clips.indices) {
            val s = if (i == 0) 0.0 else st[i] + (st[i - 1] + d[i - 1] - st[i]) / 2
            val e = if (i + 1 < clips.size) st[i + 1] + (st[i] + d[i] - st[i + 1]) / 2 else st[i] + d[i]
            if (t >= s && t < e) return i to st[i]
        }
        val last = clips.size - 1
        if (t >= st[last] + d[last] - 0.0001) return last to st[last]
        return null
    }

    /** Every imported file the project needs. */
    val mediaFiles: Set<String>
        get() = clips.flatMap { it.allMediaFiles }.toSet() + overlays.mapNotNull { it.kind.mediaFile } +
            audio.flatMap { listOf(it.file) + (it.reverse?.let { r -> listOf(r.file) } ?: emptyList()) }

    /** Earlier versions faded out and in through black: those become real transitions. */
    fun migrateCutTransitions(): Project {
        if (clips.size <= 1) return this
        val c = clips.toMutableList()
        for (k in 1 until c.size) {
            if (c[k].cut != null) continue
            val a = c[k - 1].anim; val b = c[k].anim
            if (a.outAnim == MotionAnim.none || a.outAnim != b.inAnim) continue
            c[k] = c[k].copy(cut = CutTransition(kind = b.inAnim, duration = maxOf(a.outDur, b.inDur)),
                             anim = c[k].anim.copy(inAnim = MotionAnim.none))
            c[k - 1] = c[k - 1].copy(anim = c[k - 1].anim.copy(outAnim = MotionAnim.none))
        }
        return copy(clips = c)
    }

    // MARK: Overlay rows (Overlay.swift)

    fun overlayRows(): List<List<Overlay>> {
        if (overlays.isEmpty()) return emptyList()
        val n = (overlays.mapNotNull { it.track }.maxOrNull() ?: 0) + 1
        val rows = List(n) { mutableListOf<Overlay>() }
        for (o in overlays) rows[(o.track ?: 0).coerceIn(0, n - 1)].add(o)
        return rows.filter { it.isNotEmpty() }.map { r -> r.sortedBy { it.start } }
    }

    /** Projects from before texts and pictures shared rows: picture rows go below the text rows. */
    fun mergeOverlayLanes(): Project {
        fun overlaps(a: Overlay, b: Overlay) = a.start < b.end - 0.001 && b.start < a.end - 0.001
        val ov = overlays.toMutableList()
        var textRows = 0
        for (texts in listOf(true, false)) {
            val idx = ov.indices.filter { ov[it].isText == texts }
            if (idx.isEmpty()) continue
            if (idx.all { ov[it].track == null }) {
                val rows = mutableListOf<MutableList<Int>>()
                for (i in idx) {
                    val r = rows.indexOfFirst { row -> row.all { !overlaps(ov[it], ov[i]) } }
                    if (r >= 0) rows[r].add(i) else rows.add(mutableListOf(i))
                }
                for ((r, row) in rows.withIndex()) for (i in row) ov[i] = ov[i].copy(track = rows.size - 1 - r)
            }
            val used = idx.mapNotNull { ov[it].track }.toSet().sorted()
            for (i in idx) ov[i] = ov[i].copy(track = maxOf(0, used.indexOf(ov[i].track ?: 0)) + if (texts) 0 else textRows)
            if (texts) textRows = used.size
        }
        return copy(overlays = ov)
    }

    /** Every overlay gets a row, rows never hold two overlapping blocks, empty rows close up, drawing order. */
    fun normalizeOverlays(): Project {
        fun overlaps(a: Overlay, b: Overlay) = a.start < b.end - 0.001 && b.start < a.end - 0.001
        if (overlays.isEmpty()) return this
        val rank = HashMap<UUID, Double>()
        for (o in overlays) rank[o.id] = o.track?.toDouble() ?: -0.5
        var bump = 0.0
        for (t in rank.values.toSet().sorted()) {
            val kept = mutableListOf<Overlay>()
            for (o in overlays.filter { rank[it.id] == t }.sortedBy { it.start }) {
                if (kept.any { overlaps(it, o) }) { bump += 0.001; rank[o.id] = t - 0.5 + bump } else kept.add(o)
            }
        }
        val order = rank.values.toSet().sorted()
        val ranked = overlays.map { it.copy(track = maxOf(0, order.indexOf(rank[it.id] ?: 0.0))) }
        val sorted = ranked.withIndex().sortedWith(compareBy({ -(it.value.track ?: 0) }, { it.index })).map { it.value }
        return copy(overlays = sorted)
    }

    /** A new layer on the row right above what is there at its time: the first free row over it, else a new row on top;
     *  nothing there: the top row (iOS placeNewOverlay). */
    fun withNewOverlay(o: Overlay): Project {
        val p = normalizeOverlays()
        val rows = p.overlayRows()
        fun free(r: Int) = rows[r].all { it.end <= o.start + 0.001 || it.start >= o.end - 0.001 }
        val top = rows.indices.firstOrNull { !free(it) }
        val row = if (top == null) 0 else (0 until top).reversed().firstOrNull(::free) ?: -1
        if (row >= 0) return p.copy(overlays = p.overlays + o.copy(track = row))
        return p.copy(overlays = p.overlays.map { it.copy(track = (it.track ?: 0) + 1) } + o.copy(track = 0))
    }

    // MARK: Stacks (Stack.swift)

    fun stack(of: UUID): ClipStack? = stacks.firstOrNull { of in it.clipIDs }

    fun stackRange(s: ClipStack): IntRange? {
        val ix = s.clipIDs.mapNotNull { id -> clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } }
        val a = ix.minOrNull() ?: return null
        return a..ix.max()
    }

    fun stackTime(s: ClipStack): Pair<Double, Double>? {
        // a Stack of layers only (iOS 1.5 24): from its first layer's start to its last layer's end
        if (s.isLayersOnly) {
            val mine = overlays.filter { it.id in s.layerIDs }
            val a = mine.minOfOrNull { it.start } ?: return null
            return a to mine.maxOf { it.end }
        }
        val r = stackRange(s) ?: return null
        val st = clipStarts
        return st[r.first] to st[r.last] + clips[r.last].duration
    }

    /**
     * Puts `st` in (iOS 1.5 24 putStack): its clips move over from any Stack that held them, no clip in two Stacks.
     * What stays of an old Stack keeps its settings; when the moved clips came out of its middle, it splits in two like
     * Split; a Stack left with no clips goes. Its layers leave other Stacks.
     */
    fun putStack(st: ClipStack): Project {
        val members = st.clipIDs.toSet(); val layers = st.layerIDs.toSet()
        val index = HashMap<UUID, Int>(); clips.forEachIndexed { k, c -> index[c.id] = k }
        val starts = clipStarts
        val out = ArrayList<ClipStack>()
        val touched = HashSet<UUID>()
        for (s0 in stacks) {
            if (s0.id == st.id) continue
            val s = s0.copy(layerIDs = s0.layerIDs.filter { it !in layers })
            if (s.layerIDs.size != s0.layerIDs.size) touched.add(s.id)
            if (s.clipIDs.none { it in members }) { out.add(s); continue }
            touched.add(s.id)
            val rest = s.clipIDs.filter { it !in members }.mapNotNull { id -> index[id]?.let { id to it } }.sortedBy { it.second }
            val runs = ArrayList<ArrayList<UUID>>()
            var last: Int? = null
            for ((id, k) in rest) { if (last != null && k == last + 1) runs.last().add(id) else runs.add(arrayListOf(id)); last = k }
            val first = runs.firstOrNull() ?: continue
            if (runs.size == 1) { out.add(s.copy(clipIDs = first)); continue }
            val t = stackTime(s); val k0 = index[runs[1][0]]
            if (t == null || k0 == null) { out.add(s.copy(clipIDs = first)); continue }
            val (a, b) = s.halves(starts[k0] - t.first, t.second - t.first, first, runs[1])
            out.add(a.copy(layerIDs = s.layerIDs)); out.add(b.copy(layerIDs = emptyList())); touched.add(b.id)
        }
        // an old Stack left holding one thing and no look of its own dissolves (iOS, Krystof 2026-12-16); one with a
        // look stays, so nothing it did to the picture is lost
        out.removeAll { s -> s.id in touched && s.clipIDs.size + s.layerIDs.size <= 1 && !s.hasLayer }
        out.add(st)
        // (layers let go only at the end of the edit, when they have followed their footage)
        return copy(stacks = out).settleStacks()
    }

    /** Where the start of a Stack was on the Stack's time before its clips changed (`old` is the project before): what
     *  runs on its time moves by this much to stay on the same moments of the footage (iOS stackStartMoved). */
    fun stackStartMoved(id: UUID, old: Project): Double {
        val a = old.stacks.firstOrNull { it.id == id } ?: return 0.0
        val b = stacks.firstOrNull { it.id == id } ?: return 0.0
        val ta = old.stackTime(a) ?: return 0.0
        val tb = stackTime(b) ?: return 0.0
        // measured on a clip that was in it and still is: the speed of the Stack changes where the others sit
        val c = a.clipIDs.firstOrNull { it in b.clipIDs } ?: return ta.first - tb.first
        val i = old.clips.indexOfFirst { it.id == c }; val j = clips.indexOfFirst { it.id == c }
        if (i < 0 || j < 0) return ta.first - tb.first
        return (clipStarts[j] - tb.first) - (old.clipStarts[i] - ta.first)
    }

    /** Which clips are in which Stack, and so how fast they play, before anything follows the footage: a clip put into a
     *  fast Stack plays fast, and everything after it sits elsewhere. [cleanStacks] does the same once more at the end of
     *  the edit, when the layers have their new places (iOS settleStacks). */
    fun settleStacks(): Project {
        if (stacks.isEmpty()) return this
        val now = cleanStacks().stacks.associate { it.id to it.clipIDs }
        return copy(stacks = stacks.mapNotNull { s -> if (s.isLayersOnly) s else now[s.id]?.let { if (it == s.clipIDs) s else s.copy(clipIDs = it) } }).syncStackSpeeds()
    }

    fun cleanStacks(): Project {
        if (stacks.isEmpty()) return syncStackSpeeds()
        val index = HashMap<UUID, Int>()
        clips.forEachIndexed { k, c -> index[c.id] = k }
        val taken = HashSet<Int>()
        val layerIDs = overlays.map { it.id }.toSet()
        val kept = stacks.mapNotNull { s ->
            // a Stack of layers only stays while it has a layer
            if (s.isLayersOnly || s.clipIDs.isEmpty() && s.layerIDs.isNotEmpty()) {
                val l = s.layerIDs.filter { it in layerIDs }
                return@mapNotNull if (l.isEmpty()) null else s.copy(layerIDs = l)
            }
            val ix = s.clipIDs.mapNotNull { index[it] }
            val a = ix.minOrNull() ?: return@mapNotNull null
            val run = (a..ix.max()).filter { it !in taken }
            if (run.isEmpty()) return@mapNotNull null
            taken.addAll(run)
            s.copy(clipIDs = run.map { clips[it].id })
        }
        return copy(stacks = kept).syncStackSpeeds()
    }

    fun joinStack(new: UUID, old: UUID): Project {
        val k = stacks.indexOfFirst { old in it.clipIDs }
        if (k < 0 || new in stacks[k].clipIDs) return this
        return copy(stacks = stacks.toMutableList().also { it[k] = it[k].copy(clipIDs = it[k].clipIDs + new) }).syncStackSpeeds()
    }

    fun leaveStackIfMovedAway(id: UUID): Project {
        val k = stacks.indexOfFirst { id in it.clipIDs }
        val at = clips.indexOfFirst { it.id == id }
        if (k < 0 || at < 0) return this
        val others = stacks[k].clipIDs.filter { it != id }.mapNotNull { o -> clips.indexOfFirst { it.id == o }.takeIf { it >= 0 } }
        val a = others.minOrNull() ?: return this
        val b = others.max()
        var p = this
        if (at < a - 1 || at > b + 1) p = copy(stacks = stacks.toMutableList().also { it[k] = it[k].copy(clipIDs = it[k].clipIDs.filter { c -> c != id }) })
        return p.syncStackSpeeds()
    }

    /** Each clip carries its Stack's speed and motion blur. */
    fun syncStackSpeeds(): Project {
        val outer = HashMap<UUID, Double>(); val blur = HashMap<UUID, Double>()
        for (s in stacks) {
            if (kotlin.math.abs(s.speed - 1) > 1e-6) for (id in s.clipIDs) outer[id] = s.speed
            if (s.blurAmount > 0.001) for (id in s.clipIDs) blur[id] = s.blurAmount
        }
        var changed = false
        val c = clips.map { cl ->
            val v = outer[cl.id] ?: 1.0
            val b = blur[cl.id] ?: 0.0
            if (cl.outerSpeed != v || cl.stackBlur != b) { changed = true; cl.copy(outerSpeed = v, stackBlur = b) } else cl
        }
        return if (changed) copy(clips = c) else this
    }

    fun stackLocal(s: ClipStack, t: Double): Double? = stackTime(s)?.let { t - it.first }

    companion object {
        /** Centered on the cut and over the handles; what they can't cover overlaps the clips (max 45 % of either). */
        fun cutShape(cut: CutTransition?, a: Clip, b: Clip): CutShape {
            if (cut == null || cut.kind == MotionAnim.none) return CutShape.none
            val capA = a.duration * 0.45; val capB = b.duration * 0.45
            val d = maxOf(0.0, cut.duration)
            if (cut.handles != true) return CutShape(maxOf(0.0, minOf(d, capA, capB)), 0.0, 0.0)
            val hA = a.tailHandle; val hB = b.headHandle
            var tail = minOf(hA, d / 2)
            var head = minOf(hB, d / 2)
            tail = minOf(hA, d - head)
            head = minOf(hB, d - tail)
            tail = minOf(tail, capB)
            head = minOf(head, capA)
            val shrink = maxOf(0.0, minOf(d - tail - head, capB - tail, capA - head))
            return CutShape(shrink, tail, head)
        }

        private fun starts(clips: List<Clip>, d: List<Double>): List<Double> {
            val out = ArrayList<Double>(clips.size)
            for (k in clips.indices) {
                if (k == 0) { out.add(0.0); continue }
                out.add(out[k - 1] + d[k - 1] - cutShape(clips[k].cut, clips[k - 1], clips[k]).shrink)
            }
            return out
        }
    }
}

/** Project as stored, every key optional (Swift's init(from:) / encode(to:)). */
@KeepGeneratedSerializer @Serializable(with = ProjectStoredKeep::class)
private data class ProjectStored(
    @Serializable(with = UUIDSerializer::class) val id: UUID? = null,
    val name: String? = null,
    val created: Double? = null,
    val modified: Double? = null,
    val canvas: Canvas? = null,
    @Serializable(with = ClipsSerializer::class) val clips: List<Clip> = emptyList(),
    val captions: Captions? = null,              // projects from before caption tracks
    @Serializable(with = TracksSerializer::class) val captionTracks: List<Captions>? = null,
    val activeCaption: Int? = null,
    @Serializable(with = OverlaysSerializer::class) val overlays: List<Overlay> = emptyList(),
    @Serializable(with = AudioListSerializer::class) val audio: List<AudioItem> = emptyList(),
    val layerRows: Boolean? = null,
    @Serializable(with = StackListSerializer::class) val stacks: List<ClipStack>? = null,
    val background: List<Double>? = null,
    val cloudPhotos: List<PhotosRef>? = null,
    val tempo: ProjectTempo? = null,
    val autoMix: AutoMixState? = null,
    val exportRange: ExportRange? = null,
    override val extra: Extra? = null,
) : Keeps

private object ProjectStoredKeep : KeepingSerializer<ProjectStored>({ ProjectStored.generatedSerializer() }, but("id"))

object ProjectSerializer : KSerializer<Project> {
    private val stored = ProjectStored.serializer()
    override val descriptor: SerialDescriptor = stored.descriptor
    /** Without these it isn't the same project: when one can't be read, the project is only to look at. */
    private val main = setOf("name", "created", "modified", "canvas", "captions", "activeCaption")

    override fun deserialize(decoder: Decoder): Project {
        val coder = decoder as JsonDecoder
        val raw = coder.decodeJsonElement() as? JsonObject ?: throw SerializationException("not a project")
        // `format` and `needs` say who can edit it (ProjectFormat), the rest is the project
        val (s, missed, seals) = ReadLog.reading(ReadLog.now.keepsUnread) { log ->
            val s = coder.json.decodeFromJsonElement(stored, JsonObject(raw - "format" - "needs"))
            if (KeepingSerializer.unreadKeys(s.extra).any { it in main }) log.miss()
            Triple(s, log.missed > 0, log.keepsUnread)
        }
        val tracks = s.captionTracks ?: s.captions?.let { listOf(it) } ?: emptyList()
        var p = Project(
            id = s.id ?: UUID.randomUUID(), name = s.name ?: "Project",
            created = s.created ?: AppleDate.now(), modified = s.modified ?: AppleDate.now(),
            canvas = s.canvas ?: Canvas(), clips = s.clips, captionTracks = tracks,
            activeCaption = (s.activeCaption ?: 0).coerceIn(0, maxOf(0, tracks.size - 1)),
            overlays = s.overlays, audio = s.audio, extra = s.extra,
        ).migrateCutTransitions()
        if (s.layerRows != true) p = p.mergeOverlayLanes()
        p = p.copy(stacks = (s.stacks ?: emptyList()).map { it.normalized() }).syncStackSpeeds()
        s.background?.takeIf { it.size == 3 }?.let { p = p.copy(background = it) }
        p = p.copy(cloudPhotos = s.cloudPhotos, tempo = s.tempo, autoMix = s.autoMix, exportRange = s.exportRange)
        // something this version can't do: only to look at, and saved back exactly as it was
        val format = ProjectFormat.format(raw)
        val needs = ProjectFormat.needs(raw)
        return if (seals && (missed || !ProjectFormat.fits(format, needs))) p.copy(sealed = Sealed(raw, format, needs)) else p
    }

    override fun serialize(encoder: Encoder, value: Project) {
        val p = value
        p.sealed?.let { was ->
            // only its name, dates and which copy it is ever change
            (encoder as JsonEncoder).encodeJsonElement(JsonObject(was.raw + mapOf("id" to JsonPrimitive(p.id.toString().uppercase()),
                "name" to JsonPrimitive(p.name), "created" to JsonPrimitive(p.created), "modified" to JsonPrimitive(p.modified))))
            return
        }
        encoder.encodeSerializableValue(stored, ProjectStored(
            id = p.id, name = p.name, created = p.created, modified = p.modified, canvas = p.canvas, clips = p.clips,
            captions = null, captionTracks = p.captionTracks, activeCaption = p.activeCaption, overlays = p.overlays,
            audio = p.audio, layerRows = true, stacks = p.stacks.ifEmpty { null }, background = p.background,
            cloudPhotos = p.cloudPhotos?.ifEmpty { null }, tempo = p.tempo, autoMix = p.autoMix, exportRange = p.exportRange, extra = p.extra,
        ))
    }
}
