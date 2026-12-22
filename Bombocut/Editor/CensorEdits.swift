import SwiftUI
import UIKit

// Censor Blur (iOS 1.5 09): the area on the preview, following it, faces and people.

extension EditorModel {
    /// The selected effect's Censor Blur or Censor Bar settings (nil when it is another effect).
    var editedCensor: CensorFX? {
        guard let fx = selectedFX, fx.isCensor else { return nil }
        return fx.censorSettings
    }

    /// The selected effect is the Censor Bar (only the eyes there, no area to draw).
    var editedCensorIsBar: Bool { selectedFX?.kind == .censorBar }

    /// The footage under the effect (a clip or a video layer): its file and what of it plays. nil for a picture,
    /// a text or a still: nothing moves there, so nothing to follow.
    var censorFootage: (file: String, t0: Double, t1: Double)? {
        // (a Stack takes no Censor, iOS 1.5 24: its clips do)
        guard fxTarget != nil, !fxOnStack else { return nil }
        return magicSource
    }

    /// The file whose areas the renderer reads (also a picture layer's, where nothing is followed).
    var censorFile: String? {
        switch fxTarget {
        case .clip(let i)?: return project.clips[i].mediaFile
        case .layer(let oi)?: return project.overlays[oi].kind.mediaFile
        case .stack?, nil: return nil
        }
    }

    /// Source time under the playhead for the effect's clip or layer.
    var censorSourceNow: Double {
        switch fxTarget {
        case .clip(let i)?: return sourceTime(i)
        case .layer(let oi)?: return project.overlays[oi].sourceTime(at: currentTime)
        case .stack?, nil: return 0
        }
    }

    var censorAreaState: CensorTrackState {
        guard let c = editedCensor, let src = censorFootage else { return .none }
        return c.areaState(file: src.file, t0: src.t0, t1: src.t1)
    }

    var censorFaceState: CensorTrackState {
        guard let c = editedCensor, let src = censorFootage else { return .none }
        return c.faceState(file: src.file, t0: src.t0, t1: src.t1)
    }

    var censorEyeState: CensorTrackState {
        guard let c = editedCensor, let src = censorFootage else { return .none }
        return c.eyeState(file: src.file, t0: src.t0, t1: src.t1)
    }

    /// Censor stripe on or off (on: finds the eyes right away when it hasn't yet).
    func setCensorEyes(_ on: Bool) {
        changeCensor { c in
            c.eyes = on
            if on && c.area == .whole { c.area = .none }
            if !on && !c.faces && !c.people && !c.eyeBlur && c.area == .none { c.area = .whole }
        }
        if on && censorEyeState != .ready { analyzeCensorEyes() }
    }

    /// Eyes only (iOS 1.5 11): squares or blur over the eyes of every person, cat and dog (finds them right away
    /// when it hasn't yet).
    func setCensorEyeBlur(_ on: Bool) {
        changeCensor { c in
            c.eyeBlur = on
            if on && c.area == .whole { c.area = .none }
            if !on && !c.faces && !c.people && !c.eyes && c.area == .none { c.area = .whole }
        }
        if on && censorEyeState != .ready { analyzeCensorEyes() }
    }

    /// Finds every pair of eyes in the clip (people, cats, dogs) and follows each of them.
    func analyzeCensorEyes() {
        guard analysis == nil, editedCensor != nil, let src = censorFootage else { return }
        let target = censorOwner
        pause()
        analysis = AnalysisState(title: "Finding eyes", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let tr = try await Task.detached(priority: .userInitiated) {
                        try await CensorAnalysis.eyes(file: src.file, from: src.t0, to: src.t1,
                                                      progress: { f in Task { @MainActor in self.analysis?.progress = f } },
                                                      isCancelled: { flag.isSet })
                    }.value
                    storeCensor(target) { $0.eyeTrack = tr }
                    if tr.eyes.isEmpty { showToast(loc("No eyes found in this clip")) }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } catch {
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
        }
    }

    /// A tap on the Censor Blur's settings (one undo step).
    func changeCensor(_ change: (inout CensorFX) -> Void) {
        changeFX { fx in
            var c = fx.censorSettings
            change(&c)
            fx.censor = c
        }
    }

    /// A drag on the Censor Blur's settings or its area (wrap in liveEditBegan / liveEditEnded).
    func editCensor(_ change: (inout CensorFX) -> Void) {
        editFX { fx in
            var c = fx.censorSettings
            change(&c)
            fx.censor = c
        }
    }

    /// Whole picture, a rectangle, an ellipse or no drawn area. Whole picture turns faces and people off (they
    /// would be covered anyway); the other areas keep them.
    func setCensorArea(_ a: CensorArea) {
        changeCensor { c in
            if a.drawn && !c.area.drawn {
                // a fresh area starts where the playhead is (following starts from there)
                c.anchor = censorSourceNow
            }
            c.area = a
            if a == .whole { c.faces = false; c.people = false; c.eyes = false; c.eyeBlur = false }
            if !a.drawn { c.track = false; c.target = nil; c.boxAt = nil }
        }
    }

    /// Faces or people on or off. Turning one on while the whole picture is covered leaves only the faces / people.
    func setCensorFaces(_ on: Bool) {
        changeCensor { c in
            c.faces = on
            if on && c.area == .whole { c.area = .none }
            if !on && !c.people && !c.eyes && !c.eyeBlur && c.area == .none { c.area = .whole }
        }
        if on && censorFaceState != .ready { analyzeCensorFaces() }
    }

    func setCensorPeople(_ on: Bool) {
        changeCensor { c in
            c.people = on
            if on && c.area == .whole { c.area = .none }
            if !on && !c.faces && !c.eyes && !c.eyeBlur && c.area == .none { c.area = .whole }
        }
    }

    /// Following the drawn area on or off (on: follows it right away when it isn't yet).
    func setCensorTrack(_ on: Bool) {
        changeCensor { $0.track = on }
        if on && censorAreaState != .ready { analyzeCensorArea() }
    }

    /// The drawn area moved or resized on the preview (normalized upright source, at the playhead). When it
    /// follows itself, following starts from here (again); with a target of its own it is only placed here (the
    /// target's path stays, nothing to follow again).
    func moveCensorBox(_ r: CGRect) {
        let now = censorSourceNow
        editCensor { c in
            c.box = CensorBox(r).tidy
            if c.target == nil { c.anchor = now } else { c.boxAt = now }
        }
    }

    /// The target moved or resized on the preview: following starts from here (again).
    func moveCensorTarget(_ r: CGRect) {
        let now = censorSourceNow
        editCensor { c in
            guard c.target != nil else { return }
            c.target = CensorBox(r).tidy
            c.anchor = now
        }
    }

    /// Pick what to follow on or off (iOS 1.5 11, Krystof 2026-12-14: "víc Custom výběr oblasti trackingu").
    /// On: a second box appears where the area is now, to put on the thing to follow. Off: the area follows what
    /// is under it again.
    func setCensorTarget(_ on: Bool) {
        let now = censorSourceNow
        let file = censorFile
        changeCensor { c in
            let here = c.areaBox(at: now, file: file)
            if on {
                c.target = CensorBox(here).tidy
                c.box = CensorBox(here).tidy
                c.anchor = now
                c.boxAt = now
            } else {
                c.box = CensorBox(here).tidy
                c.target = nil
                c.boxAt = nil
                c.anchor = now
            }
        }
    }

    /// The area grows and shrinks with what it follows, or keeps its size.
    func setCensorScale(_ on: Bool) {
        changeCensor { $0.scale = on }
    }

    /// Follows the drawn area through the clip (the area moves, the picture stays).
    func analyzeCensorArea() {
        guard analysis == nil, let c = editedCensor, c.area.drawn, let src = censorFootage else { return }
        let target = censorOwner
        let box = c.followed, anchor = c.anchor
        pause()
        analysis = AnalysisState(title: "Following the area", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let tr = try await Task.detached(priority: .userInitiated) {
                        try await CensorAnalysis.area(file: src.file, from: src.t0, to: src.t1, anchor: anchor, box: box,
                                                      progress: { f in Task { @MainActor in self.analysis?.progress = f } },
                                                      isCancelled: { flag.isSet })
                    }.value
                    storeCensor(target) { $0.areaTrack = tr }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } catch {
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
        }
    }

    /// Finds every face in the clip and follows each of them.
    func analyzeCensorFaces() {
        guard analysis == nil, editedCensor != nil, let src = censorFootage else { return }
        let target = censorOwner
        pause()
        analysis = AnalysisState(title: "Finding faces", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let tr = try await Task.detached(priority: .userInitiated) {
                        try await CensorAnalysis.faces(file: src.file, from: src.t0, to: src.t1,
                                                       progress: { f in Task { @MainActor in self.analysis?.progress = f } },
                                                       isCancelled: { flag.isSet })
                    }.value
                    storeCensor(target) { $0.faceTrack = tr }
                    if tr.faces.isEmpty { showToast(loc("No faces found in this clip")) }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } catch {
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
        }
    }

    /// Who the analysis is for, by id (the timeline may change while it runs).
    private var censorOwner: (clip: UUID?, layer: UUID?, kind: FXKind?) {
        let kind = selectedFX.flatMap { $0.isCensor ? $0.kind : nil }
        switch fxTarget {
        case .clip(let i)?: return (project.clips[i].id, nil, kind)
        case .layer(let oi)?: return (nil, project.overlays[oi].id, kind)
        case .stack?, nil: return (nil, nil, kind)
        }
    }

    /// Keeps an analysis on the clip or layer it was made for (still there, still with Censor Blur on it).
    private func storeCensor(_ owner: (clip: UUID?, layer: UUID?, kind: FXKind?), _ change: @escaping (inout CensorFX) -> Void) {
        // the censor effect the analysis was made for (effects stack, iOS 1.5 13: Censor Blur and Censor Bar can
        // both be on)
        func apply(_ fxs: inout [ClipFX]) {
            guard let k = owner.kind, let j = fxs.firstIndex(where: { $0.kind == k }) else { return }
            var c = fxs[j].censorSettings
            change(&c)
            fxs[j].censor = c
        }
        if let id = owner.clip, let i = project.clips.firstIndex(where: { $0.id == id }) {
            mutateLook { apply(&$0.clips[i].fxs) }
        } else if let id = owner.layer, let i = project.overlays.firstIndex(where: { $0.id == id }) {
            mutateLook { apply(&$0.overlays[i].fxs) }
        }
    }
}
