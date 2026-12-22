// Ported from Bombocut/Editor/EditorModel.swift selectionOff / toggleDisabled (iOS 1.4): Disable keeps a clip, a
// Stack, a layer, a sound or a caption line where it is but takes it out of the video (the background shows, it is
// silent). Enable brings it back. One undo step.
package cz.krechler.bombocut.editor

/** Whether what is picked is off (null: nothing that can be disabled is picked). */
val EditorModel.selectionOff: Boolean?
    get() {
        selectedOverlay?.let { return it.isOff }
        selectedAudio?.let { return it.isOff }
        selectedCue?.let { (k, id) -> return project.captionTracks.getOrNull(k)?.cues?.firstOrNull { it.id == id }?.disabled == true }
        // a Stack of layers only has no Disable (iOS layerStackTools): it has no clips to switch off
        selectedStack?.let { st -> return if (st.isLayersOnly) null else project.clips.filter { it.id in st.clipIDs }.all { it.isOff } }
        selectedIndex?.let { return project.clips[it].isOff }
        return null
    }

fun EditorModel.toggleDisabled() {
    val now = selectionOff ?: return
    val v: Boolean? = if (now) null else true
    val o = selectedOverlayID; val a = selectedAudioID; val cue = selectedCue; val st = selectedStack; val i = selectedIndex
    mutate { p ->
        when {
            o != null -> p.copy(overlays = p.overlays.map { if (it.id == o) it.copy(disabled = v) else it })
            a != null -> p.copy(audio = p.audio.map { if (it.id == a) it.copy(disabled = v) else it })
            cue != null -> p.copy(captionTracks = p.captionTracks.mapIndexed { k, caps ->
                if (k != cue.first) caps else caps.copy(cues = caps.cues.map { if (it.id == cue.second) it.copy(disabled = v) else it })
            })
            st != null -> p.copy(clips = p.clips.map { if (it.id in st.clipIDs) it.copy(disabled = v) else it })
            i != null -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(disabled = v) })
            else -> p
        }
    }
}
