import SwiftUI

// MARK: Project BPM: the typed-in tempo, its grid on the timeline and the snapping to it

extension EditorModel {
    /// The tempo of the music, when its beats are already found: the selected sound first, then any sound with
    /// Beats on. With the timeline time of its first beat, so the grid can start on the music's beat.
    var musicTempo: (bpm: Double, first: Double)? {
        var sounds = project.audio.filter { $0.beatsOn == true }
        if let i = selectedAudioIndex { sounds.insert(project.audio[i], at: 0) }
        for a in sounds {
            guard let b = BeatCache.shared.known(a.file), b.count >= 4 else { continue }
            let bpm = 60 * Double(b.count - 1) / max(b.last! - b.first!, 0.01) * max(a.speed, 0.01)
            let sp = max(a.speed, 0.01)
            let first = b.map { a.start + ($0 - a.inPoint) / sp }.first { $0 >= a.start - 1e-6 } ?? a.start
            return ((bpm * 100).rounded() / 100, first)
        }
        return nil
    }

    /// A new tempo: the music's when there is one (and its first beat), else 120 BPM from the start.
    private func newTempo() -> ProjectTempo {
        if let m = musicTempo {
            let bpm = m.bpm.rounded()   // a found tempo is never exact; the nearest whole number is what was meant
            return ProjectTempo(bpm: bpm, offset: ProjectTempo.tidyOffset(m.first, bpm: bpm, beatsPerBar: 4))
        }
        return ProjectTempo(bpm: 120)
    }

    /// The grid on or off (one switch; turning it on the first time fills in the music's tempo).
    func setTempoOn(_ on: Bool) {
        if on {
            guard project.tempo?.on != true else { return }
            mutateLook { p in
                if p.tempo == nil { p.tempo = newTempo() } else { p.tempo?.on = true }
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } else {
            guard project.tempo?.on == true else { return }
            mutateLook { $0.tempo?.on = false }
        }
    }

    /// A typed or tapped tempo (turns the grid on).
    func setTempo(bpm: Double) {
        let v = ProjectTempo.clamped(bpm)
        guard project.tempo?.bpm != v || project.tempo?.on != true else { return }
        mutateLook { p in
            var t = p.tempo ?? newTempo()
            t.bpm = v
            t.on = true
            p.tempo = t
        }
    }

    /// The first beat (a bar's start) where the playhead is.
    func tempoFirstBeatHere() {
        mutateLook { p in
            var t = p.tempo ?? newTempo()
            t.offset = ProjectTempo.tidyOffset(currentTime, bpm: t.bpm, beatsPerBar: t.beatsPerBar)
            t.on = true
            p.tempo = t
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Nudges the whole grid by `seconds` (a fine shift of the first beat).
    func nudgeTempo(_ seconds: Double) {
        guard let t = project.tempo else { return }
        mutateLook { $0.tempo?.offset = ProjectTempo.tidyOffset(t.offset + seconds, bpm: t.bpm, beatsPerBar: t.beatsPerBar) }
    }

    /// Beats in a bar (2/4, 3/4, 4/4, 6/8 counted as 6).
    func setBeatsPerBar(_ n: Int) {
        guard let t = project.tempo, t.beatsPerBar != n else { return }
        mutateLook { $0.tempo?.beatsPerBar = max(1, n) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Which grid marks are shown and snapped to (1/1 to 1/16).
    func setTempoNote(_ note: Int) {
        guard let t = project.tempo, (t.note ?? 4) != note || !t.on else { return }
        mutateLook {
            $0.tempo?.note = note == 4 ? nil : note
            $0.tempo?.on = true
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
