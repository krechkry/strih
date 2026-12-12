import SwiftUI

/// Mac (block 29, Krystof 2026-12-02: "pravé tlačítko všude"): the right click menus. Each one is about the thing
/// that was clicked: a clip, a Stack, a transition, a text or layer, a sound, a caption line, a track header, an
/// empty spot of the timeline, and the tiles of the workspace (effects, transitions; media and assets have their
/// own). An entry first selects what was clicked (if it isn't selected yet) and then does what the tool bar button
/// of the same name does, so nothing here is a second copy of a tool. iPhone and iPad keep their long press.
extension View {
    /// A right click menu on the Mac only (on iPhone and iPad `contextMenu` would take the long press).
    @ViewBuilder
    func macMenu<M: View>(@ViewBuilder _ items: @escaping () -> M) -> some View {
        if Device.mac { contextMenu(menuItems: items) } else { self }
    }
}

/// Block 29: the keys of the Edit, Clip and File menus, shown next to the same entries in the right click menus
/// (like every Mac app). Only these: the menus run them, the right click menu just shows them.
enum MacMenuKeys {
    static func key(_ title: String) -> (KeyEquivalent, EventModifiers)? {
        switch title {
        case "Split": return ("b", .command)
        case "Duplicate": return ("d", .command)
        case "Delete": return (.delete, [])
        case "Keyframe": return ("k", .command)
        case "Show or hide animation": return ("v", .control)
        case "Import": return ("i", .command)
        default: return nil
        }
    }
}

extension View {
    /// The menu entry `title` shows its key, when it has one.
    @ViewBuilder
    func macMenuKey(_ title: String) -> some View {
        if let (k, m) = MacMenuKeys.key(title) { keyboardShortcut(k, modifiers: m) } else { self }
    }
}

extension EditorModel {
    /// Right click on a clip: it becomes the selection (no quick menu, which a second plain click opens).
    func macSelectClip(_ id: UUID) {
        if let st = project.stack(of: id), !st.open {
            if selectedStackID != st.id { tapClip(id) }
        } else if selectedClipID != id || selectedStackID != nil || selectedOverlayID != nil || selectedAudioID != nil {
            tapClip(id)
        }
        quickMenuClipID = nil
        quickMenuStackID = nil
    }

    func macSelectOverlay(_ id: UUID) {
        if selectedOverlayID != id { selectOverlay(id) }
    }

    func macSelectAudio(_ id: UUID) {
        if selectedAudioID != id { selectedClipID = nil; selectedOverlayID = nil; captionsSelected = false; selectAudio(id) }
    }

    /// A panel for what is selected, opened from a menu.
    func macPanel(_ s: EditorSheet) {
        pause()
        requestedPanel = s
    }

    /// The layer panel on one of its tabs (Text, Style, Transition, Composite, Speed).
    func macOverlayPanel(_ tab: String) {
        pause()
        overlayTab = tab
        requestedPanel = .overlay
    }

    /// A transition put on cut `k` (between clip k and k + 1), whatever the panel had picked.
    func macTransition(cut k: Int, _ apply: () -> Void) {
        guard k >= 0, k + 1 < project.clips.count else { return }
        pause()
        let before = transitionCut
        transitionCut = k
        apply()
        transitionCut = before
    }

    /// The same transition on every cut, one undo step.
    func macTransitionEverywhere(_ apply: @escaping () -> Void) {
        guard project.clips.count > 1 else { showToast(loc("A transition needs a cut between two clips")); return }
        asOneStep {
            for k in 0..<(project.clips.count - 1) { macTransition(cut: k, apply) }
        }
    }
}

// MARK: Timeline

/// A clip (or a closed Stack) on the timeline.
struct ClipContextMenu: View {
    let model: EditorModel
    let id: UUID

    var body: some View {
        if let st = model.project.stack(of: id), !st.open {
            stackItems(st)
        } else if let clip = model.project.clips.first(where: { $0.id == id }) {
            clipItems(clip)
        }
    }

    /// Three groups (R-42, block 29 critic K-5): the everyday cuts, the bar's categories as submenus, then
    /// keyframes, Disable and Delete.
    @ViewBuilder
    private func clipItems(_ clip: Clip) -> some View {
        Section {
            quick(.split)
            quick(.duplicate)
            quick(.copyAsOverlay)
            quick(.speed, clip)
            quick(.freeze, clip)
            quick(.reverse, clip)
        }
        Section {
            Menu {
                quick(.adjust)
                quick(.filters)
                entry("Effects", "sparkles") { model.macPanel(.fx) }
                quick(.mask, clip)
                quick(.stabilize, clip)
                quick(.motionBlur, clip)
                quick(.transition)
            } label: { Label(loc(ToolGroup.look.title), systemImage: ToolGroup.look.icon) }
            Menu {
                entry("Crop", "crop") { model.transformTab = .crop; model.macPanel(.crop) }
                quick(.crop)
                quick(.autoZoom, clip)
                quick(.track, clip)
                quick(.fill)
            } label: { Label(loc(ToolGroup.frame.title), systemImage: ToolGroup.frame.icon) }
            if !clip.still {
                Menu {
                    quick(.volume)
                    quick(.speech)
                    entry("Autotune", "music.mic") { model.macPanel(.autotune) }
                    quick(.silence)
                    quick(.soundFromVideo)
                } label: { Label(loc(ToolGroup.sound.title), systemImage: ToolGroup.sound.icon) }
            }
            Menu {
                quick(.slip, clip)
                quick(.captions, clip)
            } label: { Label(loc("More"), systemImage: "ellipsis.circle") }
        }
        Section { clipColor(TrackColor.named(clip.color)) }
        Section {
            if UIMode.isPro {
                entry("Keyframe", "diamond") { model.toggleAnyKeyframe() }
                entry("Show or hide animation", "point.bottomleft.forward.to.point.topright.scurvepath") { model.toggleAnimBand() }
            }
            entry(clip.isOff ? "Enable" : "Disable", clip.isOff ? "eye" : "eye.slash") { model.toggleDisabled() }
            Button(role: .destructive) { select(); model.deleteSelected() } label: { Label(loc("Delete"), systemImage: "trash") }
                .macMenuKey("Delete")
        }
    }

    @ViewBuilder
    private func stackItems(_ st: ClipStack) -> some View {
        Section {
            entry("Open stack", "square.stack.3d.up") { model.toggleStackOpen(st.id) }
            entry("Split", "scissors") { model.splitStack() }
            entry("Layers", "square.3.layers.3d") { model.startStackLayersPick() }
            entry("Duplicate", "plus.square.on.square") { model.duplicateStack() }
            entry("Unstack", "square.stack.3d.up.slash") { model.unstackSelected() }
        }
        Section {
            entry("Adjust", "slider.horizontal.3") { model.macPanel(.adjust) }
            entry("Filters", "camera.filters") { model.macPanel(.filters) }
            entry("Crop", "crop") { model.transformTab = .crop; model.macPanel(.crop) }
            entry("Transform", "arrow.up.and.down.and.arrow.left.and.right") { model.transformTab = .transform; model.macPanel(.crop) }
            entry("Speed", "speedometer") { model.macPanel(.speed) }
            entry("Volume", "speaker.wave.2") { model.macPanel(.volume) }
        }
        Section {
            let colors = Set(model.project.clips.filter { st.clipIDs.contains($0.id) }.map(\.color))
            clipColor(colors.count == 1 ? TrackColor.named(colors.first ?? nil) : nil)
        }
        Section {
            entry(model.project.clips.filter { st.clipIDs.contains($0.id) }.allSatisfy(\.isOff) ? "Enable" : "Disable", "eye.slash") {
                model.toggleDisabled()
            }
            Button(role: .destructive) { select(); model.deleteSelectedStack() } label: { Label(loc("Delete"), systemImage: "trash") }
                .macMenuKey("Delete")
        }
    }

    private func select() { model.macSelectClip(id) }

    /// Block 33: on every selected clip when this one is selected, on the whole Stack in a closed one. The
    /// selection stays as it is.
    private func clipColor(_ current: TrackColor?) -> some View {
        TrackColorMenu(title: "Clip color", current: current) { model.setItemColor($0, ids: model.colorTargets(clip: id)) }
    }

    /// A quick menu action, when it fits the clip (Basic mode, photos).
    @ViewBuilder
    private func quick(_ a: QuickAction, _ clip: Clip? = nil) -> some View {
        if (!a.pro || UIMode.isPro) && !(clip?.still == true && !a.forStills) {
            Button { select(); model.performQuick(a) } label: { Label(loc(a.title), systemImage: a.icon) }
                .macMenuKey(a.title)
        }
    }

    private func entry(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { select(); action() } label: { Label(loc(title), systemImage: icon) }
            .macMenuKey(title)
    }
}

/// The transition mark on a cut.
struct TransitionContextMenu: View {
    let model: EditorModel
    /// The cut: between clip `cut` and `cut + 1`.
    let cut: Int

    var body: some View {
        Button { model.openTransition(cut: cut) } label: { Label(loc("Edit transition"), systemImage: "slider.horizontal.3") }
        TransitionChoices(model: model, cut: cut)
        Button(role: .destructive) { model.macTransition(cut: cut) { model.setCutTransition(.none) } } label: {
            Label(loc("Remove transition"), systemImage: "xmark")
        }
    }
}

/// Every transition as a submenu, put on one cut.
struct TransitionChoices: View {
    let model: EditorModel
    let cut: Int

    var body: some View {
        Menu {
            ForEach(MotionAnim.allCases.filter { $0 != .none }, id: \.self) { k in
                Button { model.macTransition(cut: cut) { model.setCutTransition(k) } } label: { Label(loc(k.title), systemImage: k.icon) }
            }
            Divider()
            ForEach(CutStyleKind.allCases) { k in
                Button { model.macTransition(cut: cut) { model.setCutStyle(k) } } label: { Label(loc(k.title), systemImage: k.icon) }
            }
        } label: {
            Label(loc("Transition"), systemImage: "arrow.left.and.right.square")
        }
    }
}

/// A text, picture, video or adjustment layer.
struct OverlayContextMenu: View {
    let model: EditorModel
    let id: UUID

    var body: some View {
        if let o = model.project.overlays.first(where: { $0.id == id }) {
            if o.isText {
                Section {
                    entry("Edit text", "character.cursor.ibeam") { model.macOverlayPanel("text") }
                    entry("Style", "textformat") { model.macOverlayPanel("style") }
                    entry("In / Out", "wand.and.stars") { model.macOverlayPanel("animation") }
                }
            }
            Section {
                // effects on texts, pictures and videos (1.4.1)
                if !o.isAdjustment { entry("Effects", "wand.and.rays") { model.macPanel(.fx) } }
                if o.isMedia { entry("Crop", "crop") { model.transformTab = .crop; model.macPanel(.crop) } }
                if !o.isAdjustment {
                    entry("Transform", "arrow.up.and.down.and.arrow.left.and.right") { model.transformTab = .transform; model.macPanel(.crop) }
                }
                entry("Adjust", "slider.horizontal.3") { model.macPanel(.adjust) }
                entry("Filters", "camera.filters") { model.macPanel(.filters) }
                if o.isMedia { entry("Mask", "person.crop.rectangle") { model.macPanel(.mask) } }
                entry(o.isAdjustment ? "Opacity" : "Composite", "circle.lefthalf.filled") { model.macOverlayPanel("blend") }
                if o.isMedia && !o.isText { entry("Transition", "arrow.left.and.right.square") { model.macOverlayPanel("animation") } }
            }
            if o.kind.isVideo {
                Section {
                    entry("Speed", "speedometer") { model.macOverlayPanel("speed") }
                    entry("Volume", "speaker.wave.2") { model.macPanel(.volume) }
                }
            }
            Section {
                entry("Split", "scissors") { model.splitOverlay() }
                entry("Duplicate", "plus.square.on.square") { model.duplicateOverlay() }
                // block 28: no "To main track", a video goes into V1 by dragging it down (free canvas)
                if UIMode.isPro { entry("Keyframe", "diamond") { model.toggleAnyKeyframe() } }
            }
            Section {
                TrackColorMenu(title: "Clip color", current: TrackColor.named(o.color)) { model.setItemColor($0, ids: [id]) }
            }
            Section {
                entry(o.isOff ? "Enable" : "Disable", o.isOff ? "eye" : "eye.slash") { model.toggleDisabled() }
                Button(role: .destructive) { model.macSelectOverlay(id); model.deleteOverlay() } label: {
                    Label(loc("Delete"), systemImage: "trash")
                }
                .macMenuKey("Delete")
            }
        }
    }

    private func entry(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { model.macSelectOverlay(id); action() } label: { Label(loc(title), systemImage: icon) }
            .macMenuKey(title)
    }
}

/// A sound (music, a sound effect, a voiceover).
struct AudioContextMenu: View {
    let model: EditorModel
    let id: UUID

    var body: some View {
        if let a = model.project.audio.first(where: { $0.id == id }) {
            Section {
                entry("Audio", "music.note") { model.macPanel(.audio) }
                entry("Autotune", "music.mic") { model.macPanel(.autotune) }
                entry("Split", "scissors") { model.splitAudio() }
                entry("Duplicate", "plus.square.on.square") { model.duplicateAudio() }
            }
            Section {
                TrackColorMenu(title: "Clip color", current: TrackColor.named(a.color)) { model.setItemColor($0, ids: [id]) }
            }
            Section {
                entry(a.isOff ? "Enable" : "Disable", a.isOff ? "eye" : "eye.slash") { model.toggleDisabled() }
                Button(role: .destructive) { model.macSelectAudio(id); model.deleteAudio() } label: {
                    Label(loc("Delete"), systemImage: "trash")
                }
                .macMenuKey("Delete")
            }
        }
    }

    private func entry(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { model.macSelectAudio(id); action() } label: { Label(loc(title), systemImage: icon) }
            .macMenuKey(title)
    }
}

/// A caption line.
struct CaptionContextMenu: View {
    let model: EditorModel
    let cue: CaptionCue
    let track: Int

    var body: some View {
        Button { model.openCaption(cue) } label: { Label(loc("Edit text"), systemImage: "character.cursor.ibeam") }
        Button { select(); model.macPanel(.captions) } label: { Label(loc("Captions"), systemImage: "captions.bubble") }
        Button { select(); model.toggleDisabled() } label: {
            Label(loc(cue.disabled == true ? "Enable" : "Disable"), systemImage: cue.disabled == true ? "eye" : "eye.slash")
        }
        TrackColorMenu(title: "Clip color", current: TrackColor.named(cue.color)) { model.setItemColor($0, ids: [cue.id]) }
        Divider()
        let key = TrackKey.captions(track + 1)
        Button { model.toggleTrack(key, \.hidden) } label: {
            Label(loc(model.project.trackState(key).isHidden ? "Show track" : "Hide track"), systemImage: "eye")
        }
    }

    private func select() {
        if !(model.captionsSelected && model.tappedCue == cue.id && model.project.activeCaption == track) {
            model.tapCaption(cue, track: track)
        }
    }
}

/// A track's header (V1, V2, A1, C1...).
struct TrackContextMenu: View {
    let model: EditorModel
    let key: String
    let sound: Bool

    /// Block 33: every switch of the row (the buttons in the header, with what Option and Shift do there), its
    /// volume in dB, name and color, then what can be added.
    var body: some View {
        let s = model.project.trackState(key)
        let allLocked = model.project.allTrackKeys.allSatisfy { model.project.trackState($0).isLocked }
        Section {
            if sound {
                Button { model.toggleTrack(key, \.muted) } label: {
                    Label(loc(s.isMuted ? "Unmute" : "Mute"), systemImage: s.isMuted ? "speaker.wave.2" : "speaker.slash")
                }
                Button { model.toggleTrackOnly(key, \.muted) } label: { Label(loc("Mute only this track"), systemImage: "speaker.slash.circle") }
                Button { model.toggleTrack(key, \.solo) } label: { Label(loc("Solo"), systemImage: s.isSolo ? "checkmark" : "headphones") }
                Button { model.toggleTrackOnly(key, \.solo) } label: { Label(loc("Solo only this track"), systemImage: "headphones.circle") }
            } else {
                Button { model.toggleTrack(key, \.hidden) } label: {
                    Label(loc(s.isHidden ? "Show track" : "Hide track"), systemImage: s.isHidden ? "eye" : "eye.slash")
                }
            }
            Button { model.toggleTrack(key, \.locked) } label: {
                Label(loc(s.isLocked ? "Unlock track" : "Lock track"), systemImage: s.isLocked ? "lock.open" : "lock")
            }
            Button { model.toggleAllLocks() } label: {
                Label(loc(allLocked ? "Unlock all tracks" : "Lock all tracks"), systemImage: allLocked ? "lock.open.fill" : "lock.fill")
            }
        }
        Section {
            if sound {
                Button { model.trackVolumeKey = key } label: {
                    Label(loc("Track volume") + " (" + MacTyped.local(Gain.label(s.gain)) + ")", systemImage: "speaker.wave.2")
                }
            }
            Button { model.renamingTrack = key } label: { Label(loc("Rename track"), systemImage: "pencil") }
            TrackColorMenu(title: "Track color", current: TrackColor.named(s.color)) { model.setTrackColor(key, $0) }
        }
        Section { TimelineContextMenu(model: model) }
    }
}

/// Block 33: the 16 colors as a submenu, each with its swatch (the one in use has a white dot), then No color.
struct TrackColorMenu: View {
    let title: String
    let current: TrackColor?
    let pick: (TrackColor?) -> Void

    var body: some View {
        Menu {
            ForEach(TrackColor.allCases) { c in
                Button { pick(c) } label: {
                    Label { Text(loc(c.title)) } icon: { Image(uiImage: Self.swatch(c, on: c == current)).renderingMode(.original) }
                }
            }
            Divider()
            Button { pick(nil) } label: { Label(loc("No color"), systemImage: "circle.slash") }
                .disabled(current == nil)
        } label: {
            Label(loc(title), systemImage: "paintpalette")
        }
    }

    @MainActor private static var swatches: [String: UIImage] = [:]

    /// A round swatch of the color (kept, menus are built often).
    @MainActor static func swatch(_ c: TrackColor, on: Bool) -> UIImage {
        let id = c.rawValue + (on ? "+" : "")
        if let img = swatches[id] { return img }
        let size = CGSize(width: 14, height: 14)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(c.color).setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)).fill()
            UIColor.black.withAlphaComponent(0.25).setStroke()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)).stroke()
            if on {
                (c.dark ? UIColor.white : UIColor.black).setFill()
                UIBezierPath(ovalIn: CGRect(x: 4.5, y: 4.5, width: 5, height: 5)).fill()
            }
        }.withRenderingMode(.alwaysOriginal)
        swatches[id] = img
        return img
    }
}

/// An empty spot of the timeline: what can be added.
struct TimelineContextMenu: View {
    let model: EditorModel

    var body: some View {
        Button { model.requestAddClips() } label: { Label(loc("Import"), systemImage: "square.and.arrow.down") }
            .macMenuKey("Import")
        Button { model.pause(); model.addText() } label: { Label(loc("Text"), systemImage: "textformat") }
        Button { model.macPanel(.captions) } label: { Label(loc("Captions"), systemImage: "captions.bubble") }
        Button { model.macPanel(.canvas) } label: { Label(loc("Aspect"), systemImage: "aspectratio") }
        if UIMode.isPro && model.project.clips.count > 1 {
            Menu {
                ForEach(MotionAnim.allCases.filter { $0 != .none }, id: \.self) { k in
                    Button { model.macTransitionEverywhere { model.setCutTransition(k) } } label: { Label(loc(k.title), systemImage: k.icon) }
                }
            } label: {
                Label(loc("Transition on every cut"), systemImage: "arrow.left.and.right.square")
            }
        }
    }
}
