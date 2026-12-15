import UIKit

/// Magic Mask in the editor: paint (or tap) on one frame, see the mask there, fix it with + and − strokes, then
/// Analyze clip follows it through the whole clip (`MagicAnalysis`).
extension EditorModel {
    /// The footage the edited mask belongs to: file and the source seconds that play. nil for stills and pictures.
    var magicSource: (file: String, t0: Double, t1: Double)? {
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            guard case .video(let f, let srcDur, let inPoint) = o.kind else { return nil }
            return (f, inPoint, min(srcDur, o.isCurved ? o.sourceTime(at: o.end) : inPoint + o.duration * o.speed))
        }
        if selectedStack != nil { return nil }
        if let i = selectedIndex {
            let c = project.clips[i]
            guard !c.still else { return nil }
            return (c.mediaFile, c.inPoint, c.outPoint)
        }
        return nil
    }

    /// Magic Mask is offered here: moving footage (a clip or a video layer), not a Stack.
    var magicOffered: Bool { MagicMask.enabled && magicSource != nil }

    /// The edited Magic Mask's analysis against what plays now.
    var magicState: MagicTrack.State {
        guard let m = editedMask, m.kind == .magic, let src = magicSource else { return .none }
        return MagicTrack.state(m.magic, file: src.file, t0: src.t0, t1: src.t1, prompt: MagicTrack.promptKey(m.picks))
    }

    /// Switched to Magic Mask: paint right away when the model is here (otherwise the panel offers the download).
    func magicStart() {
        guard MagicMask.enabled, editedMask?.kind == .magic, MagicMask.supported, MagicMask.available else { return }
        if editedMask?.picks?.isEmpty ?? true { startPaint() } else { refreshMagicPrompt() }
    }

    /// The mask on the painted frame, worked out again after every stroke and shown on the preview.
    func refreshMagicPrompt() {
        guard let m = editedMask, m.kind == .magic, let picks = m.picks, !picks.isEmpty, let src = magicSource,
              MagicMask.available else { return }
        let key = MagicTrack.promptKey(picks)
        if MagicMaskStore.shared.hasPrompt(key) { publishLook(); return }
        magicBusy = true
        Task {
            do {
                let mask = try await Task.detached(priority: .userInitiated) {
                    try await MagicAnalysis.promptMask(file: src.file, picks: picks)
                }.value
                MagicMaskStore.shared.setPrompt(key, mask)
                publishLook()
            } catch {
                showNote(error.localizedDescription)
            }
            // a newer stroke may have started its own run meanwhile: the last one to finish clears the flag
            if MagicTrack.promptKey(editedMask?.picks) == key || editedMask?.kind != .magic { magicBusy = false }
        }
    }

    /// Follows the painted object through the clip (or the video layer) and keeps the masks.
    func analyzeMagic() {
        guard analysis == nil, let mask = editedMask, mask.kind == .magic, let picks = mask.picks, !picks.isEmpty,
              let src = magicSource else { return }
        if maskPaint { maskPaint = false }
        let overlayID = selectedOverlayID, clipID = selectedClipID
        pause()
        analysis = AnalysisState(title: "Magic Mask", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let track = try await Task.detached(priority: .userInitiated) {
                        try await MagicAnalysis.analyze(file: src.file, from: src.t0, to: src.t1, picks: picks, progress: { f in
                            Task { @MainActor in self.analysis?.progress = f }
                        }, isCancelled: { flag.isSet })
                    }.value
                    // only if the strokes are still the ones that were analyzed
                    let apply: (inout SubjectMask?) -> Void = { m in
                        guard var mm = m, mm.kind == .magic, MagicTrack.promptKey(mm.picks) == track.prompt else { return }
                        mm.magic = track
                        m = mm
                    }
                    if let oid = overlayID, let j = project.overlays.firstIndex(where: { $0.id == oid }) {
                        mutateLook { apply(&$0.overlays[j].mask) }
                    } else if let cid = clipID, let j = project.clips.firstIndex(where: { $0.id == cid }) {
                        mutateLook { apply(&$0.clips[j].mask) }
                    }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } catch {
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
        }
    }
}
