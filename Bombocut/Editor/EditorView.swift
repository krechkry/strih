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
    /// Mac: width of the tool bar's scroll area, so a short row of tools sits in the middle.
    @State private var toolRowWidth: CGFloat = 0
    /// Mac: the tools the bar shows now (all of them, also those inside categories), for the Clip menu.
    @State private var macTools: [ToolItem] = []
    /// Mac: the Find a feature window is open (Shift+Space, block 27), with what it was opened with typed in.
    @State private var finding: String?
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
    /// Mac: an .srt dropped from the Finder while there are captions: waiting for where its lines go.
    @State private var droppedSRT: URL?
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
    @State private var windowWidth: CGFloat = 0
    /// The side panel's height (Mac), for the menus that open over it.
    @State private var sideHeight: CGFloat = 400
    /// Typing in any text field: single-key shortcuts (space, arrows, delete) go to the text instead.
    @State private var textEditing = false
    /// Mac: Storage and Settings, opened from the corner of the bottom strip.
    @State private var showStorage = false
    @State private var showSettings = false
    private let store: ProjectStore
    /// Typing in a panel: it shrinks to the text field above the keyboard so the preview stays visible.
    private var typing: Bool { keyboard > 60 && sheet != nil && sheet != .export && !model.textMenuOpen }
    private let compactPanel: CGFloat = 150
    /// Crop keyframes (iOS 1.4.1): a keyframe added in the Crop panel folds it down to one row, so the timeline
    /// shows (to see the keyframes and scrub). A swipe up on the row brings the whole panel back.
    @State private var cropKeys = false
    private var cropKeysShown: Bool { !Device.mac && sheet == .crop && cropKeys && model.cropPanelOpen && !typing }
    /// The folded Crop panel: its handle row and one row of buttons, just covering the toolbar.
    private let cropKeysPanel: CGFloat = 34 + 76 + 8

    /// The height an open panel takes now (typing and folded Crop make it smaller).
    private func shownPanelHeight(_ s: EditorSheet) -> CGFloat {
        if typing { return compactPanel }
        if cropKeysShown { return cropKeysPanel }
        return panelHeight(s) + Panel<EmptyView>.extra
    }

    private func foldCrop(_ fold: Bool) {
        guard cropKeys != fold else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(duration: 0.32, bounce: 0.08)) { cropKeys = fold }
    }
    @ObservedObject private var speechStatus = SpeechStatus.shared
    @ObservedObject private var clipboard = ClipboardWatch.shared

    /// Mac, a wide window: panels open on the right next to the video instead of over the bottom half, and the
    /// timeline keeps the whole width. iPhone and iPad: always the bottom panel.
    private var sideLayout: Bool {
        guard Device.mac else { return false }
        let w = windowWidth > 0 ? windowWidth : Device.window.width
        return w >= 860
    }

    /// Mac: the View menu's Control size and the sizes that go with it (`App/MacMetrics.swift`).
    @AppStorage(MacSize.key) private var macSizeRaw = ""
    private var mm: MacMetrics { MacMetrics(size: MacSize.from(macSizeRaw)) }
    /// Mac: the widths of the workspace and the panel, dragged by their edge (points on the screen at Normal, so
    /// they grow with the Control size). 0 = not dragged yet.
    @AppStorage("macWorkspaceWidth") private var workspaceDragged: Double = 0
    @AppStorage("macPanelWidth") private var panelDragged: Double = 0

    /// The side panel's width now: dragged or the default, within its range, and never so wide that the video
    /// gets less than about 420 points.
    private var sidePanelWidth: CGFloat {
        let r = mm.panelRange
        let want = panelDragged > 0 ? mm.pt(panelDragged) : mm.panelDefault
        let room = windowWidth - (showWorkspace ? workspaceNow + 10 : 0) - 420
        return max(min(min(max(want, r.lowerBound), r.upperBound), room), 360)
    }

    /// Mac (block 29): the Inspector right of the video while no tool panel is open (top bar button, remembered).
    @AppStorage("macInspector") private var inspectorOn = true
    private var inspectorShown: Bool {
        sideLayout && inspectorOn && sideSheet == nil && sheet != .trackPick && windowWidth >= 1100
    }
    /// The column right of the video holds something: a tool panel or the Inspector (same width, the video
    /// doesn't jump when one replaces the other).
    private var rightColumn: Bool { sideSheet != nil || inspectorShown }

    private var inspector: some View {
        MacInspector(model: model, open: { s in model.pause(); sheet = s }, close: { inspectorOn = false })
    }

    /// The panel shown on the right (Mac). Picking a subject stays at the bottom: it covers the clips it scrubs.
    private var sideSheet: EditorSheet? {
        guard sideLayout, let s = sheet, s != .export, s != .trackPick else { return nil }
        return s
    }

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
        return min(naturalHeight(s), maxPanel)
    }

    /// Panels that don't scroll by themselves get a scroll view (they can be cut to half the screen).
    private func scrollsItself(_ s: EditorSheet) -> Bool {
        switch s {
        case .overlay, .captions, .mask, .chromaKey, .animation, .speech, .autotune, .stabilize, .background, .audio, .filters, .export, .trackPick, .silence, .beats: return true
        default: return false
        }
    }

    private func naturalHeight(_ s: EditorSheet) -> CGFloat {
        switch s {
        case .export: return 0
        case .canvas: return 124
        case .background: return 380
        case .volume: return 400
        case .speed: return model.selectedStackIndex != nil ? 300 : 620
        case .adjust: return 470
        case .captions: return 420
        case .stabilize: return 440
        case .track: return 360
        case .overlay: return 430
        case .mask: return 540
        case .chromaKey: return 470
        case .motionBlur: return 350
        case .animation: return 400
        case .layout: return 250
        case .guides: return 420
        case .audio: return 450
        case .speech: return 470
        case .autotune: return 470
        case .easing: return 330
        case .autoZoom: return 470
        case .crop: return 500
        case .filters: return 500
        case .overlayTrack: return 330
        case .silence: return 600
        case .beats: return model.selectedAudioIndex == nil ? 300 : 520
        case .autoMix: return 560
        case .fx: return 560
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
        if let s = sheet, s != .export, sideSheet == nil {
            Panel(height: shownPanelHeight(s), check: !typing && !Device.mac,
                  grabAbove: ![.crop, .autoZoom, .mask, .trackPick].contains(s),
                  close: { sheet = nil }, swipeUp: cropKeysShown ? { foldCrop(false) } : nil) {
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
            // iPad: color and font menus open over the panel (the bottom half, the video stays in view)
            .panelMenuHost()
            .overlay(alignment: .topTrailing) {
                // undo / redo for what was done in this panel (Speed has its own, for the curve). Mac: undo, redo and
                // the keyframe are in the tool bar (one place for each control, plan of block 18)
                if s != .speed && s != .trackPick && !typing && !cropKeysShown && !Device.mac {
                    PanelUndoBar(model: model).offset(y: -52).padding(.trailing, 14)
                }
            }
            .overlay(alignment: .topLeading) { panelKeys(s) }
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

    /// Mac: the open panel on the right of the video, as tall as the room above the timeline. On top its name and a
    /// cross (or Escape). Undo, redo and the keyframe live in the tool bar, so nothing floats over the panel.
    private func sidePanel(_ s: EditorSheet) -> some View {
        Panel(height: 0, check: s != .silence, grabAbove: false, side: true, title: panelTitle(s), close: { sheet = nil }) {
            if scrollsItself(s) {
                panelContent(s)
            } else {
                ScrollView(.vertical) { panelContent(s) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
        .panelMenuHost()
        .id(s)
        .environment(\.startEyedropper, startEyedropper)
        .environment(\.panelHeight, sideHeight)
        // tall: panels show more at once (sections instead of tabs, presets as a grid across the width)
        .environment(\.panelSide, true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { sideHeight = $0 }
    }

    /// The keyframe diamond and previous / next keyframe, floating above panels that edit keyframed values
    /// (left, level with undo / redo).
    @ViewBuilder
    private func panelKeys(_ s: EditorSheet) -> some View {
        if pro, !typing, !Device.mac, !cropKeysShown, s == .adjust || s == .overlay || s == .crop, model.keysSelection {
            PanelKeyBar(model: model, added: { if s == .crop && model.cropPanelOpen { foldCrop(true) } })
                .offset(y: -52).padding(.leading, 14)
        }
    }

    /// Mac: the name on top of the side panel (the tool's name from the tool bar).
    private func panelTitle(_ s: EditorSheet) -> String {
        switch s {
        case .export: return "Export"
        case .canvas: return "Aspect"
        case .background: return "Background"
        case .volume: return "Volume"
        case .speed: return "Speed"
        case .adjust: return "Adjust"
        case .captions: return "Captions"
        case .stabilize: return "Stabilize"
        case .track, .trackPick, .overlayTrack: return "Track"
        case .overlay:
            switch OverlaySheet.Tab(rawValue: model.overlayTab ?? "") {
            case .animation:
                let text = model.selectedOverlayIndex.map { model.project.overlays[$0].isText } ?? false
                return Device.mac && text ? "In / Out" : "Transition"
            case .blend: return "Composite"
            case .speed: return "Speed"
            default: return "Text"
            }
        case .mask: return "Mask"
        case .chromaKey: return "Chroma Key"
        case .motionBlur: return "Motion blur"
        case .animation: return "Transition"
        case .layout: return "Socials overlay"
        case .guides: return "Guides"
        case .audio: return "Audio"
        case .speech: return "Speech"
        case .autotune: return "Autotune"
        case .easing: return "Easing"
        case .autoZoom: return "AutoZoom"
        case .crop: return model.transformTab == .crop ? "Crop" : "Transform"
        case .filters: return "Filters"
        case .silence: return "Remove silence"
        case .beats: return "Beats"
        case .autoMix: return "Auto Mix"
        case .fx: return "Effects"
        case .adjustArea: return "Area"
        }
    }

    /// The folded Crop panel: keyframe and previous / next on the left, Crop (tap or swipe up for the whole panel)
    /// in the middle, undo / redo on the right. The crop on the preview keeps working.
    private var cropKeysRow: some View {
        HStack(spacing: 8) {
            PanelKeyBar(model: model)
            Spacer(minLength: 4)
            Button { foldCrop(false) } label: {
                VStack(spacing: 0) {
                    Image(systemName: "chevron.up").font(.system(size: 12, weight: .heavy))
                    Text(loc("Crop")).font(.pSubheadline.weight(.heavy)).lineLimit(1)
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
        case .autotune: AutotuneSheet(model: model)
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
        case .trackPick: TrackPickPanel(model: model) {
            let back: EditorSheet? = model.pinPickOverlay != nil ? .overlayTrack : model.stabilizeOnSubject ? .stabilize
                : model.editedTracking != nil ? .track : nil
            model.cancelTrackPick()
            sheet = back
        }
        }
    }

    private var previewLift: CGFloat {
        guard let s = sheet, s != .export, sideSheet == nil else { return 0 }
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
        self.store = store
        self.onClose = onClose
    }

    /// Bombo's practice project (`HelperSandbox`): the model is made outside, on the practice store.
    init(model: EditorModel, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.store = model.store
        self.onClose = onClose
    }

    /// This is Bombo's practice editor, over the user's own (`HelperSandbox`).
    @Environment(\.helperPractice) private var practice

    var body: some View {
        let _ = ZoomBench.count("editor")
        macHandlers(keyHandlers(audioHandlers(importDialogs(touchLayers(editor)))))
            // Mac: the sizes of the bars, tools and panels (View > Control size)
            .environment(\.mac, mm)
            // Mac: the first time a project opens, pick how big the controls are (block 30)
            .modifier(MacSizeChooser())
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

    /// Mac (and iPad for dropped files): the window's title, files dragged in from the Finder (kept apart so the
    /// compiler can check the body quickly).
    private func macHandlers<V: View>(_ v: V) -> some View {
        v
        // files from the Finder: clips go to the end, sound to the sound rows
        .fileDrop("Drop to add to the project") { urls in dropped(urls) }
        .confirmationDialog(loc("Import SRT"), isPresented: Binding(get: { droppedSRT != nil }, set: { if !$0 { droppedSRT = nil } }),
                            titleVisibility: .visible) {
            let k = model.project.activeCaption
            Button("Replace the captions in this track") { importDroppedSRT(.replace(k)) }
            Button("Add to this track") { importDroppedSRT(.add(k)) }
            Button("New captions track") { importDroppedSRT(.newTrack) }
            Button("Cancel", role: .cancel) { droppedSRT = nil }
        }
        // Mac: the window's title is the project's name
        .onAppear {
            MacWindow.title(model.project.name)
            // Claude (MCP): this is the editor its tools work in
            BomboLink.editor = model
            BomboLink.showExport = { model.pause(); sheet = .export }
            // block 29: Finder files dropped on the timeline (its own drop takes them first)
            MacDropBridge.files = { urls in dropped(urls) }
        }
        .onChange(of: model.project.name) { _, n in MacWindow.title(n) }
        // Mac: Find a feature (Shift+Space) over the whole editor
        .overlay {
            if let finding {
                FeatureFinderView(features: FeatureCatalog.editor(model, tools: macTools, actions: FinderActions(
                                    export: { sheet = .export }, settings: { showSettings = true })),
                                  selection: model.finderSelection.title,
                                  filterPictures: { await model.filterTilePictures($0) },
                                  initialQuery: finding, clipsHint: model.finderSelection.isClips ? model.finderClipIDs.count : 0) { self.finding = nil }
            }
        }
        .onDisappear {
            MacWindow.title(nil)
            if BomboLink.editor === model { BomboLink.editor = nil; BomboLink.showExport = nil }
            MacDropBridge.files = nil
        }
    }

    private func dropped(_ urls: [URL]) {
        // subtitles: into the captions (a new track when there are none yet, otherwise it asks where)
        if let srt = urls.first(where: FileDrop.isSubtitles) {
            if model.project.captionTracks.isEmpty { model.importCaptionsSRT(srt, mode: .newTrack) } else { droppedSRT = srt }
        }
        let files = urls.filter { !ProjectFile.isProjectFile($0) && !FileDrop.isSubtitles($0) }
        let sounds = files.filter(FileDrop.isSound)
        let clips = files.filter { !FileDrop.isSound($0) }
        Task {
            if !clips.isEmpty { await addFiles(clips) }
            for u in sounds { await model.addAudioFile(u) }
        }
    }

    private func importDroppedSRT(_ mode: CaptionImport.Mode) {
        guard let url = droppedSRT else { return }
        droppedSRT = nil
        model.importCaptionsSRT(url, mode: mode)
    }

    /// Converting old camera files: the question first, then what didn't make it (kept apart so the compiler can check the body quickly).
    private func importDialogs<V: View>(_ v: V) -> some View {
        v
        .alert(String(format: loc("%lld of these are already in BOMBOCUT"), alreadyPicked?.already.count ?? 0),
               isPresented: Binding(get: { alreadyPicked != nil }, set: { if !$0 { alreadyPicked = nil } })) {
            Button("Skip them") { continueAfterAlready(skip: true) }.macDefaultAction()
            Button("Use them again") { continueAfterAlready(skip: false) }
            Button("Cancel", role: .cancel) { alreadyPicked = nil }
        } message: {
            Text("You imported them before. Skip them, or use them again: nothing gets converted or copied twice.")
        }
        .alert(loc("BOMBOCUT needs to convert your old ass files to a usable format, proceed?"),
               isPresented: Binding(get: { confirmConvert != nil }, set: { if !$0 { confirmConvert = nil } })) {
            Button("Proceed") {
                let files = confirmConvert ?? []
                confirmConvert = nil
                Task { await importPickedFiles(files) }
            }
            .macDefaultAction()
            Button("Cancel", role: .cancel) { confirmConvert = nil }
        } message: {
            Text("It can take a little while. Your original files stay as they are.")
        }
        .alert(loc("Not everything came in"), isPresented: Binding(get: { importProblems != nil }, set: { if !$0 { importProblems = nil } })) {
            Button("OK", role: .cancel) {}.macDefaultAction()
        } message: { Text(importProblems ?? "") }
    }

    /// Picking, importing and editing sound (kept apart so the compiler can check the body quickly).
    private func audioHandlers<V: View>(_ v: V) -> some View {
        clipHandlers(v)
        .onChange(of: model.openAudioPanel) { _, open in
            if open { model.openAudioPanel = false; sheet = .audio }
        }
        .onChange(of: model.selectedAudioID) { old, id in
            if id == nil && (sheet == .audio || (sheet == .speech && old != nil)) { sheet = nil }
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
        .alert(loc("Audio"), isPresented: Binding(get: { model.audioError != nil }, set: { if !$0 { model.audioError = nil } })) {
            Button("OK", role: .cancel) {}.macDefaultAction()
        } message: { Text(model.audioError ?? "") }
    }

    private func clipHandlers<V: View>(_ v: V) -> some View {
        v
        .onChange(of: model.trackPick) { _, on in
            if on { sheet = .trackPick } else if sheet == .trackPick { sheet = nil }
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
            // Mac: media comes from the disk first (Photos has its own menu item)
            if open { model.openAddClips = false; if Device.mac { addFromFiles() } else { showAddClips = true } }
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
        .confirmationDialog(loc("Delete"), isPresented: $confirmRemoveCaptions, titleVisibility: .visible) {
            if model.tappedCaption != nil {
                Button("Delete one line", role: .destructive) { model.deleteTappedCue() }
            }
            Button("Delete the whole track", role: .destructive) {
                model.captionsSelected = false
                model.setCaptions(nil)
            }
        }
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

    /// The Stack's panels close with it (a clip selected instead keeps its own).
    private func stackDeselected(_ id: UUID?) {
        guard id == nil, model.selectedIndex == nil, model.selectedOverlayIndex == nil, let s = sheet else { return }
        if [EditorSheet.adjust, .filters, .crop, .autoZoom, .volume, .fx].contains(s) { sheet = nil }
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
        model.transformPanelOpen = s == .crop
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

    /// The video, and on the Mac the open panel beside it.
    private var previewRow: some View {
        HStack(spacing: 0) {
            if showWorkspace {
                Workspace(model: model, tools: macTools, openTool: sideSheet.map(panelTitle))
                    .frame(width: workspaceNow)
                    .padding(.leading, 10)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                // Mac: drag the edge to make the workspace wider or narrower
                WidthHandle(width: workspaceNow, grows: 1, set: setWorkspaceWidth) { workspaceDragged = 0 }
                    .padding(.bottom, 8)
            }
            playerColumn
                .padding(.leading, showWorkspace ? 0 : 12)
                .padding(.trailing, rightColumn ? 0 : 12)
                .frame(maxHeight: .infinity)
                .background { panelDismissArea }
            if let s = sideSheet {
                WidthHandle(width: sidePanelWidth, grows: -1, set: setPanelWidth) { panelDragged = 0 }
                    .padding(.bottom, 8)
                sidePanel(s)
                    .frame(width: sidePanelWidth)
                    .padding(.trailing, 10)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if inspectorShown {
                WidthHandle(width: sidePanelWidth, grows: -1, set: setPanelWidth) { panelDragged = 0 }
                    .padding(.bottom, 8)
                inspector
                    .frame(width: sidePanelWidth)
                    .padding(.trailing, 10)
                    .padding(.bottom, 8)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: sideSheet)
        .animation(.easeOut(duration: 0.25), value: inspectorShown)
    }

    /// The video; on the Mac with playing and the time right under it (the only place they are, plan of block 18).
    @ViewBuilder
    private var playerColumn: some View {
        if Device.mac {
            VStack(spacing: 0) {
                PreviewArea(model: model)
                    .helperAnchor(HelperAnchor.editorPreview)
                macTransport
                    .opacity(model.trackPick ? 0.2 : 1)
                    .allowsHitTesting(!model.trackPick)
            }
        } else {
            PreviewArea(model: model)
                .helperAnchor(HelperAnchor.editorPreview)
        }
    }

    /// Mac: a dragged width (code points) kept as points on the screen at Normal, within the range.
    private func setWorkspaceWidth(_ w: CGFloat) {
        let r = mm.workspaceRange
        workspaceDragged = Double(min(max(w, r.lowerBound), r.upperBound) / mm.pt(1000) * 1000)
    }

    private func setPanelWidth(_ w: CGFloat) {
        let r = mm.panelRange
        panelDragged = Double(min(max(w, r.lowerBound), r.upperBound) / mm.pt(1000) * 1000)
    }

    /// Mac: the tool bar sits above the timeline (not at the window's bottom edge). While picking a subject it goes
    /// back to the bottom, because that panel covers everything below the clip strip.
    /// Mac, wide window: the workspace (media, effects, transitions, assets) left of the video.
    private var showWorkspace: Bool { sideLayout && windowWidth >= 1300 }

    /// Music: on the Mac its own tab in the workspace (block 34), when the workspace is in view; else the panel.
    private func openMusic() {
        model.pause()
        if Device.mac && workspaceShown {
            UserDefaults.standard.set(Workspace.Tab.music.rawValue, forKey: "macWorkspaceTab")
        } else {
            showRobo = true
        }
    }

    /// Sound library: on the Mac its own tab in the workspace (block 35), when the workspace is in view; else the panel.
    private func openLibrary() {
        guard SoundLibraryFeature.on else { return }
        model.pause()
        if Device.mac && workspaceShown {
            UserDefaults.standard.set(Workspace.Tab.sounds.rawValue, forKey: "macWorkspaceTab")
        } else {
            showLibrary = true
        }
    }

    /// The workspace's width: dragged or the default, within its range, the same for every tab. Never so wide that
    /// the video gets less than about 440 points.
    private var workspaceNow: CGFloat {
        let r = mm.workspaceRange
        // one width for every tab, so the video never jumps when the tab changes (block 25a, K-13)
        var want = workspaceDragged > 0 ? mm.pt(workspaceDragged) : mm.workspaceDefault
        want = min(max(want, r.lowerBound), r.upperBound)
        let room = windowWidth - (rightColumn ? mm.panelRange.lowerBound + 22 : 0) - 440
        return max(min(want, room), 300)
    }

    private var toolbarAbove: Bool { Device.mac && sheet != .trackPick }

    /// Transport, tools and the timeline (on the Mac in the tall layout: under the panels, right of the video).
    private var bottomStack: some View {
        VStack(spacing: 0) {
            // picking a subject: only the picture and the clips to scrub through stay alive
            // (Mac: the transport is under the video, `playerColumn`)
            if !Device.mac {
                transport
                    .opacity(model.trackPick ? 0.2 : 1)
                    .allowsHitTesting(!model.trackPick)
            }
            // Mac: the tools sit between the player and the timeline, the timeline reaches the bottom
            if toolbarAbove {
                toolbar
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                    // Mac: drag the line between the video and the tools to make the timeline taller or shorter
                    .overlay(alignment: .top) {
                        HeightHandle(height: macTimelineHeight(nil), set: setTimelineHeight) { timelineShare = 0.38 }
                            .offset(y: -7)
                    }
            }
            // Mac: the timeline's rows and headers grow with the Control size (read before the lanes are measured)
            let _ = Device.mac ? (TimelineRows.scale = MacMetrics.toCode * mm.size.factor) : ()
            let lanes = LaneLayout(model.project, pro: pro, liveTake: model.voiceover?.recording == true, newCaption: model.captionGhostLane,
                                   anim: model.animBandHeight)
            HStack(spacing: 0) {
                // Mac: a header for each row (V1, V2..., A1..., captions) with lock, eye, mute, solo, volume
                let tall = macTimelineHeight(lanes)
                if Device.mac { TrackHeaders(model: model, lanes: lanes, add: macAdd, height: tall).frame(height: tall) }
                TimelineView(model: model)
                    .frame(height: tall)
                    .helperAnchor(HelperAnchor.editorTimeline)
                    .overlay(alignment: .topLeading) {
                        // Mac: time 0 is at the left edge, the + buttons are in the track headers
                        if !Device.mac {
                            addIsland(lanes)
                                .helperAnchor(HelperAnchor.editorAdd)
                                .opacity(model.trackPick || cropKeysShown ? 0 : 1)
                                .allowsHitTesting(!model.trackPick && !cropKeysShown)
                        }
                    }
                    // folded Crop panel (iPhone, iPad): the timeline is only to look at and scrub
                    .overlay { if cropKeysShown { TimelineViewOnly(model: model) } }
            }
            // a new Control size: the rows read their heights again
            .id(mm.size)
            .padding(.bottom, toolbarAbove ? 8 : 0)
            if !toolbarAbove { toolbar }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bottomHeight = $0 }
    }

    /// Mac, a vertical video: the player can sit on the left as tall as the window (inbox 2026-11-30), with the
    /// workspace, the open panel, the tools and the timeline beside it. Switched in the top bar, remembered.
    @AppStorage("macTallPlayer") private var tallPlayer = false

    /// The project is vertical (taller than wide): only then the tall player is offered.
    private var verticalProject: Bool { model.project.canvas.aspect < 0.9 }

    /// Picking a subject keeps the usual layout: its panel covers the bottom across the whole window.
    private var tallLayout: Bool {
        tallPlayer && sideLayout && verticalProject && windowWidth >= 1000 && sheet != .trackPick
    }

    /// The tall player's width: the video at the window's full height, never more than about half the window.
    private var tallPreviewWidth: CGFloat {
        let h = max(200, windowHeight - mm.topBar - mm.statusHeight - mm.transportHeight - 16)
        return min((h * CGFloat(model.project.canvas.aspect)).rounded() + 24, (windowWidth * 0.45).rounded())
    }

    /// Tall layout: the workspace stays while there's room for it next to an open panel.
    private var tallWorkspace: Bool {
        let right = windowWidth - tallPreviewWidth
        let ws = mm.workspaceRange.lowerBound
        return right >= (rightColumn ? ws + sidePanelWidth + 42 : ws + 20)
    }

    /// The workspace is on screen (its buttons are in the top bar then).
    private var workspaceShown: Bool { tallLayout ? tallWorkspace : showWorkspace }

    /// Tall layout: the video on the left, everything else on the right.
    private var tallRow: some View {
        let panel = sideSheet
        let workspace = tallWorkspace
        return HStack(spacing: 0) {
            playerColumn
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .frame(width: tallPreviewWidth)
                .frame(maxHeight: .infinity)
                .background { panelDismissArea }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if workspace {
                        // it takes whatever room the open panel leaves
                        Workspace(model: model, tools: macTools, openTool: sideSheet.map(panelTitle))
                            .frame(maxWidth: .infinity)
                            .transition(.opacity)
                    }
                    if let s = panel {
                        WidthHandle(width: sidePanelWidth, grows: -1, set: setPanelWidth) { panelDragged = 0 }
                            .padding(.horizontal, -10)
                        sidePanel(s)
                            .frame(width: sidePanelWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else if inspectorShown {
                        WidthHandle(width: sidePanelWidth, grows: -1, set: setPanelWidth) { panelDragged = 0 }
                            .padding(.horizontal, -10)
                        inspector
                            .frame(width: sidePanelWidth)
                            .transition(.opacity)
                    }
                    if !workspace && !rightColumn { Color.clear }
                }
                .padding(.trailing, 10)
                .padding(.bottom, 8)
                .frame(maxHeight: .infinity)
                .animation(.easeOut(duration: 0.25), value: panel)
                bottomStack
            }
        }
    }

    /// Mac (block 29): the Inspector on / off; lime while it's on.
    /// Not lime (that is Export's color): a lime icon while the Inspector is what the right column shows. With a
    /// tool panel there, a click closes the panel and the Inspector comes back (block 29 critic K-2).
    private var inspectorButton: some View {
        let shown = inspectorShown
        return Button {
            withAnimation(.easeOut(duration: 0.25)) {
                if sideSheet != nil && inspectorOn { sheet = nil } else { inspectorOn.toggle() }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sidebar.right").foregroundStyle(shown ? Theme.accent : .white.opacity(0.85))
                Text(loc("Inspector")).foregroundStyle(.white.opacity(shown ? 1 : 0.85))
            }
            .font(pillFont)
            .padding(.horizontal, mm.pt(12)).frame(height: pillHeight)
            .background(Theme.panel2, in: Capsule())
            .overlay { if shown { Capsule().strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .help(loc("Show or hide the Inspector"))
        .accessibilityLabel(loc("Inspector"))
    }

    /// Mac, vertical video: the big player on the left on / off; lime while it's on.
    private var tallPlayerButton: some View {
        Button { withAnimation(.easeOut(duration: 0.25)) { tallPlayer.toggle() } } label: {
            Image(systemName: "rectangle.lefthalf.inset.filled")
                .font(pillFont)
                .foregroundStyle(tallPlayer ? .black : .white.opacity(0.85))
                .frame(width: pillIconWidth, height: pillHeight)
                .background(tallPlayer ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .help(loc("Big player on the left"))
        .accessibilityLabel(loc("Big player on the left"))
    }

    private var editor: some View {
        ZStack {
            VStack(spacing: 0) {
                // a panel open: no top bar, the picture gets that room
                // (Mac, wide window: the panel is beside the video, so the top bar stays)
                if sheet == nil || sheet == .export || sideLayout { topBar.transition(.move(edge: .top).combined(with: .opacity)) }
                if tallLayout {
                    tallRow
                } else {
                    previewRow
                    // an open panel covers the bottom: shrink the preview so it stays fully visible above it
                    Color.clear.frame(height: previewLift)
                    bottomStack
                }
                // Mac: the bottom edge is where a hidden Dock slides up, so only a quiet info strip lives there
                if Device.mac {
                    MacStatusBar(projectName: model.project.name,
                                 storage: { model.pause(); showStorage = true },
                                 settings: { model.pause(); showSettings = true })
                }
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
        .sheet(isPresented: $showStorage) { StorageView().environmentObject(store) }
        .sheet(isPresented: $showSettings) { SettingsView() }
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
        .alert(loc("Rename project"), isPresented: $renaming) {
            TextField("Name", text: $renameText)
            Button("Save") { model.rename(renameText) }.macDefaultAction()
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

    // Mac: the top bar's pills (workspace, socials, guides, Export) in the size from `MacMetrics`
    private var pillHeight: CGFloat { Device.mac ? mm.tabHeight : 28 }
    private var pillFont: Font { Device.mac ? .system(size: mm.tabFont, weight: .bold) : .footnote.weight(.bold) }
    private var pillIconWidth: CGFloat { Device.mac ? mm.pt(42) : 34 }

    private var topBar: some View {
        HStack(spacing: Device.mac ? mm.pt(6) : 6) {
            Button { onClose() } label: {
                Image(systemName: "chevron.left")
                    .font(Device.mac ? .system(size: mm.tabIcon, weight: .semibold) : .body.weight(.semibold))
                    .frame(width: Device.mac ? mm.pt(40) : 40, height: Device.mac ? mm.pt(40) : 40)
            }
            .helperAnchor(HelperAnchor.editorBack)
            // Mac, wide window: what the workspace on the left shows, with names
            if workspaceShown {
                // tall player: the buttons sit above the workspace, right of the video
                if tallLayout { Color.clear.frame(width: max(0, tallPreviewWidth - (Device.mac ? mm.pt(40) + mm.pt(16) : 54)), height: 1) }
                WorkspaceTabs().padding(.trailing, 6)
            }
            if let pill = statusPill {
                pill
            }
            Spacer()
            // the apps' layouts are for vertical videos only (Mac, block 29: both live under the video, `macTransport`)
            // first pick of the free room (before the spacer), so the full label shows whenever it fits
            if !Device.mac && pro && SafeZone.fits(aspect: model.project.canvas.aspect) { safeZoneMenu().layoutPriority(1) }
            if !Device.mac && pro { guidesMenu }
            if sideLayout && verticalProject && windowWidth >= 1000 { tallPlayerButton }
            if sideLayout && windowWidth >= 1100 { inspectorButton }
            // Bombo's guides point at the iPhone layout: not on the Mac until they know its bars (block 38)
            if !Device.mac { HelperButton(anchor: HelperAnchor.editorHelp) { model.pause() } }
            // picking a captions track: Export dims, so the lime check on the card is the one thing to tap
            let dim = model.captionTrackPick != nil
            Button { model.pause(); sheet = .export } label: {
                Text("Export")
                    .font(pillFont)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(dim ? Theme.muted : .black)
                    .padding(.horizontal, Device.mac ? mm.pt(14) : 11).frame(height: pillHeight)
                    .background(dim ? Theme.panel2 : Theme.accent, in: Capsule())
            }
            .disabled(model.project.clips.isEmpty)
            .helperAnchor(HelperAnchor.editorExport)
            .padding(.leading, 4)
        }
        .tint(.white)
        .padding(.horizontal, Device.mac ? mm.pt(10) : 8)
        .frame(height: Device.mac ? mm.topBar : 50)
    }

    /// Opens the social layout panel; shows which app's layout is on.
    private func safeZoneMenu(short: Bool = false) -> some View {
        let on = safeZoneAlways && safeZone != .off
        // a narrow screen with a status pill: just the icon, so Export always stays in view
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.dashed")
                if !short { Text(loc(on ? safeZone.short : "Socials overlay")).lineLimit(1) }
            }
            .fixedSize()
            Image(systemName: "rectangle.dashed")
        }
        .font(pillFont)
        .foregroundStyle(on ? .black : .white.opacity(0.85))
        .padding(.horizontal, Device.mac ? mm.pt(12) : 11).frame(height: pillHeight)
        .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        .contentShape(Capsule())
        .help(loc("Socials overlay"))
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
            .font(pillFont)
            .foregroundStyle(on ? .black : .white.opacity(0.85))
            .frame(width: pillIconWidth, height: pillHeight)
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
                        Image(systemName: icon).font(.pCaption.weight(.bold)).foregroundStyle(tint)
                    }
                    Text(loc(text)).font(.pCaption.weight(.bold)).lineLimit(1)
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
                    Button { model.pause(); sheet = .easing } label: {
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
                        Image(systemName: "arrow.uturn.backward").font(.pBody.weight(.semibold))
                            .frame(width: 32, height: OutlinedGroup.height).contentShape(Rectangle())
                    }
                    .disabled(!model.canUndo)
                    Button { model.redo() } label: {
                        Image(systemName: "arrow.uturn.forward").font(.pBody.weight(.semibold))
                            .frame(width: 32, height: OutlinedGroup.height).contentShape(Rectangle())
                    }
                    .disabled(!model.canRedo)
                }
                .outlinedGroup()
                .padding(.trailing, 2)
                .helperAnchor(HelperAnchor.editorUndo)
                Button { withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = true } } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.pBody.weight(.semibold))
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
        .font((Device.mac ? Font.pFootnote : Font.caption2).monospacedDigit().weight(.semibold))
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    /// Mac: playing and the time, only here under the video (plan of block 18): previous cut, play, next cut in
    /// the middle, the time right of them, full screen at the right end.
    private var macTransport: some View {
        let m = mm
        return HStack(spacing: 0) {
            // block 29 (Krystof 2026-12-02): the socials overlay and the guides belong to the player, so they sit
            // right under it, left of playing (short when the player is narrow)
            ViewThatFits(in: .horizontal) {
                playerLooks(short: false)
                playerLooks(short: true)
                Color.clear.frame(width: 1, height: 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: m.pt(10)) {
                transportButton("backward.end.fill", "Previous cut") { jumpToCut(-1) }
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: m.playIcon, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white)
                        .frame(width: m.playCircle, height: m.playCircle)
                        .background(Theme.panel2, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help(loc("Play / Pause"))
                .accessibilityLabel(loc("Play / Pause"))
                transportButton("forward.end.fill", "Next cut") { jumpToCut(1) }
            }
            HStack(spacing: 0) {
                HStack(spacing: m.pt(5)) {
                    // every frame while playing, without redrawing the editor (block 28)
                    ClockTime(clock: model.clock).foregroundStyle(.white)
                    Text(verbatim: "/ " + Fmt.timecode(model.duration, fps: EditorModel.fps)).foregroundStyle(Theme.muted)
                }
                .font(.system(size: m.time, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, m.pt(18))
                Spacer(minLength: 8)
                transportButton("arrow.up.left.and.arrow.down.right", "Full screen") {
                    withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = true }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(model.project.clips.isEmpty)
        .frame(height: m.transportHeight)
    }

    /// Mac: the socials overlay and the guides under the video (Pro only, like before in the top bar).
    @ViewBuilder
    private func playerLooks(short: Bool) -> some View {
        if pro {
            HStack(spacing: mm.pt(6)) {
                if SafeZone.fits(aspect: model.project.canvas.aspect) { safeZoneMenu(short: short) }
                guidesMenu.help(loc("Guides"))
            }
            .fixedSize()
            .padding(.leading, mm.pt(4))
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private func transportButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: mm.transportIcon, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: mm.transportButton, height: mm.transportButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(loc(label))
        .accessibilityLabel(loc(label))
    }

    /// Tap: add / remove a keyframe at the playhead (easing has its own button next to it).
    private var keyframeButton: some View {
        // lights up as the playhead passes a keyframe while playing (the time is on `model.clock`)
        PlayheadReader(clock: model.clock) { _ in keyframeButtonNow }
    }

    @ViewBuilder
    private var keyframeButtonNow: some View {
        if let o = model.selectedOverlayIndex {
            KeyframeButton(here: model.overlayKeyAtPlayhead != nil, count: model.project.overlays[o].keys.count) { model.toggleOverlayKey() }
        } else if let k = model.selectedStackIndex {
            KeyframeButton(here: model.stackKeyAtPlayhead(k) != nil, count: model.project.stacks[k].keyframes.count) { model.toggleStackKey(k) }
        } else if let i = model.selectedIndex {
            KeyframeButton(here: model.keyframeAtPlayhead(i) != nil, count: model.project.clips[i].keyframes.count) { model.toggleKeyframe() }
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
        if model.selectedIndex != nil { return { model.selectedClipID = nil } }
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
        if model.selectedIndex != nil { return { model.deleteSelected() } }
        return nil
    }

    @ViewBuilder
    private var toolbar: some View {
        if Device.mac { macToolbar } else { phoneToolbar }
    }

    /// Mac: the tool bar between the player and the timeline. Each control in one place (plan of block 18): undo
    /// and redo on the left, the tools in the middle, keyframes, the curve, delete and the timeline zoom on the
    /// right. No check: Escape or a click on empty timeline ends the selection.
    private var macToolbar: some View {
        let m = mm
        let editing = model.pick == nil && model.slip == nil && model.voiceover == nil
        return HStack(spacing: 0) {
            if editing {
                MacToolPicker(model: model)
                    .padding(.horizontal, m.pt(6))
                barLine
                HStack(spacing: 0) {
                    ToolButton(icon: "arrow.uturn.backward", label: "Undo") { model.undo() }
                        .disabled(!model.canUndo)
                        .help(loc("Undo") + " (\u{2318}Z)")
                    ToolButton(icon: "arrow.uturn.forward", label: "Redo") { model.redo() }
                        .disabled(!model.canRedo)
                        .help(loc("Redo") + " (\u{21E7}\u{2318}Z)")
                }
                .padding(.leading, m.pt(6))
                barLine
            }
            toolScroller
            if editing {
                barLine
                macRightTools.padding(.trailing, m.pt(8))
            }
        }
        .frame(height: m.barHeight)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .animation(.easeOut(duration: 0.15), value: clipboard.hasContent)
    }

    /// A faint upright line between parts of the Mac tool bar.
    private var barLine: some View {
        RoundedRectangle(cornerRadius: 0.5)
            .fill(Color.white.opacity(0.10))
            .frame(width: 1, height: mm.pt(34))
            .padding(.horizontal, mm.pt(6))
    }

    /// Mac, right end of the tool bar. The keyframe part keeps its room even when nothing keyframable is selected,
    /// so the bar doesn't jump.
    private var macRightTools: some View {
        let keys = pro && model.keysSelection
        let here = model.keyHere
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                // the Inspector has the steps right by the values: the bar keeps only the diamond then (critic K-9)
                if !inspectorShown {
                    smallBarButton("chevron.left", "Previous keyframe", on: keys && model.canStepKey(-1)) { model.stepAnyKeyframe(-1) }
                }
                ToolButton(icon: here ? "diamond.fill" : "diamond", label: "Keyframe", tint: here ? Theme.accent : .white) {
                    model.toggleAnyKeyframe()
                }
                .help(loc(here ? "Delete keyframe" : "Add keyframe") + " (\u{2318}K)")
                if !inspectorShown {
                    smallBarButton("chevron.right", "Next keyframe", on: keys && model.canStepKey(1)) { model.stepAnyKeyframe(1) }
                }
                // block 22: the curve opens the Animation band under the clips (its shapes are set there)
                ToolButton(icon: "point.bottomleft.forward.to.point.topright.scurvepath", label: "Animation",
                           tint: model.animOpen ? Theme.accent : .white) {
                    model.toggleAnimBand()
                }
                .help(loc("Show or hide animation") + " (\u{2303}V)")
            }
            .disabled(!keys)
            .opacity(keys ? 1 : 0)
            .allowsHitTesting(keys)
            // Basic mode has no keyframes, and with nothing selected there is nothing to keyframe: no room kept
            // for them then, the tools get it (block 25a)
            .frame(width: pro && finishSelection != nil ? nil : 0)
            .clipped()
            if finishSelection == nil, clipboard.hasContent {
                PasteControl { providers in paste(providers) }
                    .frame(width: mm.pt(44), height: mm.pt(44))
                    .padding(.horizontal, mm.pt(6))
                    .transition(.opacity)
            }
            // keyframes picked in the Animation band (block 22) go first, then what is selected
            MacDeleteTool(action: pinnedDelete.map { del in { if !model.animDeleteSelection() { del() } } })
            barLine
            smallBarButton("minus.magnifyingglass", "Zoom timeline out", on: !model.project.clips.isEmpty) { zoomKey(-1) }
            smallBarButton("plus.magnifyingglass", "Zoom timeline in", on: !model.project.clips.isEmpty) { zoomKey(1) }
        }
    }

    /// A small icon button in the Mac tool bar (no label under it: keyframe steps, zoom), its name on hover.
    private func smallBarButton(_ icon: String, _ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: mm.pt(15), weight: .bold))
                .foregroundStyle(.white.opacity(on ? 0.9 : 0.3))
                .frame(width: mm.pt(30), height: mm.toolHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .disabled(!on)
        .help(loc(label))
        .accessibilityLabel(loc(label))
    }

    private var phoneToolbar: some View {
        HStack(spacing: 0) {
            toolScroller
                .helperAnchor(HelperAnchor.editorTools)
            if model.pick == nil, model.slip == nil, model.voiceover == nil, finishSelection == nil, clipboard.hasContent {
                PasteControl { providers in paste(providers) }
                    .frame(width: 44, height: 44)
                    .padding(.leading, 6)
                    .padding(.trailing, 14)
                    .background(alignment: .leading) { toolFade }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let finish = finishSelection {
                Group {
                    if let delete = pinnedDelete {
                        DoneCheck(icon: "trash", fill: Color(red: 0.95, green: 0.27, blue: 0.25), ink: .white,
                                  label: "Delete", action: delete)
                            .helperAnchor(HelperAnchor.editorDelete)
                    } else {
                        DoneCheck(action: finish)
                    }
                }
                    .padding(.leading, 6)
                    .padding(.trailing, 14)
                    .background(alignment: .leading) { toolFade }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(height: 76)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .animation(.easeOut(duration: 0.15), value: model.selectedClipID)
        .animation(.easeOut(duration: 0.15), value: finishSelection == nil)
        .animation(.easeOut(duration: 0.15), value: clipboard.hasContent)
    }

    /// The tools scroll under a soft edge left of a pinned button.
    private var toolFade: some View {
        LinearGradient(colors: [Theme.panel.opacity(0), Theme.panel], startPoint: .leading, endPoint: .trailing)
            .frame(width: 30)
            .offset(x: -30)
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
                case .video(let url): await model.addMediaOverlay(url: url, isVideo: true)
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

    /// Mac: the tool bar shows the grouped tools (not the voiceover, slip and pick bars, which are their own rows).
    private var macGrouped: Bool { Device.mac && model.voiceover == nil && model.slip == nil && model.pick == nil }

    @ViewBuilder
    private var toolScroller: some View {
        if macGrouped {
            // Mac (block 26): cutting in the row, every other group a category that opens above the bar on hover
            // (`ToolGroups.swift`). No scroll view: it would clip the open category's panel and its clicks.
            ToolRow(grouped: true, room: max(0, toolRowWidth - 20), key: toolbarKey) { toolContent }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolRowWidth = $0 }
                .onPreferenceChange(ToolItemsKey.self) { list in macTools = list.items }
                // a new selection starts with every category closed
                .id(toolbarKey)
        } else {
            toolScrollView
        }
    }

    private var toolScrollView: some View {
        ScrollViewReader { scroller in
        ScrollView(.horizontal, showsIndicators: false) {
            // iPhone, iPad: tools sorted into their color groups (Krystof 2026-12-05). The voiceover, slip and
            // pick bars (Mac too) are their own small rows, as written.
            ToolRow(grouped: model.voiceover == nil && model.slip == nil && model.pick == nil) { toolContent }
            .padding(.horizontal, 10)
            // Mac: a row shorter than the bar sits in the middle (a longer one still scrolls from the left)
            .frame(minWidth: Device.mac ? toolRowWidth : 0)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if Device.mac { toolRowWidth = $0 } }
        // Mac: every tool of the bar, for the menu bar's Clip menu
        .onPreferenceChange(ToolItemsKey.self) { list in if Device.mac { macTools = list.items } }
        // Mac: the tools fade out at both ends of the middle part instead of being cut off
        .overlay {
            if Device.mac {
                HStack(spacing: 0) {
                    LinearGradient(colors: [Theme.panel, Theme.panel.opacity(0)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 18)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [Theme.panel.opacity(0), Theme.panel], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 18)
                }
                .allowsHitTesting(false)
            }
        }
        // the Helper points at a tool further along the bar: the bar scrolls to it
        .onReceive(HelperRouter.shared.reveals) { id in
            guard id.hasPrefix("tool.") else { return }
            withAnimation(.snappy(duration: 0.4)) { scroller.scrollTo(id, anchor: .center) }
        }
        }
        // a new selection starts the bar from its left end, never where the last one was scrolled to
        .id(toolbarKey)
    }

    /// The tools for what is selected (in the bar's own order; the Mac sorts them into groups).
    @ViewBuilder
    private var toolContent: some View {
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
        } else if let oi = model.selectedOverlayIndex, model.project.overlays[oi].isMedia {
            // a picture or video in an upper track: the same tools, in the same order, as a clip
            layerMediaTools(model.project.overlays[oi])
        } else if let oi = model.selectedOverlayIndex {
            let o = model.project.overlays[oi]
            ToolButton(icon: "scissors", label: "Split") { model.splitOverlay() }
            if o.isText {
                ToolButton(icon: "text.cursor", label: "Edit") { openOverlay(.text) }
            }
            if o.kind.isSticker {
                ToolButton(icon: "paintpalette", label: "Color") { openOverlay(.style) }
            }
            // Mac (block 29): a text's way in and out is "In / Out" (as in Find a feature), so it isn't mistaken for a
            // transition between clips nor for the Animation band (the curve, Ctrl+V)
            ToolButton(icon: Device.mac ? "wand.and.stars" : "arrow.left.and.right.square",
                       label: Device.mac ? "In / Out" : "Transition") { openOverlay(.animation) }
            ToolButton(icon: "square.on.square.intersection.dashed", label: "Composite") { openOverlay(.blend) }
            if o.kind.isVideo {
                ToolButton(icon: o.volume < 0.01 ? "speaker.slash" : "speaker.wave.2", label: "Volume") {
                    model.pause(); sheet = .volume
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
            // Effects on texts too (iOS 1.4.1)
            ToolButton(icon: "wand.and.rays", label: "Effects", tint: o.fx == nil ? .white : Theme.accent) {
                model.pause(); model.playheadIntoSelected(); sheet = .fx
            }
            if !o.isAdjustment {
                ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
            }
            // AutoZoom on layers too, like on a clip (iOS 1.5 26)
            if pro && !o.isAdjustment {
                ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom", tint: o.autoZoom == nil ? .white : Theme.accent) {
                    model.pause(); sheet = .autoZoom
                }
            }
            if pro && o.isMedia {
                ToolButton(icon: "person.crop.rectangle", label: "Mask") { model.pause(); sheet = .mask }
                ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", tint: model.editedKey == nil ? .white : Theme.accent) {
                    model.pause(); sheet = .chromaKey
                }
            }
            if pro {
                ToolButton(icon: "scope", label: "Track") { model.pause(); sheet = .overlayTrack }
            }
            ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateOverlay() }
            disableButton
        } else if model.captionsSelected, model.project.captions != nil {
            ToolButton(icon: "scissors", label: "Split") { model.splitCaption() }
                .disabled(!model.canSplitCaption)
            ToolButton(icon: "arrow.triangle.merge", label: "Merge",
                       tint: model.mergePick != nil ? Theme.accent : .white) { model.mergeCaption() }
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
        } else if let i = model.selectedIndex {
            let clip = model.project.clips[i]
            if let st = model.project.stack(of: clip.id) {
                // a clip inside an open Stack: close it again from here
                ToolButton(icon: "square.stack.3d.up.fill", label: "Close stack") { model.toggleStackOpen(st.id) }
            }
            ToolButton(icon: "scissors", label: "Split") { model.split() }
            // Captions right after Split (Krystof 2026-12-03): the tool he reaches for most after cutting
            if !clip.still {
                ToolButton(icon: "captions.bubble", label: "Captions") { model.openClipCaptions() }
            }
            if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
            ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
            ToolButton(icon: "wand.and.rays", label: "Effects", tint: clip.fx == nil ? .white : Theme.accent) {
                model.pause(); model.playheadIntoSelected(); sheet = .fx
            }
            if clip.stack != nil {
                ToolButton(icon: "square.stack.3d.up.slash", label: "Unstack") { model.unstackSelected() }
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
                ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", tint: model.editedKey == nil ? .white : Theme.accent) {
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
                // the clip stays, a muted copy of it goes into the layers (1.4.1)
                ToolButton(icon: "square.on.square.dashed", label: "Copy as overlay") { model.copyClipAsOverlay() }
                // Mac (block 28): no "To layer", the timeline is a free canvas: drag the clip up into any track
                if model.project.clips.count > 1 && !Device.mac {
                    ToolButton(icon: "arrow.up.to.line", label: "To layer") { model.moveClipToLayer() }
                }
            }
            if pro && !clip.still {
                ToolButton(icon: "waveform.badge.plus", label: "Sound from video") {
                    model.pause()
                    Task { await model.extractClipAudio() }
                }
            }
            if !clip.still {
                ToolButton(icon: "person.wave.2", label: "Speech") { model.pause(); sheet = .speech }
                autotuneButton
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
            if pro && model.project.clips.count > 1 {
                ToolButton(icon: "square.stack.3d.up", label: "Stack") { sheet = nil; model.startStackPick() }
            }
            if pro {
                ToolButton(icon: "square.on.square", label: "Overlay") { model.pause(); pickOverlay = true }
            }
            ToolButton(icon: "face.smiling", label: "GIFs") { model.pause(); showStickers = true }
            // Krystof 2026-12-03: "Add sound" (a note with a plus) and "Sound library" (a note in a folder). Mac (block
            // 35): both in the Sound category, the library opens as a tab of the workspace
            Menu { addSoundItems } label: {
                ToolLabel(icon: ToolLabel.addSound, label: "Add sound")
            }
            .toolGroup("Add sound")
            .toolItem(ToolItem(label: "Add sound", icon: ToolLabel.addSound, children: addSoundTools))
            if SoundLibraryFeature.on {
                ToolButton(icon: ToolLabel.soundLibrary, label: "Sound library") { openLibrary() }
            }
            if !model.project.clips.isEmpty {
                ToolButton(icon: "mic.fill", label: "Voiceover") { sheet = nil; model.openVoiceover() }
                ToolButton(icon: ToolLabel.autoMix, label: "Auto Mix") { model.pause(); sheet = .autoMix }
            }
            ToolButton(icon: "metronome", label: "BPM", tint: model.project.tempo?.on == true ? Theme.accent : .white) {
                model.pause(); sheet = .beats
            }
            ToolButton(icon: "captions.bubble", label: "Captions") {
                model.pause()
                if model.project.captions == nil { sheet = .captions } else { model.startCaptionTrackPick() }
            }
            if !model.project.clips.isEmpty {
                ToolButton(icon: "waveform.path.badge.minus", label: "Remove silence") { model.pause(); sheet = .silence }
            }
            ToolButton(icon: "aspectratio", label: "Aspect") { sheet = .canvas }
            ToolButton(icon: "square.fill.on.square", label: "Background") { sheet = .background }
        }
    }

    /// A selected sound on the sound lane.
    @ViewBuilder
    private func soundTools(_ a: AudioItem) -> some View {
        ToolButton(icon: "scissors", label: "Split") { model.splitAudio() }
        ToolButton(icon: "speaker.wave.2", label: "Volume") { model.pause(); sheet = .audio }
        ToolButton(icon: "waveform.path", label: "Fades",
                   tint: (a.fadeIn ?? 0) > 0 || (a.fadeOut ?? 0) > 0 ? Theme.accent : .white) { model.pause(); sheet = .audio }
        ToolButton(icon: "speedometer", label: "Speed") { model.pause(); sheet = .audio }
        ToolButton(icon: "person.wave.2", label: "Speech") { model.pause(); sheet = .speech }
        autotuneButton
        ToolButton(icon: "metronome", label: "Beats", tint: a.beatsOn == true ? Theme.accent : .white) {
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

    /// A selected picture or video in an upper track. Video is video wherever it lies: the tools match a clip's
    /// (same order), only what a layer can't do yet is missing (docs/tracks.md).
    @ViewBuilder
    private func layerMediaTools(_ o: Overlay) -> some View {
        let video = o.kind.isVideo
        ToolButton(icon: "scissors", label: "Split") { model.splitOverlay() }
        if pro { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
        ToolButton(icon: "wand.and.rays", label: "Effects", tint: o.fx == nil ? .white : Theme.accent) {
            model.pause(); model.playheadIntoSelected(); sheet = .fx
        }
        if video {
            ToolButton(icon: "speedometer", label: "Speed") { openOverlay(.speed) }
            if model.canSlip {
                ToolButton(icon: "arrow.left.and.line.vertical.and.arrow.right", label: "Slip") { sheet = nil; model.startSlip() }
            }
        }
        ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
        ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
        if pro {
            ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom", tint: o.autoZoom == nil ? .white : Theme.accent) {
                model.pause(); sheet = .autoZoom
            }
            ToolButton(icon: "scope", label: "Track") { model.pause(); sheet = .overlayTrack }
            ToolButton(icon: "person.crop.rectangle", label: "Mask") { model.pause(); sheet = .mask }
            ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", tint: model.editedKey == nil ? .white : Theme.accent) {
                model.pause(); sheet = .chromaKey
            }
            if video {
                ToolButton(icon: "gyroscope", label: "Stabilize", tint: o.stabilization == nil ? .white : Theme.accent) {
                    model.pause(); sheet = .stabilize
                }
            }
        }
        ToolButton(icon: "arrow.left.and.right.square", label: "Transition") { openOverlay(.animation) }
        ToolButton(icon: "square.on.square.intersection.dashed", label: "Composite") { openOverlay(.blend) }
        if video {
            ToolButton(icon: "snowflake", label: "Freeze") { model.freezeOverlay() }
                .opacity(model.freezing ? 0.4 : 1)
            ToolButton(icon: o.reversed == nil ? "backward" : "backward.fill",
                       label: o.reversed == nil ? "Reverse" : "Forward") { model.reverseOverlay() }
                .opacity(model.reversing != nil ? 0.4 : 1)
        }
        ToolButton(icon: "arrow.up.left.and.arrow.down.right", label: "Fill") { model.fitOverlay(fill: true) }
            .contextMenu {
                Button("Fit", systemImage: "arrow.down.right.and.arrow.up.left") { model.fitOverlay(fill: false) }
                Button("Fill all layers", systemImage: "square.stack.3d.up.fill") { model.fitAllOverlays(fill: true) }
                Button("Fit all layers", systemImage: "square.stack.3d.up") { model.fitAllOverlays(fill: false) }
            }
        if !o.transform.isIdentity || !o.keys.isEmpty {
            ToolButton(icon: "arrow.counterclockwise", label: "Reset") { model.resetOverlayTransform() }
        }
        ToolButton(icon: "plus.square.on.square", label: "Duplicate") { model.duplicateOverlay() }
        // Mac (block 28): dragged down into V1 instead
        if model.canMoveToMainTrack && !Device.mac {
            ToolButton(icon: "arrow.down.to.line", label: "To main track") { model.moveOverlayToMainTrack() }
        }
        if video {
            ToolButton(icon: "person.wave.2", label: "Speech", tint: o.speech == nil ? .white : Theme.accent) {
                model.pause(); sheet = .speech
            }
            ToolButton(icon: o.volume < 0.01 ? "speaker.slash" : "speaker.wave.2", label: "Volume") {
                model.pause(); sheet = .volume
            }
            ToolButton(icon: "waveform.path.badge.minus", label: "Remove silence") { model.pause(); sheet = .silence }
            if pro {
                ToolButton(icon: "waveform.badge.plus", label: "Sound from video") {
                    model.pause()
                    Task { await model.extractClipAudio() }
                }
            }
        }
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
            ToolButton(icon: "wand.and.rays", label: "Effects", tint: o.fxs.isEmpty ? .white : Theme.accent) {
                model.pause(); model.playheadIntoSelected(); sheet = .fx
            }
            // a part of the picture only, followed, keyframed (iOS 1.5.2 28)
            ToolButton(icon: o.area?.shape.icon ?? "rectangle.dashed", label: "Area",
                       tint: o.area == nil ? .white : Theme.accent) {
                model.pause(); model.playheadIntoSelected(); sheet = .adjustArea
            }
            ToolButton(icon: "scope", label: "Track", tint: o.pin == nil ? .white : Theme.accent) {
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

    /// Autotune (AUD-01): its own icon right after Speech, in the sound group; lime while it is on.
    @ViewBuilder
    private var autotuneButton: some View {
        ToolButton(icon: "music.mic", label: "Autotune",
                   tint: model.editedAutotune != nil ? Theme.accent : .white) { model.pause(); sheet = .autotune }
    }

    /// Disable / Enable what's selected: it keeps its place on the timeline but shows nothing and plays nothing.
    @ViewBuilder
    private var disableButton: some View {
        if let off = model.selectionOff {
            ToolButton(icon: off ? "eye" : "eye.slash", label: off ? "Enable" : "Disable",
                       tint: off ? Theme.accent : .white) { model.toggleDisabled() }
        }
    }

    /// What the bottom bar is showing tools for.
    private var toolbarKey: String {
        let ids: [UUID?] = [model.selectedClipID, model.selectedStackID, model.selectedOverlayID, model.selectedAudioID]
        let sel = ids.map { $0?.uuidString ?? "-" }.joined(separator: "|")
        var flags: [String] = []
        if model.captionsSelected { flags.append("cap") }
        if model.slip != nil { flags.append("slip") }
        if model.pick != nil { flags.append("pick") }
        if model.voiceover != nil { flags.append("vo") }
        return ([sel] + flags).joined(separator: "|")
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
        ToolButton(icon: "square.stack.3d.up", label: "Open stack") { model.toggleStackOpen(st.id) }
        ToolButton(icon: "square.3.layers.3d", label: "Layers", tint: Theme.accent) { sheet = nil; model.startStackLayersPick() }
        if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
        ToolButton(icon: "wand.and.rays", label: "Effects", tint: st.fxs.isEmpty ? .white : Theme.accent) {
            model.pause(); model.playheadIntoSelected(); sheet = .fx
        }
        ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
        ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
        if pro { ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom") { model.pause(); sheet = .autoZoom } }
        if !model.stackTransformNow(st).isIdentity {
            ToolButton(icon: "arrow.counterclockwise", label: "Reset") { model.resetStackTransform() }
        }
        ToolButton(icon: "square.stack.3d.up.slash", label: "Unstack") { model.unstackSelected() }
    }

    /// A selected Stack: what goes on top of all its clips, and the Stack itself.
    @ViewBuilder
    private func stackTools(_ st: ClipStack) -> some View {
        ToolButton(icon: "square.stack.3d.up", label: "Open stack") { model.toggleStackOpen(st.id) }
        ToolButton(icon: "scissors", label: "Split") { model.splitStack() }
        ToolButton(icon: "captions.bubble", label: "Captions") { model.openClipCaptions() }
        ToolButton(icon: "square.3.layers.3d", label: "Layers",
                   tint: st.layerIDs.isEmpty ? .white : Theme.accent) { sheet = nil; model.startStackLayersPick() }
        if pro || Device.mac { ToolButton(icon: "slider.horizontal.3", label: "Adjust") { model.pause(); sheet = .adjust } }
        ToolButton(icon: "camera.filters", label: "Filters") { model.pause(); sheet = .filters }
        // Effects on the whole Stack (iOS 1.5 24), right after Filters like on a clip
        ToolButton(icon: "wand.and.rays", label: "Effects", tint: st.fxs.isEmpty ? .white : Theme.accent) {
            model.pause(); model.playheadIntoSelected(); sheet = .fx
        }
        ToolButton(icon: "speedometer", label: "Speed") { model.pause(); sheet = .speed }
        ToolButton(icon: "crop", label: "Crop") { openTransform(crop: true) }
        ToolButton(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Transform") { openTransform(crop: false) }
        if pro { ToolButton(icon: "plus.magnifyingglass", label: "AutoZoom") { model.pause(); sheet = .autoZoom } }
        if pro {
            ToolButton(icon: "scope", label: "Track") { openTrack() }
            ToolButton(icon: "person.crop.rectangle", label: "Mask") { model.pause(); model.playheadIntoSelected(); sheet = .mask }
            ToolButton(icon: "person.and.background.dotted", label: "Chroma Key", tint: model.editedKey == nil ? .white : Theme.accent) {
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
        autotuneButton
        ToolButton(icon: "speaker.wave.2", label: "Volume") { sheet = .volume }
        ToolButton(icon: "square.stack.3d.up.slash", label: "Unstack") { model.unstackSelected() }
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
                    Button("Sound library", systemImage: "music.note.list") { openLibrary() }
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

    /// Mac: the timeline's share of the window's height (dragged at the line above the tools), remembered.
    @AppStorage("macTimelineShare") private var timelineShare: Double = 0.38

    /// The timeline's height (ruler and rows): on the Mac 38 % of the window or what was dragged, at least 220
    /// points on the screen and never so tall that the video gets squeezed; the rows scroll when they don't fit.
    /// iPhone, iPad and picking a subject: as tall as the rows.
    private func macTimelineHeight(_ lanes: LaneLayout?) -> CGFloat {
        guard Device.mac, sheet != .trackPick else { return lanes?.total ?? 0 }
        let h = windowHeight > 0 ? windowHeight : Device.window.height
        let least = (220 * MacMetrics.toCode).rounded()
        let most = max(least, h - mm.topBar - mm.statusHeight - mm.barHeight - mm.transportHeight - 220 * MacMetrics.toCode)
        return min(max((h * CGFloat(timelineShare)).rounded(), least), most)
    }

    private func setTimelineHeight(_ v: CGFloat) {
        let h = windowHeight > 0 ? windowHeight : Device.window.height
        guard h > 0 else { return }
        let least = (220 * MacMetrics.toCode).rounded()
        let most = max(least, h - mm.topBar - mm.statusHeight - mm.barHeight - mm.transportHeight - 220 * MacMetrics.toCode)
        timelineShare = Double(min(max(v, least), most) / h)
    }

    /// Mac: the + in the track headers, doing what the iPhone's add island does.
    private func macAdd(_ spot: TrackHeaders.AddSpot) -> AnyView {
        switch spot {
        case .clips:
            return AnyView(Menu { addMenuItems } label: { headerPlus(nil) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(loc("Add")))
        case .layers:
            // Basic mode has no picture / video overlays (unless the project already has some)
            let pictures = pro || model.project.overlays.contains { !$0.isText }
            if !pictures {
                return AnyView(Button { model.pause(); model.addText() } label: { headerPlus("textformat") }
                    .buttonStyle(.plain).help(loc("Text")))
            }
            return AnyView(Menu {
                Button("Text", systemImage: "textformat") { model.pause(); model.addText() }
                Button("Overlay", systemImage: "photo") { model.pause(); pickOverlay = true }
            } label: { headerPlus(nil) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(loc("Add")))
        case .sound:
            return AnyView(Menu {
                addSoundItems
                if SoundLibraryFeature.on {
                    Divider()
                    Button("Sound library", systemImage: "music.note.list") { openLibrary() }
                }
            } label: { headerPlus("music.note") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(loc("Add sound")))
        }
    }

    /// A + in a track header (with the row's icon beside it, or alone for clips).
    private func headerPlus(_ icon: String?) -> some View {
        HStack(spacing: 1) {
            Image(systemName: "plus").font(.system(size: TrackHeaders.glyph * (icon == nil ? 1 : 0.8), weight: .heavy))
            if let icon { Image(systemName: icon).font(.system(size: TrackHeaders.glyph, weight: .bold)) }
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, icon == nil ? 0 : 5)
        .frame(minWidth: TrackHeaders.button, minHeight: TrackHeaders.button, maxHeight: TrackHeaders.button)
        .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.07)))
        .contentShape(Rectangle())
        .macPointer(.pointingHand)
    }

    /// Add sound: a song or sound from Files, the sound of a video. (Music, the robo songs, only with MusicFeature.robo.)
    @ViewBuilder private var addSoundItems: some View {
        if MusicFeature.robo { Button("Music", systemImage: "music.quarternote.3") { openMusic() } }
        Button("From Files", systemImage: "folder") { addSoundFromFiles() }
        Button("From a video in Photos", systemImage: "photo.on.rectangle") { model.pause(); showAudioVideo = true }
    }

    /// The same entries for the Mac's Clip menu and Find a feature.
    private var addSoundTools: [ToolItem] {
        var l: [ToolItem] = []
        if MusicFeature.robo { l.append(ToolItem(label: "Music", icon: "music.quarternote.3") { openMusic() }) }
        l.append(ToolItem(label: "From Files", icon: "folder") { addSoundFromFiles() })
        l.append(ToolItem(label: "From a video in Photos", icon: "photo.on.rectangle") { model.pause(); showAudioVideo = true })
        return l
    }

    /// A song or sound from Files, at the playhead.
    private func addSoundFromFiles() {
        model.pause(); filesForClips = false; filesForLUTs = false; filesForSRT = nil; showAudioFiles = true
    }

    private func addFromPhotos() { model.pause(); showAddClips = true }

    /// Clips from Files (Mac: the Open window, folders too).
    private func addFromFiles() {
        model.pause(); filesForClips = true; filesForLUTs = false; filesForSRT = nil; showAudioFiles = true
    }

    /// Add clips: our gallery or the Files app.
    @ViewBuilder private var addMenuItems: some View {
        Button("Photos", systemImage: "photo.on.rectangle") { addFromPhotos() }
        Button("Files", systemImage: "folder") { addFromFiles() }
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
                Text("Cancel").font(.pSubheadline.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 14).frame(height: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(loc(pk.kind.title)).font(.pSubheadline.weight(.heavy))
                Text(pk.kind == .captions ? "Tap the clips to listen to"
                     : pk.kind == .stack ? "Tap clips and layers to put together"
                     : pk.kind == .stackLayers ? "Tap to add or take out"
                     : pk.kind.forSounds ? "Tap the sounds to apply it to"
                     : pk.kind.textsOnly ? "Tap the texts to apply it to"
                     : pk.kind.copyProp != nil ? "Tap where to apply it"
                     : pk.kind.forOverlays ? "Tap the overlays to apply it to"
                     : pk.kind == .cut ? "Tap the cuts between clips" : "Tap the clips to apply it to")
                    .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Button { model.pickAll() } label: {
                Text("All").font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            let enough = model.pickIsEnough(pk)
            Button { model.finishPick(apply: true) } label: {
                Text(String(format: loc(pk.kind == .stack ? "Stack (%lld)" : "Apply (%lld)"), pk.picked.count))
                    .font(.pSubheadline.weight(.heavy)).foregroundStyle(.black)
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
                .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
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
            await model.addMediaOverlay(url: m.url, isVideo: true)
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
        await model.addMediaOverlay(url: url, isVideo: a.mediaType == .video, asset: a.localIdentifier)
    }

    /// Files: clips (copied in, like a new project from Files) or a sound.
    /// What the one Files picker takes: clips (videos, pictures), LUTs for Filters, or sound.
    private var importTypes: [UTType] {
        if filesForLUTs { return [UTType(filenameExtension: "cube"), .plainText, .data].compactMap { $0 } }
        if filesForSRT != nil { return [UTType(filenameExtension: "srt"), .plainText, .text, .data].compactMap { $0 } }
        return filesForClips ? [.movie, .image] + LegacyVideo.pickerTypes + (Device.mac ? [.audio, .folder] : []) : [.audio, .movie]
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
            // Mac: one Open window for everything, sounds go to the sound rows like when dropped
            if Device.mac { dropped(FolderFiles.expand(urls)) } else { Task { await addFiles(urls) } }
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
        defer { adding = false; convertStatus = nil; work = nil }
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
            if let url = await Media.load(item) { urls.append(url); rows.append(k) } else { w.failed(k, loc("Couldn't get it from Photos")) }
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
        case "zoombench":
            // block 28: how smooth zooming is while playing (`App/ZoomBench.swift`)
            await ZoomBench.run(model)
        case "longbench":
            // Mac 1.4.1 02: a long podcast-like project (`App/ZoomBench.swift`)
            await ZoomBench.runLong(model)
        case "canvas", "canvaszoom":
            // block 28: a long project with video layers (frames in every row, sound under every video);
            // canvaszoom: zoomed in afterwards like the wheel does (the ruler has to follow at once)
            ZoomBench.makeLong(model)
            model.pxPerSec = 40
            model.scrub(to: 1)
            if mode == "canvaszoom" {
                try? await Task.sleep(for: .seconds(2))
                model.pxPerSec = 150
            }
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
        case "find", "findclip", "findclips", "findsearch", "findtext", "findgrey":
            // Mac, block 27: the Find a feature window with nothing selected, a clip, three clips, a search, a text
            if mode == "findclip" || mode == "findsearch", clips.count > 1 {
                model.selectedClipID = clips[1].id
                model.scrub(to: model.project.clipStarts[1] + 1.0)
            }
            if mode == "findclips", clips.count > 2 {
                model.selectedClipID = clips[0].id
                model.extendSelection(to: clips[2].id, range: true)
            }
            if mode == "findtext" { model.addText("BOMBOCUT") }
            try? await Task.sleep(for: .seconds(0.8))
            // block 29: "findgrey" searches "vhs" with nothing selected (the effect and filter grey, with why)
            finding = mode == "findsearch" ? "prolin" : mode == "findgrey" ? "vhs" : ""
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
        case "clipfx":
            // Mac 1.5: two effects and Autotune on the clip, the Inspector's Effects and Autotune sections in view (KRITIK)
            guard clips.count > 1 else { break }
            UserDefaults.standard.set("Composite,Crop,Speed,Sound,Transform", forKey: "macInspectorFolded")
            try? await Task.sleep(for: .seconds(1))
            model.selectedClipID = clips[1].id
            model.scrub(to: model.project.clipStarts[1] + 1.0)
            model.toggleFX(.dadcam)
            model.toggleFX(.lensBlur)
            model.setAutotune(AutotuneFX())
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
                p.clips[i].keyframes = [Keyframe(t: 0.5, look: a), Keyframe(t: 4.5, look: b)]
            }
            model.scrub(to: 2.4)
            if mode == "adjust" {
                try? await Task.sleep(for: .seconds(0.6))
                sheet = .adjust
            }
        case "captions", "captionstyle", "captionsframe", "captionsel", "captionanim":
            model.setCaptions(Self.demoCaptions(template: mode == "captionsframe" ? 1 : 0))
            model.scrub(to: mode == "captionsframe" ? 2.05 : 1.2)
            if mode == "captionsel", let cue = model.project.captions?.cues.dropFirst(2).first {
                try? await Task.sleep(for: .seconds(0.6))
                model.openCaption(cue)
            } else if mode != "captionsframe" {
                try? await Task.sleep(for: .seconds(0.6))
                sheet = .captions
            }
        case "stabilize", "track", "trackpick":
            guard clips.count > 2 else { break }
            let c = clips[2]
            model.selectedClipID = c.id
            model.scrub(to: model.project.clipStarts[2] + 1.5)
            if mode == "stabilize" {
                let path: [PathSample] = stride(from: c.inPoint, to: c.outPoint, by: 1.0 / 30).map { (t: Double) -> PathSample in
                    let x: Double = 0.02 * Foundation.sin(t * 9.0) + 0.01 * t
                    let y: Double = 0.015 * Foundation.cos(t * 13.0)
                    return PathSample(t: t, x: x, y: y)
                }
                model.mutateLook { p in p.clips[2].stabilization = Stabilization(strength: 0.6, path: path) }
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
        case "tracks":
            // Mac track headers: captions, two layer rows, the clips, two sound rows, with some switches on
            model.setCaptions(Self.demoCaptions(template: 0))
            model.mutate { p in
                var a = Overlay(kind: .text("BIG UP!"), start: 0.5, duration: 3)
                p.placeNewOverlay(&a)
                p.overlays.append(a)
                var b = Overlay(kind: .text("NO WAY"), start: 1.5, duration: 4)
                p.placeNewOverlay(&b)
                p.overlays.append(b)
                p.normalizeOverlays()
                let end = max(2, p.duration)
                p.audio = [AudioItem(file: "demo-song.m4a", name: "Bombo song", sourceDuration: end, start: 0, duration: end),
                           AudioItem(file: "demo-whoosh.m4a", name: "Whoosh", sourceDuration: 1.5, start: 1, duration: 1.5)]
                p.setTrackState(TrackKey.video(3)) { $0.hidden = true }
                p.setTrackState(TrackKey.video(2)) { $0.locked = true }
                p.setTrackState(TrackKey.audio(1)) { $0.volume = 0.6 }
                p.setTrackState(TrackKey.audio(2)) { $0.solo = true }
                // block 33: track colors, a clip and a text with their own, a renamed row
                p.setTrackState(TrackKey.main) { $0.color = TrackColor.teal.rawValue; $0.name = "Rozhovor" }
                p.setTrackState(TrackKey.audio(1)) { $0.color = TrackColor.navy.rawValue; $0.volume = Gain.gain(db: 6) }
                p.setTrackState(TrackKey.video(2)) { $0.color = TrackColor.orange.rawValue }
                if p.clips.count > 1 { p.clips[1].color = TrackColor.pink.rawValue }
                if let o = p.overlays.first?.id { p.setItemColor(.yellow, ids: [o]) }
            }
            model.scrub(to: 1.8)
        case "overlay":
            model.scrub(to: 1.0)
            model.addText()
            model.editOverlay { $0.kind = .text("BIG UP!"); $0.blend = .normal }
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
        case "anim", "animspeed", "animedit":
            // Mac (block 22): the Animation band under a clip with keyframes and a speed curve
            guard clips.count > 1 else { break }
            let id = clips[1].id
            model.mutate { p in
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                let a = p.clips[i].inPoint
                var k0 = Look(), k1 = Look(), k2 = Look(), k3 = Look()
                k0.transform = ClipTransform(x: -0.12, y: 0, scale: 1, rotation: 0)
                k1.transform = ClipTransform(x: 0.08, y: -0.05, scale: 1.45, rotation: 0.12)
                k1.opacity = 0.8
                k2.transform = ClipTransform(x: 0.1, y: 0.04, scale: 1.2, rotation: -0.05)
                k2.opacity = 0.55
                k3.transform = ClipTransform(x: 0, y: 0, scale: 0.9, rotation: 0)
                p.clips[i].keyframes = [Keyframe(t: a + 0.3, look: k0, ease: .smooth),
                                        Keyframe(t: a + 1.6, look: k1, ease: .bezier, easeDir: .out),
                                        Keyframe(t: a + 2.8, look: k2, ease: .linear),
                                        Keyframe(t: a + 3.9, look: k3)]
                p.clips[i].speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.35, v: 2.5), SpeedPoint(t: 0.6, v: 0.4),
                                         SpeedPoint(t: 1, v: 1)]
            }
            model.pxPerSec = Device.mac ? 160 : 90
            model.selectedClipID = id
            model.scrub(to: model.project.clipStarts[1] + 1.2)
            model.animOpen = true
            model.animSync()
            if let k = model.project.clips.first(where: { $0.id == id })?.keyframes.dropFirst().first {
                model.animUI.keys = [k.id]
            }
            model.animUI.channels = mode == "animspeed" ? ["speed"] : ["scale", "x"]
            if mode == "animedit" {
                // the band's edits through the model (what a drag, right click, Delete and double click do), each
                // one undo step: the second keyframe later and bigger, linear from the first, the last gone, a new
                // one, a faster speed point
                try? await Task.sleep(for: .seconds(0.5))
                guard let tr = model.animTrack, tr.keys.count == 4, let scale = AnimChannel.named("scale") else { break }
                let steps = model.undoDepth
                model.animMoveKeys([tr.keys[1].id], by: 0.4, channel: scale, dv: 25)
                model.animSetEase([tr.keys[0].id], .linear, .both)
                model.animDeleteKeys([tr.keys[3].id])
                model.animAddKey(at: (tr.keys[0].time + tr.keys[1].time) / 2)
                if let s = model.animTrack?.speed { model.animSetSpeed(AnimSpeed.moved(s.points, [1], du: 0, dy: -0.1)) }
                print("ANIMEDIT undo steps", model.undoDepth - steps, "keys", model.animTrack?.keys.count ?? -1)
            }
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
        // 1.4.1 on the Mac (docs/mac.md block 36): the captions track menu, picking cuts, an effect and a keyframed
        // crop on a video layer, more clips picked for a volume
        case "captionpick":
            guard clips.count > 2 else { break }
            model.mutateLook { p in p.captionTracks = [1, 4, 2].map { Self.demoCaptions(template: $0) } }
            model.selectedClipID = clips[2].id
            model.captionTrackPick = EditorModel.CaptionTrackPick(clip: clips[2].id, choice: 1)
        case "cutpick":
            guard clips.count > 2 else { break }
            model.mutate { p in p.clips[1].cut = CutTransition(kind: .fade, duration: 0.6) }
            model.openTransition(cut: 0)
            try? await Task.sleep(for: .seconds(0.6))
            model.startPick(.cut)
            sheet = nil
            model.togglePick(clips[2].id)
        case "layerfx", "textfx", "layercrop":
            guard clips.count > 1, let c = clips.last else { break }
            var o = Overlay(kind: .video(file: c.mediaFile, sourceDuration: c.sourceDuration, inPoint: 0), start: 0.5, duration: 4)
            o.aspect = c.aspect
            o.volume = 0
            model.mutate { $0.overlays.append(o) }
            model.scrub(to: o.start + 1)
            if mode == "textfx" { model.addText(); model.editOverlay { $0.kind = .text("BIG UP!") } } else { model.selectOverlay(o.id) }
            try? await Task.sleep(for: .seconds(0.6))
            if mode == "layercrop" {
                model.scrub(to: o.start)
                model.toggleAnyKeyframe()
                model.scrub(to: o.start + 2)
                model.editCrop { $0.left = 0.5; $0.top = 0.2 }
                model.scrub(to: o.start + 1)
                model.transformTab = .crop
                sheet = .crop
            } else {
                model.toggleFX(.dropShadow)
                sheet = .fx
            }
        case "fullscreen":
            model.fullscreen = true
        case "export", "exporting", "exportinglate", "done", "tooheavy":
            sheet = .export
        case "canvas":
            sheet = .canvas
        case "filters", "fx", "volume":
            // a panel on the first clip (the Mac's side panel snapshots)
            guard let first = clips.first else { break }
            model.selectedClipID = first.id
            try? await Task.sleep(for: .seconds(0.6))
            sheet = mode == "filters" ? .filters : mode == "fx" ? .fx : .volume
        case "text", "textanim", "textblend":
            // "text": the Text panel as it opens (the Mac critic's snapshots, docs/mac-kritik.md)
            model.scrub(to: 1.0)
            model.addText()
            model.editOverlay { $0.kind = .text("BIG UP!") }
            if mode != "text" { model.overlayTab = mode == "textanim" ? "animation" : "blend" }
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
            list[0].keyframes = [Keyframe(t: list[0].inPoint + 0.3, look: k0), Keyframe(t: list[0].inPoint + 1.5, look: k1),
                                 Keyframe(t: list[0].inPoint + 2.2, look: k0)]
            list[3].keyframes = [Keyframe(t: list[3].inPoint + 0.2, look: k1), Keyframe(t: list[3].inPoint + 1.4, look: k0)]
            list[5].keyframes = [Keyframe(t: list[5].inPoint + 0.4, look: k0), Keyframe(t: list[5].inPoint + 2.4, look: k1)]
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
    case easing, autoZoom, crop, trackPick, background, overlayTrack, filters, silence, beats, autoMix, fx, autotune
    case adjustArea
    var id: String { rawValue }
}

struct ToolButton: View {
    let icon: String
    let label: String
    var tint: Color = .white
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) { ToolLabel(icon: icon, label: label, tint: tint) }
            .buttonStyle(.plain)
            // iPad pointer: the tool lights up under it
            .hoverEffect(.highlight)
            // Mac: which group of the tool bar it sits in, and the tool as an entry of the More and Clip menus
            .toolGroup(label)
            .toolItem(ToolItem(label: label, icon: icon, enabled: enabled, on: tint == Theme.accent, action: action))
    }
}

struct ToolLabel: View {
    let icon: String
    let label: String
    var tint: Color = .white
    /// Mac: how far a long name may shrink before it wraps (a category's name wraps, block 26, K-4).
    var shrink: CGFloat = 0.8
    @Environment(\.isEnabled) private var enabled
    @Environment(\.mac) private var mac

    /// Not an SF Symbol: the Adjust sliders between two clip edge handles (an adjustment layer).
    static let adjustmentLayer = "bombo.adjustmentLayer"
    /// Not an SF Symbol: a note with sparkles (Auto Mix, it mixes by itself).
    static let autoMix = "bombo.autoMix"
    /// Not an SF Symbol: a note with a plus (Add sound).
    static let addSound = "bombo.addSound"
    /// Not an SF Symbol: a note in a folder (Sound library, the Bombo Library).
    static let soundLibrary = "bombo.soundLibrary"

    var body: some View {
        // Mac: sizes from `MacMetrics` (table A of block 18); iPhone and iPad as they were
        let k: CGFloat = Device.mac ? mac.toolIcon / 20 : 1
        // icons sit in one row whatever the label does: same box for every icon, labels hang below it
        VStack(spacing: Device.mac ? mac.pt(2) : 6) {
            Group {
                if icon == Self.adjustmentLayer {
                    AdjustmentLayerIcon(scale: k)
                } else if icon == Self.autoMix {
                    Image(systemName: "music.note").font(.system(size: 20 * k, weight: .medium))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "sparkles").font(.system(size: 10 * k, weight: .bold)).offset(x: 9 * k, y: -4 * k)
                        }
                } else if icon == Self.addSound {
                    Image(systemName: "music.note").font(.system(size: 20 * k, weight: .medium))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "plus").font(.system(size: 10 * k, weight: .heavy)).offset(x: 9 * k, y: -3 * k)
                        }
                } else if icon == Self.soundLibrary {
                    Image(systemName: "folder").font(.system(size: 21 * k, weight: .medium))
                        .overlay {
                            Image(systemName: "music.note").font(.system(size: 9 * k, weight: .bold)).offset(y: 1.5 * k)
                        }
                } else {
                    Image(systemName: icon).font(.system(size: 20 * k, weight: .medium))
                }
            }
            .frame(height: Device.mac ? 22 * k : 24)
            // Mac: a soft color of the tool's group on the icon, unless the tool shows its own (lime = on)
            .foregroundStyle((tint == .white ? ToolGroup.of(label).tint ?? tint : tint).opacity(enabled ? 1 : 0.3))
            Text(loc(label))
                .font(Device.mac ? .system(size: mac.small, weight: .semibold) : .caption2.weight(.semibold))
                .lineLimit(Device.mac ? 2 : nil)
                .minimumScaleFactor(Device.mac ? shrink : 1)
                .multilineTextAlignment(.center)
        }
        .padding(.top, Device.mac ? mac.pt(4) : 8)
        .foregroundStyle(tint.opacity(enabled ? 1 : 0.3))
        .frame(width: Device.mac ? mac.toolWidth : 66, height: Device.mac ? mac.toolHeight : 60, alignment: .top)
        .contentShape(Rectangle())
        // the Helper finds every tool by its English label ("tool.Speed"), and scrolls the bar to it
        .helperAnchor(HelperAnchor.tool(label))
        .id(HelperAnchor.tool(label))
    }
}

/// Toolbar icon for adding an adjustment layer: the Adjust sliders with a trim arrow on each side,
/// so it reads as "a layer you can stretch".
struct AdjustmentLayerIcon: View {
    /// Mac: bigger with the tool bar's icons.
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 2 * scale) {
            Image(systemName: "chevron.left").font(.system(size: 10 * scale, weight: .bold))
            Image(systemName: "slider.horizontal.3").font(.system(size: 20 * scale, weight: .medium))
            Image(systemName: "chevron.right").font(.system(size: 10 * scale, weight: .bold))
        }
    }
}

/// Mac: delete what is selected (a clip, a layer, a sound, the captions). Gray like the other tools, red only under
/// the pointer; the Delete key does the same.
private struct MacDeleteTool: View {
    let action: (() -> Void)?
    @State private var hover = false

    var body: some View {
        Button { action?() } label: {
            ToolLabel(icon: "trash", label: "Delete",
                      tint: hover && action != nil ? Color(red: 0.95, green: 0.27, blue: 0.25) : .white)
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .onHover { hover = $0 }
        .help(loc("Delete") + " (\u{232B})")
    }
}

/// Mac: the edge between the workspace or the panel and the video. Drag it to make that side wider or narrower
/// (remembered), double-click to put it back.
private struct WidthHandle: View {
    /// The side's width now (code points).
    let width: CGFloat
    /// +1: dragging right widens it (the workspace on the left), -1: dragging left does (the panel on the right).
    let grows: CGFloat
    let set: (CGFloat) -> Void
    let reset: () -> Void
    @State private var start: CGFloat?
    @State private var hover = false

    var body: some View {
        Color.clear
            .frame(width: 12)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(start != nil ? 0.5 : hover ? 0.3 : 0))
                    .frame(width: 3, height: 56)
            }
            .onHover { hover = $0 }
            .macPointer(.resizeLeftRight)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        let s = start ?? width
                        start = s
                        set(s + grows * v.translation.width)
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { reset() }
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

/// Mac: the line between the video and the tools. Drag it up for a taller timeline, double click for the usual.
private struct HeightHandle: View {
    /// The timeline's height now (code points).
    let height: CGFloat
    let set: (CGFloat) -> Void
    let reset: () -> Void
    @State private var start: CGFloat?
    @State private var hover = false

    var body: some View {
        Color.clear
            .frame(height: 14)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(start != nil ? 0.5 : hover ? 0.3 : 0))
                    .frame(width: 56, height: 3)
            }
            .onHover { hover = $0 }
            .macPointer(.resizeUpDown)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        let s = start ?? height
                        start = s
                        set(s - v.translation.height)
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { reset() }
            .animation(.easeOut(duration: 0.15), value: hover)
            .help(loc("Drag to change the timeline's height"))
    }
}

/// Lime check: finish editing (closes a panel, or ends the selection on the timeline).
struct DoneCheck: View {
    var size: CGFloat = 44
    var icon = "checkmark"
    var fill: Color = Theme.accent
    var ink: Color = .black
    var label = "Done"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * (icon == "checkmark" ? 0.42 : 0.4), weight: icon == "checkmark" ? .heavy : .bold))
                .foregroundStyle(ink)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel(loc(label))
    }
}

/// Editing panel: full width from edge to edge, fixed height, no dimming; the editor above stays usable.
/// Drag the handle down (or pick another tool) to close.
private struct Panel<Content: View>: View {
    /// Handle row with the check on the right (14 pt taller than the old handle row; panels add that).
    static var header: CGFloat { 44 }
    static var extra: CGFloat { 14 }
    let height: CGFloat
    /// Off while typing: the panel's own check (stop typing) takes that spot.
    var check = true
    /// The extra grab strip just above the panel's edge. Off while handles on the preview sit right there
    /// (Crop, AutoZoom, Mask painting): the strip would take their touches.
    var grabAbove = true
    /// Mac: beside the video, as tall as it gets, rounded all round, no handle to swipe it away.
    var side = false
    /// Mac (side): the panel's name in its top row, left of the cross.
    var title = ""
    let close: () -> Void
    /// A swipe up on the handle row (the folded Crop panel unfolds with it).
    var swipeUp: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @State private var drag: CGFloat = 0
    @Environment(\.mac) private var mac

    var body: some View {
        if side { sideBody } else { bottomBody }
    }

    private var sideBody: some View {
        VStack(spacing: 0) {
            // the name on the left, a quiet cross on the right (Escape does the same); no check on the Mac
            HStack(spacing: 8) {
                Text(loc(title)).font(.system(size: mac.title, weight: .heavy)).lineLimit(1)
                Spacer(minLength: 0)
                if check {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: mac.pt(12), weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: mac.pt(26), height: mac.pt(26))
                            .background(Theme.panel2, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(loc("Close"))
                    .accessibilityLabel(loc("Close"))
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: max(Self.header, mac.pt(40)), maxHeight: max(Self.header, mac.pt(40)))
            content()
                .environment(\.closePanel, close)
                // block 25b: text never runs under the scroll bar (K-14), and the panel is drawn anew when Control
                // size changes (its text sizes come from MacMetrics.live)
                .contentMargins(.trailing, mac.pt(8), for: .scrollContent)
                .id(mac.size)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.35), radius: 12)
        )
    }

    private var bottomBody: some View {
        VStack(spacing: 0) {
            // a generous grab zone: the handle row, plus a strip just above the panel's edge
            Capsule().fill(.white.opacity(0.3)).frame(width: 38, height: 5)
                .frame(maxWidth: .infinity, minHeight: check ? Self.header : 30)
                .contentShape(Rectangle())
                .gesture(grab)
                // finish editing: the check closes the panel (changes are already applied)
                .overlay(alignment: .topTrailing) {
                    if check {
                        DoneCheck(size: 32, fill: Theme.check, ink: Theme.bg, action: close)
                            .helperAnchor(HelperAnchor.editorPanelDone)
                            .padding(.top, 8)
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
        // the Helper knows a panel covers the tools: it shows the check first. Marked inside the safe area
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
        VStack(alignment: .leading, spacing: 14) {
            Text(loc(model.pickHint))
                .font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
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
                        .font(.pHeadline.weight(.bold)).foregroundStyle(.black)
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
                .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if precise { memoryRow }
        }
    }

    /// How many frames of the subject's looks the Precise tracker keeps, to find it again after it was hidden
    /// or changed (`TrackMemory`). Remembered for the next tracking.
    private var memoryRow: some View {
        HStack(spacing: 12) {
            Text("Memory").font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                .lineLimit(1).fixedSize()
            BSlider(value: Binding(get: { memory }, set: { memory = ($0 / 5).rounded() * 5 }), in: TrackMemory.range)
                .doubleTapReset { memory = TrackMemory.standard }
            Text(String(format: loc("%lld frames"), Int(memory)))
                .font(.pSubheadline.weight(.bold).monospacedDigit())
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

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        let here = model.keyHere
        HStack(spacing: 8) {
            Button {
                model.toggleAnyKeyframe()
                if !here { added() }
            } label: {
                Image(systemName: here ? "diamond.fill" : "diamond")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(here ? Theme.accent : .white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(Color.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc(here ? "Delete keyframe" : "Add keyframe"))
            .helperAnchor(HelperAnchor.panelKeyHere, if: here)
            step("chevron.left", dir: -1, label: "Previous keyframe")
            step("chevron.right", dir: 1, label: "Next keyframe")
        }
        .helperAnchor(HelperAnchor.panelKeys)
    }

    private func step(_ icon: String, dir: Int, label: String) -> some View {
        let on = model.canStepKey(dir)
        return Button { model.stepAnyKeyframe(dir) } label: {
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
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { _ in
            let w = Device.window
            windowHeight = w.height
            windowWidth = w.width
        }
    }

    private var editorKeys: EditorKeys {
        // a dialog or sheet on top (Settings, Storage, a question): Return and the other keys belong to it
        let dialog = showStorage || showSettings || confirmConvert != nil || alreadyPicked != nil || importProblems != nil
            || confirmRemoveCaptions || droppedSRT != nil || model.audioError != nil
        let covered = sheet == .export || showAddClips || pickOverlay || renaming || adding || systemAddClips || systemOverlay
            || dialog || finding != nil
        // (the captions track menu and the voice card wait for an answer: nothing on the timeline changes behind them)
        let editing = model.pick == nil && model.slip == nil && model.captionTrackPick == nil && model.speechWait == nil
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
            canDelete: (pinnedDelete != nil || model.animHasSelection) && model.captionTrackPick == nil && model.speechWait == nil,
            canKeyframe: pro && (clip || overlay || model.selectedStackIndex != nil),
            canAnimation: Device.mac && pro,
            tools: editing ? macTools : [],
            tool: model.macTool,
            run: runKey)
    }

    private func runKey(_ k: EditorKey) {
        switch k {
        // Mac: Space stops a preview in the Sound library first (block 35)
        case .play: if !LibraryPreview.shared.stop() { model.togglePlay() }
        case .shuttle(let d):
            // Mac: K held, J and L go by single frames
            if Device.mac, d != 0, model.kHeld { stepTime(Double(d) / EditorModel.fps) } else { model.shuttle(d) }
        case .frame(let d): if !model.animNudge(d) { stepTime(Double(d) / EditorModel.fps) }
        case .second(let d): stepTime(Double(d))
        case .cut(let d): if model.captionTrackPick != nil { model.stepCaptionTrackPick(d) } else { jumpToCut(d) }
        case .start: model.pause(); model.scrub(to: 0)
        case .end: model.pause(); model.scrub(to: model.lastFrameTime)
        case .undo: model.undo()
        case .redo: model.redo()
        case .split: splitKey()
        case .duplicate: duplicateKey()
        case .delete:
            if let point = model.deletePoint { point() } else if !model.animDeleteSelection() {
                if Device.mac, !model.macClipIDs.isEmpty || model.selectedGapID != nil { model.liftSelection() } else { pinnedDelete?() }
            }
        case .animation: model.toggleAnimBand()
        case .keyframe: keyframeKey()
        case .done: doneKey()
        case .close: closeKey()
        case .zoom(let d): zoomKey(d)
        case .zoomFit: model.zoomToFit()
        case .export: model.pause(); sheet = .export
        case .importClips: model.requestAddClips()
        case .fullscreen: withAnimation(.easeOut(duration: 0.2)) { model.fullscreen.toggle() }
        case .findFeature: if Device.mac && model.pick == nil && model.slip == nil { finding = "" }
        case .addSound: addSoundFromFiles()
        case .addSoundVideo: model.pause(); showAudioVideo = true
        case .music: openMusic()
        case .soundLibrary: openLibrary()
        case .mac(let k): runMacKey(k)
        }
    }

    /// The Timeline, Mark and Edit menus on the Mac. While something waits for an answer (picking, slipping, a caption
    /// track being chosen) the timeline doesn't change.
    private func runMacKey(_ k: MacKey) {
        guard model.pick == nil, model.slip == nil, model.captionTrackPick == nil, model.speechWait == nil,
              model.voiceover == nil, !model.edgeEditing else { return }
        switch k {
        case .tool(let t): model.macTool = t
        case .rippleDelete:
            if model.animDeleteSelection() { return }
            if !model.macClipIDs.isEmpty || model.selectedGapID != nil { model.rippleDeleteSelection() } else { pinnedDelete?() }
        case .closeGaps: model.closeAllGaps()
        case .trimStart(let ripple): model.trimToPlayhead(leading: true, ripple: ripple)
        case .trimEnd(let ripple): model.trimToPlayhead(leading: false, ripple: ripple)
        case .nudge(let n): if !model.animNudge(n) { model.nudgeSelection(n) }
        case .enable: model.macToggleEnabled()
        case .transition: model.macAddTransition()
        case .selectAll: model.selectAllClips()
        case .deselect: model.deselectAll()
        case .selectAtPlayhead: model.selectClipAtPlayhead()
        case .selectForward: model.selectFromHere(forward: true)
        case .selectBackward: model.selectFromHere(forward: false)
        case .cut: model.macCut()
        case .copy: _ = model.macCopy()
        case .paste(let insert):
            // nothing copied here: pictures, videos and text from other apps, like the Paste button
            if MacClipboard.current != nil { model.macPaste(insert: insert) } else { paste(UIPasteboard.general.itemProviders) }
        case .pasteLook: model.macPasteAttributes()
        case .markIn: model.setRangeIn()
        case .markOut: model.setRangeOut()
        case .clearIn: model.clearMark(leading: true)
        case .clearOut: model.clearMark(leading: false)
        case .clearMarks: model.clearExportRange()
        case .markClip: model.markClip(selection: false)
        case .markSelection: model.markClip(selection: true)
        case .goIn: if let r = model.exportPart { model.pause(); model.scrub(to: model.frameTime(r.start)) }
        case .goOut: if let r = model.exportPart { model.pause(); model.scrub(to: model.frameTime(r.end)) }
        case .importPhotos: addFromPhotos()
        case .playAround: model.playAround()
        case .playInOut: model.playInToOut()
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
        if model.captionTrackPick != nil { model.confirmCaptionTrackPick(); return }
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
        if model.speechWait != nil { model.stopSpeechWait(); return }
        if model.captionTrackPick != nil { model.captionTrackPick = nil; return }
        if model.slip != nil { model.finishSlip(apply: false); return }
        if model.pick != nil { model.finishPick(apply: false); return }
        if model.fullscreen { withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = false }; return }
        // the Animation band (block 22): first its picked keyframes go, then an open panel, then the band
        if model.animHasSelection { model.animUI.clear(); return }
        if sheet != nil { sheet = nil; return }
        if model.animOpen && Device.mac { model.animOpen = false; return }
        finishSelection?()
    }

    /// ⌘= / ⌘-: zoom the timeline around the playhead (the same range as pinching).
    private func zoomKey(_ dir: Int) {
        let k: CGFloat = dir > 0 ? 1.5 : 1 / 1.5
        let px: CGFloat = model.pxPerSec * k
        model.pxPerSec = TimelineZoom.shared.clamp(px, duration: model.duration)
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
                        model.pxPerSec = TimelineZoom.shared.clamp((zoomFrom ?? model.pxPerSec) * v.magnification, duration: model.duration)
                    }
                    .onEnded { _ in zoomFrom = nil }
            )
            .accessibilityHidden(true)
    }
}
