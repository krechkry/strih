import SwiftUI

/// Fast / Precise when picking a subject: hidden, only Apple's tracker for now (`TrackMethod.current`). With it
/// hidden the pick panel also stays low, so the clip strip stays in view.
private let trackMethodsShown = false
import Photos
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

struct EditorView: View {
    @StateObject private var model: EditorModel
    /// Closes the editor. Not @Environment(\.dismiss): on iOS 26 that action changed on every update,
    /// which redrew the whole editor in an endless loop (the editor froze as it opened, 1.1).
    private let onClose: () -> Void
    @State private var sheet: EditorSheet?
    /// The panel's scroll (Bombo scrolls it to what he points at, `HelperRouter.reveal`).
    @State private var panelScroll = ScrollPosition(edge: .top)
    @State private var panelOffset: CGFloat = 0
    @State private var addItems: [PhotosPickerItem] = []
    @State private var overlayItems: [PhotosPickerItem] = []
    @State private var showAudioFiles = false
    /// The Files picker is shared (two `fileImporter`s on one view clash): true while it picks clips.
    @State private var filesForClips = false
    @State private var filesForLUTs = false                // the Files picker adds LUTs for Filters
    @State private var filesForSRT: CaptionImport.Mode?    // the Files picker imports subtitles (.srt)
    @State private var showAddClips = false          // our gallery
    @State private var systemAddClips = false        // the system picker (no library access)
    @State private var pickOverlay = false
    @State private var systemOverlay = false
    @State private var showAudioVideo = false
    @State private var showRobo = false
    @State private var showLibrary = false   // Bombo Library: free music and sound effects
    @State private var showStickers = false  // Bombo stickers (1.5)
    @State private var audioVideoItem: PhotosPickerItem?
    @State private var adding = false
    @State private var confirmConvert: [URL]?     // old camera files picked: waiting for "proceed?"
    /// Picked files imported before: waiting for "skip them / use them again".
    @State private var alreadyPicked: AlreadyPicked?
    @State private var convertStatus: String?
    /// The import checklist while clips come in (one row per clip).
    @State private var work: WorkSteps?
    @StateObject private var logAsk = LogAsk()   // LOG clips added: convert them or not
    @State private var importProblems: String?
    @State private var renaming = false
    @State private var confirmRemoveCaptions = false
    @AppStorage("safeZone") private var safeZone = SafeZone.reels
    @AppStorage("safeZoneAlways") private var safeZoneAlways = false
    @AppStorage("guidesOn") private var guidesOn = false
    @AppStorage(UIMode.key) private var uiMode = UIMode.pro.rawValue
    private var pro: Bool { uiMode == UIMode.pro.rawValue }
    @State private var renameText = ""
    @State private var bottomHeight: CGFloat = 0
    @State private var keyboard: CGFloat = 0
    /// The app window's height (on iPad windows resize: panels follow).
    @State private var windowHeight: CGFloat = 0
    /// Typing in any text field: single-key shortcuts (space, arrows, delete) go to the text instead.
    @State private var textEditing = false
    /// Typing in a panel: it shrinks to the text field above the keyboard so the preview stays visible.
    private var typing: Bool { keyboard > 60 && sheet != nil && sheet != .export && !model.textMenuOpen }
    private let compactPanel: CGFloat = 150
    /// Crop keyframes (iOS 1.4.1): a keyframe added in the Crop panel folds it down to one row, so the timeline
    /// shows (to see the keyframes and scrub). A swipe up on the row brings the whole panel back.
    @State private var cropKeys = false
    private var cropKeysShown: Bool { sheet == .crop && cropKeys && model.cropPanelOpen && !typing }
    /// The folded Crop panel: its handle row and one row of buttons, just covering the toolbar.
    private let cropKeysPanel: CGFloat = 34 + 76 + 8

    /// The height an open panel takes now (typing and folded Crop make it smaller).
    private func shownPanelHeight(_ s: EditorSheet) -> CGFloat {
        if typing { return compactPanel }
        if cropKeysShown { return cropKeysPanel }
        return panelHeight(s) + Panel<EmptyView>.extra
    }

    /// Easing opened from a panel's keyframe buttons: it is about that panel's keyframes and closes back into it.
    @State private var easingFrom: EditorSheet?

    private func openEasing(from s: EditorSheet) {
        model.pause()
        model.easingGroup = model.keyGroup
        easingFrom = s
        sheet = .easing
    }

    private func closePanel(_ s: EditorSheet) {
        guard s == .easing, let back = easingFrom, model.keysSelection, back != .overlay || model.selectedOverlayIndex != nil else {
            sheet = nil
            return
        }
        // a layer's panel opens on the part it was on
        if back == .overlay { model.overlayTab = model.overlayTabShown }
        sheet = back
    }

    private func foldCrop(_ fold: Bool) {
        guard cropKeys != fold else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) { cropKeys = fold }
    }
    @ObservedObject private var speechStatus = SpeechStatus.shared
    @ObservedObject private var clipboard = ClipboardWatch.shared

    /// Half and half: a panel never takes more than about half the screen, so the video stays big
    /// while you edit (taller panels scroll).
    private var maxPanel: CGFloat {
        // the app window, not the screen: on iPad it can be smaller (Split View, Stage Manager)
        let h = windowHeight > 0 ? windowHeight : Device.window.height
        return (h * 0.47).rounded()
    }

    /// Height of each panel; editing panels leave the preview visible and undimmed.
    private func panelHeight(_ s: EditorSheet) -> CGFloat {
        // a picked subject: Fast / Precise, Memory and the buttons need more room, the video moves up for it
        if s == .trackPick, trackMethodsShown, model.pickPhase == .adjust, model.pinPickOverlay == nil {
            let h = windowHeight > 0 ? windowHeight : Device.window.height
            return min(naturalHeight(s), (h * 0.6).rounded())
        }
        // Audio FX is about what you hear: the sliders and a few rows of effects fit under a smaller video
        if s == .audioFX {
            let h = windowHeight > 0 ? windowHeight : Device.window.height
            return min(naturalHeight(s), (h * 0.6).rounded())
        }
        return min(naturalHeight(s), maxPanel)
    }

    /// Panels that don't scroll by themselves get a scroll view (they can be cut to half the screen).
    private func scrollsItself(_ s: EditorSheet) -> Bool {
        switch s {
        case .overlay, .captions, .mask, .chromaKey, .animation, .speech, .audioFX, .stabilize, .background, .audio, .filters, .export, .trackPick, .silence, .beats, .gifReplace: return true
        default: return false
        }
    }

    private func naturalHeight(_ s: EditorSheet) -> CGFloat {
        switch s {
        case .export: return 0
        case .canvas: return 124
        case .background: return 430
        case .volume: return 400
        case .speed: return model.selectedStackIndex != nil ? 300 : 620
        case .adjust: return 470
        case .captions: return 420
        case .stabilize: return 440
        case .track: return model.trackResult == nil ? 360 : 500
        case .overlay: return 430
        case .mask: return 540
        case .chromaKey: return 470
        case .motionBlur: return 350
        case .animation: return 400
        case .layout: return 250
        case .guides: return 420
        case .audio: return 450
        case .speech: return 470
        case .audioFX: return 640
        case .easing: return 330
        case .autoZoom: return 470
        case .crop: return 500
        case .filters: return 500
        case .overlayTrack: return model.trackResult == nil ? 330 : 470
        case .silence: return 600
        case .beats: return model.selectedAudioIndex == nil ? 300 : 520
        case .autoMix: return 560
        case .fx: return 560
        case .gifReplace: return 500
        case .adjustArea: return model.editedArea?.shape.drawn == true ? 560 : 400
        // picking a subject: everything below the clip strip, so the strip stays to scrub with
        // (the lanes above the strip fold away while picking, so the strip moves up and the panel gets taller)
        // once the subject is picked, the strip isn't needed: the panel covers the whole bottom (Fast / Precise)
        case .trackPick:
            if trackMethodsShown && model.pickPhase == .adjust && model.pinPickOverlay == nil {
                return max(430, 28 + bottomHeight - Panel<EmptyView>.extra)
            }
            return max(180, 34 + bottomHeight - 44 - LaneLayout.top - LaneLayout.strip - 10 - Panel<EmptyView>.extra)
        }
    }

    private var exportBinding: Binding<EditorSheet?> {
        Binding(get: { sheet == .export ? sheet : nil }, set: { sheet = $0 })
    }

    /// With a panel open, the empty space around the video closes it: tap it or swipe down on it.
    @ViewBuilder
    private var panelDismissArea: some View {
        if let s = sheet, s != .export {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { sheet = nil }
                .gesture(
                    DragGesture(minimumDistance: 16)
                        .onEnded { v in
                            if v.translation.height > 40 && v.translation.height > abs(v.translation.width) { sheet = nil }
                        }
                )
        }
    }

    private var startEyedropper: (@escaping (RGBA) -> Void) -> Void {
        { pick in model.startEyedropper(pick) }
    }

    @ViewBuilder
    private var panelLayer: some View {
        if let s = sheet, s != .export {
            Panel(height: shownPanelHeight(s), end: s.end(model), button: !typing,
                  grabAbove: ![.crop, .autoZoom, .mask, .trackPick].contains(s),
                  close: { closePanel(s) }, swipeUp: cropKeysShown ? { foldCrop(false) } : nil) {
                if cropKeysShown {
                    cropKeysRow
                } else if scrollsItself(s) || typing {
                    panelContent(s).environment(\.panelCompact, typing)
                } else {
                    ScrollView(.vertical) {
                        panelContent(s).environment(\.panelCompact, typing)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollPosition($panelScroll)
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in panelOffset = y }
                    // Bombo points at something scrolled out of the panel (the tabs, under the video): it scrolls back
                    .onReceive(HelperRouter.shared.reveals) { id in
                        guard id.hasPrefix("panel."), let r = HelperAnchors.shared.rect(id),
                              let p = HelperAnchors.shared.rect(HelperAnchor.editorPanel) else { return }
                        withAnimation(.snappy(duration: 0.35)) { panelScroll.scrollTo(y: max(0, panelOffset + r.minY - p.minY - 60)) }
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                // undo / redo for what was done in this panel (Speed has its own, for the curve)
                if s != .speed && s != .trackPick && !typing && !cropKeysShown {
                    PanelUndoBar(model: model).offset(y: -52).padding(.trailing, 14)
                }
            }
            .overlay(alignment: .topLeading) { panelKeys(s) }
            // iPad: color and font menus open over the panel (the bottom half, the video stays in view). Last, so one
            // pulled up covers undo and the keyframe buttons too
            .panelMenuHost()
            .id(s)
            // any color control in a panel can pick a color off the video
            .environment(\.startEyedropper, startEyedropper)
            // menus that open from a panel (color, fonts) stay within its height, so the video stays in view
            .environment(\.panelHeight, shownPanelHeight(s))
            // iPhone: SwiftUI already lifts the panel above the keyboard (adding our own padding lifted it twice).
            // iPad: its keyboard (with the shortcut bar) covered the text being typed, so the panel sits on the
            // keyboard's measured top instead (Device.pad never changes, so the panel keeps its identity)
            .padding(.bottom, Device.pad ? keyboard : 0)
            .ignoresSafeArea(Device.pad ? [.keyboard, .container] : [], edges: .bottom)
            .transition(.move(edge: .bottom))
        }
    }

    /// The keyframe diamond and previous / next keyframe, floating above panels that edit keyframed values
    /// (left, level with undo / redo).
    @ViewBuilder
    private func panelKeys(_ s: EditorSheet) -> some View {
        if pro, !typing, !cropKeysShown, s == .adjust || s == .overlay || s == .crop, model.keysSelection {
            PanelKeyBar(model: model, added: { if s == .crop && model.cropPanelOpen { foldCrop(true) } }, easing: { openEasing(from: s) })
                .offset(y: -52).padding(.leading, 14)
        }
    }

    /// The folded Crop panel: keyframe and previous / next on the left, Crop (tap or swipe up for the whole panel)
    /// in the middle, undo / redo on the right. The crop on the preview keeps working.
    private var cropKeysRow: some View {
        HStack(spacing: 8) {
            PanelKeyBar(model: model, size: 36, easing: { openEasing(from: .crop) })
            Spacer(minLength: 4)
            Button { foldCrop(false) } label: {
                VStack(spacing: 0) {
                    Image(systemName: "chevron.up").font(.system(size: 12, weight: .heavy))
                    Text(loc("Crop")).font(.subheadline.weight(.heavy)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(minWidth: 64, minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Show all crop settings"))
            Spacer(minLength: 4)
            PanelUndoBar(model: model)
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { v in
                    if v.translation.height < -30 || v.predictedEndTranslation.height < -100 { foldCrop(false) }
                }
        )
    }

    @ViewBuilder
    private func panelContent(_ s: EditorSheet) -> some View {
        switch s {
        case .export: EmptyView()
        case .canvas: CanvasSheet(model: model)
        case .background: BackgroundSheet(model: model)
        case .volume: VolumeSheet(model: model)
        case .speed:
            if model.selectedStackIndex != nil { StackSpeedView(model: model) } else { SpeedSheet(model: model) }
        case .adjust: AdjustSheet(model: model)
        case .captions: CaptionsSheet(model: model)
        case .stabilize: StabilizeSheet(model: model)
        case .track: TrackSheet(model: model)
        case .overlay: OverlaySheet(model: model)
        case .mask: MaskSheet(model: model)
        case .chromaKey: ChromaKeySheet(model: model)
        case .motionBlur: MotionBlurSheet(model: model)
        case .animation: ClipAnimSheet(model: model)
        case .layout: LayoutSheet(model: model)
        case .guides: GuidesSheet()
        case .audio: AudioSheet(model: model)
        case .speech: SpeechSheet(model: model)
        case .audioFX: AudioFXSheet(model: model)
        case .easing: EasingSheet(model: model)
        case .autoZoom: AutoZoomSheet(model: model)
        case .crop: CropSheet(model: model)
        case .filters: FiltersSheet(model: model)
        case .overlayTrack: OverlayTrackSheet(model: model)
        case .silence: SilenceSheet(model: model)
        case .beats: BeatsSheet(model: model)
        case .autoMix: AutoMixSheet(model: model)
        case .fx: FXSheet(model: model)
        case .adjustArea: AdjustAreaSheet(model: model)
        case .gifReplace: StickerSheet(model: model, replacing: true)
        case .trackPick: TrackPickPanel(model: model) {
            let back: EditorSheet? = model.pinPickOverlay != nil ? .overlayTrack : model.stabilizeOnSubject || model.trackFix?.settings.forStab == true ? .stabilize
                : model.editedTracking != nil ? .track : nil
            model.cancelTrackPick()
            sheet = back
        }
        }
    }

    private var previewLift: CGFloat {
        guard let s = sheet, s != .export else { return 0 }
        let extra = Panel<EmptyView>.extra
        if typing { return max(0, keyboard + compactPanel - 34 - bottomHeight + 6) }
        // the folded Crop panel only covers the toolbar: the preview gets its full size back
        if cropKeysShown { return max(0, cropKeysPanel - 34 - bottomHeight + 6) }
        // iPad: a hardware keyboard's shortcut bar lifts the panel too
        let kb: CGFloat = Device.pad ? keyboard : 0
        return max(0, panelHeight(s) + extra + kb - 34 - bottomHeight + 6)
    }

    init(project: Project, store: ProjectStore, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: EditorModel(project: project, store: store))
        self.onClose = onClose
    }

    /// Bombo's practice project (`HelperSandbox`): the model is made outside, on the practice store.
    init(model: EditorModel, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onClose = onClose
    }

    /// This is Bombo's practice editor, over the user's own (`HelperSandbox`).
    @Environment(\.helperPractice) private var practice
    /// The tools with the NEW label that the bar has now (`WhatsNew`).
    @State private var newTools: [NewToolSpot] = []
    /// Where the bottom bar was left for each kind of thing.
    @State private var toolMemory = ToolBarMemory()

    var body: some View {
        keyHandlers(audioHandlers(importDialogs(touchLayers(editor))))
            .onAppear { if !practice { WhatsNew.shared.editorOpened() } }
            // a guide needs Export, a panel or the home screen: the Helper opens it like its button does, never edits.
            // Only the editor in front takes it (the user's own waits under Bombo's practice project)
            .onReceive(HelperRouter.shared.requests) { r in
                if practice == HelperAnchors.shared.practice { helperGo(r) }
            }
            // back from Bombo's practice project, which drew with the same shared stores
            .onReceive(NotificationCenter.default.publisher(for: HelperSandbox.ended)) { _ in
                if !practice { model.retakeShared() }
            }
    }

    /// On top of everything: the touch lock while a clip edge is held, and the popups for typing a length
    /// (kept apart so the compiler can check the body quickly).
    private func touchLayers<V: View>(_ v: V) -> some View {
        v
        .overlay { edgeLock }
        .overlay {
            if let p = model.preciseTrim {
                PreciseTrimPopup(model: model, state: p)
            } else if model.captionTrackPick != nil {
                CaptionTrackPicker(model: model)
            } else if let w = model.speechWait {
                SpeechWaitCard(model: model, wait: w)
            } else if let p = model.lengthPrompt {
                LengthPopup(prompt: p) { model.lengthPrompt = nil }.id(p.id)
            }
        }
    }

    /// Converting old camera files: the question first, then what didn't make it (kept apart so the compiler can check the body quickly).
    private func importDialogs<V: View>(_ v: V) -> some View {
        v
        .alert(String(format: loc("%lld of these are already in BOMBOCUT"), alreadyPicked?.already.count ?? 0),
               isPresented: Binding(get: { alreadyPicked != nil }, set: { if !$0 { alreadyPicked = nil } })) {
            Button("Skip them") { continueAfterAlready(skip: true) }
            Button("Use them again") { continueAfterAlready(skip: false) }
            Button("Cancel", role: .cancel) { alreadyPicked = nil }
        } message: {
            Text("You imported them before. Skip them, or use them again: nothing gets converted or copied twice.")
        }
        .alert("BOMBOCUT needs to convert your old ass files to a usable format, proceed?",
               isPresented: Binding(get: { confirmConvert != nil }, set: { if !$0 { confirmConvert = nil } })) {
            Button("Proceed") {
                let files = confirmConvert ?? []
                confirmConvert = nil
                Task { await importPickedFiles(files) }
            }
            Button("Cancel", role: .cancel) { confirmConvert = nil }
        } message: {
            Text("It can take a little while. Your original files stay as they are.")
        }
        .alert("Not everything came in", isPresented: Binding(get: { importProblems != nil }, set: { if !$0 { importProblems = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(importProblems ?? "") }
    }

    /// Picking, importing and editing sound (kept apart so the compiler can check the body quickly).
    private func audioHandlers<V: View>(_ v: V) -> some View {
        clipHandlers(v)
        .onChange(of: model.openAudioPanel) { _, open in
            if open { model.openAudioPanel = false; sheet = .audio }
        }
        .onChange(of: model.selectedAudioID) { old, id in
            if id == nil && (sheet == .audio || ((sheet == .speech || sheet == .audioFX) && old != nil)) { sheet = nil }
        }
        .fileImporter(isPresented: $showAudioFiles, allowedContentTypes: importTypes,
                      allowsMultipleSelection: filesForClips || filesForLUTs) { result in
            filesPicked(result)
        }
        .onChange(of: model.requestSRTImport) { _, mode in
            guard let mode else { return }
            model.requestSRTImport = nil
            model.pause()
            filesForClips = false
            filesForLUTs = false
            filesForSRT = mode
            showAudioFiles = true
        }
        .onChange(of: model.requestLUTImport) { _, on in
            guard on else { return }
            model.requestLUTImport = false
            model.pause()
            filesForClips = false
            filesForLUTs = true
            filesForSRT = nil
            showAudioFiles = true
        }
        .sheet(isPresented: $showRobo) { RoboSongSheet(model: model) }
        .fullScreenCover(isPresented: $showLibrary) { SoundLibrarySheet(model: model) }
        .sheet(isPresented: $showStickers) { StickerSheet(model: model) }
        .photosPicker(isPresented: $showAudioVideo, selection: $audioVideoItem, matching: .videos, preferredItemEncoding: .current)
        .onChange(of: audioVideoItem) { _, item in
            guard let item else { return }
            audioVideoItem = nil
            Task {
                model.audioBusy = true
                if let m = try? await item.loadTransferable(type: ImportedMovie.self) {
                    await model.addAudioFromVideo(m.url)
                } else {
                    model.audioBusy = false
                }
            }
        }
        .alert("Audio", isPresented: Binding(get: { model.audioError != nil }, set: { if !$0 { model.audioError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.audioError ?? "") }
    }

    private func clipHandlers<V: View>(_ v: V) -> some View {
        v
        .onChange(of: model.trackPick) { _, on in
            if on { sheet = .trackPick } else if sheet == .trackPick, !model.trackingLive { sheet = nil }
        }
        // while it tracks, the picking panel stays and shows how it goes
        .onChange(of: model.trackingLive) { _, on in
            if !on, sheet == .trackPick, !model.trackPick { sheet = nil }
        }
        .onChange(of: model.selectedStackID) { _, id in stackDeselected(id) }
        .onChange(of: model.openTransitionPanel) { _, open in
            if open { model.openTransitionPanel = false; sheet = .animation }
        }
        .onChange(of: model.requestedPanel) { _, p in
            if let p { model.requestedPanel = nil; sheet = p }
        }
        .onChange(of: model.openVolumePanel) { _, open in
            if open { model.openVolumePanel = false; sheet = .volume }
        }
        .onChange(of: model.openAddClips) { _, open in
            if open { model.openAddClips = false; showAddClips = true }
        }
        .fullScreenCover(isPresented: $showAddClips) {
            MediaPicker(used: Set(model.project.clips.compactMap(\.asset))) { assets in
                Task { await add(assets) }
            } fallback: { systemAddClips = true }
        }
        .fullScreenCover(isPresented: $pickOverlay) {
            MediaPicker(limit: 1, title: "Overlay") { assets in
                if let a = assets.first { Task { await addOverlay(a) } }
            } fallback: { systemOverlay = true }
        }
        .photosPicker(isPresented: $systemOverlay, selection: $overlayItems, maxSelectionCount: 1,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .photosPicker(isPresented: $systemAddClips, selection: $addItems, maxSelectionCount: 50, selectionBehavior: .ordered,
                      matching: .any(of: [.videos, .images]), preferredItemEncoding: .current)
        .confirmationDialog("Delete", isPresented: $confirmRemoveCaptions, titleVisibility: .visible) {
            if model.tappedCaption != nil {
                Button("Delete one line", role: .destructive) { model.deleteTappedCue() }
            }
            Button("Delete the whole track", role: .destructive) {
                model.captionsSelected = false
                model.setCaptions(nil)
            }
        }
    }

    /// The Stack's panels close with it (a clip selected instead keeps its own).
    private func stackDeselected(_ id: UUID?) {
        guard id == nil, model.selectedIndex == nil, model.selectedOverlayIndex == nil, let s = sheet else { return }
        if [EditorSheet.adjust, .filters, .crop, .autoZoom, .volume, .fx, .audioFX].contains(s) { sheet = nil }
    }

    /// A panel opened, closed or changed: what the model needs to know about it.
    private func sheetChanged(_ s: EditorSheet?) {
        if s != .animation { model.cutDurationEnded(); model.transitionCut = nil; model.transitionEdge = nil }
        model.previewScrubs = s != nil && s != .export
        model.trackPanelOpen = s == .track
        model.pinPanelOpen = s == .overlayTrack
        model.areaPanelOpen = s == .adjustArea
        model.maskPanelOpen = s == .mask
        model.keyPanelOpen = s == .chromaKey
        model.autoZoomPanelOpen = s == .autoZoom
        model.audioFXPanelOpen = s == .audioFX
        model.transformPanelOpen = s == .crop
        model.opacityPanelOpen = s == .adjust
        if s != .overlay { model.blendTabOpen = false }
        if s != .easing { model.easingGroup = nil; easingFrom = nil }
        // closed while it tracks: the X there is Cancel
        if s == nil, model.trackingLive, model.analysis != nil { model.cancelAnalysis() }
        // the picking panel swiped away: picking ends
        if s != .trackPick && model.trackPick { model.cancelTrackPick() }
        if s != .mask && model.maskPaint { model.finishPaint() }
        if s != nil && s != .export { model.panelOpened() } else { model.panelClosed() }
        // closing the captions panel leaves the generate page (unless clips are being picked for it)
        if s == nil && model.pick == nil { model.captionsGenerator = false; model.captionsNewTrack = false }
        if s != .captions { model.closeClipCaptions() }
        // a color being picked belongs to the panel that asked for it
        if model.eyedropper != nil { model.finishEyedropper(nil) }
    }

    /// The Helper opens a screen a guide needs, like its button does (never an edit).
    private func helperGo(_ r: HelperGo) {
        switch r {
        case .home:
            onClose()
        case .export:
            guard !model.project.clips.isEmpty else { return }
            model.pause(); sheet = .export
        case .panel(let name, let tool):
            // only while its tool is in the bar (the right thing is selected)
            guard let s = EditorSheet(rawValue: name), HelperAnchors.shared.rect(HelperAnchor.tool(tool)) != nil else { return }
            model.pause()
            if s == .fx || s == .crop { model.playheadIntoSelected() }
            sheet = s
        case .closePanel:
            if sheet != .export { sheet = nil }
        default:
            break
        }
    }

    private var editor: some View {
        ZStack {
            VStack(spacing: 0) {
                // a panel open: no top bar, the picture gets that room
                if sheet == nil || sheet == .export { topBar.transition(.move(edge: .top).combined(with: .opacity)) }
                PreviewArea(model: model)
                    .helperAnchor(HelperAnchor.editorPreview)
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .background { panelDismissArea }
                // an open panel covers the bottom: shrink the preview so it stays fully visible above it
                Color.clear.frame(height: previewLift)
                VStack(spacing: 0) {
                    // picking a subject: only the picture and the clips to scrub through stay alive
                    transport
                        .opacity(model.trackPick ? 0.2 : 1)
                        .allowsHitTesting(!model.trackPick)
                    let lanes = LaneLayout(model.project, pro: pro, liveTake: model.voiceover?.recording == true, newCaption: model.captionGhostLane)
                    TimelineView(model: model)
                        .frame(height: lanes.total)
                        .helperAnchor(HelperAnchor.editorTimeline)
                        .overlay(alignment: .topLeading) {
                            addIsland(lanes)
                                .helperAnchor(HelperAnchor.editorAdd)
                                .opacity(model.trackPick || cropKeysShown ? 0 : 1)
                                .allowsHitTesting(!model.trackPick && !cropKeysShown)
                        }
                        // folded Crop panel: the timeline is only to look at and scrub
                        .overlay { if cropKeysShown { TimelineViewOnly(model: model) } }
                    toolbar
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bottomHeight = $0 }
            }
            .animation(.easeOut(duration: 0.25), value: previewLift)
            .background(Theme.bg.ignoresSafeArea())
            .ignoresSafeArea(.keyboard)

            if let vo = model.voiceover, vo.busy {
                PlayheadReader(clock: model.clock) { now in VoiceoverStatusView(state: vo, now: now) }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 70)
                    .transition(.opacity)
                    .zIndex(9)
            }

            if let t = model.toast {
                EditorToastView(toast: t)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 70)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .zIndex(9)
            }

            if model.fullscreen {
                FullscreenPlayer(model: model)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            // a Files picker's search field brings up a keyboard too: shrinking the panel for it closed the picker
            guard !FilesPicker.open, !showAudioFiles else { return }
            guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let covered = Device.keyboardOverlap(f)
            withAnimation(.easeOut(duration: 0.25)) { keyboard = covered }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { keyboard = 0 }
        }
        .statusBarHidden(model.fullscreen)
        .persistentSystemOverlays(model.fullscreen ? .hidden : .automatic)
        .onDisappear { model.tearDown() }
        .task { await demoSetup() }
        .sheet(item: exportBinding) { _ in
            ExportSheet(project: model.project).presentationDetents([.large])
        }
        .overlay(alignment: .bottom) { panelLayer }
        .animation(.spring(duration: 0.32, bounce: 0.08), value: sheet)
        .onChange(of: sheet) { _, s in panelScroll = ScrollPosition(edge: .top); sheetChanged(s) }
        .onChange(of: model.cropPanelOpen) { _, open in if !open { cropKeys = false } }
        .onChange(of: model.openCaptions) { _, open in
            if open { model.openCaptions = false; sheet = .captions }
        }
        .onChange(of: model.openStabilizeSheet) { _, open in
            if open { model.openStabilizeSheet = false; sheet = .stabilize }
        }
        .onChange(of: model.openTrackSheet) { _, open in
            if open { model.openTrackSheet = false; openTrack() }
        }
        .onChange(of: model.openOverlayPanel) { _, open in
            if open { model.openOverlayPanel = false; sheet = .overlay }
        }
        .onChange(of: model.selectedOverlayID) { _, id in
            if id == nil && sheet == .overlay { sheet = nil }
            // the overlay's Adjust / Mask panel closes with it (a clip selected instead keeps its own)
            if id == nil && model.selectedIndex == nil && (sheet == .adjust || sheet == .mask || sheet == .chromaKey || sheet == .crop || sheet == .fx) { sheet = nil }
            if id == nil && sheet == .overlayTrack && !model.trackPick { sheet = nil }
            // an adjustment layer's Area panel (iOS 1.5.2 28): only while one is selected
            if sheet == .adjustArea && model.selectedAdjustmentIndex == nil { sheet = nil }
            if sheet == .gifReplace && model.gifLayer == nil { sheet = nil }
        }
        .onChange(of: overlayItems) { _, items in
            guard let item = items.first else { return }
            overlayItems = []
            Task { await addOverlay(item) }
        }
        .onChange(of: addItems) { _, items in
            guard !items.isEmpty else { return }
            addItems = []
            Task { await add(items) }
        }
        .overlay {
            if let work {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    WorkStepsView(work: work)
                }
            } else if adding || model.audioBusy {
                ProgressView(model.audioBusy ? loc("Getting the sound…") : convertStatus ?? loc("Checking the files…"))
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        // the LOG question over everything, the import card included (iOS 1.5.2 31)
        .logAsk(logAsk)
        .alert("Rename project", isPresented: $renaming) {
            TextField("Name", text: $renameText)
            Button("Save") { model.rename(renameText) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// A clip or layer edge held (trim or roll): nothing else on the screen takes touches until it is let go. A
    /// second tap anywhere while trimming (not rolling) opens the precise trim popup.
    @ViewBuilder
    private var edgeLock: some View {
        if model.edgeHeld {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.openPreciseTrim() }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { onClose() } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 40, height: 40)
            }
            .helperAnchor(HelperAnchor.editorBack)
            if let pill = statusPill {
                pill
            }
            Spacer()
            // the apps' layouts are for vertical videos only
            // first pick of the free room (before the spacer), so the full label shows whenever it fits
            if pro && SafeZone.fits(aspect: model.project.canvas.aspect) { safeZoneMenu.layoutPriority(1) }
            if pro { guidesMenu }
            HelperButton(anchor: HelperAnchor.editorHelp) { model.pause() }
            // picking a captions track: Export dims, so the lime check on the card is the one thing to tap
            let dim = model.captionTrackPick != nil
            Button { model.pause(); sheet = .export } label: {
                Text("Export")
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(dim ? Theme.muted : .black)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(dim ? Theme.panel2 : Theme.accent, in: Capsule())
            }
            .disabled(model.project.clips.isEmpty)
            .helperAnchor(HelperAnchor.editorExport)
            .padding(.leading, 4)
        }
        .tint(.white)
        .padding(.horizontal, 8)
        .frame(height: 50)
    }

    /// Opens the social layout panel; shows which app's layout is on.
    private var safeZoneMenu: some View {
        let on = safeZoneAlways && safeZone != .off
        // a narrow screen with a status pill: just the icon, so Export always stays in view
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.dashed")
                Text(loc(on ? safeZone.short : "Socials overlay")).lineLimit(1)
            }
            .fixedSize()
            Image(systemName: "rectangle.dashed")
        }
        .font(.footnote.weight(.bold))
        .foregroundStyle(on ? .black : .white.opacity(0.85))
        .padding(.horizontal, 11).frame(height: 28)
        .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        .contentShape(Capsule())
        // tap: the layout panel; hold: switch the layout on / off right here
        .onTapGesture { model.pause(); sheet = sheet == .layout ? nil : .layout }
        .onLongPressGesture(minimumDuration: 0.22) {
            if safeZone == .off { safeZone = .reels }
            safeZoneAlways.toggle()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    /// Opens the Guides panel (thirds, center, frames for other shapes); lime while guides are on.
    private var guidesMenu: some View {
        let on = guidesOn
        return Image(systemName: "squareshape.split.3x3")
            .font(.footnote.weight(.bold))
            .foregroundStyle(on ? .black : .white.opacity(0.85))
            .frame(width: 34, height: 28)
            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
            .contentShape(Capsule())
            .accessibilityLabel(loc("Guides"))
            .accessibilityAddTraits(.isButton)
            // tap: the panel; hold: guides on / off right here
            .onTapGesture { model.pause(); sheet = sheet == .guides ? nil : .guides }
            .onLongPressGesture(minimumDuration: 0.22) {
                guidesOn.toggle()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
    }

    /// Top-left status while captions are prepared in the background (you can keep editing).
    private var statusPill: AnyView? {
        if let f = model.reversing {
            // just the icon and the percent; tap still stops it
            return AnyView(pillView(icon: "backward.fill", text: "\(Int(f * 100)) %", progress: f, tint: Theme.accent,
                                    bar: false) { model.cancelReverse() })
        }
        if let job = model.captionJob {
            if job.phase == .loadingModel && job.error == nil && speechStatus.warming {
                return AnyView(warmPill)
            }
            if let e = job.error {
                return AnyView(pillView(icon: "exclamationmark.triangle.fill", text: e, progress: nil, tint: .red) {
                    model.dismissCaptionJob()
                    sheet = .captions
                })
            }
            let (text, f): (String, Double?) = {
                switch job.phase {
                case .downloading(let f): return ("Downloading voice model", f)
                case .preparingAudio: return ("Reading audio", nil)
                case .loadingModel: return ("Setting up voice model", nil)
                case .listening(let f): return (String(format: loc("Captions %lld %%"), Int(f * 100)), f)
                }
            }()
            return AnyView(pillView(icon: "waveform", text: text, progress: f, tint: Theme.accent) { sheet = .captions })
        }
        if model.captionsReady {
            return AnyView(pillView(icon: "checkmark.circle.fill", text: "Captions ready", progress: nil, tint: Theme.accent, done: true) {
                model.captionsReady = false
                sheet = .captions
            })
        }
        // background loading only; a failure there stays quiet (it is reported if you generate captions)
        if speechStatus.warming {
            return AnyView(warmPill)
        }
        return nil
    }

    /// Voice model loading: which part, how long so far, a bar that only moves with real progress.
    private var warmPill: some View {
        SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let st = speechStatus
            let secs = Int(ctx.date.timeIntervalSince(st.started))
            let clock = String(format: "%d:%02d", secs / 60, secs % 60)
            if let e = st.error {
                pillView(icon: "arrow.clockwise", text: "Voice model failed. Tap to retry", progress: nil, tint: .red) {
                    if let u = SpeechEngine.preferredFolder { SpeechEngine.retry(u) }
                    _ = e
                }
            } else if st.looksStuck(now: ctx.date) {
                pillView(icon: "arrow.clockwise", text: String(format: loc("Taking long (%@). Tap to restart"), clock), progress: nil, tint: .orange) {
                    if let u = SpeechEngine.preferredFolder { SpeechEngine.retry(u) }
                }
            } else {
                let label = st.firstTime
                    ? String(format: loc("Preparing voice model · %@"), clock)
                    : "Loading voice model"
                pillView(icon: "waveform", text: label, progress: st.fraction(now: ctx.date), tint: Theme.accent) {}
            }
        }
    }

    private func pillView(icon: String, text: String, progress: Double?, tint: Color, done: Bool = false, bar: Bool = true,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if progress == nil && !done && tint != .red {
                        ProgressView().controlSize(.mini).tint(tint)
                    } else {
                        Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(tint)
                    }
                    Text(loc(text)).font(.caption.weight(.bold)).lineLimit(1)
                }
                if let progress, bar {
                    ProgressView(value: progress).tint(tint).frame(width: 120)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    /// Track: straight to picking the subject on the player when there is no tracking yet, the Track panel when
    /// there is.
    private func openTrack() {
        model.pause()
        model.playheadIntoSelected()
        if model.editedTracking != nil { sheet = .track } else { model.startTrackPick() }
    }

    // MARK: Transport

    private var transport: some View {
        // play and the keyframe on the left, the time in the middle, undo / redo and fullscreen on the right
        HStack(spacing: 0) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 40)
            }
            .tint(.white)
            .disabled(model.project.clips.isEmpty)
            .helperAnchor(HelperAnchor.editorPlay)
            if model.showsRangeButtons {
                // export part of the timeline: nothing selected, so the keyframe buttons' spot is free
                RangeButtons(model: model)
            } else if pro {
                keyframeButton.frame(width: 40)
                // easing between keyframes: a slide-up panel
                if model.selectedOverlayIndex != nil || model.selectedIndex != nil || model.selectedStackIndex != nil {
                    Button {
                        // over a folded Crop panel: about the crop's keyframes, like its own Easing button
                        if let s = sheet, s == .crop || s == .adjust || s == .overlay { openEasing(from: s) } else { model.pause(); sheet = .easing }
                    } label: {
                        Image(systemName: "point.bottomleft.forward.to.point.topright.scurvepath")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(sheet == .easing ? Theme.accent : .white.opacity(model.canEase ? 1 : 0.4))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("Easing"))
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                // undo / redo in the same outlined group as In / Out
                HStack(spacing: 0) {
                    Button { model.undo() } label: {
                        Image(systemName: "arrow.uturn.backward").font(.body.weight(.semibold))
                            .frame(width: 32, height: OutlinedGroup.height).contentShape(Rectangle())
                    }
                    .disabled(!model.canUndo)
                    Button { model.redo() } label: {
                        Image(systemName: "arrow.uturn.forward").font(.body.weight(.semibold))
                            .frame(width: 32, height: OutlinedGroup.height).contentShape(Rectangle())
                    }
                    .disabled(!model.canRedo)
                }
                .outlinedGroup()
                .padding(.trailing, 2)
                .helperAnchor(HelperAnchor.editorUndo)
                Button { withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = true } } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 40)
                }
                .disabled(model.project.clips.isEmpty)
            }
            .tint(.white)
        }
        .overlay {
            // the time sits here, under the video (nothing is drawn over the picture)
            HStack(spacing: 4) {
                PlayheadReader(clock: model.clock) { now in Text(Fmt.time(now)).foregroundStyle(.white) }
                Text(verbatim: "/ " + Fmt.time(model.duration)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .fixedSize()
            .allowsHitTesting(false)
        }
        .font(.caption2.monospacedDigit().weight(.semibold))
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    /// Tap: add / remove a keyframe at the playhead (easing has its own button next to it).
    private var keyframeButton: some View {
        // lights up as the playhead passes a keyframe while playing (the time is on `model.clock`)
        PlayheadReader(clock: model.clock) { _ in keyframeButtonNow }
    }

    @ViewBuilder
    private var keyframeButtonNow: some View {
        if let o = model.selectedOverlayIndex {
            KeyframeButton(here: model.overlayKeyAtPlayhead != nil, count: model.project.overlays[o].keyframes.of(model.keyGroup).count) { model.toggleOverlayKey() }
        } else if let k = model.selectedStackIndex {
            KeyframeButton(here: model.stackKeyAtPlayhead(k) != nil, count: model.project.stacks[k].keyframes.of(model.keyGroup).count) { model.toggleStackKey(k) }
        } else if let i = model.selectedIndex {
            KeyframeButton(here: model.keyframeAtPlayhead(i) != nil, count: model.project.clips[i].keyframes.of(model.keyGroup).count) { model.toggleKeyframe() }
        }
    }

    // MARK: Toolbar

    /// Something on the timeline is selected: the check on the right finishes editing it.
    private var finishSelection: (() -> Void)? {
        if model.pick != nil || model.slip != nil || model.voiceover != nil { return nil }
        if model.selectedStackIndex != nil { return { model.selectStack(nil) } }
        if model.selectedAudioIndex != nil { return { model.selectAudio(nil) } }
        if model.selectedOverlayIndex != nil { return { model.selectOverlay(nil) } }
        if model.captionsSelected, model.project.captions != nil { return { model.captionsSelected = false } }
        if model.selectedIndex != nil || model.selectedGap != nil { return { model.selectedClipID = nil } }
        return nil
    }

    /// Something on the timeline is selected: the pinned button on the right deletes it (a clip, a Stack, a text,
    /// picture or video, a sound, the captions). Picking and slipping keep the check.
    private var pinnedDelete: (() -> Void)? {
        if model.pick != nil || model.slip != nil { return nil }
        if model.selectedStackIndex != nil { return { model.deleteSelectedStack() } }
        if model.selectedAudioIndex != nil { return { model.deleteAudio() } }
        if model.selectedOverlayIndex != nil { return { model.deleteOverlay() } }
        if model.captionsSelected, model.project.captions != nil { return { confirmRemoveCaptions = true } }
        if model.selectedIndex != nil || model.canCloseGap { return { model.deleteSelected() } }
        return nil
    }

    private var toolbar: some View {
        let new = NewToolSpot.arrow(newTools)
        return HStack(spacing: 0) {
            toolScroller
                .onPreferenceChange(NewToolSpots.self) { newTools = $0 }
                .helperAnchor(HelperAnchor.editorTools)
            // a new tool further along the bar: a place of its own, so it covers neither a tool nor the bin
            if let new {
                NewToolArrow { HelperRouter.shared.reveal(HelperAnchor.tool(new)) }
                    .padding(.leading, 6)
                    .padding(.trailing, 8)
                    .background(alignment: .leading) { toolFade }
                    .transition(.opacity)
            }
            if model.pick == nil, model.slip == nil, model.voiceover == nil, finishSelection == nil, clipboard.hasContent {
                PasteControl { providers in paste(providers) }
                    .frame(width: 44, height: 44)
                    .padding(.leading, 6)
                    .padding(.trailing, 14)
                    .background(alignment: .leading) { if new == nil { toolFade } }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let finish = finishSelection {
                Group {
                    if let delete = pinnedDelete {
                        DoneCheck(icon: "trash", fill: Color(red: 0.95, green: 0.27, blue: 0.25), ink: .white,
                                  label: "Delete", anchor: HelperAnchor.editorDelete, action: delete)
                    } else {
                        DoneCheck(action: finish)
                    }
                }
                    .background(alignment: .leading) { if new == nil { toolFade } }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(height: ToolBarSize.height)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .animation(.easeOut(duration: 0.15), value: model.selectedClipID)
        .animation(.easeOut(duration: 0.15), value: finishSelection == nil)
        .animation(.easeOut(duration: 0.15), value: clipboard.hasContent)
        .animation(.easeOut(duration: 0.15), value: new)
    }

    /// The tools scroll under a soft edge left of a pinned button.
    private var toolFade: some View {
        LinearGradient(colors: [Theme.panel.opacity(0), Theme.panel], startPoint: .leading, endPoint: .trailing)
            .frame(width: ToolBarSize.fade, height: ToolBarSize.height)
            .offset(x: -ToolBarSize.fade)
            .allowsHitTesting(false)
    }

    /// Paste button: each clipboard item lands at the playhead as a text, picture or video overlay.
    private func paste(_ providers: [NSItemProvider]) {
        model.pause()
        Task {
            adding = true
            defer { adding = false }
            for p in providers {
                switch await Pasted.load(p) {
                case .text(let t): model.addText(t)
                case .image(let url): await model.addMediaOverlay(url: url, isVideo: false)
                case .video(let url): await addVideoLayer(url)
                case nil: break
                }
            }
        }
    }

    /// One part of the overlay panel (each has its own toolbar button).
    private func openOverlay(_ tab: OverlaySheet.Tab) {
        model.pause()
        model.overlayTab = tab.rawValue
        sheet = .overlay
    }

    private var toolScroller: some View {
            // Every device: tools sorted into their color groups (`ToolGroups.swift`, Krystof 2026-12-05), the
            // Mac also draws a faint line between groups. Not the voiceover, slip and pick bars, own small rows.
            // Split of what's selected stays on the left, the others go under it (Krystof 2026-12-25).
            ToolRow(kind: smallBar == nil ? toolbarKind : nil, memory: toolMemory,
                    grouped: model.voiceover == nil && model.slip == nil && model.pick == nil, lines: Device.mac,
                    pinned: toolbarKind == "none" ? nil : "Split") {
                if let vo = model.voiceover {
                    VoiceoverBar(model: model, state: vo)
                } else if model.slip != nil {
                    slipBar
                } else if let pk = model.pick {
                    pickBar(pk)
                } else if let ai = model.selectedAudioIndex {
                    soundTools(model.project.audio[ai])
                } else if model.selectedOverlayIndex.map({ model.project.overlays[$0].isAdjustment }) == true {
                    adjustmentTools
                } else if let oi = model.selectedOverlayIndex {
                    let o = model.project.overlays[oi]
                    ToolButton(icon: "scissors", label: "Split") { model.splitOverlay() }
                    // another GIF in its place, everything set on it stays (iOS 1.6 10)
                    if o.isGif {
                        ToolButton(icon: "arrow.triangle.2.circlepath", label: "Replace") { model.pause(); sheet = .gifReplace }
                    }
                    if o.isText {
                        ToolButton(icon: "text.cursor", label: "Edit") { openOverlay(.text) }
                    }
                    if o.kind.isSticker {
                        ToolButton(icon: "paintpalette", label: "Color") { openOverlay(.style) }
                    }
                    ToolButton(icon: "arrow.left.and.right.square", label: "Transition") { openOverlay(.animation) }
                    ToolButton(icon: "square.on.square.intersection.dashed", label: "Composite") { openOverlay(.blend) }
                    if o.kind.isVideo {
                        ToolButton(icon: o.volume < 0.01 ? "speaker.slash" : "speaker.wave.2", label: "Volume") {
                            model.pause(); sheet = .volume
                        }
                        if o.hasSound {
                            audioFXButton
                        }
                        ToolButton(icon: "speedometer", label: "Speed") { openOverlay(.speed) }
                        if model.canSlip {
                            ToolButton(icon: "arrow.left.and.line.vertical.and.arrow.right", label: "Slip") {
                                sheet = nil; model.startSlip()
                            }
                        }
                    }
                    if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
                    if o.isMedia {
                        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
                    }
                    // Effects on texts, pictures and videos too (iOS 1.4.1)
                    ToolButton(icon: "wand.and.rays", label: "Effects", on: o.fx != nil) {
                        model.pause(); sheet = .fx
                    }
                    if o.isMedia {
                        ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
                    }
                    if !o.isAdjustment {
                        ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
                    }
                    // AutoZoom on layers too, like on a clip (iOS 1.5 26)
                    if pro && !o.isAdjustment {
                        ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom", on: o.autoZoom != nil) {
                            model.pause(); sheet = .autoZoom
                        }
                    }
                    if pro && o.isMedia {
                        ToolButton(icon: "person.crop.rectangle", label: "Mask") { model.pause(); sheet = .mask }
                        ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", on: model.editedKey != nil) {
                            model.pause(); sheet = .chromaKey
                        }
                    }
                    if pro {
                        ToolButton(icon: "scope", label: "Track") { model.pause(); sheet = .overlayTrack }
                    }
                    // a picture, video or GIF over the whole frame, like Fill on a clip (iOS 1.5 26)
                    if o.isMedia && (!o.kind.isSticker || o.kind.isSolid) {
                        ToolButton(icon: "arrow.up.left.and.arrow.down.right", label: "Fill") { model.fillOverlay() }
                    }
                    ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateOverlay() }
                    disableButton
                } else if model.captionsSelected, model.project.captions != nil {
                    ToolButton(icon: "scissors", label: "Split") { model.splitCaption() }
                        .disabled(!model.canSplitCaption)
                    // greyed out where no line fits, so it follows the playhead
                    PlayheadReader(clock: model.clock) { _ in
                        ToolButton(icon: "plus", label: "Add") { model.addCaption() }
                            .accessibilityLabel(loc("Add caption"))
                            .disabled(!model.canAddCaption)
                    }
                    ToolButton(icon: "arrow.triangle.merge", label: "Merge",
                               on: model.mergePick != nil) { model.mergeCaption() }
                        .disabled(!model.canMergeCaption)
                    ToolButton(icon: "text.cursor", label: "Edit text") {
                        model.pause(); model.captionTab = 0; model.captionFocus = model.captionLineForEditing; sheet = .captions
                    }
                    ToolButton(icon: "paintbrush", label: "Style") { model.pause(); model.captionTab = 1; sheet = .captions }
                    ToolButton(icon: "character.bubble", label: "Translate") { model.pause(); model.captionTab = 3; sheet = .captions }
                    ToolButton(icon: "square.grid.2x2", label: "Presets") { model.pause(); model.captionTab = 4; sheet = .captions }
                    ToolButton(icon: "arrow.clockwise", label: "Regenerate") {
                        model.pause(); model.captionsGenerator = true; sheet = .captions
                    }
                    CaptionImportButton(model: model)
                    CaptionExportButton(model: model)
                    if model.captionsMoved {
                        ToolButton(icon: "arrow.counterclockwise", label: "Reset") { model.resetCaptionPlacement() }
                    }
                    disableButton
                } else if let k = model.selectedStackIndex {
                    if model.project.stacks[k].isLayersOnly {
                        layerStackTools(model.project.stacks[k])
                    } else {
                        stackTools(model.project.stacks[k])
                    }
                } else if model.selectedGap != nil {
                    gapTools
                } else if let i = model.selectedIndex {
                    let clip = model.project.clips[i]
                    if let st = model.project.stack(of: clip.id) {
                        // a clip inside an open Stack: close it again from here
                        ToolButton(icon: "square.stack.3d.up.fill", label: "Close group") { model.toggleStackOpen(st.id) }
                    }
                    ToolButton(icon: "scissors", label: "Split") { model.split() }
                    // Captions right after Split (Krystof 2026-12-03): the tool he reaches for most after cutting
                    if !clip.still {
                        ToolButton(icon: "captions.bubble", label: "Captions") { model.openClipCaptions() }
                    }
                    if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
                    ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
                    ToolButton(icon: "wand.and.rays", label: "Effects", on: clip.fx != nil) {
                        model.pause(); model.playheadIntoSelected(); sheet = .fx
                    }
                    if clip.stack != nil {
                        ToolButton(icon: "square.stack.3d.up.slash", label: "Ungroup") { model.unstackSelected() }
                    }
                    // (into a Stack: only through the Stack's Layers, Krystof 2026-12-22)
                    ToolButton(icon: "speedometer", label: "Speed") { model.pause(); sheet = .speed }
                    if model.canSlip {
                        ToolButton(icon: "arrow.left.and.line.vertical.and.arrow.right", label: "Slip") { sheet = nil; model.startSlip() }
                    }
                    ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
                    ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
                    if pro { ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom") { model.pause(); sheet = .autoZoom } }
                    if pro {
                        ToolButton(icon: "scope", label: "Track") { openTrack() }
                        ToolButton(icon: "person.crop.rectangle", label: "Mask") { model.pause(); sheet = .mask }
                        ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", on: model.editedKey != nil) {
                            model.pause(); model.playheadIntoSelected(); sheet = .chromaKey
                        }
                        if !clip.still {
                            ToolButton(icon: "gyroscope", label: "Stabilize") { model.pause(); sheet = .stabilize }
                            ToolButton(icon: "wind", label: "Motion blur") { model.pause(); sheet = .motionBlur }
                        }
                    }
                    if pro { ToolButton(icon: "arrow.left.and.right.square", label: "Transition") { model.openTransitionForSelection() } }
                    if !clip.still {
                        ToolButton(icon: "snowflake", label: "Freeze") { model.freezeFrame() }
                            .opacity(model.freezing ? 0.4 : 1)
                        ToolButton(icon: clip.reversed == nil ? "backward" : "backward.fill",
                                   label: clip.reversed == nil ? "Reverse" : "Forward") { model.reverseSelected() }
                            .opacity(model.reversing != nil ? 0.4 : 1)
                    }
                    ToolButton(icon: "arrow.up.left.and.arrow.down.right", label: "Fill") { model.fitClip(fill: true) }
                        .contextMenu {
                            Button("Fill all clips", systemImage: "square.stack.3d.up.fill") { model.fitAll(fill: true) }
                            Button("Fit all clips", systemImage: "square.stack.3d.up") { model.fitAll(fill: false) }
                        }
                    if !clip.transform.isIdentity {
                        ToolButton(icon: "arrow.counterclockwise", label: "Reset") { model.resetTransform() }
                    }
                    ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateSelected() }
                    if pro {
                        ToolButton(icon: "square.on.square.dashed", label: "Copy as overlay") { model.copyClipAsOverlay() }
                    }
                    if pro && !clip.still {
                        ToolButton(icon: "waveform.badge.plus", label: "Sound from video") {
                            model.pause()
                            Task { await model.extractClipAudio() }
                        }
                    }
                    if !clip.still {
                        ToolButton(icon: "person.wave.2", label: "Speech") { model.pause(); sheet = .speech }
                        audioFXButton
                        ToolButton(icon: "speaker.wave.2", label: "Volume") { sheet = .volume }
                        ToolButton(icon: "waveform.path.badge.minus", label: "Remove silence") { model.pause(); sheet = .silence }
                    }
                    disableButton
                } else {
                    // nothing selected: everything under the playhead (not the captions).
                    // Adding clips lives on the timeline's big + only.
                    ToolButton(icon: "scissors", label: "Split") { model.splitAll() }
                    if pro {
                        ToolButton(icon: ToolLabel.adjustmentLayer, label: "Adjustment") {
                            model.pause(); model.addAdjustment(); sheet = .adjust
                        }
                    }
                    ToolButton(icon: "textformat", label: "Text") { model.pause(); model.addText() }
                    if pro && model.project.stackableCount > 1 {
                        ToolButton(icon: "square.stack.3d.up", label: "Group") { sheet = nil; model.startStackPick() }
                    }
                    if pro {
                        ToolButton(icon: "square.on.square", label: "Overlay") { model.pause(); pickOverlay = true }
                    }
                    ToolButton(icon: "face.smiling", label: "GIFs") { model.pause(); showStickers = true }
                    // Krystof 2026-12-03: "Add sound" (a note with a plus) and "Sound library" (a note in a folder)
                    Menu { addSoundItems } label: {
                        ToolLabel(icon: ToolLabel.addSound, label: "Add sound")
                    }
                    .toolGroup("Add sound")
                    if SoundLibraryFeature.on {
                        ToolButton(icon: ToolLabel.soundLibrary, label: "Sound library") { model.pause(); showLibrary = true }
                    }
                    if !model.project.clips.isEmpty {
                        ToolButton(icon: "mic.fill", label: "Voiceover") { sheet = nil; model.openVoiceover() }
                        ToolButton(icon: ToolLabel.autoMix, label: "Auto Mix") { model.pause(); sheet = .autoMix }
                    }
                    ToolButton(icon: "metronome", label: "BPM", on: model.project.tempo?.on == true) {
                        model.pause(); sheet = .beats
                    }
                    ToolButton(icon: "captions.bubble", label: "Captions") {
                        model.pause()
                        if model.project.captions == nil { sheet = .captions } else { model.startCaptionTrackPick() }
                    }
                    if model.project.hasFootage {
                        ToolButton(icon: "waveform.path.badge.minus", label: "Remove silence") { model.pause(); sheet = .silence }
                    }
                    ToolButton(icon: "aspectratio", label: "Aspect") { sheet = .canvas }
                    ToolButton(icon: "square.fill.on.square", label: "Background") { sheet = .background }
                }
            }
            // another kind of thing: a bar of its own, where that one was left. From a clip straight to another clip it
            // stays where it is.
            .id(smallBar ?? toolbarKind)
            .onChange(of: toolbarKind, initial: true) { _, kind in toolMemory.selected(kind) }
    }

    /// A selected empty place on the main track (iOS 1.6 05): it closes, or something goes over it.
    @ViewBuilder
    private var gapTools: some View {
        if model.canCloseGap {
            ToolButton(icon: "arrow.right.and.line.vertical.and.arrow.left", label: "Close gap") { model.closeSelectedGap() }
        }
        ToolButton(icon: "textformat", label: "Text") { model.pause(); model.addText() }
        if pro { ToolButton(icon: "square.on.square", label: "Overlay") { model.pause(); pickOverlay = true } }
        ToolButton(icon: "face.smiling", label: "GIFs") { model.pause(); showStickers = true }
    }

    /// A selected sound on the sound lane.
    @ViewBuilder
    private func soundTools(_ a: AudioItem) -> some View {
        ToolButton(icon: "scissors", label: "Split") { model.splitAudio() }
        ToolButton(icon: "speaker.wave.2", label: "Volume") { model.pause(); sheet = .audio }
        ToolButton(icon: "waveform.path", label: "Fades",
                   on: (a.fadeIn ?? 0) > 0 || (a.fadeOut ?? 0) > 0) { model.pause(); sheet = .audio }
        ToolButton(icon: "speedometer", label: "Speed") { model.pause(); sheet = .audio }
        ToolButton(icon: "person.wave.2", label: "Speech") { model.pause(); sheet = .speech }
        audioFXButton
        ToolButton(icon: "metronome", label: "Beats", on: a.beatsOn == true) {
            model.pause(); model.setBeats(true); sheet = .beats
        }
        if model.canSlip {
            ToolButton(icon: "arrow.left.and.line.vertical.and.arrow.right", label: "Slip") { sheet = nil; model.startSlip() }
        }
        ToolButton(icon: a.reverse == nil ? "backward" : "backward.fill",
                   label: a.reverse == nil ? "Reverse" : "Forward") { model.reverseAudio() }
            .opacity(model.reversingAudio ? 0.4 : 1)
        ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateAudio() }
        disableButton
    }

    /// A selected adjustment layer: what it does to everything under it, and the layer itself.
    @ViewBuilder
    private var adjustmentTools: some View {
        ToolButton(icon: "scissors", label: "Split") { model.splitOverlay() }
        ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust }
        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
        // Effects on everything under it (iOS 1.5 24), right after Filters like on a clip
        if let o = model.selectedOverlayIndex.map({ model.project.overlays[$0] }) {
            ToolButton(icon: "wand.and.rays", label: "Effects", on: !o.fxs.isEmpty) {
                model.pause(); model.playheadIntoSelected(); sheet = .fx
            }
            // a part of the picture only, followed, keyframed (iOS 1.5.2 28)
            ToolButton(icon: o.area?.shape.icon ?? "rectangle.dashed", label: "Area",
                       on: o.area != nil) {
                model.pause(); model.playheadIntoSelected(); sheet = .adjustArea
            }
            ToolButton(icon: "scope", label: "Track", on: o.pin != nil) {
                model.pause(); model.playheadIntoSelected()
                if o.hasDrawnArea {
                    sheet = .overlayTrack
                } else {
                    // Track moves a drawn area: one is made first
                    model.setAreaShape(.rect)
                    model.showToast(loc("Place the area, then pick the point it should follow."))
                    sheet = .overlayTrack
                }
            }
        }
        ToolButton(icon: "arrow.left.and.right.square", label: "Transition") { openOverlay(.animation) }
        ToolButton(icon: "circle.lefthalf.filled", label: "Opacity") { openOverlay(.blend) }
        ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateOverlay() }
        disableButton
    }

    /// Audio FX (iOS 1.6): Autotune and the other effects on a sound, right after Speech; lit while anything is on.
    @ViewBuilder
    private var audioFXButton: some View {
        ToolButton(icon: "waveform.path.ecg", label: "Audio FX",
                   on: model.audioFXOn) { model.pause(); sheet = .audioFX }
    }

    /// Disable / Enable what's selected: it keeps its place on the timeline but shows nothing and plays nothing.
    @ViewBuilder
    private var disableButton: some View {
        if let off = model.selectionOff {
            ToolButton(icon: off ? "eye" : "eye.slash", label: off ? "Enable" : "Disable",
                       on: off) { model.toggleDisabled() }
        }
    }

    /// What kind of thing is selected, in the order the bar asks for it: each has tools of its own.
    private var toolbarKind: String {
        if model.selectedAudioIndex != nil { return "sound" }
        if let i = model.selectedOverlayIndex {
            let o = model.project.overlays[i]
            return o.isAdjustment ? "adjustment" : o.isText ? "text" : "layer"
        }
        if model.captionsSelected, model.project.captions != nil { return "captions" }
        if let k = model.selectedStackIndex { return model.project.stacks[k].isLayersOnly ? "layerStack" : "stack" }
        if model.selectedGap != nil { return "gap" }
        return model.selectedIndex != nil ? "clip" : "none"
    }

    /// The voiceover, Slip and picking have a small bar of their own for a while.
    private var smallBar: String? {
        if model.voiceover != nil { return "voiceover" }
        if model.slip != nil { return "slip" }
        return model.pick != nil ? "pick" : nil
    }

    /// Transform (2D and 3D) or Crop: the same panel, Crop on its own.
    private func openTransform(crop: Bool) {
        model.pause()
        model.playheadIntoSelected()
        if crop { model.transformTab = .crop } else if model.transformTab == .crop { model.transformTab = .transform }
        sheet = .crop
    }

    /// A selected Stack of layers only (iOS 1.5 24): what goes on its layers' picture, and the Stack itself. No
    /// tools that need clips (split, speed, freeze, captions, sound).
    @ViewBuilder
    private func layerStackTools(_ st: ClipStack) -> some View {
        ToolButton(icon: ToolLabel.openStack, label: "Open group") { model.toggleStackOpen(st.id) }
        ToolButton(icon: ToolLabel.stackLayers, label: "Layers", on: true) { sheet = nil; model.startStackLayersPick() }
        if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
        ToolButton(icon: "wand.and.rays", label: "Effects", on: !st.fxs.isEmpty) {
            model.pause(); model.playheadIntoSelected(); sheet = .fx
        }
        ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
        ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
        if pro { ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom") { model.pause(); sheet = .autoZoom } }
        if !model.stackTransformNow(st).isIdentity {
            ToolButton(icon: "arrow.counterclockwise", label: "Reset") { model.resetStackTransform() }
        }
        ToolButton(icon: "square.stack.3d.up.slash", label: "Ungroup") { model.unstackSelected() }
    }

    /// A selected Stack: what goes on top of all its clips, and the Stack itself.
    @ViewBuilder
    private func stackTools(_ st: ClipStack) -> some View {
        ToolButton(icon: ToolLabel.openStack, label: "Open group") { model.toggleStackOpen(st.id) }
        ToolButton(icon: "scissors", label: "Split") { model.splitStack() }
        ToolButton(icon: "captions.bubble", label: "Captions") { model.openClipCaptions() }
        ToolButton(icon: ToolLabel.stackLayers, label: "Layers",
                   on: !st.layerIDs.isEmpty) { sheet = nil; model.startStackLayersPick() }
        if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
        // Effects on the whole Stack (iOS 1.5 24), right after Filters like on a clip
        ToolButton(icon: "wand.and.rays", label: "Effects", on: !st.fxs.isEmpty) {
            model.pause(); model.playheadIntoSelected(); sheet = .fx
        }
        ToolButton(icon: "speedometer", label: "Speed") { model.pause(); sheet = .speed }
        ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
        ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
        if pro { ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom") { model.pause(); sheet = .autoZoom } }
        if pro {
            ToolButton(icon: "scope", label: "Track") { openTrack() }
            ToolButton(icon: "person.crop.rectangle", label: "Mask") { model.pause(); model.playheadIntoSelected(); sheet = .mask }
            ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", on: model.editedKey != nil) {
                model.pause(); model.playheadIntoSelected(); sheet = .chromaKey
            }
            ToolButton(icon: "gyroscope", label: "Stabilize") { model.pause(); sheet = .stabilize }
            ToolButton(icon: "wind", label: "Motion blur") { model.pause(); sheet = .motionBlur }
            ToolButton(icon: "arrow.left.and.right.square", label: "Transition") { model.openTransitionForSelection() }
        }
        ToolButton(icon: "snowflake", label: "Freeze") { model.freezeFrame() }
            .opacity(model.freezing ? 0.4 : 1)
        ToolButton(icon: "arrow.up.left.and.arrow.down.right", label: "Fill") { model.fitStack(fill: true) }
            .contextMenu {
                Button("Fill all clips", systemImage: "square.stack.3d.up.fill") { model.fitStack(fill: true) }
                Button("Fit all clips", systemImage: "square.stack.3d.up") { model.fitStack(fill: false) }
            }
        if !model.stackTransformNow(st).isIdentity {
            ToolButton(icon: "arrow.counterclockwise", label: "Reset") { model.resetStackTransform() }
        }
        ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateStack() }
        if pro {
            ToolButton(icon: "waveform.badge.plus", label: "Sound from video") {
                model.pause()
                Task { await model.extractStackAudio() }
            }
        }
        ToolButton(icon: "person.wave.2", label: "Speech") { model.pause(); sheet = .speech }
        audioFXButton
        ToolButton(icon: "speaker.wave.2", label: "Volume") { sheet = .volume }
        ToolButton(icon: "square.stack.3d.up.slash", label: "Ungroup") { model.unstackSelected() }
        disableButton
    }

    // MARK: Add island

    /// Fixed column left of the timeline: one + per lane, each on the lane it adds to.
    private func addIsland(_ lanes: LaneLayout) -> some View {
        VStack(spacing: LaneLayout.gap) {
            // captions sit at the top, one lane per track: a captions mark beside each tells it apart from the
            // texts (tap: that track in the Captions panel; hold: a new captions track)
            if lanes.captions > 0 {
                VStack(spacing: 3) {
                    ForEach(Array(model.project.captionTracks.indices), id: \.self) { k in
                        Menu {
                            Button("Edit captions", systemImage: "captions.bubble") { model.openCaptionTrack(k) }
                            Button("New captions track", systemImage: "plus") { model.newCaptionTrack() }
                        } label: {
                            captionTile(on: model.captionsSelected && model.project.activeCaption == k)
                        } primaryAction: {
                            model.openCaptionTrack(k)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: loc("Captions track %lld"), k + 1))
                    }
                }
                .frame(height: lanes.captions, alignment: .top)
            }
            // the layers lane: a text, and (Pro) a picture or video, both land in the same stack of rows
            VStack(spacing: LaneLayout.gap) {
                let half = lanes.showOverlay ? (lanes.layers - LaneLayout.gap) / 2 : lanes.layers
                islandButton(height: half, icon: "textformat", label: "Text") { model.pause(); model.addText() }
                if lanes.showOverlay {
                    // tap: a picture or video; hold: the same, or a Bombo sticker (1.5)
                    Menu {
                        Button("Photo or video", systemImage: "photo") { model.pause(); pickOverlay = true }
                        Button("GIFs", systemImage: "face.smiling") { model.pause(); showStickers = true }
                    } label: {
                        islandTile(height: half, icon: "photo")
                    } primaryAction: {
                        model.pause(); pickOverlay = true
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("Overlay"))
                }
            }
            .frame(height: lanes.layers, alignment: .bottom)
            Menu { addMenuItems } label: { islandTile(height: LaneLayout.strip, icon: nil) }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Add"))
            Menu {
                addSoundItems
                if SoundLibraryFeature.on {
                    Divider()
                    Button("Sound library", systemImage: "music.note.list") { model.pause(); showLibrary = true }
                }
            } label: {
                islandTile(height: lanes.music, icon: "music.note")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Add sound"))
        }
        .padding(.leading, 8)
        .padding(.trailing, 18)
        .background {
            // clips and lanes slide under the island
            LinearGradient(stops: [.init(color: Theme.bg, location: 0), .init(color: Theme.bg, location: 0.62),
                                   .init(color: Theme.bg.opacity(0), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .padding(.bottom, -LaneLayout.bottom)
                .allowsHitTesting(false)
        }
        .padding(.top, LaneLayout.top)
        .opacity(model.pick == nil ? 1 : 0.3)
        .allowsHitTesting(model.pick == nil && !model.edgeEditing)
    }

    /// Add sound: a song or sound from Files, the sound of a video. (Music, the robo songs, only with MusicFeature.robo.)
    @ViewBuilder private var addSoundItems: some View {
        if MusicFeature.robo { Button("Music", systemImage: "music.quarternote.3") { model.pause(); showRobo = true } }
        Button("From Files", systemImage: "folder") { model.pause(); filesForClips = false; filesForLUTs = false; filesForSRT = nil; showAudioFiles = true }
        Button("From a video in Photos", systemImage: "photo.on.rectangle") { model.pause(); showAudioVideo = true }
    }

    /// Add clips: our gallery or the Files app.
    @ViewBuilder private var addMenuItems: some View {
        Button("Photos", systemImage: "photo.on.rectangle") { model.requestAddClips() }
        Button("Files", systemImage: "folder") { model.pause(); filesForClips = true; filesForLUTs = false; filesForSRT = nil; showAudioFiles = true }
    }

    private func islandButton(height: CGFloat, icon: String?, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { islandTile(height: height, icon: icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(loc(label))
    }

    /// The mark beside a captions lane (lime while that track is selected).
    private func captionTile(on: Bool) -> some View {
        RoundedRectangle(cornerRadius: OutlinedGroup.radius)
            .fill(on ? Theme.accent : Theme.panel2)
            .overlay(RoundedRectangle(cornerRadius: OutlinedGroup.radius).strokeBorder(.white.opacity(on ? 0 : 0.08), lineWidth: 1))
            .overlay {
                Image(systemName: on ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(on ? .black : .white.opacity(0.85))
            }
            .frame(width: 42, height: CaptionLane.height)
            .contentShape(Rectangle())
    }

    /// Big + for clips; a small + with the lane's icon for the others.
    private func islandTile(height: CGFloat, icon: String?) -> some View {
        let big = icon == nil
        return RoundedRectangle(cornerRadius: OutlinedGroup.radius)
            .fill(Theme.panel2)
            .overlay(RoundedRectangle(cornerRadius: OutlinedGroup.radius).strokeBorder(.white.opacity(0.08), lineWidth: 1))
            .overlay {
                if let icon {
                    HStack(spacing: 1) {
                        Image(systemName: "plus").font(.system(size: 8, weight: .heavy))
                        Image(systemName: icon).font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                } else {
                    Image(systemName: "plus").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 42, height: max(height, 18))
            .contentShape(Rectangle())
    }

    /// Picking clips in the timeline to copy settings to.
    private func pickBar(_ pk: EditorModel.PickSession) -> some View {
        HStack(spacing: 10) {
            Button { model.finishPick(apply: false) } label: {
                Text("Cancel").font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 14).frame(height: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(loc(pk.kind.title)).font(.subheadline.weight(.heavy))
                Text(pk.kind == .captions ? "Tap the clips to listen to"
                     : pk.kind == .stack ? "Tap clips and layers to put together"
                     : pk.kind == .stackLayers ? "Tap to add or take out"
                     : pk.kind.forSounds ? "Tap the sounds to apply it to"
                     : pk.kind.textsOnly ? "Tap the texts to apply it to"
                     : pk.kind.copyProp != nil ? "Tap where to apply it"
                     : pk.kind.forOverlays ? "Tap the overlays to apply it to"
                     : pk.kind == .cut ? "Tap the cuts between clips" : "Tap the clips to apply it to")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Button { model.pickAll() } label: {
                Text("All").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            let enough = model.pickIsEnough(pk)
            Button { model.finishPick(apply: true) } label: {
                Text(String(format: loc(pk.kind == .stack ? "Group (%lld)" : "Apply (%lld)"), pk.picked.count))
                    .font(.subheadline.weight(.heavy)).foregroundStyle(.black)
                    .padding(.horizontal, 14).frame(height: 40)
                    .background(Theme.accent.opacity(enough ? 1 : 0.4), in: Capsule())
            }
            .disabled(!enough)
        }
        .buttonStyle(.plain)
        .containerRelativeFrame(.horizontal) { w, _ in w - 20 }
    }

    private var slipHint: LocalizedStringKey {
        if model.slip?.audio == true { return "Drag the sound to pick the part that plays" }
        if model.slip?.layer == true { return "Drag the layer to pick the part that plays" }
        return "Drag the clip to pick the part that plays"
    }

    /// Slip: ✕ puts the clip back, ✓ keeps the new part.
    private var slipBar: some View {
        HStack(spacing: 10) {
            Button { model.finishSlip(apply: false) } label: {
                Image(systemName: "xmark").font(.system(size: 18, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Theme.panel2, in: Circle())
            }
            .accessibilityLabel(loc("Cancel"))
            Text(slipHint)
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity)
            Button { model.finishSlip(apply: true) } label: {
                Image(systemName: "checkmark").font(.system(size: 18, weight: .heavy)).foregroundStyle(.black)
                    .frame(width: 44, height: 44).background(Theme.accent, in: Circle())
            }
            .accessibilityLabel(loc("Done"))
        }
        .buttonStyle(.plain)
        .containerRelativeFrame(.horizontal) { w, _ in w - 20 }
    }

    /// Picture or video from Photos as an overlay.
    private func addOverlay(_ item: PhotosPickerItem) async {
        adding = true
        defer { adding = false }
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }),
           let m = try? await item.loadTransferable(type: ImportedMovie.self) {
            await addVideoLayer(m.url)
        } else if let data = try? await item.loadTransferable(type: Data.self) {
            Paths.ensure()
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let url = Paths.mediaURL(UUID().uuidString + "." + ext)
            guard (try? data.write(to: url)) != nil else { return }
            await model.addMediaOverlay(url: url, isVideo: false)
        }
    }

    /// The import is done and the LOG question comes next: the import card and spinner go first, so the question
    /// is the only thing on the screen and can be answered (iOS 1.5.2 31).
    private func importCardGone() {
        work = nil
        adding = false
        convertStatus = nil
    }

    /// Picked in our gallery: original files, each clip remembering its Photos item.
    private func add(_ assets: [PHAsset]) async {
        adding = true
        work = Media.importSteps(assets)
        defer { adding = false; work = nil }
        let steps = work
        let (clips, _) = await Media.makeClips(from: assets, work: steps)
        model.addClips(await logAsk.treat(clips, beforeAsking: importCardGone))
        if let left = steps?.problems, !left.isEmpty { importProblems = left.joined(separator: "\n") }
    }

    private func addOverlay(_ a: PHAsset) async {
        adding = true
        let w = Media.importSteps([a], title: "Adding a layer")
        work = w
        defer { adding = false; work = nil }
        guard let url = await Media.load(a, work: w, row: 0) else { return }
        w.done(0)
        if a.mediaType == .video {
            await addVideoLayer(url, asset: a.localIdentifier)
        } else {
            await model.addMediaOverlay(url: url, isVideo: false, asset: a.localIdentifier)
        }
    }

    /// A video as a layer, treated like a clip on the main track (inbox 2026-12-23): a camera format this iPhone has no
    /// decoder for is said out loud instead of a black layer, footage shot in LOG gets the same question.
    private func addVideoLayer(_ url: URL, asset: String? = nil) async {
        if let why = await CameraVideo.problem(url) {
            if !PhotosMedia.isShared(url) { try? FileManager.default.removeItem(at: url) }
            importProblems = why
            return
        }
        let filter = await logAsk.layerFilter(url, beforeAsking: importCardGone)
        await model.addMediaOverlay(url: url, isVideo: true, asset: asset, filter: filter)
    }

    /// Files: clips (copied in, like a new project from Files) or a sound.
    /// What the one Files picker takes: clips (videos, pictures), LUTs for Filters, or sound.
    private var importTypes: [UTType] {
        if filesForLUTs { return [UTType(filenameExtension: "cube"), .plainText, .data].compactMap { $0 } }
        if filesForSRT != nil { return [UTType(filenameExtension: "srt"), .plainText, .text, .data].compactMap { $0 } }
        return filesForClips ? [.movie, .image] + LegacyVideo.pickerTypes : [.audio, .movie]
    }

    private func filesPicked(_ result: Result<[URL], Error>) {
        let luts = filesForLUTs
        filesForLUTs = false
        let srt = filesForSRT
        filesForSRT = nil
        guard case .success(let urls) = result, !urls.isEmpty else { return }
        if let srt, let url = urls.first {
            model.importCaptionsSRT(url, mode: srt)
            return
        }
        if luts {
            let n = LUTLibrary.add(urls)
            model.lutsVersion += 1
            UINotificationFeedbackGenerator().notificationOccurred(n == 0 ? .warning : .success)
            return
        }
        if filesForClips {
            Task { await addFiles(urls) }
        } else if let url = urls.first {
            Task { await model.addAudioFile(url) }
        }
    }

    /// Old camera files (AVCHD, AVI, MKV) get converted: ask first.
    private func addFiles(_ picked: [URL]) async {
        adding = true
        let check = await Media.checkPicked(picked)
        adding = false
        if !check.already.isEmpty {
            alreadyPicked = AlreadyPicked(all: picked, already: check.already, convert: check.convert)
        } else if check.convert > 0 {
            confirmConvert = picked
        } else {
            await importPickedFiles(picked)
        }
    }

    /// Files from the Files app that were imported before: skip them, or use their copies again.
    private func continueAfterAlready(skip: Bool) {
        guard let a = alreadyPicked else { return }
        alreadyPicked = nil
        let known = Set(a.already)
        let files = skip ? a.all.filter { !known.contains($0) } : a.all
        guard !files.isEmpty else { return }
        if a.convert > 0 {
            confirmConvert = files
        } else {
            Task { await importPickedFiles(files) }
        }
    }

    private func importPickedFiles(_ picked: [URL]) async {
        adding = true
        work = Media.importSteps(picked)
        // (converting old camera files takes minutes)
        KeepAwake.begin()
        defer { adding = false; convertStatus = nil; work = nil; KeepAwake.end() }
        let steps = work
        let r = await Media.importFiles(picked, work: steps)
        let (clips, _) = await Media.makeClips(from: r.urls, work: steps, rows: r.rows)
        model.addClips(await logAsk.treat(clips, beforeAsking: importCardGone))
        let left = steps?.problems ?? []
        var problems = r.problems + left
        let unopened = r.urls.count - clips.count - left.count
        if unopened > 0 {
            problems.append(String(format: loc("%lld files couldn't be opened."), unopened))
        }
        if !problems.isEmpty { importProblems = problems.joined(separator: "\n") }
    }

    private func add(_ items: [PhotosPickerItem]) async {
        adding = true
        let w = WorkSteps(title: "Importing media", steps: items.indices.map { String(format: loc("Item %lld"), $0 + 1) })
        work = w
        defer { adding = false; work = nil }
        var urls: [URL] = [], rows: [Int] = []
        for (k, item) in items.enumerated() {
            w.working(k, loc("Copying into BOMBOCUT…"))
            if let url = await Media.load(item) { urls.append(url); rows.append(k) } else { w.failed(k, loc("Couldn't get it from Photos"), why: loc("Couldn't get it from Photos")) }
        }
        let (clips, _) = await Media.makeClips(from: urls, work: w, rows: rows)
        model.addClips(await logAsk.treat(clips, beforeAsking: importCardGone))
        if !w.problems.isEmpty { importProblems = w.problems.joined(separator: "\n") }
    }

    // MARK: Screenshot robot

    private func demoSetup() async {
        guard let mode = Demo.mode else { return }
        try? await Task.sleep(for: .seconds(2.5))
        model.scrub(to: min(2.2, model.duration))
        let clips = model.project.clips
        switch mode {
        case "zoom":
            guard clips.count > 1 else { break }
            let id = clips[1].id
            model.mutateLook { p in
                if let i = p.clips.firstIndex(where: { $0.id == id }) {
                    p.clips[i].transform = ClipTransform(x: 0.12, y: 0.05, scale: 2.4, rotation: 0.3)
                }
            }
            model.selectedClipID = id
            model.scrub(to: model.project.clipStarts[1] + 1.0)
        case "stackfx", "stackfxplay":
            // a Stack of the first two clips, zoomed out, with VHS and Drop Shadow (iOS 1.5 24)
            guard clips.count > 1 else { break }
            var st = ClipStack(clipIDs: [clips[0].id, clips[1].id])
            st.transform.scale = 0.72
            var shadow = ClipFX.factory(.dropShadow)
            shadow.shadow?.opacity = 0.9
            st.fxs = [ClipFX.factory(.vhs), shadow]
            model.mutate { $0.stacks = [st] }
            model.scrub(to: 1.2)
            guard mode == "stackfx" else { break }
            try? await Task.sleep(for: .seconds(0.8))
            model.selectedStackID = st.id
            try? await Task.sleep(for: .seconds(0.4))
            sheet = .fx
        case "layerstack":
            // a Stack of a text and an adjustment layer only (iOS 1.5 24), zoomed out with Drop Shadow, selected
            var text = Overlay(kind: .text("BOMBOCUT"), start: 0.5, duration: 4)
            text.style.size = 0.14
            var adj = Overlay(kind: .adjustment, start: 0, duration: 5)
            adj.effects.saturation = -1
            var st = ClipStack(clipIDs: [])
            st.layerIDs = [text.id, adj.id]
            st.transform.rotation = -0.15
            st.fxs = [ClipFX.factory(.vhs)]
            model.mutate { p in p.overlays += [text, adj]; p.normalizeOverlays(); p.putStack(st) }
            model.scrub(to: 1.2)
            try? await Task.sleep(for: .seconds(0.8))
            model.selectStack(st.id)
        case "background", "backblur", "backglow":
            // the blurred video or the glow around the clips, lying ones in a standing video, the panel open (iOS 1.6 19)
            model.setCanvas(Canvas(ratioW: 9, ratioH: 16))
            model.setBackdrop(mode == "backblur" ? .blur : mode == "backglow" ? .glow : .color)
            try? await Task.sleep(for: .seconds(0.4))
            sheet = .background
        case "solid":
            // a color layer at half strength over the video, its Color panel open (iOS 1.6 10)
            model.addSolid()
            model.setOverlay { $0.opacity = 0.5 }
        case "gifs": showStickers = true   // the library (iOS 1.6 14)
        case "gif", "gifreplace", "gifdance":
            // an arrow with a shadow, selected; its Replace panel; another GIF tapped in it (iOS 1.6 10)
            model.addSticker(.basic(.arrow))
            model.setOverlay { o in
                o.transform = ClipTransform(x: 0.1, y: -0.2, scale: 0.7, rotation: 0.5)
                o.fxs = [ClipFX.factory(.dropShadow)]
            }
            guard mode != "gif" else { break }
            sheet = .gifReplace
            guard mode == "gifdance" else { break }
            try? await Task.sleep(for: .seconds(2))
            model.replaceGif(with: .dance(.squat))
        case "copyfx":
            // a clip with effects, a Stack and an adjustment layer: picking where the clip's effects go (iOS 1.5 24)
            guard clips.count > 2 else { break }
            let st = ClipStack(clipIDs: [clips[1].id, clips[2].id])
            let adj = Overlay(kind: .adjustment, start: 1, duration: 6)
            model.mutate { p in
                p.clips[0].fxs = [ClipFX.factory(.vhs), ClipFX.factory(.censor)]
                p.overlays.append(adj)
                p.normalizeOverlays()
                p.stacks = [st]
            }
            model.pxPerSec = 30
            model.scrub(to: 1.2)
            try? await Task.sleep(for: .seconds(0.8))
            model.selectedClipID = clips[0].id
            try? await Task.sleep(for: .seconds(0.4))
            model.startPick(.fx)
            try? await Task.sleep(for: .seconds(0.4))
            model.togglePick(adj.id)
            model.togglePick(st.id)
        case "layerwave":
            // video layers with sound: their thin waveform, loud and muted (iOS 1.5 26); needs Media/demo-sound.mp4
            let file = "demo-sound.mp4"
            let asset = AVURLAsset(url: Paths.mediaURL(file))
            guard let d = try? await asset.load(.duration).seconds, d > 0.1 else { break }
            var a = Overlay(kind: .video(file: file, sourceDuration: d, inPoint: 0), start: 0.3, duration: d)
            a.aspect = 16.0 / 9
            var b = Overlay(kind: .video(file: file, sourceDuration: d, inPoint: 0), start: 0.3 + d, duration: d)
            b.aspect = 16.0 / 9
            b.volume = 0
            model.mutate { p in p.overlays += [a, b]; p.normalizeOverlays() }
            model.pxPerSec = 60
        case "layerzoom", "layerbar":
            // a video layer with AutoZoom: its framings on the preview, or its tool bar (iOS 1.5 26)
            guard clips.count > 1 else { break }
            let c = clips[1]
            var o = Overlay(kind: .video(file: c.mediaFile, sourceDuration: c.sourceDuration, inPoint: 0), start: 0.5,
                            duration: min(4, c.sourceDuration))
            o.aspect = c.aspect
            var z = AutoZoom()
            z.end = AutoZoom.Framing(zoom: 1.6, x: 0.08, y: -0.05)
            o.autoZoom = z
            model.mutate { p in p.overlays.append(o); p.normalizeOverlays() }
            model.scrub(to: 1)
            try? await Task.sleep(for: .seconds(0.8))
            model.selectedOverlayID = o.id
            guard mode == "layerzoom" else { break }
            try? await Task.sleep(for: .seconds(0.4))
            sheet = .autoZoom
        case "adjfx", "adjfxplay":
            // an adjustment layer over everything with Low Quality and Camera Shake (iOS 1.5 24)
            var adj = Overlay(kind: .adjustment, start: 0, duration: max(model.duration, 1))
            var lq = ClipFX.factory(.lowQuality)
            lq.lowQuality?.pixelation = 0.8
            adj.fxs = [ClipFX.factory(.cameraShake), lq]
            model.mutate { p in p.overlays.append(adj); p.normalizeOverlays() }
            model.scrub(to: 1.2)
            guard mode == "adjfx" else { break }
            try? await Task.sleep(for: .seconds(0.8))
            model.selectedOverlayID = adj.id
            try? await Task.sleep(for: .seconds(0.4))
            sheet = .fx
        case "transition", "crossfade":
            guard clips.count > 1 else { break }
            model.mutate { p in p.clips[1].cut = CutTransition(kind: .fade, duration: 1.2) }
            model.pxPerSec = 90
            if Demo.mode == "transition" {
                model.openTransition(cut: 0)
            } else {
                try? await Task.sleep(for: .seconds(2))
                model.scrub(to: model.project.clipStarts[1] + 0.6)
            }
        case "quickmenu":
            guard clips.count > 1 else { break }
            model.selectedClipID = clips[1].id
            model.scrub(to: model.project.clipStarts[1] + 1.0)
            try? await Task.sleep(for: .seconds(0.8))
            model.quickMenuClipID = clips[1].id
        case "selected":
            guard clips.count > 1 else { break }
            let id = clips[1].id
            model.mutate { p in
                if let i = p.clips.firstIndex(where: { $0.id == id }) {
                    p.clips[i].transform = ClipTransform(x: 0.06, y: -0.04, scale: 0.78, rotation: 0.14)
                }
            }
            try? await Task.sleep(for: .seconds(1))
            model.selectedClipID = id
            model.scrub(to: model.project.clipStarts[1] + 1.0)
        case "trim":
            guard clips.count > 1 else { break }
            model.scrub(to: model.project.clipStarts[1])
            model.trimBegan(clips[1].id, leading: true)
            try? await Task.sleep(for: .seconds(0.5))
            model.trimChanged(clips[1].id, leading: true, delta: 0.9)
        case "speed":
            guard clips.count > 1 else { break }
            let id = clips[0].id
            model.selectedClipID = id
            model.setCurve([SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.3, v: 4), SpeedPoint(t: 0.5, v: 0.3),
                            SpeedPoint(t: 0.72, v: 4), SpeedPoint(t: 1, v: 1)])
            try? await Task.sleep(for: .seconds(0.6))
            sheet = .speed
        case "curves":
            guard let first = clips.first else { break }
            model.selectedClipID = first.id
            model.mutateLook { p in
                p.clips[0].effects.curve = [0.06, 0.22, 0.5, 0.8, 0.96]
                p.clips[0].effects.curveB = [0.1, 0.3, 0.5, 0.7, 0.9]
                p.clips[0].effects.halation = 0.6
            }
            UserDefaults.standard.set(1, forKey: "adjustTab")
            UserDefaults.standard.set(0, forKey: "adjustAdvanced")
            try? await Task.sleep(for: .seconds(0.6))
            sheet = .adjust
        case "wheels":
            // color wheels (iOS 1.6 16): teal shadows, warm highlights
            guard let first = clips.first else { break }
            model.selectedClipID = first.id
            model.mutateLook { p in
                p.clips[0].effects[.shadows] = WheelPoint(light: -0.2).color(hue: 200, amount: 0.6)
                p.clips[0].effects[.midtones] = WheelPoint(light: 0.1)
                p.clips[0].effects[.highlights] = WheelPoint(light: 0.15).color(hue: 35, amount: 0.5)
                p.clips[0].effects.hslSat[0] = 0.2
            }
            UserDefaults.standard.set(1, forKey: "adjustTab")
            UserDefaults.standard.set(2, forKey: "adjustAdvanced")
            try? await Task.sleep(for: .seconds(0.6))
            sheet = .adjust
        case "keys", "keyscrop", "keysfold", "keysadjust", "keyseasing", "keyslayer":
            // keyframes by function (iOS 1.6 11): the clip moves, its crop and its colors change at other times
            guard let first = clips.first else { break }
            model.mutateLook { p in
                var c = CropRect()
                c.left = 0.25
                c.radius = 0.3
                var e = Effects()
                e.saturation = -0.8
                let keys = [Keyframe(t: 0.6, .move(ClipTransform())), Keyframe(t: 2.2, .move(ClipTransform(scale: 1.4, rotation: 0.2))),
                            Keyframe(t: 2.2, .crop(CropRect())), Keyframe(t: 3.4, .crop(c)),
                            Keyframe(t: 1.3, .adjust(AdjustLook())), Keyframe(t: 2.2, .adjust(AdjustLook(effects: e)))]
                p.clips[0].keyframes = keys
                p.clips[0].keyframes.sortByTime()
                var o = Overlay(kind: .text("BOMBOCUT"), start: 0.4, duration: 4)
                o.keyframes = [Keyframe(t: 0.3, .move(ClipTransform())), Keyframe(t: 1.5, .move(ClipTransform(y: -0.2))),
                               Keyframe(t: 1.5, .adjust(AdjustLook(opacity: 0.4))), Keyframe(t: 3, .adjust(AdjustLook()))]
                p.overlays = [o]
            }
            if mode == "keyslayer" { model.selectOverlay(model.project.overlays[0].id) } else { model.selectedClipID = first.id }
            model.scrub(to: 2.2)
            try? await Task.sleep(for: .seconds(0.6))
            if mode == "keyscrop" || mode == "keysfold" { model.transformTab = .crop; sheet = .crop }
            if mode == "keysadjust" { sheet = .adjust }
            try? await Task.sleep(for: .seconds(0.6))
            if mode == "keysfold" { foldCrop(true) }
            if mode == "keyseasing" { openEasing(from: .adjust) }
        case "cropmask", "cropmaskpoints", "cropmasksoft", "cropmaskgrown", "cropmaskshrunk", "cropellipse":
            // a drawn mask merged from three shapes, in Draw or in Points, with its edge moved (iOS 1.6 13)
            guard let first = clips.first else { break }
            var c = CropRect()
            c.kind = .curve
            c.choppy = false
            func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ n: Int) -> CropShape {
                CropShape(points: (0..<n).map { k in
                    let a = Double(k) / Double(n) * 2 * Double.pi
                    return CropPoint(x: x + rx * cos(a), y: y + ry * sin(a))
                }, closed: true)
            }
            c.shapes = [oval(0.38, 0.45, 0.2, 0.22, 9), oval(0.6, 0.55, 0.17, 0.24, 9), oval(0.5, 0.82, 0.1, 0.1, 6)]
            if mode == "cropellipse" { c.kind = .ellipse; c.ellipse = CropEllipse(cx: 0.5, cy: 0.45, rx: 0.3, ry: 0.2) }
            if ["cropmasksoft", "cropmaskgrown", "cropellipse"].contains(mode) { c.feather = 0.5 }
            c.growth = ["cropmaskgrown": 0.5, "cropellipse": 0.5, "cropmaskshrunk": -0.25][mode] ?? 0
            model.mutateLook { $0.clips[0].crop = c }
            UserDefaults.standard.set(mode != "cropmaskpoints", forKey: "curveDraws")
            model.selectedClipID = first.id
            model.scrub(to: 1)
            try? await Task.sleep(for: .seconds(0.6))
            model.transformTab = .crop
            sheet = .crop
        case "look", "adjust":
            guard let first = clips.first else { break }
            let id = first.id
            model.selectedClipID = id
            model.mutateLook { p in
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                var a = Look()
                a.effects.temperature = 0.7
                a.effects.contrast = 0.3
                a.effects.vignette = 0.7
                a.effects.grain = 0.6
                a.effects.aberration = 0.8
                var b = a
                b.transform.scale = 1.6
                b.transform.rotation = -0.2
                p.clips[i].sharedKeyframes = [SharedKeyframe(t: 0.5, look: a), SharedKeyframe(t: 4.5, look: b)]
            }
            model.scrub(to: 2.4)
            if mode == "adjust" {
                try? await Task.sleep(for: .seconds(0.6))
                sheet = .adjust
            }
        // fonts...: Fonts open over the captions, small, large, searching, with nothing found (iOS 1.6 18, FontPicker)
        case "captions", "captionstyle", "captionsframe", "captionsel", "captionanim",
             "fonts", "fontstall", "fontsfind", "fontspicked", "fontsnone":
            model.setCaptions(Self.demoCaptions(template: mode == "captionsframe" ? 1 : 0))
            model.scrub(to: mode == "captionsframe" ? 2.05 : 1.2)
            if mode == "captionsel", let cue = model.project.captions?.cues.dropFirst(2).first {
                try? await Task.sleep(for: .seconds(0.6))
                model.openCaption(cue)
            } else if mode != "captionsframe" {
                try? await Task.sleep(for: .seconds(0.6))
                sheet = .captions
            }
        case "captionadd", "captionaddtext":
            // Add: an empty line where the second one was, on the timeline or with its text field open (iOS 1.6 17)
            var caps = Self.demoCaptions(template: 0)
            guard caps.cues.count > 2 else { break }
            let gone = caps.cues.remove(at: 1)
            model.setCaptions(caps)
            model.captionsSelected = true
            model.scrub(to: gone.start + 0.2)
            try? await Task.sleep(for: .seconds(0.6))
            model.addCaption()
            if mode == "captionadd" { try? await Task.sleep(for: .seconds(0.8)); sheet = nil }
        case "stabilize", "track", "trackpick":
            guard clips.count > 2 else { break }
            let c = clips[2]
            model.selectedClipID = c.id
            model.scrub(to: model.project.clipStarts[2] + 1.5)
            if mode == "stabilize" {
                let times = Array(stride(from: c.inPoint, to: c.outPoint, by: 1.0 / 30))
                let at = times.map { (t: Double) -> StabVec in
                    let x: Double = 0.02 * Foundation.sin(t * 9.0) + 0.01 * t
                    let y: Double = 0.015 * Foundation.cos(t * 13.0)
                    let turn: Double = 0.008 * Foundation.sin(t * 7.0)
                    return StabVec([x, y, turn])
                }
                let motion = StabMotion(aspect: c.aspect ?? 16.0 / 9, t: times, moves: at.indices.map { $0 == 0 ? StabVec() : at[$0].minus(at[$0 - 1]) },
                                        sure: times.map { _ in 1 }, cuts: [], readout: [0, -0.012])
                model.mutateLook { p in p.clips[2].stabilization = Stabilization(motion) }
                try? await Task.sleep(for: .seconds(0.6))
                sheet = .stabilize
            } else if mode == "track" {
                // the store footage jumps a figure from left to right across this clip (art/store/footage.py)
                let samples: [TrackSample] = stride(from: c.inPoint, to: c.outPoint, by: 1.0 / 30).map { (t: Double) -> TrackSample in
                    let x: Double = 0.22 + 0.112 * (t - c.inPoint)
                    return TrackSample(t: t, x: x, y: 0.54, w: 0.3, h: 0.82)
                }
                model.mutateLook { p in p.clips[2].tracking = Tracking(samples: samples, mode: .center, smooth: 0.5) }
                try? await Task.sleep(for: .seconds(0.6))
                sheet = .track
            } else {
                model.pickPhase = .adjust
                model.trackPick = true
            }
        case "overlay":
            model.scrub(to: 1.0)
            model.addText()
            model.editOverlay { $0.kind = .text("BIG UP!"); $0.blend = .normal }
        case "textlayout", "textfont", "textcolor", "textbox", "textanim", "textpresets", "texttab", "textwords":
            // the text panel, the same as the captions' one (iOS 1.6 15)
            model.scrub(to: 0.5)
            model.addText(AppLanguage.current == "cs" ? "Text umí všechno co titulky" : "Texts can do all that captions can")
            let sections: [String: StyleSection] = ["textfont": .font, "textcolor": .color, "textbox": .box, "textanim": .animation]
            UserDefaults.standard.set((sections[mode] ?? .layout).rawValue, forKey: "textStyleTab")
            if mode == "textanim" || mode == "textwords" {
                model.setOverlay { o in o.restyle { $0.anim = mode == "textanim" ? .wordRise : .popWords } }
            }
            if mode == "textwords" { model.setOverlay { o in o.restyle { $0.maxWords = 1 } } }
            try? await Task.sleep(for: .seconds(0.6))
            let tab: OverlaySheet.Tab = mode == "textpresets" ? .presets : mode == "texttab" ? .text : .style
            model.overlayTab = tab.rawValue
            sheet = .overlay
        case "mask":
            // the second clip: a figure standing, with big text behind it
            guard clips.count > 1 else { break }
            let start = model.project.clipStarts[1]
            model.selectedClipID = clips[1].id
            model.mutateLook { p in
                p.clips[1].mask = SubjectMask(kind: .subject, blur: 0, dim: 0.15)
                var o = Overlay(kind: .text("Tip #1"), start: start, duration: clips[1].duration)
                o.style.size = 0.24
                o.transform.y = -0.17
                o.behindSubject = true
                p.overlays.append(o)
            }
            model.scrub(to: start + 1.6)
            try? await Task.sleep(for: .seconds(0.6))
            sheet = .mask
        case "pro":
            await proDemo()
        case "layout":
            safeZone = .tiktok
            safeZoneAlways = true
            sheet = .layout
        case "zreels", "ztiktok", "zshorts", "zstories":
            safeZone = SafeZone(rawValue: String(mode.dropFirst())) ?? .reels
            safeZoneAlways = true
            model.addText()
            model.editOverlay { $0.kind = .text("BIG UP!") }
            model.selectOverlay(nil)
            model.showSafeZoneForDemo()
        case "motionblur":
            guard let first = clips.first else { break }
            model.selectedClipID = first.id
            model.mutateLook { $0.clips[0].motionBlur = 0.55 }
            try? await Task.sleep(for: .seconds(0.6))
            sheet = .motionBlur
        case "pick":
            guard clips.count > 2 else { break }
            model.selectedClipID = clips[0].id
            model.startPick(.motionBlur)
            model.togglePick(clips[2].id)
        case "fullscreen":
            model.fullscreen = true
        case "export", "exporting", "exportinglate", "done", "tooheavy":
            sheet = .export
        case "canvas":
            sheet = .canvas
        default:
            break
        }
    }
}

extension EditorView {
    /// The demo sentence in the app's language, as captions (screenshots).
    static func demoCaptions(template: Int) -> Captions {
        let cs = AppLanguage.current == "cs"
        let text = cs ? "Ahoj, tohle je BOMBOCUT. Titulky se napíšou samy, přímo v iPhonu. Bez internetu. To je ono!"
                      : "Hi, this is BOMBOCUT. The subtitles write themselves, right on your iPhone. No internet needed. That's it!"
        var t = 0.3
        let words = text.split(separator: " ").map { w -> CaptionWord in
            defer { t += 0.36 }
            return CaptionWord(text: String(w), start: t, end: t + 0.32)
        }
        let tpl = CaptionTemplate.builtIns[template]
        var caps = Captions(language: cs ? "cs" : "en", words: words, cues: [], style: tpl.style, templateID: tpl.id)
        caps.recut()
        return caps
    }

    /// Everything Pro at once: more cuts, transitions, keyframes, a speed curve, a mask, captions,
    /// texts, a sticker and music (screenshots).
    func proDemo() async {
        let src = model.project.clips
        guard src.count > 2 else { return }
        model.mutate { p in
            func piece(_ c: Clip, _ a: Double, _ b: Double) -> Clip {
                var n = c
                n.id = UUID()
                n.inPoint = c.inPoint + a
                n.outPoint = min(c.inPoint + b, c.outPoint)
                return n
            }
            let a = src[0], b = src[1], c = src[2]
            var list = [piece(a, 0, 2.4), piece(b, 0, 1.8), piece(c, 0, 1.8), piece(a, 2.4, 4.2),
                        piece(b, 1.8, 4), piece(c, 1.8, 5), piece(a, 4.2, 6)]
            list[1].cut = CutTransition(kind: .fade, duration: 0.5)
            list[3].cut = CutTransition(kind: .zoomIn, duration: 0.5)
            list[5].cut = CutTransition(kind: .slideLeft, duration: 0.5)
            list[6].cut = CutTransition(kind: .smooth, duration: 0.4)
            var k0 = Look(), k1 = Look()
            k1.transform.scale = 1.35
            k1.effects.contrast = 0.2
            list[0].sharedKeyframes = [SharedKeyframe(t: list[0].inPoint + 0.3, look: k0), SharedKeyframe(t: list[0].inPoint + 1.5, look: k1),
                                       SharedKeyframe(t: list[0].inPoint + 2.2, look: k0)]
            list[3].sharedKeyframes = [SharedKeyframe(t: list[3].inPoint + 0.2, look: k1), SharedKeyframe(t: list[3].inPoint + 1.4, look: k0)]
            list[5].sharedKeyframes = [SharedKeyframe(t: list[5].inPoint + 0.4, look: k0), SharedKeyframe(t: list[5].inPoint + 2.4, look: k1)]
            list[2].speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.4, v: 0.3), SpeedPoint(t: 1, v: 2)]
            list[4].mask = SubjectMask(kind: .subject, blur: 0.5, dim: 0.2)
            list[4].motionBlurOn = true
            p.clips = list
            p.captions = Self.demoCaptions(template: 0)
            var t1 = Overlay(kind: .text("Tip #1"), start: 0.4, duration: 2.6)
            t1.style.size = 0.11
            t1.transform.y = -0.3
            var t2 = Overlay(kind: .text("BOOM"), start: 6.2, duration: 2.2)
            t2.style.size = 0.13
            t2.transform.y = 0.02
            t2.blend = .add
            p.overlays = [t1, t2]
            if FileManager.default.fileExists(atPath: Paths.mediaURL("sticker.png").path) {
                var s = Overlay(kind: .image(file: "sticker.png"), start: 3.0, duration: 3.0)
                s.aspect = 1
                s.transform = ClipTransform(x: 0.22, y: -0.28, scale: 0.35, rotation: 0.12)
                p.overlays.append(s)
            }
            if FileManager.default.fileExists(atPath: Paths.mediaURL("music.m4a").path) {
                p.audio = [AudioItem(file: "music.m4a", name: "Music", sourceDuration: 20, start: 0, duration: 12)]
            }
        }
        model.pxPerSec = 30
        try? await Task.sleep(for: .seconds(1.5))
        model.scrub(to: 1.1)
    }
}

enum EditorSheet: String, Identifiable {
    case export, canvas, volume, speed, adjust, captions, stabilize, track, overlay, mask, chromaKey, motionBlur, animation, layout, guides, audio, speech
    case easing, autoZoom, crop, trackPick, background, overlayTrack, filters, silence, beats, autoMix, fx, audioFX
    case adjustArea, gifReplace
    var id: String { rawValue }
}

struct ToolButton: View {
    let icon: String
    let label: String
    /// It is on for what's selected (an effect, a key): lit in its group's color.
    var on = false
    var news = NewLabels()
    let action: () -> Void

    var body: some View {
        Button {
            news.tapped(.tool(label))
            action()
        } label: { ToolLabel(icon: icon, label: label, on: on) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            // iPad pointer: the tool lights up under it
            .hoverEffect(.highlight)
            // Mac: which group of the tool bar it sits in
            .toolGroup(label)
    }
}

struct ToolLabel: View {
    let icon: String
    let label: String
    var on = false
    var news = NewLabels()
    @Environment(\.isEnabled) private var enabled
    @Environment(\.toolPinned) private var pinned

    /// Not an SF Symbol: the Adjust sliders between two clip edge handles (an adjustment layer).
    static let adjustmentLayer = "bombo.adjustmentLayer"
    /// Not an SF Symbol: a note with sparkles (Auto Mix, it mixes by itself).
    static let autoMix = "bombo.autoMix"
    /// Not an SF Symbol: a note with a plus (Add sound).
    static let addSound = "bombo.addSound"
    /// Not an SF Symbol: a note in a folder (Sound library, the Bombo Library).
    static let soundLibrary = "bombo.soundLibrary"
    /// Not an SF Symbol: a stack with its top layer ajar (Open stack).
    static let openStack = "bombo.openStack"
    /// Not an SF Symbol: three layers with a plus (a Stack's Layers).
    static let stackLayers = "bombo.stackLayers"

    var body: some View {
        let group = ToolGroup.of(label)
        let new = news.shows(.tool(label))
        // icons sit in one row whatever the label does: same box for every icon, labels hang below it
        VStack(spacing: 6) {
            Group {
                if icon == Self.adjustmentLayer {
                    AdjustmentLayerIcon()
                } else if icon == Self.autoMix {
                    Image(systemName: "music.note").font(.system(size: 20, weight: .medium))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "sparkles").font(.system(size: 10, weight: .bold)).offset(x: 9, y: -4)
                        }
                } else if icon == Self.addSound {
                    Image(systemName: "music.note").font(.system(size: 20, weight: .medium))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .heavy)).offset(x: 9, y: -3)
                        }
                } else if icon == Self.soundLibrary {
                    Image(systemName: "folder").font(.system(size: 21, weight: .medium))
                        .overlay {
                            Image(systemName: "music.note").font(.system(size: 9, weight: .bold)).offset(y: 1.5)
                        }
                } else if icon == Self.openStack {
                    OpenStackIcon()
                } else if icon == Self.stackLayers {
                    LayersPlusIcon()
                } else {
                    Image(systemName: icon).font(.system(size: 20, weight: .medium))
                }
            }
            .frame(height: 24)
            // a soft color of the tool's group on the icon, a lighter one while it's on
            .foregroundStyle((on ? group.lit : group.tint ?? .white).opacity(enabled ? 1 : 0.3))
            // on its plate and in the narrow pinned Split the word stays in one line
            Text(loc(label)).font(.caption2.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(on || pinned ? 1 : nil)
                .minimumScaleFactor(on || pinned ? 0.4 : 1)
                .frame(maxWidth: on ? ToolBarSize.plate.width - 4 : nil)
        }
        .padding(.top, 8)
        .foregroundStyle((on ? group.lit : .white).opacity(enabled ? 1 : 0.3))
        .frame(width: pinned ? ToolBarSize.pinned : ToolBarSize.tool.width, height: ToolBarSize.tool.height, alignment: .top)
        .background(alignment: .top) {
            if on {
                RoundedRectangle(cornerRadius: 13)
                    .fill((group.tint ?? .white).opacity(0.12))
                    .frame(width: ToolBarSize.plate.width, height: ToolBarSize.plate.height)
                    .offset(y: ToolBarSize.plateTop(new: new))
            }
        }
        .overlay { if new { NewToolMark(tool: label, top: on ? ToolBarSize.newOverPlate : 1) } }
        .contentShape(Rectangle())
        // the Helper finds every tool by its English label ("tool.Speed"), and scrolls the bar to it
        .helperAnchor(HelperAnchor.tool(label))
        .id(HelperAnchor.tool(label))
    }
}

/// Toolbar icon for adding an adjustment layer: the Adjust sliders with a trim arrow on each side,
/// so it reads as "a layer you can stretch".
struct AdjustmentLayerIcon: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
            Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .medium))
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
        }
    }
}

/// Lime check: ends the selection on the timeline (and the red bin beside it). Panels and menus close with `EndButton`.
struct DoneCheck: View {
    var size: CGFloat = 38
    var icon = "checkmark"
    var fill: Color = Theme.accent
    var ink: Color = .black
    var label = "Done"
    /// How the Helper finds it (empty: it doesn't).
    var anchor = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * (icon == "checkmark" ? 0.42 : 0.4), weight: icon == "checkmark" ? .heavy : .bold))
                .foregroundStyle(ink)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .helperAnchor(anchor, if: !anchor.isEmpty)
                .contentTransition(.symbolEffect(.replace))
                // little room beside it for the tools' sake, but a finger still gets a full size button
                .padding(.leading, 2).padding(.trailing, 10)
                .frame(minWidth: 44, minHeight: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel(loc(label))
    }
}

/// Editing panel: full width from edge to edge, fixed height, no dimming; the editor above stays usable.
/// Drag the handle down (or pick another tool) to close.
private struct Panel<Content: View>: View {
    /// Handle row with the closing button on the right (14 pt taller than the old handle row; panels add that).
    static var header: CGFloat { 44 }
    static var extra: CGFloat { 14 }
    let height: CGFloat
    /// A cross or a check on the button (`EditorSheet.end`).
    let end: PanelEnd
    /// Off while typing: the panel's own check (stop typing) takes that spot.
    var button = true
    /// The extra grab strip just above the panel's edge. Off while handles on the preview sit right there
    /// (Crop, AutoZoom, Mask painting): the strip would take their touches.
    var grabAbove = true
    let close: () -> Void
    /// A swipe up on the handle row (the folded Crop panel unfolds with it).
    var swipeUp: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // a generous grab zone: the handle row, plus a strip just above the panel's edge
            Capsule().fill(.white.opacity(0.3)).frame(width: 38, height: 5)
                .frame(maxWidth: .infinity, minHeight: button ? Self.header : 30)
                .contentShape(Rectangle())
                .gesture(grab)
                // the button closes the panel: a check when the changes already hold, a cross when nothing happened yet
                .overlay(alignment: .topTrailing) {
                    if button {
                        EndButton(end: end, action: close)
                            .helperAnchor(HelperAnchor.editorPanelDone)
                            .helperAnchor(HelperAnchor.editorPanelCross, if: end == .close)
                            // in the middle of the handle row
                            .padding(.top, (Self.header - EndButton.panel) / 2)
                            .padding(.trailing, 16)
                    }
                }
                .overlay(alignment: .top) {
                    if grabAbove {
                        Color.clear
                            .frame(height: 26)
                            .contentShape(Rectangle())
                            .offset(y: -26)
                            .gesture(grab)
                    }
                }
            content()
                .environment(\.closePanel, close)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.45), radius: 16, y: -2)
        )
        .offset(y: drag)
        // the Helper knows a panel covers the tools: it shows the closing button first. Marked inside the safe area
        // stretch, so the outline sits on the panel as drawn (outside it, it read 34 pt too high on Face ID phones)
        .helperAnchor(HelperAnchor.editorPanel)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    // global space: the panel moves under the finger, so local coordinates would feed back and jitter
    private var grab: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { v in drag = max(0, v.translation.height) }
            .onEnded { v in
                if let up = swipeUp, v.translation.height < -30 || v.predictedEndTranslation.height < -100 { up() }
                if v.translation.height > 60 || v.predictedEndTranslation.height > 150 { close() }
                withAnimation(.spring(duration: 0.25)) { drag = 0 }
            }
    }
}

private struct PanelCompactKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ClosePanelKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// The panel is squeezed above the keyboard: show only the text being typed.
    var panelCompact: Bool {
        get { self[PanelCompactKey.self] }
        set { self[PanelCompactKey.self] = newValue }
    }

    /// Closes the editing panel this view sits in.
    var closePanel: () -> Void {
        get { self[ClosePanelKey.self] }
        set { self[ClosePanelKey.self] = newValue }
    }
}

/// The keyframe diamond: tap adds or removes the keyframe at the playhead.
private struct KeyframeButton: View {
    let here: Bool
    /// How many keyframes the selected item has (Bombo moves on once there are two, however they came).
    var count = 0
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: here ? "diamond.fill" : "diamond")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(here ? Theme.accent : .white)
                .frame(width: 36, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(here ? "Delete keyframe" : "Add keyframe"))
        // Bombo's keyframes guide: the diamond, and whether a keyframe is under the playhead
        .helperAnchor(HelperAnchor.editorKey)
        .helperAnchor(HelperAnchor.editorKeyHere, if: here)
        .helperAnchor(HelperAnchor.editorKeyTwo, if: count >= 2)
    }
}

/// Picking the subject to track: the hint, cancel and pick again as icons, and Track. Sits low while picking, so
/// the clip strip above it stays free to scrub to a better frame; once a subject is picked it covers the strip and
/// offers Fast or Precise.
private struct TrackPickPanel: View {
    @ObservedObject var model: EditorModel
    let cancel: () -> Void
    @AppStorage(TrackMemory.key) private var memory = TrackMemory.standard
    @AppStorage(TrackMethod.key) private var method = TrackMethod.fast.rawValue

    /// Picked a subject (not an overlay pin): Fast or Precise, the panel covers the strip.
    private var choosing: Bool { trackMethodsShown && model.pickPhase == .adjust && model.pinPickOverlay == nil }

    var body: some View {
        if model.trackingLive { TrackLivePanel(model: model) } else if model.trackPick { picking } else { Color.clear }
    }

    private var picking: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.trackFix == nil, model.pickPhase == .adjust, let p = model.trackProbe {
                // what the box has in it for the tracker
                TrackKindRow(look: p.look, probe: p)
                TrackLegend(look: p.look, picking: true)
            } else {
                Text(loc(model.pickHint))
                    .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if choosing && trackMethodsShown { methodSection.helperAnchor(HelperAnchor.panelTrackMethod) }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                iconButton("xmark", "Cancel", action: cancel)
                if model.trackFix != nil {
                    // fixing a lost subject: this frame's box is kept, then one frame back or on
                    iconButton("chevron.left", "Previous frame") { model.stepFixFrame(-1) }
                    iconButton("chevron.right", "Next frame") { model.stepFixFrame(1) }
                } else {
                    iconButton("arrow.counterclockwise", "Again") {
                        model.pickRect = nil
                        model.pickPhase = .select
                    }
                    .disabled(model.pickPhase != .adjust)
                    .opacity(model.pickPhase == .adjust ? 1 : 0.35)
                }
                Button { model.trackPicked() } label: {
                    Label(loc(model.trackFix != nil ? "Continue" : "Start tracking"), systemImage: "scope")
                        .font(.headline.weight(.bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.accent.opacity(model.pickReady ? 1 : 0.4), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!model.pickReady)
                // Bombo's tracking guide: Start, and once a subject is picked
                .helperAnchor(HelperAnchor.panelTrackStart)
                .helperAnchor(HelperAnchor.panelTrackReady, if: model.pickReady)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 30)   // the panel runs under the home indicator
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.snappy(duration: 0.25), value: method)
    }

    /// Fast (Apple's tracker) or Precise (planar, with the Memory slider), with a line on what each is good at.
    /// Remembered for the next tracking.
    private var methodSection: some View {
        let precise = method == TrackMethod.precise.rawValue
        return VStack(alignment: .leading, spacing: 12) {
            TwoSideToggle(left: ("Fast", "hare"), right: ("Precise", "perspective"),
                          leftOn: Binding(get: { !precise },
                                          set: { method = ($0 ? TrackMethod.fast : TrackMethod.precise).rawValue }))
            Text(loc(precise
                     ? "Follows points on the surface, like a planar tracker. Best on flat, textured things."
                     : "Apple's tracker. Quick, good with people and things that turn."))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if precise { memoryRow }
        }
    }

    /// How many frames of the subject's looks the Precise tracker keeps, to find it again after it was hidden
    /// or changed (`TrackMemory`). Remembered for the next tracking.
    private var memoryRow: some View {
        HStack(spacing: 12) {
            Text("Memory").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                .lineLimit(1).fixedSize()
            BSlider(value: Binding(get: { memory }, set: { memory = ($0 / 5).rounded() * 5 }), in: TrackMemory.range)
                .doubleTapReset { memory = TrackMemory.standard }
            Text(String(format: loc("%lld frames"), Int(memory)))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .lineLimit(1).fixedSize()
        }
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Theme.panel2, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(label))
    }
}

/// Keyframes floating above an open panel: the diamond (add / remove the keyframe at the playhead) and jumps to
/// the previous / next keyframe of what is selected.
private struct PanelKeyBar: View {
    @ObservedObject var model: EditorModel
    /// A keyframe was added (not removed) with the diamond.
    var added: () -> Void = {}
    var size: CGFloat = 40
    /// Opens Easing for the keyframes of this panel.
    let easing: () -> Void

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        let here = model.keyHere
        HStack(spacing: size < 40 ? 6 : 8) {
            Button {
                model.toggleAnyKeyframe()
                if !here { added() }
            } label: {
                Image(systemName: here ? "diamond.fill" : "diamond")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(here ? Theme.accent : .white)
                    .frame(width: size, height: size)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(Color.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc(here ? "Delete keyframe" : "Add keyframe"))
            .helperAnchor(HelperAnchor.panelKeyHere, if: here)
            step("chevron.left", dir: -1, label: "Previous keyframe")
            step("chevron.right", dir: 1, label: "Next keyframe")
            if model.canEase {
                Button(action: easing) {
                    Image(systemName: "point.bottomleft.forward.to.point.topright.scurvepath")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: size, height: size)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(Color.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Easing"))
            }
        }
        .helperAnchor(HelperAnchor.panelKeys)
    }

    private func step(_ icon: String, dir: Int, label: String) -> some View {
        let on = model.canStepKey(dir)
        return Button { model.stepAnyKeyframe(dir) } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white.opacity(on ? 1 : 0.35))
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.black.opacity(0.35), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .accessibilityLabel(loc(label))
    }
}

/// Undo / redo floating above an open panel: only the steps made while it is open.
private struct PanelUndoBar: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack(spacing: 8) {
            button("arrow.uturn.backward", on: model.panelCanUndo, label: "Undo") { model.panelUndo() }
            button("arrow.uturn.forward", on: model.panelCanRedo, label: "Redo") { model.panelRedo() }
        }
    }

    private func button(_ icon: String, on: Bool, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white.opacity(on ? 1 : 0.35))
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.black.opacity(0.35), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .accessibilityLabel(loc(label))
    }
}

// MARK: Keyboard and window (iPad)

extension EditorView {
    /// Hardware keyboard shortcuts (handed to the app's menus), typing, and the window's size.
    fileprivate func keyHandlers<V: View>(_ v: V) -> some View {
        v
        .focusedSceneValue(\.editorKeys, editorKeys)
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in textEditing = true }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { _ in textEditing = true }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in textEditing = false }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification)) { _ in textEditing = false }
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { _ in windowHeight = Device.window.height }
    }

    private var editorKeys: EditorKeys {
        let covered = sheet == .export || showAddClips || pickOverlay || renaming || adding || systemAddClips || systemOverlay
        let editing = model.pick == nil && model.slip == nil
        let clip = model.selectedIndex != nil
        let overlay = model.selectedOverlayIndex != nil
        let nothing = !clip && !overlay && model.selectedAudioIndex == nil && model.selectedStackIndex == nil
            && !(model.captionsSelected && model.project.captions != nil)
        return EditorKeys(
            enabled: !textEditing && !covered,
            hasClips: !model.project.clips.isEmpty,
            canUndo: model.canUndo,
            canRedo: model.canRedo,
            canSplit: editing && (clip || overlay || nothing || model.selectedAudioIndex != nil) && !model.project.clips.isEmpty,
            canDuplicate: editing && (clip || overlay || model.selectedAudioIndex != nil),
            canDelete: pinnedDelete != nil,
            canKeyframe: pro && (clip || overlay || model.selectedStackIndex != nil),
            run: runKey)
    }

    private func runKey(_ k: EditorKey) {
        switch k {
        case .play: model.togglePlay()
        case .frame(let d): stepTime(Double(d) / EditorModel.fps)
        case .second(let d): stepTime(Double(d))
        case .cut(let d): jumpToCut(d)
        case .start: model.pause(); model.scrub(to: 0)
        case .end: model.pause(); model.scrub(to: model.lastFrameTime)
        case .undo: model.undo()
        case .redo: model.redo()
        case .split: splitKey()
        case .duplicate: duplicateKey()
        case .delete: pinnedDelete?()
        case .keyframe: keyframeKey()
        case .done: doneKey()
        case .close: closeKey()
        case .zoom(let d): zoomKey(d)
        case .export: model.pause(); sheet = .export
        case .fullscreen: withAnimation(.easeOut(duration: 0.2)) { model.fullscreen.toggle() }
        }
    }

    private func stepTime(_ dt: Double) {
        model.pause()
        model.scrub(to: model.frameTime(model.currentTime + dt))
    }

    /// Up / down: the playhead to the cut before or after it (and the very start or end).
    private func jumpToCut(_ dir: Int) {
        model.pause()
        let t = model.currentTime
        let cuts = model.project.clipStarts + [model.lastFrameTime]
        let half = 0.5 / EditorModel.fps
        let to = dir < 0 ? cuts.filter { $0 < t - half }.max() ?? 0 : cuts.filter { $0 > t + half }.min()
        if let to { model.scrub(to: model.frameTime(to)) }
    }

    /// ⌘B: the same as the Split button for what is selected (nothing selected: everything under the playhead).
    private func splitKey() {
        if model.selectedOverlayIndex != nil { model.splitOverlay() }
        else if model.selectedAudioIndex != nil { model.splitAudio() }
        else if model.captionsSelected { model.splitCaption() }
        else if model.selectedIndex != nil { model.split() }
        else { model.splitAll() }
    }

    private func duplicateKey() {
        if model.selectedOverlayIndex != nil { model.duplicateOverlay() }
        else if model.selectedAudioIndex != nil { model.duplicateAudio() }
        else if model.selectedIndex != nil { model.duplicateSelected() }
    }

    private func keyframeKey() {
        if model.selectedOverlayIndex != nil { model.toggleOverlayKey() }
        else if model.selectedIndex != nil || model.selectedStackIndex != nil { model.toggleKeyframe() }
    }

    /// Return: keep what is open (slipping, picking), close the panel, or finish the selection.
    private func doneKey() {
        if model.slip != nil { model.finishSlip(apply: true); return }
        if let pk = model.pick {
            if model.pickIsEnough(pk) { model.finishPick(apply: true) }
            return
        }
        if model.fullscreen { withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = false }; return }
        if sheet != nil { sheet = nil; return }
        finishSelection?()
    }

    /// Escape: back out of what is open, one step at a time.
    private func closeKey() {
        if model.slip != nil { model.finishSlip(apply: false); return }
        if model.pick != nil { model.finishPick(apply: false); return }
        if model.fullscreen { withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = false }; return }
        if sheet != nil { sheet = nil; return }
        finishSelection?()
    }

    /// ⌘= / ⌘-: zoom the timeline around the playhead (the same range as pinching).
    private func zoomKey(_ dir: Int) {
        let k: CGFloat = dir > 0 ? 1.5 : 1 / 1.5
        let px: CGFloat = model.pxPerSec * k
        model.pxPerSec = min(max(px, 6), 800)
    }
}


/// Crop keyframes (iOS 1.4.1): over the timeline while the Crop panel is folded. The timeline is only to look at:
/// a drag moves the playhead (it sticks to keyframes as it passes, like scrubbing), two fingers zoom, and nothing
/// on it can be picked, moved or trimmed.
private struct TimelineViewOnly: View {
    @ObservedObject var model: EditorModel
    @State private var from: Double?
    @State private var zoomFrom: CGFloat?

    var body: some View {
        Color.black.opacity(0.001)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        if from == nil {
                            if model.isPlaying { model.pause() }
                            from = model.currentTime
                        }
                        guard let t0 = from, zoomFrom == nil else { return }
                        let t = t0 - Double(v.translation.width / max(model.pxPerSec, 1))
                        model.scrubFrame(to: min(max(0, t), model.duration))
                    }
                    .onEnded { _ in from = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in
                        if zoomFrom == nil { zoomFrom = model.pxPerSec }
                        model.pxPerSec = min(max((zoomFrom ?? model.pxPerSec) * v.magnification, 6), 800)
                    }
                    .onEnded { _ in zoomFrom = nil }
            )
            .accessibilityHidden(true)
    }
}
