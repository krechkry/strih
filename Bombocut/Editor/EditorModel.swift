import AVFoundation
import Combine
import CoreImage
import ImageIO
import SwiftUI

/// Active edge trim (ripple: neighbours always stay glued to the edited clip).
/// Roll edit: the cut between two clips slides; both stay where they are, one gets longer and the other shorter.
struct RollState: Equatable {
    var leftID: UUID
    var rightID: UUID
    var leading: Bool          // started from the right clip's head handle (true) or the left clip's tail handle
    var startCut: Double       // where the cut was on the timeline when the roll began
    var delta = 0.0            // how far it moved (timeline seconds, + = right)
    var atLimit = false        // one of the two ran out of footage (or got as short as a clip can be)
    var snapped = false        // the cut sits on the playhead
}

/// The precise trim popup (a second tap while holding a clip's trim handle): the clip's length typed in.
struct PreciseTrimState: Equatable {
    var id: UUID
    var leading: Bool
    /// A text, picture, video or adjustment layer (not a clip).
    var layer = false
    var startLength: Double    // before the handle was grabbed
    var length: Double         // when the popup opened
    var minLength: Double
    var maxLength: Double
}

struct TrimState: Equatable {
    var id: UUID
    var leading: Bool          // true = head (left edge), false = tail (right edge)
    var startDuration: Double  // clip length when the drag began
    var atLimit = false        // ran out of source media
    var snapped = false        // the edge sits on the playhead
}

/// Two-up trim viewer: the frames on both sides of the edit point.
struct TrimView {
    var leading: Bool
    var left: UIImage?
    var right: UIImage?
    var delta: Double = 0      // timeline seconds, + = clip got longer
    var roll = false           // roll edit: both sides of the cut, side by side
    var precise = false        // the precise trim popup is open (no "tap for precise trim" hint)
}

enum Guide: Hashable { case centerX, centerY, left, right, top, bottom, angle, scale }

/// A running stabilization / tracking analysis.
struct AnalysisState {
    var title: String
    var progress: Double
}

/// Slip in progress: which clip, where its content started, and where the last drag left it.
struct SlipState: Equatable {
    var id: UUID
    var dragFrom: Double          // in point (source seconds) when the current drag began
    var atLimit = false
    var audio = false             // a sound on the sound lane, not a clip
    var layer = false             // a video layer, not a clip
}

/// What the preview shows while slipping: the new first and last frame, and how far the content moved.
struct SlipView {
    var first: UIImage?
    var last: UIImage?
    var delta: Double = 0         // source seconds, + = later footage
}

/// Picking a subject to track: mark it roughly, the phone finds it, then the box can be adjusted.
enum PickPhase { case select, detecting, adjust }

/// Live move / scale / rotate while fingers are on the preview.
struct LiveTransform {
    var clipID: UUID
    var frame: UIImage?
    var t: ClipTransform
    var fill: Bool
    var aspect: Double
    var guides: Set<Guide> = []
    var active = true
    var flip: (x: CGFloat, y: CGFloat) = (1, 1)   // its mirror (the grabbed frame is the raw footage)
}

/// Everything the editor screen works with: the project, playback, selection, undo.
@MainActor
final class EditorModel: ObservableObject {
    @Published var project: Project
    /// A selected clip being swiped up: its copy on the way into the layers (see `liftBegin`).
    @Published var clipLift: ClipLift?
    /// The playhead's time lives in its own small object (`PlayheadClock`), so a playback tick doesn't redraw
    /// the whole editor. Views that move with the time watch `clock`; the rest of the editor is told on every
    /// change while paused (scrubbing, edits) and a few times a second while playing (`editorRefresh`).
    let clock = PlayheadClock()
    var currentTime: Double {
        get { clock.time }
        set {
            if Self.editorRefresh(playing: isPlaying, told: editorTime, now: newValue) {
                objectWillChange.send()
                editorTime = newValue
            }
            clock.time = newValue
        }
    }
    /// The playhead time the whole editor last heard about.
    private var editorTime: Double = 0
    /// How often (in playhead seconds) the whole editor hears about the time while playing: 4 times a second
    /// instead of 60. Things that move every frame (time readout, timeline, caption lines) watch `clock`.
    nonisolated static let playingRefreshStep = 0.25

    /// Whether a new playhead time should redraw the whole editor: always while paused (as before 1.5), while
    /// playing only once it has moved `playingRefreshStep` from the last time the editor heard (or jumped back).
    nonisolated static func editorRefresh(playing: Bool, told: Double, now: Double) -> Bool {
        !playing || abs(now - told) >= playingRefreshStep - 1e-9
    }
    @Published private(set) var isPlaying = false {
        didSet {
            if isPlaying != oldValue {
                updateFraming()
                ThumbnailCache.shared.playing = isPlaying   // leave the decoders to the player
                Proxies.shared.playing = isPlaying
                // a mask transition that couldn't keep up stopped on an older mask: this frame's own now
                let cutRedraw = CutStyleRenderer.live.setPlaying(isPlaying)
                // heavy effects drew lighter while playing (`HeavyFX`): paused, the frame at full editor quality
                let heavyRedraw = HeavyFX.shared.setPlaying(isPlaying)
                SteadyEvener.preview.setPlaying(isPlaying)
                evenFill?.cancel()
                if cutRedraw || heavyRedraw { refreshFrame() }
                if !isPlaying { applyDeferredRebuild() }
                if !isPlaying { voiceoverPlaybackStopped() }
            }
        }
    }
    @Published var selectedClipID: UUID? {
        didSet {
            if quickMenuClipID != nil && quickMenuClipID != selectedClipID { quickMenuClipID = nil }
            if selectedClipID != nil {
                if selectedStackID != nil { selectedStackID = nil }
                if selectedOverlayID != nil { selectedOverlayID = nil }
                if captionsSelected { captionsSelected = false }
                if selectedAudioID != nil { selectedAudioID = nil }
            }
            if maskPanelOpen { updateMaskOutline() }
            if maskPaint && selectedClipID != oldValue { maskPaint = false }
            if autoZoomPanelOpen { updateFraming() }
        }
    }
    /// The captions track is selected: fingers on the preview move the captions.
    /// Merge was tapped on this caption line: its neighbours light up, tap one to merge with it (the rest of the
    /// timeline dims). nil: not picking.
    @Published var mergePick: UUID?
    @Published var captionsSelected = false {
        didSet {
            if !captionsSelected && mergePick != nil { mergePick = nil }
            if captionsSelected {
                if selectedStackID != nil { selectedStackID = nil }
                if selectedClipID != nil { selectedClipID = nil }
                if selectedOverlayID != nil { selectedOverlayID = nil }
                if selectedAudioID != nil { selectedAudioID = nil }
            }
        }
    }
    /// The caption line the captions panel should scroll to and edit.
    @Published var captionFocus: UUID?
    /// Tab the captions panel opens on (0 text, 1 style).
    @Published var captionTab: Int?

    var captionsMoved: Bool {
        guard let s = project.captions?.style else { return false }
        return s.x != 0 || s.rotation != 0
    }

    /// Captions back to the middle, straight.
    func resetCaptionPlacement() {
        guard project.captions != nil else { return }
        mutateLook { p in
            p.captions?.style.x = 0
            p.captions?.style.rotation = 0
        }
    }
    @Published var pxPerSec: CGFloat = 60
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var buildError: String?

    /// Apple's error number and what it happened on, in small print under a message that says the preview can't play:
    /// a screenshot of it is all we need to look for the reason. nil under any other message.
    var errorCode: String? { buildError != nil && buildError == codeText ? code : nil }
    private var code = ""
    private var codeText: String?

    /// `text` on the preview with the last trouble's number under it.
    private func showTrouble(_ text: String, seconds: Double? = nil) {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        code = String(format: loc("For support: %@"), [v, Support.model, "iOS \(UIDevice.current.systemVersion)", PlaybackLog.lastTrouble ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        codeText = text
        if let seconds { showNote(text, seconds: seconds) } else { buildError = text }
    }

    /// A message about an analysis that didn't work (tracking, stabilizing…): shown on the preview for a few
    /// seconds (tap it to hide it sooner).
    func showNote(_ text: String, seconds: Double = 4) {
        buildError = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if buildError == text { buildError = nil }
        }
    }

    func hideNote() { buildError = nil }
    @Published private(set) var trim: TrimState?
    @Published private(set) var roll: RollState?
    /// A clip edge is being dragged (trim or roll): the strip doesn't scroll by itself meanwhile.
    var edgeEditing: Bool { trim != nil || roll != nil }
    @Published private(set) var preciseTrim: PreciseTrimState?
    /// A layer's (text, picture, video) edge handle is held: which layer and which end.
    @Published private(set) var laneTrim: (id: UUID, leading: Bool)?
    /// A clip or layer edge is held: the rest of the editor takes no touches meanwhile.
    var edgeHeld: Bool { edgeEditing || laneTrim != nil }
    /// A length typed in the middle of the screen (the speed panel's new length).
    @Published var lengthPrompt: LengthPrompt?
    /// The project before the handle was grabbed, and the clip as it was then (Cancel goes back to them).
    private var preciseSnapshot: Project?
    private var preciseOriginal: Clip?
    @Published var trimView: TrimView?
    @Published var live: LiveTransform?
    @Published var fullscreen = false
    /// Picking a color off the video: what to do with it, and the frame it is picked from (once grabbed).
    @Published private(set) var eyedropper: EyedropperRequest?
    @Published private(set) var eyedropperFrame: FramePixels?
    @Published var analysis: AnalysisState?
    @Published var trackPick = false
    @Published var pickPhase = PickPhase.select
    var detectTask: Task<Void, Never>?
    @Published var openTrackSheet = false
    var analysisTask: Task<Void, Never>?
    /// Clips whose camera's gyro is being read (`GyroEdits.swift`), one after another.
    @Published var gyroReads: [UUID: GyroRead] = [:]
    var gyroLast: Task<Void, Never>?
    /// What a clip that isn't measured yet should be stabilized by, once somebody said it.
    @Published var steadyWants: [UUID: SteadyGyro] = [:]

    /// True while the user drags the timeline, so playback time doesn't fight the scroll.
    /// When the timeline last scrolled, flung or zoomed (by a finger), and whether it is doing so now: a transition
    /// button only takes a clean tap with the timeline still (`CleanTap`). Plain vars: nothing redraws on them.
    var timelineMovedAt: Date?
    var timelineMoving = false

    var isScrubbing = false {
        didSet { if !isScrubbing { applyDeferredRebuild() } }
    }
    /// Something made in the background (a playback copy, cleaned speech) got ready while playing or scrubbing:
    /// the preview takes it once that stops, never in the middle (rebuilding the player mid-playback made it jump
    /// back and stutter).
    private var deferredRebuild = false

    @Published private(set) var player = AVPlayer()
    private var playerCancellables = Set<AnyCancellable>()
    private let store: ProjectStore
    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()
    private var buildTask: Task<Void, Never>?
    /// The video build in flight (tests wait for it).
    var pendingBuild: Task<Void, Never>? { buildTask }
    private var seekTarget: Double?
    private var seeking = false

    private let edgeGrabber = LiveFrameGrabber()
    private let liveGrabber = FrameGrabber(maxSize: 1600)
    private var trimSnapshot: Project?
    private var trimOriginal: Clip?
    private var rollOriginal: (left: Clip, right: Clip)?
    private let rollGrabber = LiveFrameGrabber()
    private var liveStart: ClipTransform?
    private var liveSource: Double?
    private var gestureSnapshot: Project?
    private var liveGen = 0
    private var clearLiveGen: Int?

    var duration: Double { project.duration }
    /// The selected clip. Not an empty place on the main track: that one can only be closed (`selectedGap`).
    var selectedIndex: Int? { project.clips.firstIndex { $0.id == selectedClipID && !$0.isGap } }
    /// The selected empty place on the main track (iOS 1.6 05).
    var selectedGap: Clip? { project.clips.first { $0.id == selectedClipID && $0.isGap } }

    init(project: Project, store: ProjectStore) {
        let saved = project
        var project = MusicFeature.opening(project)   // Music off: robo songs of older projects leave
        project.normalizeOverlays()   // older projects: every overlay gets its row
        project.migratePins()         // older pins named a clip: now its footage
        self.project = project
        self.settled = project
        self.store = store
        // iCloud sync never swaps or removes the project while it's open here (Bombo's practice project is not
        // the user's: the user's own editor under it keeps these)
        if store.persist {
            CloudBackup.shared.editing = project.id
            // closed a moment ago: undo and redo go on where they were
            if let steps = Self.leaving(saved, store) ?? store.history.take(saved) {
                undoStack = steps.undo
                redoStack = steps.redo
                canUndo = !undoStack.isEmpty
                canRedo = !redoStack.isEmpty
            }
        }
        attachPlayer()
        if store.persist { SpeechCleanup.shared.wanted = { [weak self] in self?.speechKeys ?? [] } }
        // media services reset: every player and decoder is gone, take a new player
        NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                // a file being read right now brought them down: the search says what comes next
                guard self.search == nil else { self.servicesReset = true; return }
                // the same reset the player already died of a moment ago: not one more death
                if let last = self.recoveries.last, Date().timeIntervalSince(last) < 2 {
                    self.swapPlayer(play: self.playAfterBuild)
                } else {
                    self.replacePlayer(play: false, error: NSError(domain: AVFoundationErrorDomain, code: AVError.Code.mediaServicesWereReset.rawValue))
                }
            }
            .store(in: &cancellables)
        // playback broke on something it can't decode (a damaged file): the item still says it is ready, and every
        // next Play stops right away again
        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] n in
                guard let self, let item = n.object as? AVPlayerItem, item === self.player.currentItem else { return }
                self.playbackBroke(n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)
            }
            .store(in: &cancellables)
        // the phone got hot / cooled down, or Low Power Mode switched: the preview picks its size again
        Publishers.Merge(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification),
                         NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
        // played to the end: show the true last frame (the player can stop on one rendered ahead of time)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] n in
                guard let self, let item = n.object as? AVPlayerItem, item === self.player.currentItem,
                      !self.loopSelected else { return }
                PlaybackLog.add("played to end")
                self.isPlaying = false
                // the start of the last frame, the same spot scrubbing to the end lands on
                self.scrub(to: self.lastFrameTime)
            }
            .store(in: &cancellables)

        project.fillLogs()

        // the app goes away in the middle of typing or a slider: what is there so far is saved
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.saveOpenEdit()
                    self?.stopSearch()      // in the background files don't read: every one would look damaged
                }
            }
            .store(in: &cancellables)
        // an export ended: what changed while it ran shows now
        NotificationCenter.default.publisher(for: ExportHold.ended)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in if self?.shareLater == true { self?.publishLook() } }
            .store(in: &cancellables)

        Self.front = self
        share()
        if let id = selectedStackID, !project.stacks.contains(where: { $0.id == id }) { selectedStackID = nil }
        rebuild()
        Task { await fillMissingAspects() }
    }

    /// What the frames are drawn from (looks, cuts, Stacks, captions, layers) is this project as it is now. Not while
    /// a video is being exported: its frames come from the same place, so it waits for the export's end.
    private func share() {
        guard !ExportHold.on else { shareLater = true; return }
        shareLater = false
        LookStore.shared.update(project.clips)
        CutLive.shared.update(project.clips)
        StackStore.shared.update(project)
        CaptionStore.shared.update(project.captionTracks)
        OverlayStore.shared.update(project)
    }
    private var shareLater = false

    /// Bombo's practice project closed over this editor: the shared stores the preview draws from (looks, cuts,
    /// captions, layers) were the practice project's, they're this project's again.
    func retakeShared() {
        closed = false
        Self.front = self
        CloudBackup.shared.editing = project.id
        store.history.forget(project.id)      // it wasn't closed after all, the steps are here
        SpeechCleanup.shared.wanted = { [weak self] in self?.speechKeys ?? [] }
        share()
        rebuild()
    }

    /// The observers on the current player (time, play / pause, its item failing).
    private func attachPlayer() {
        player.actionAtItemEnd = .pause

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                // swapping in a new player item (after an edit): it starts at 0 until it is moved to the playhead,
                // so its time isn't the playhead's (1.4.1: Play right after an edit jumped to the very start)
                guard let self, !self.isScrubbing, !self.seeking, !self.swappingItem, self.isPlaying else { return }
                self.currentTime = min(t.seconds, self.duration)
                self.loopIfNeeded()
                if let stop = self.stopAt, self.currentTime >= stop {
                    let back = self.returnTo
                    self.pause()
                    if let back { self.scrub(to: back) }
                }
            }
        }
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                PlaybackLog.add("status \(status.rawValue)")
                // the selected clip is the last one: the item stopped at its end, so go round again
                // (or the transition being looped ends the video)
                if status == .paused, self.loopSelected, let (a, b) = self.loopSpan,
                   self.player.currentTime().seconds >= b - 0.1 {
                    self.scrub(to: a)
                    self.player.play()
                    return
                }
                // stopped by itself right after Play (nobody paused it): try once more, then say why
                if status == .paused, self.isPlaying, !self.pausing, Date().timeIntervalSince(self.playStarted) < 2 {
                    let why = self.playbackDiagnosis()
                    PlaybackLog.add("stopped by itself: " + why)
                    if self.playerDead {
                        self.replacePlayer(play: true)
                        return
                    }
                    if !self.retriedPlay {
                        self.retriedPlay = true
                        self.player.play()
                        return
                    }
                    let recent = PlaybackLog.text.split(separator: "\n").suffix(6).joined(separator: "\n")
                    self.trouble(self.player.currentItem?.error)
                    self.findDamage(play: true) { [weak self] in
                        self?.showTrouble(loc("Playback stopped by itself") + "\n" + why + "\n" + recent, seconds: 12)
                    }
                }
                if status == .playing { PlaybackLog.add("playing") }
                if status == .paused, self.isPlaying, !self.pausing { self.stoppedItself = Date() }
                self.isPlaying = status != .paused
            }
            .store(in: &playerCancellables)
        // the player item broke (a decoder taken by something else, a frame that failed): build it again and carry
        // on, instead of a play button that does nothing
        player.publisher(for: \.currentItem?.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, status == .failed else { return }
                self.recoverPlayer(play: self.isPlaying || self.playAfterBuild)
            }
            .store(in: &playerCancellables)
    }

    /// iOS's media services reset (error -11819, often after many files decoded at once) or the player failed for
    /// good: an AVPlayer that failed can't play again, only a new one can. Swap one in and build the preview for it,
    /// so playback carries on without closing the project.
    private func replacePlayer(play: Bool, error: Error? = nil) {
        trouble(player.error ?? player.currentItem?.error ?? error)
        guard tryAgain() else { giveUp(play: play); return }
        swapPlayer(play: play)
    }

    /// Counts one more try to get the preview going (at most 3 in 30 s). Each waits a little longer: iOS needs a moment
    /// to get its media services back up, and a player made before that died right away, using up a try. What ran for
    /// a while and died again is too much for the phone: the next try is lighter, and the last one always is.
    /// false: enough tries.
    private func tryAgain() -> Bool {
        let now = Date()
        recoveries = recoveries.filter { now.timeIntervalSince($0) < 30 }
        guard recoveries.count < 3 else { return false }
        buildWait = [0.3, 1, 2][recoveries.count]
        if recoveries.count == 2 || recoveries.last.map({ now.timeIntervalSince($0) > 3 }) == true { lighter = true }
        recoveries.append(now)
        return true
    }

    /// A player that dies again and again: a damaged file is looked for (and left out), else it says what helps. Play
    /// starts over.
    private func giveUp(play: Bool) {
        playAfterBuild = false
        gaveUp = true
        findDamage(play: play) { [weak self] in
            self?.showTrouble(loc("The preview couldn't play. Tap Play to try again. If it doesn't help, turn off or delete a few video layers, or restart the device."))
        }
    }

    /// What went wrong and how much was playing, for the log and the feedback mail.
    private func trouble(_ error: Error?) {
        PlaybackLog.trouble(error, video: builtTracks.video, sound: builtTracks.sound,
                            more: ["\(project.clips.count) clips", "\(project.overlays.count) layers", lighter ? "lighter" : nil]
                                .compactMap { $0 }.joined(separator: ", "))
    }

    /// Playback broke in the middle (the item itself stays ready).
    private func playbackBroke(_ error: NSError?) {
        guard search == nil, !swappingItem else { return }      // it comes dozens of times in a row
        trouble(error)
        if playerDead { replacePlayer(play: true); return }
        let item = player.currentItem, at = player.currentTime().seconds, began = Date()
        search = Task { [weak self] in
            // does it play on? (a sound cut off in the middle just goes silent, a picture can hold still for a moment)
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.search = nil
            guard self.player.currentItem === item, !self.swappingItem else { return }
            if self.player.timeControlStatus == .playing, self.player.currentTime().seconds > at + 0.2 {
                self.nameSilentSound()
                return
            }
            let wanted = self.isPlaying || (self.stoppedItself ?? .distantPast) > began.addingTimeInterval(-1)
            self.pausing = true
            self.player.pause()
            self.isPlaying = false
            self.pausing = false
            self.findDamage(play: wanted) { [weak self] in
                guard let self else { return }
                // every file is fine: built again, like for an item that failed
                if self.playerDead { self.replacePlayer(play: wanted); return }
                guard self.tryAgain() else { self.giveUp(play: false); return }
                self.playAfterBuild = wanted
                self.rebuild()
            }
        }
    }

    /// Playback goes on, without a sound that is damaged: just says which one it is (reading sounds takes no time).
    private func nameSilentSound() {
        let p = project, t = currentTime
        search = Task { [weak self] in
            let found = await DamagedMedia.find(in: p, near: t, seconds: 5, only: .sound)
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.search = nil
            DamagedMedia.handle(found)
            if let said = DamagedMedia.text(found) { self.showNote(said, seconds: 20) }
        }
    }

    private var search: Task<Void, Never>?
    /// Media services restarted during the search: the player is gone.
    private var servicesReset = false
    /// When the player last stopped with nobody pausing it.
    private var stoppedItself: Date?
    private var gaveUp = false
    private var builtTracks = (video: 0, sound: 0)
    /// Clips, layers and sounds the editor already said can't be opened.
    private var toldUnopened: Set<UUID> = []
    /// The preview is built simpler (it kept dying in full): a smaller picture, no smooth slow motion, a few video
    /// layers at once. Until the project is closed.
    private(set) var lighter = false
    private var toldLighter = false
    /// Seconds the next build waits before it starts.
    private var buildWait = 0.0
    /// Shown once the preview is built again.
    private var noteAfterBuild: String?
    private var said = ""

    private func stopSearch() {
        search?.cancel()
        search = nil
        if buildError == loc("Looking for what stopped it…") { buildError = nil }
    }

    /// Reads the files that play around the playhead. A damaged one is put out of the way, the preview is built without
    /// it and the editor says which it was; `otherwise`: every file is fine.
    private func findDamage(play: Bool, otherwise: @escaping () -> Void) {
        guard search == nil else { return }
        let p = project, t = currentTime
        buildError = loc("Looking for what stopped it…")
        search = Task { [weak self] in
            let found = await DamagedMedia.find(in: p, near: t)
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.search = nil
            self.buildError = nil
            guard !found.isEmpty else { otherwise(); return }
            for f in found { PlaybackLog.add("damaged: \(f.suspect.part.rawValue), own copy \(f.suspect.own), at \(DamagedMedia.clock(f.at))") }
            DamagedMedia.handle(found)
            self.gaveUp = false
            self.recoveries = []
            self.noteAfterBuild = DamagedMedia.text(found)
            // not into a clip's broken spot again
            let go = play && found.allSatisfy(DamagedMedia.playsWithout)
            if self.playerDead {
                self.swapPlayer(play: go)
            } else {
                self.builtKey = nil
                self.playAfterBuild = go
                self.rebuild()
            }
        }
    }

    /// A new player in place of a dead one, with the preview built for it.
    private func swapPlayer(play: Bool) {
        PlaybackLog.add("new player")
        servicesReset = false
        let old = player
        old.pause()
        if let timeObserver { old.removeTimeObserver(timeObserver) }
        timeObserver = nil
        playerCancellables.removeAll()
        old.replaceCurrentItem(with: nil)
        AudioMix.apply()
        player = AVPlayer()
        attachPlayer()
        builtKey = nil
        builtProject = nil
        retriedPlay = false
        playAfterBuild = play
        rebuild()
    }

    /// The player itself is dead (not just its item).
    private var playerDead: Bool {
        servicesReset || player.status == .failed || (player.error as NSError?)?.code == -11819
    }

    /// The editor on screen: what the preview draws from is its project's (another one may already be up when the
    /// one before it is taken down).
    private static weak var front: EditorModel?

    /// The editor was closed. Work it started (captions, a translation, a reversed clip, tracking) can still finish:
    /// it is saved only when the project is still the way it was left. It used to be written over what was changed
    /// since, bring a deleted project back, and draw this project's captions and layers into the one opened after it
    /// (audit 1.5.2).
    private var closed = false
    /// The project's `modified` as it was left.
    private var leftAt = Date.distantPast

    private func saveLate() {
        guard CloudBackup.shared.editing != project.id, Self.front?.project.id != project.id,
              let now = store.projects.first(where: { $0.id == project.id }), now.modified == leftAt else { return }
        _ = settle()
        project.normalizeOverlays()
        project.cleanStacks()
        project.settleLooks()
        project.fillLogs()
        project.modified = Date()
        settled = project
        leftAt = project.modified
        store.save(project)
        // the work is a step like any other, also when the project is opened again in a moment
        if store.persist { store.history.update(project, .init(undo: undoStack, redo: redoStack)) }
    }

    /// The same project opened again before the editor it was in is taken down: its steps come straight from there.
    private static func leaving(_ p: Project, _ store: ProjectStore) -> ClosedHistory.Steps? {
        guard let old = front, !old.closed, old.store === store, old.project.id == p.id,
              store.projects.first(where: { $0.id == p.id }) == p else { return nil }
        return .init(undo: old.undoStack, redo: old.redoStack)
    }

    /// Undo and redo wait a while for the project to be opened again (`ClosedHistory`).
    private func keepHistory() {
        guard store.persist, let saved = store.projects.first(where: { $0.id == project.id }) else { return }
        var steps = ClosedHistory.Steps(undo: undoStack, redo: redoStack)
        // left in the middle of typing, and the app going away had saved it (`saveOpenEdit`): that is a step too
        if let before = liveSnapshot ?? lookSnapshot ?? cutEditBefore, before.modified != saved.modified {
            steps = .init(undo: undoStack + [before], redo: [])
        }
        store.history.keep(saved, steps)
    }

    func tearDown() {
        closeVoiceover()
        // already open again in a new editor: the steps are there, and the project stays the open one
        let again = Self.front !== self && Self.front?.project.id == project.id && Self.front?.store === store
        if !closed, !again { keepHistory() }
        closed = true
        leftAt = store.projects.first { $0.id == project.id }?.modified ?? project.modified
        if store.persist { SpeechCleanup.shared.wanted = nil }
        if CloudBackup.shared.editing == project.id, !again { CloudBackup.shared.editing = nil }
        if Self.front === self || Self.front == nil {
            LookStore.shared.clear()
            CaptionStore.shared.update([])
            Self.front = nil
        }
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        buildTask?.cancel()
        stopSearch()
        // this project's filmstrip frames leave memory (they come back from disk): a big project followed by
        // another one kept both in memory on 4 GB iPhones
        ThumbnailCache.shared.trim()
    }

    // MARK: Playback

    func togglePlay() {
        if isPlaying { pause(); return }
        startOver()
        if playerBroken { recoverPlayer(play: true); return }
        // a panel is open on a clip (or Stack): play just that, round and round, like scrubbing stays inside it;
        // the Transition panel on a cut: just the transition
        if previewScrubs, loopSpan != nil { previewSelected(); return }
        quickMenuClipID = nil
        loopSelected = false
        // the new item after an edit isn't at the playhead yet: play once it is (from there, not from 0)
        if swappingItem {
            PlaybackLog.add("play while swapping item: after it")
            playAfterBuild = true
            isPlaying = true
            return
        }
        if currentTime >= lastFrameTime - 0.001 { scrub(to: 0) }
        startPlayer()
        isPlaying = true      // flip immediately so UI (fullscreen bar) reacts on the same tap
    }

    func pause(file: String = #fileID, line: Int = #line) {
        if isPlaying { PlaybackLog.add("pause() from \(file):\(line)") }
        let wasPlaying = isPlaying
        pausing = true
        defer { pausing = false }
        player.pause()
        isPlaying = false
        if swappingItem { playAfterBuild = false }   // Play then Pause while the new item comes in: stay paused
        // stopped mid-play: rest on the frame that is showing
        if wasPlaying && stopAt == nil { scrub(to: frameTime(currentTime)) }
        loopSelected = false
        stopAt = nil
        returnTo = nil
    }

    /// The editor plays at 30 fps: the playhead rests on whole frames, so keyframes made at "the same
    /// frame" really are the same, however far the timeline is zoomed.
    static let fps = 30.0

    /// Start of the last frame of the video (where the playhead stops at the end).
    var lastFrameTime: Double { max(0, (ceil(duration * Self.fps - 1e-6) - 1) / Self.fps) }

    func frameTime(_ t: Double) -> Double {
        min(max(0, (t * Self.fps).rounded() / Self.fps), lastFrameTime)
    }

    /// Scrubbing by hand (timeline, scrub bars): lands on whole frames, and sticks to a keyframe of the
    /// selected clip or overlay when it passes close by (so you never make a second one a hair away).
    func scrubFrame(to t: Double) {
        let margin = max(12 / max(Double(pxPerSec), 1), 0.6 / Self.fps)
        let near = selectedKeyframeTimes().min { abs($0 - t) < abs($1 - t) }
        if let k = near, abs(k - t) <= margin {
            if snappedKey != k { UISelectionFeedbackGenerator().selectionChanged() }
            snappedKey = k
            scrub(to: k)
            return
        }
        snappedKey = nil
        scrub(to: frameTime(t))
    }

    private var snappedKey: Double?

    /// Timeline times of the keyframes of what is selected (`g`: only this function's).
    func selectedKeyframeTimes(_ g: KeyGroup? = nil) -> [Double] {
        func mine(_ keys: [Keyframe]) -> [Keyframe] { g.map { keys.of($0) } ?? keys }
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            return mine(o.keyframes).map { o.start + $0.t }
        }
        if let i = selectedIndex {
            let c = project.clips[i]
            let rt = c.retime
            let start = project.clipStarts[i]
            return mine(c.keyframes).map { start + rt.local(atSource: $0.t) }
        }
        if let k = selectedStackIndex, let t = project.stackTime(project.stacks[k]) {
            return mine(project.stacks[k].keyframes).map { t.start + $0.t }
        }
        return []
    }

    /// Seeks frame-accurately, dropping intermediate targets while a seek is in flight.
    private var scrubCount = 0

    func scrub(to t: Double) {
        scrubCount &+= 1
        let t = onFrame(min(max(0, t), duration), exactOnly: true)
        currentTime = t
        seekTarget = t
        if !seeking { chaseSeek() }
    }

    private var evenFill: Task<Void, Never>?

    /// The paused frame of a clip whose sharpness is evened out: while the playhead moves it is shown as it was shot,
    /// once it rests, the frames before it are read beside and it is drawn like in the export.
    private func evenPaused() {
        evenFill?.cancel()
        guard !isPlaying, !closed, EvenFrames.used(in: project) else { return }
        evenFill = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, !isPlaying, !PowerSaver.on, analysis == nil, let item = player.currentItem, let vc = item.videoComposition else { return }
            if await EvenFrames.fill(item.asset, vc, player.currentTime().seconds), !Task.isCancelled, item === player.currentItem { refreshFrame() }
        }
    }

    private func chaseSeek() {
        guard let t = seekTarget, player.currentItem != nil else { seeking = false; evenPaused(); return }
        seeking = true
        seekTarget = nil
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.chaseSeek() }
        }
    }

    /// Play button in the speed sheet: plays the selected clip on a loop (tap again to stop).
    @Published private(set) var loopSelected = false

    func previewSelected() {
        guard let (start, end) = loopSpan else { return }
        if isPlaying { pause(); return }
        startOver()
        if playerBroken { recoverPlayer(play: true); return }
        if currentTime < start || currentTime >= end - 0.05 { scrub(to: start) }
        loopSelected = true
        startPlayer()
        isPlaying = true
    }

    /// Set while `pause()` runs: the player stopping then is on purpose.
    private var pausing = false
    private var playStarted = Date.distantPast
    private var retriedPlay = false

    private func startPlayer() {
        playStarted = Date()
        retriedPlay = false
        PlaybackLog.add("play at \(String(format: "%.2f", currentTime)), item \(player.currentItem?.status.rawValue ?? -1), building \(building), seeking \(seeking)")
        player.play()
    }

    /// What the player says about why it isn't playing (shown when it stops by itself).
    func playbackDiagnosis() -> String {
        let item = player.currentItem
        var parts: [String] = []
        parts.append("item " + (item == nil ? "none" : ["unknown", "ready", "failed"][min(item!.status.rawValue, 2)]))
        if let e = item?.error as NSError? { parts.append("error \(e.domain) \(e.code) \(e.localizedDescription)") }
        if let ev = item?.errorLog()?.events.last {
            parts.append("log \(ev.errorDomain) \(ev.errorStatusCode) \(ev.errorComment ?? "")")
        }
        if let r = player.reasonForWaitingToPlay { parts.append("waiting \(r.rawValue)") }
        let t = player.currentTime().seconds, d = item?.duration.seconds ?? 0
        parts.append(String(format: "at %.2f of %.2f", t, d))
        if let e = player.error as NSError? { parts.append("player \(e.domain) \(e.code)") }
        return parts.joined(separator: " · ")
    }

    private func loopIfNeeded() {
        guard loopSelected, let (start, end) = loopSpan else { return }
        if currentTime >= end - 0.04 || currentTime < start - 0.1 {
            scrub(to: start)
            player.play()
        }
    }

    /// No player item, or one that failed: playing it would do nothing.
    private var playerBroken: Bool {
        guard !building else { return false }
        if playerDead { return true }
        return player.currentItem == nil ? !project.clips.isEmpty : player.currentItem?.status == .failed
    }

    /// Play once the item being built is ready (Play was tapped while it was broken).
    private var playAfterBuild = false
    /// A new player item is in but not yet moved to the playhead (see `rebuild`).
    private var swappingItem = false
    private var swapGen = 0

    /// Where the playhead goes once a rebuilt item is ready: where it was put while the item came in (a scrub,
    /// or the edit's own landing spot), else where playback had got to, else where it was when the build began.
    nonisolated static func resumeTime(scrubbed: Bool, current: Double, wasPlaying: Bool, now: Double, keep: Double) -> Double {
        scrubbed ? current : (wasPlaying ? now : keep)
    }
    private var recoveries: [Date] = []

    /// Play tapped after the editor gave up: it tries again, whatever happened in the last half a minute.
    private func startOver() {
        guard gaveUp else { return }
        gaveUp = false
        recoveries = []
        buildError = nil
    }

    /// Builds the player item again (at most 3 times in half a minute, then it says what went wrong).
    private func recoverPlayer(play: Bool) {
        guard search == nil else { return }
        if playerDead { replacePlayer(play: play); return }
        let error = player.currentItem?.error
        trouble(error)
        func again() {
            guard tryAgain() else { giveUp(play: play); return }
            playAfterBuild = play
            rebuild()
        }
        if DamagedMedia.isDamage(error) { findDamage(play: play, otherwise: again) } else { again() }
    }

    // MARK: Rebuilding the player item

    /// Preview renders at 1080 on the short side, 720 when the phone is hot or in Low Power Mode (export picks its
    /// own size).
    private var previewSize: CGSize { project.canvas.size(shortSide: lighter ? 540 : PowerSaver.previewShortSide) }

    /// Clips that were built with neighbouring-frame tracks (motion blur / smooth slow motion).
    /// (and how their frames are held: Stop Motion / Slow Shutter put held frames in the video itself)
    private var builtNeighbours: Set<String> = []
    private var neighbourSet: Set<String> {
        Set(project.clips.compactMap { c -> String? in
            let steps = c.isOff ? nil : c.fxs.steps
            guard c.needsNeighbours || steps != nil else { return nil }
            return "\(c.id)|\(c.needsNeighbours)|\(steps.map { "\($0.fps)/\($0.open)" } ?? "")"
        }).union(project.overlays.compactMap { o -> String? in
            // a video layer's held frames (Stop Motion / Slow Shutter) are in its video too
            guard o.kind.isVideo, !o.isOff, let steps = o.shownFXs.steps else { return nil }
            return "\(o.id)|\(steps.fps)/\(steps.open)"
        })
    }

    /// What a preview build plays: the project without its Speech settings, plus which cleaned sound each
    /// clip and sound actually plays (a setting whose sound isn't made yet changes nothing you see or hear).
    private struct BuildKey: Equatable {
        var project: Project
        var sounds: [String?]
        var size: CGSize
    }
    private var builtKey: BuildKey?
    private var builtProject: Project?
    private var building = false

    private func buildKey(_ p: Project, size: CGSize) -> BuildKey {
        var q = p
        let sounds = p.soundSources.map { SpeechCleanup.sound($0)?.url.lastPathComponent }
        for i in q.clips.indices { q.clips[i].speech = nil; q.clips[i].audioFX = nil }
        for i in q.audio.indices { q.audio[i].speech = nil; q.audio[i].audioFX = nil }
        for i in q.overlays.indices { q.overlays[i].speech = nil; q.overlays[i].audioFX = nil }
        return BuildKey(project: q, sounds: sounds, size: size)
    }

    /// `new` with the sounds of `built` where new ones are still being made: the sound from before the change goes on
    /// playing until the new one is there, instead of the bare one in between.
    private func waiting(_ new: BuildKey, _ p: Project, built: BuildKey?) -> BuildKey {
        guard let built, built.sounds.count == new.sounds.count else { return new }
        var k = new
        for (i, src) in p.soundSources.enumerated() where SpeechCleanup.shared.needsWork(src) {
            k.sounds[i] = built.sounds[i]
        }
        return k
    }

    /// Something made in the background is ready (a heavy clip's playback copy, cleaned speech): the preview
    /// takes it now, or once playback / scrubbing stops.
    private func backgroundReady() {
        // (left meanwhile, but kept alive by work that still runs: nothing to build or to play any more)
        guard !closed else { return }
        // Audio FX: what was tapped last plays now, also over what still plays
        if soundPlays != nil, isPlaying { pause(); soundRest = currentTime }
        // played right after a cut, before the effects of the new stretch were there: they come in while it plays,
        // not only after the next pause
        let effectsCame = builtDry && !effectsMissing(project)
        if isScrubbing || (isPlaying && !effectsCame) { deferredRebuild = true } else { rebuild() }
        playEditedSound()
    }

    /// The preview was built without the effects of some sound: they weren't made yet.
    private var builtDry = false
    private func effectsMissing(_ p: Project) -> Bool {
        p.soundSources.contains { $0?.effects != nil && SpeechCleanup.shared.needsWork($0) }
    }

    private func applyDeferredRebuild() {
        guard deferredRebuild, !isPlaying, !isScrubbing else { return }
        deferredRebuild = false
        rebuild()
    }

    func rebuild() {
        // the glow's calm colors came: the frame on screen is drawn with them
        GlowSamples.arrived = { [weak self] in
            guard let self, !self.closed, !self.isPlaying, self.project.backdrop.kind == .glow else { return }
            self.refreshFrame()
        }
        // heavy clips (4K, 10-bit, ProRes) get a light copy for the preview; each one ready builds again
        Proxies.shared.changed = { [weak self] in self?.backgroundReady() }
        Proxies.shared.want(project.footage.map(\.mediaFile) + project.overlays.compactMap { o -> String? in
            if case .video(let file, _, _) = o.kind { return file }
            return nil
        })
        findLogs()
        if EvenFrames.used(in: project) { SteadyEvener.warm() }
        // speech settings without their cleaned sound yet: make it, then build again with it
        let speechWork = SpeechCleanup.shared.missing(in: project)
        if !speechWork.isEmpty {
            SpeechCleanup.shared.process(sources: speechWork) { [weak self] in self?.backgroundReady() }
        }
        let p = project
        let size = previewSize
        let key = buildKey(p, size: size)
        // only Speech settings changed and none of them plays anything new yet (Enhance voice switched on while
        // its sound is still being made): keep the player as it is, no swap, no jump. The build comes when the
        // cleaned sound is ready.
        if !building, buildError == nil, player.currentItem != nil, p != builtProject, waiting(key, p, built: builtKey) == builtKey {
            builtProject = p
            return
        }
        buildTask?.cancel()
        builtNeighbours = neighbourSet
        let keep = currentTime
        let scrubs = scrubCount
        let dry = effectsMissing(p)
        building = true
        let light = lighter, wait = buildWait
        buildWait = 0
        buildTask = Task {
            defer { if !Task.isCancelled { building = false } }
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if Task.isCancelled { return }
            guard !p.clips.isEmpty else {
                player.replaceCurrentItem(with: nil)
                currentTime = 0
                return
            }
            do {
                let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30, preview: true, light: light)
                if Task.isCancelled { return }
                builtTracks = (built.videoTracks, built.soundTracks)
                let item = AVPlayerItem(asset: built.composition)
                item.videoComposition = built.videoComposition
                item.audioMix = built.audioMix
                item.audioTimePitchAlgorithm = .spectral
                let wasPlaying = isPlaying
                // playing: carry on from where it is now (it kept going while this built), not from where it was
                let now = currentTime
                // the playhead was put somewhere new while this built (a moved clip lands on its start, a deleted
                // clip on the cut): stay there. Decided now, before the new item (which starts at 0) is in.
                let resume = Self.resumeTime(scrubbed: scrubCount != scrubs, current: currentTime, wasPlaying: wasPlaying,
                                             now: now, keep: keep)
                let scrubsAtSwap = scrubCount
                PlaybackLog.add("new player item (playing \(wasPlaying))")
                swapGen &+= 1
                let mine = swapGen
                swappingItem = true
                // a newer build that took over keeps its own swap going
                defer { if swapGen == mine { swappingItem = false } }
                player.replaceCurrentItem(with: item)
                // (what was just said about this same project stays: a light copy that got ready builds it again)
                if p != builtProject || buildError == nil || buildError != said { buildError = nil }
                sayAfterBuild(built, light: light)
                builtKey = key
                builtProject = p
                builtDry = dry
                while item.status == .unknown && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(15))
                }
                if Task.isCancelled { return }
                // scrubbed while the item got ready: that spot wins
                let t = scrubCount != scrubsAtSwap ? currentTime : resume
                scrub(to: min(t, max(0, built.duration - 0.001)))
                swappingItem = false
                if wasPlaying || playAfterBuild {
                    playAfterBuild = false
                    player.play()
                    isPlaying = true
                }
                // A committed transform keeps its live overlay until the new frame is on screen.
                if let gen = clearLiveGen {
                    clearLiveGen = nil
                    try? await Task.sleep(for: .milliseconds(220))
                    if liveGen == gen, live?.active == false { live = nil }
                }
            } catch {
                if !Task.isCancelled {
                    trouble(error)
                    showTrouble(error.localizedDescription)
                    if live?.active == false { live = nil }
                }
            }
        }
    }

    /// What the user should know about the preview just built: a damaged file left out, a clip that can't be opened,
    /// a lighter preview.
    private func sayAfterBuild(_ built: BuiltComposition, light: Bool) {
        var lines = [noteAfterBuild].compactMap { $0 }
        noteAfterBuild = nil
        for id in built.unopened where toldUnopened.insert(id).inserted {
            if let line = DamagedMedia.unopened(id, in: project), !lines.contains(line) { lines.append(line) }
        }
        if light, !toldLighter {
            toldLighter = true
            lines.append(loc("This video is too much for the device at once, so the preview is simpler now. The export doesn't change."))
            if built.layersLeftOut > 0 { lines.append(loc("Some video layers aren't shown in it.")) }
        }
        guard !lines.isEmpty else { return }
        said = lines.prefix(3).joined(separator: "\n")
        showNote(said, seconds: 20)
    }

    // MARK: Edits with undo

    func mutate(held: Set<UUID> = [], _ change: (inout Project) -> Void) {
        let before = project
        pushUndo(project)
        change(&project)
        project.follow(from: before, held: held)
        commit()
    }

    private func pushUndo(_ p: Project) {
        undoStack.append(p)
        if undoStack.count > 200 {
            undoStack.removeFirst()
            if let b = panelUndoBase { panelUndoBase = max(0, b - 1) }
        }
        redoStack.removeAll()
    }

    // MARK: Panel undo: the buttons above an open panel only step through what was done in it

    @Published private(set) var panelCanUndo = false
    @Published private(set) var panelCanRedo = false
    private var panelUndoBase: Int?
    private var panelRedoBase = 0

    func panelOpened() {
        panelUndoBase = undoStack.count
        panelRedoBase = redoStack.count
        updatePanelUndo()
    }

    func panelClosed() {
        panelUndoBase = nil
        updatePanelUndo()
    }

    func panelUndo() { if panelCanUndo { undo() } }
    func panelRedo() { if panelCanRedo { redo() } }

    private func updatePanelUndo() {
        guard let b = panelUndoBase else {
            if panelCanUndo { panelCanUndo = false }
            if panelCanRedo { panelCanRedo = false }
            return
        }
        panelRedoBase = min(panelRedoBase, redoStack.count)
        let u = undoStack.count > b, r = redoStack.count > panelRedoBase
        if panelCanUndo != u { panelCanUndo = u }
        if panelCanRedo != r { panelCanRedo = r }
    }

    /// The project as it was last saved: what an edit changed is worked out against it (`Project.settleGaps`).
    private var settled: Project

    /// The empty places at the ends (and under titles between clips) follow the layers over them (iOS 1.6 05). True when
    /// the main track changed with it, so the video has to be built again. The playhead stays on the same moment.
    private func settle() -> Bool {
        let clips = project.clips
        let shift = project.settleGaps(from: settled)
        if abs(shift) > 1e-9 { currentTime = max(0, currentTime + shift) }
        return clips != project.clips
    }

    private func commit() {
        if closed { saveLate(); return }
        _ = settle()
        project.normalizeOverlays()
        project.cleanStacks()
        project.settleLooks()
        project.fillLogs()
        project.modified = Date()
        settled = project
        store.save(project)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        updatePanelUndo()
        if let id = selectedClipID, !project.clips.contains(where: { $0.id == id }) { selectedClipID = nil }
        if let id = selectedOverlayID, !project.overlays.contains(where: { $0.id == id }) { selectedOverlayID = nil }
        if let id = selectedAudioID, !project.audio.contains(where: { $0.id == id }) { selectedAudioID = nil }
        currentTime = min(currentTime, duration)
        share()
        rebuild()
        checkPinFootage()
    }

    /// Edits that only change how clips look (effects, keyframes, transform, fit/fill):
    /// undoable, saved, and shown instantly without rebuilding the video.
    func mutateLook(_ change: (inout Project) -> Void) {
        pushUndo(project)
        change(&project)
        commitLook()
    }

    private func commitLook() {
        if closed { saveLate(); return }
        let longer = settle()
        project.normalizeOverlays()
        project.cleanStacks()
        project.settleLooks()
        project.modified = Date()
        settled = project
        store.save(project)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        updatePanelUndo()
        publishLook()
        // motion blur switched on or off: the video needs (or no longer needs) the neighbouring frames
        if longer || neighbourSet != builtNeighbours { rebuild() }
        checkPinFootage()
    }

    /// Pushes the current looks to the compositor and redraws the paused frame.
    func publishLook() {
        guard !closed else { return }
        share()
        if let id = selectedOverlayID, !project.overlays.contains(where: { $0.id == id }) { selectedOverlayID = nil }
        refreshFrame()
    }

    private var refreshPending = false
    func refreshFrame() {
        guard !refreshPending else { return }
        refreshPending = true
        Task {
            try? await Task.sleep(for: .milliseconds(25))
            refreshPending = false
            guard !isPlaying, let item = player.currentItem,
                  let vc = item.videoComposition?.mutableCopy() as? AVVideoComposition else {
                if clearLiveGen != nil, live?.active == false { live = nil }
                clearLiveGen = nil
                return
            }
            item.videoComposition = vc
            scrub(to: currentTime)
            if let gen = clearLiveGen {
                clearLiveGen = nil
                try? await Task.sleep(for: .milliseconds(180))
                if liveGen == gen, live?.active == false { live = nil }
            }
        }
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        stopGyro()
        redoStack.append(project)
        project = prev
        settled = prev   // as it was: nothing to settle
        live = nil
        commit()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        stopGyro()
        undoStack.append(project)
        project = next
        settled = next
        live = nil
        commit()
    }

    /// Older projects have no stored source aspect; look it up once (no undo step, no rebuild).
    private func fillMissingAspects() async {
        let files = Set(project.footage.filter { $0.aspect == nil }.map(\.mediaFile))
        guard !files.isEmpty else { return }
        var found: [String: Double] = [:]
        for f in files {
            if let info = try? await Media.probe(Paths.mediaURL(f)), info.size.height > 0 {
                found[f] = info.size.width / info.size.height
            }
        }
        for i in project.clips.indices where project.clips[i].aspect == nil {
            project.clips[i].aspect = found[project.clips[i].mediaFile]
        }
        guard !closed else { return }
        store.save(project)
    }

    private var lookingForLogs = false

    /// Projects from before iOS 1.6 (and layers) don't say which log their videos were shot in: look it up in the files,
    /// in the background (no undo step). Adjust set in an older version stays as it was, see `Effects.settle`.
    private func findLogs() {
        let files = project.filesWithoutLog
        guard !lookingForLogs, !files.isEmpty else { return }
        lookingForLogs = true
        Task(priority: .utility) {
            await LogFiles.look(files)
            lookingForLogs = false
            guard !closed, project.fillLogs() else { return }
            store.save(project)
            publishLook()
        }
    }

    // MARK: Clip operations

    /// New clips go into the cut nearest the playhead (or the start / end); everything after them moves on,
    /// with the text, overlays, sound and captions that belong to it.
    func addClips(_ clips: [Clip]) {
        guard !clips.isEmpty else { return }
        // the first clip of a video that began with a text or a GIF: after it (iOS 1.6 05)
        let k = project.hasFootage ? nearestCut(to: currentTime) : project.clips.count
        mutate { p in p.clips.insert(contentsOf: clips, at: k) }
        selectedClipID = clips[0].id
        scrub(to: project.clipStarts[k])
    }

    /// Index of the cut closest to time t: 0 = before the first clip, clips.count = after the last.
    func nearestCut(to t: Double) -> Int {
        let starts = project.clipStarts
        var best = 0, gap = abs(t)
        for k in 1...max(project.clips.count, 1) where k <= project.clips.count {
            let at = k < project.clips.count ? starts[k] : duration
            if abs(at - t) < gap { gap = abs(at - t); best = k }
        }
        return best
    }

    /// Splits the clip under the playhead at the playhead.
    func split() {
        let t = currentTime
        guard let hit = project.clipIndex(at: t), !project.clips[hit.index].isGap else { return }
        let i = hit.index
        let c = project.clips[i]
        let src = c.retime.source(atLocal: t - hit.start)
        guard let (a, b) = Self.clipHalves(c, at: src) else { return }
        mutate { p in
            p.clips[i] = a
            p.clips.insert(b, at: i + 1)
            p.joinStack(b.id, with: c.id)
        }
        selectedClipID = b.id
    }

    /// A clip cut in two at source time `src` (nil when either piece would be too short).
    static func clipHalves(_ c: Clip, at src: Double) -> (Clip, Clip)? {
        guard src - c.inPoint > 0.05, c.outPoint - src > 0.05 else { return nil }
        var a = c, b = c
        a.outPoint = src
        b.id = UUID()
        b.inPoint = src
        // the cut in stays with the first piece; the clip's in / out animations stay at its ends
        b.cut = nil
        a.anim.outAnim = .none
        b.anim.inAnim = .none
        // the sound fades stay at the outer ends
        a.fadeOut = 0
        b.fadeIn = 0
        if c.hasCurve {
            let u = (src - c.inPoint) / (c.outPoint - c.inPoint)
            a.speedCurve = c.subCurve(0, u)
            b.speedCurve = c.subCurve(u, 1)
        }
        return (a, b)
    }

    /// Split with nothing selected: everything under the playhead is cut there in one step (the clip, texts,
    /// pictures, videos and sounds; captions stay as they are).
    func splitAll() {
        let t = currentTime
        let cut = onFrame(t)
        var p = project
        var did = false
        for i in p.overlays.indices.reversed() {
            if let (a, b) = Self.overlayHalves(p.overlays[i], at: cut) {
                p.overlays[i] = a
                p.overlays.insert(b, at: i + 1)
                // a layer of a Stack: both halves stay in it
                if let k = p.stacks.firstIndex(where: { $0.layerIDs.contains(a.id) }) { p.stacks[k].layerIDs.append(b.id) }
                did = true
            }
        }
        for i in p.audio.indices.reversed() {
            guard let (a, b) = Self.audioHalves(p.audio[i], at: cut) else { continue }
            p.audio[i] = a
            p.audio.insert(b, at: i + 1)
            did = true
        }
        if let hit = p.clipIndex(at: t), !p.clips[hit.index].isGap {
            let c = p.clips[hit.index]
            if let (a, b) = Self.clipHalves(c, at: c.retime.source(atLocal: t - hit.start)) {
                let before = p
                p.clips[hit.index] = a
                p.clips.insert(b, at: hit.index + 1)
                p.joinStack(b.id, with: c.id)
                // nothing moves in time, so nothing needs to follow the footage. Only a transition next to a very
                // short half gets shorter, and then all that comes after moves (audit 1.5.2)
                if abs(p.duration - before.duration) > 0.001 { p.follow(from: before) }
                did = true
            }
        }
        guard did else { UINotificationFeedbackGenerator().notificationOccurred(.warning); return }
        // one undo step, then rebuild
        pushUndo(project)
        project = p
        commit()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @Published private(set) var freezing = false
    /// Making the reversed copy of a clip: how far along.
    @Published private(set) var reversing: Double?
    private var reverseTask: Task<Void, Never>?

    /// Reverse: plays the selected clip backwards (its speed curve too), or forwards again.
    func reverseSelected() {
        guard let i = selectedIndex, reversing == nil else { return }
        let c = project.clips[i]
        if c.reversed != nil {
            mutate(held: [c.id]) { $0.clips[i] = c.unreversed() }
            return
        }
        pause()
        reversing = 0
        let url = Paths.mediaURL(c.mediaFile)
        reverseTask = Task {
            defer { reversing = nil; reverseTask = nil }
            do {
                let out = try await Reverser.reverse(url, from: c.inPoint, to: c.outPoint) { f in
                    Task { @MainActor in if self.reversing != nil { self.reversing = f } }
                }
                let length = (try? await Media.probe(out).duration) ?? (c.outPoint - c.inPoint)
                // (trimmed or split meanwhile: it plays its own part of the copy)
                guard let k = project.clips.firstIndex(where: { $0.id == c.id }), case let now = project.clips[k],
                      now.mediaFile == c.mediaFile, min(now.outPoint, c.outPoint) - max(now.inPoint, c.inPoint) > 0.02 else { return }
                mutate(held: [c.id]) {
                    $0.clips[k] = now.reversing(to: out.lastPathComponent, length: length, made: c.inPoint...c.outPoint)
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } catch is CancellationError {
            } catch {
                buildError = error.localizedDescription
            }
        }
    }

    func cancelReverse() { reverseTask?.cancel() }

    /// Freeze frame: the frame under the playhead held for 2 seconds, put in between the two halves of its clip.
    func freezeFrame() {
        let t = currentTime
        guard !freezing, let hit = project.clipIndex(at: t), !project.clips[hit.index].isGap else { return }
        let i = hit.index
        let c = project.clips[i]
        let src = min(max(c.retime.source(atLocal: t - hit.start), c.inPoint), c.outPoint - 0.001)
        pause()
        freezing = true
        Task {
            defer { freezing = false }
            guard let frame = try? await StillVideo.frame(of: Paths.mediaURL(c.mediaFile), at: src),
                  let video = try? await StillVideo.make(from: frame, shot: await RecordedDate.found(in: Paths.mediaURL(c.mediaFile))?
                      .addingTimeInterval(src), deep: c.log != nil) else { return }
            var still = StillVideo.clip(video, size: CGSize(width: frame.width, height: frame.height), duration: StillVideo.defaultDuration)
            // it looks like the frame it came from
            still.staticLook = c.look(atSource: src)
            still.filter = c.filter
            still.log = c.log
            still.fill = c.fill
            still.mask = c.mask
            still.volume = 0
            guard let k = project.clips.firstIndex(where: { $0.id == c.id }) else { return }
            let cur = project.clips[k]
            var a = cur, b = cur
            let cutHere = src - cur.inPoint > 0.05 && cur.outPoint - src > 0.05
            if cutHere {
                a.outPoint = src
                b.id = UUID()
                b.inPoint = src
                b.cut = nil
                a.anim.outAnim = .none
                b.anim.inAnim = .none
                if cur.hasCurve {
                    let u = (src - cur.inPoint) / (cur.outPoint - cur.inPoint)
                    a.speedCurve = cur.subCurve(0, u)
                    b.speedCurve = cur.subCurve(u, 1)
                }
            }
            let atEnd = !cutHere && src - cur.inPoint > 0.05
            let stackID = project.stack(of: cur.id)?.id
            let stackLocalAt: Double? = project.stack(of: cur.id).flatMap { project.stackTime($0) }.map { t - $0.start }
            mutate { p in
                if cutHere {
                    p.clips[k] = a
                    p.clips.insert(still, at: k + 1)
                    p.clips.insert(b, at: k + 2)
                    p.joinStack(b.id, with: cur.id)
                } else {
                    p.clips.insert(still, at: atEnd ? k + 1 : k)
                }
                p.joinStack(still.id, with: cur.id)
                // the Stack's keyframes after the frozen frame stay with their footage
                if let sid = stackID, let at = stackLocalAt, let s = p.stacks.firstIndex(where: { $0.id == sid }),
                   let held = p.clips.first(where: { $0.id == still.id }) {
                    p.stacks[s].insertTime(at: at, held.duration)
                }
            }
            // (a selected Stack stays selected: the frozen frame is part of it)
            if selectedStackID == nil { selectedClipID = still.id }
            if let j = project.clips.firstIndex(where: { $0.id == still.id }) { scrub(to: project.clipStarts[j]) }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    /// Delete the selected clip; the view stays on the cut it leaves (the clips around it join there),
    /// not on the old time, which now shows some other moment of the video.
    func deleteSelected() {
        if selectedGap != nil { closeSelectedGap(); return }
        guard let i = selectedIndex else { return }
        mutate { $0.clips.remove(at: i) }
        selectedClipID = nil
        let cut = i < project.clips.count ? project.clipStarts[i] : duration
        scrub(to: min(max(0, cut), duration))
    }

    /// An empty place can close while there is a clip in the video (a video of layers only is as long as they are).
    var canCloseGap: Bool { selectedGap != nil && project.hasFootage }

    /// The selected empty place goes: what comes after it moves up, the layers over it stay (iOS 1.6 05).
    func closeSelectedGap() {
        guard canCloseGap, let g = selectedGap, let k = project.clips.firstIndex(where: { $0.id == g.id }) else { return }
        let from = project.clipStarts[k], to = from + g.duration, now = currentTime
        pushUndo(project)
        project.closeGap(g.id)
        selectedClipID = nil
        if now > from { currentTime = max(from, now - (to - from)) }
        commit()
        scrub(to: min(currentTime, lastFrameTime))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func duplicateSelected() {
        guard let i = selectedIndex else { return }
        var copy = project.clips[i]
        copy.id = UUID()
        // its own keyframes (inbox 2026-12-17: a copy is a copy, never a link)
        copy.keyframes = copy.keyframes.renewed
        copy.cut = nil
        let from = project.clips[i].id
        mutate { $0.clips.insert(copy, at: i + 1); $0.joinStack(copy.id, with: from) }
        selectedClipID = copy.id
    }

    /// Hold-and-drag reorder finished: clip moves from index `from` to `to` (captions go with it).
    func moveClip(from: Int, to: Int) {
        guard from != to, project.clips.indices.contains(from), project.clips.indices.contains(to) else { return }
        let id = project.clips[from].id
        mutate { p in
            let c = p.clips.remove(at: from)
            p.clips.insert(c, at: to)
            p.leaveStackIfMovedAway(c.id)
        }
        selectedClipID = id
        if let j = project.clips.firstIndex(where: { $0.id == id }) { scrub(to: project.clipStarts[j]) }
    }

    /// Hold-and-drag of a whole closed Stack (or one clip): the block lands at index `to` among the other clips.
    func moveClips(_ ids: [UUID], to: Int) {
        if ids.count == 1, let from = project.clips.firstIndex(where: { $0.id == ids[0] }) {
            moveClip(from: from, to: to)
            return
        }
        let set = Set(ids)
        let block = project.clips.filter { set.contains($0.id) }
        guard !block.isEmpty else { return }
        mutate { p in
            p.clips.removeAll { set.contains($0.id) }
            p.clips.insert(contentsOf: block, at: min(max(0, to), p.clips.count))
        }
    }

    /// Tapping a clip the playhead isn't on puts the playhead on that clip's nearest edge.
    func tapClip(_ id: UUID) {
        selectedOverlayID = nil
        captionsSelected = false
        selectedAudioID = nil
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
        if let st = project.stack(of: id), !st.open {
            // like a clip: tap 1 selects the Stack, tap 2 opens its quick menu, tap 3 deselects (inbox 2026-11-29)
            if selectedStackID == st.id {
                if quickMenuStackID == st.id { selectStack(nil) } else { pause(); quickMenuStackID = st.id }
            } else {
                selectStack(st.id)
            }
            return
        }
        // tap 1 selects, tap 2 opens its quick tools, tap 3 deselects
        if selectedClipID == id {
            if quickMenuClipID == id || project.clips[i].isGap { selectedClipID = nil } else { quickMenuClipID = id }
            return
        }
        selectedClipID = id
        let start = project.clipStarts[i], end = start + project.clips[i].duration
        guard let t = Self.nearestEdge(currentTime, start: start, end: end) else { return }
        pause()
        scrub(to: t)
    }

    /// Selecting something away from the playhead puts the playhead on it, on the edge nearer to where it was:
    /// its start when it was before, its last frame when it was after (Krystof 2026-12-13, clips, layers, sounds,
    /// captions and Stacks alike). nil: the playhead is already on it. `lead`: a little way in from the start.
    nonisolated static func nearestEdge(_ now: Double, start: Double, end: Double, lead: Double = 0) -> Double? {
        guard now < start || now >= end else { return nil }
        let first = start + min(lead, max(0, end - start) / 2)
        let last = max(first, end - 1.0 / 30)   // the last frame inside it
        return abs(now - start) <= abs(now - end) ? first : last
    }

    /// One-shot: put the clip centered, straight, and sized to fit inside (or fill) the canvas at the playhead.
    func fitClip(fill: Bool) {
        guard let i = selectedIndex else { return }
        pause()
        if !playheadInSelected { scrub(to: project.clipStarts[i] + 0.01) }
        live = nil
        let s = sourceTime(i)
        let A = project.canvas.aspect
        mutateLook { p in
            var c = p.clips[i]
            let a = c.aspect ?? A
            let fitB = Clip.baseFraction(aspect: a, fill: false, canvasAspect: A)
            let fillB = Clip.baseFraction(aspect: a, fill: true, canvasAspect: A)
            let fillScale = fillB.width / max(fitB.width, 1e-6)
            if c.fill {
                // older clips stored "fill" as a mode: fold it into the scale so everything stays where it was
                c.fill = false
                c.transform.scale *= fillScale
                c.keyframes.editTransforms { $0.scale *= fillScale }
            }
            c.editLook(at: s) { $0.transform = ClipTransform(x: 0, y: 0, scale: fill ? fillScale : 1, rotation: 0) }
            p.clips[i] = c
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Fit or fill every clip at once, all the time (what moved them goes).
    func fitAll(fill: Bool) {
        pause()
        live = nil
        let A = project.canvas.aspect
        mutateLook { p in
            for i in p.clips.indices where !p.clips[i].isGap {
                var c = p.clips[i]
                let a = c.aspect ?? A
                let fitB = Clip.baseFraction(aspect: a, fill: false, canvasAspect: A)
                let fillB = Clip.baseFraction(aspect: a, fill: true, canvasAspect: A)
                let t = ClipTransform(x: 0, y: 0, scale: fill ? fillB.width / max(fitB.width, 1e-6) : 1, rotation: 0)
                c.fill = false
                c.hold(.move(t))
                p.clips[i] = c
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    func resetTransform() {
        guard let i = selectedIndex else { return }
        live = nil
        let s = sourceTime(i)
        mutateLook { p in p.clips[i].editLook(at: s) { $0.transform = ClipTransform() } }
    }

    // MARK: Looks and keyframes

    /// Source time under the playhead for clip i (clamped to the clip).
    func sourceTime(_ i: Int) -> Double {
        let c = project.clips[i]
        return c.retime.source(atLocal: currentTime - project.clipStarts[i])
    }

    /// The look of clip i at the playhead.
    func lookAtPlayhead(_ i: Int) -> Look {
        project.clips[i].look(atSource: sourceTime(i))
    }

    /// Index of the keyframe of clip i sitting under the playhead (within about a frame), of the function being edited.
    func keyframeAtPlayhead(_ i: Int, _ group: KeyGroup? = nil) -> Int? {
        let g = group ?? keyGroup
        let c = project.clips[i]
        let rt = c.retime
        let here = currentTime - project.clipStarts[i]
        return c.keyframes.firstIndex { $0.group == g && abs(rt.local(atSource: $0.t) - here) < 0.5 / Self.fps + 1e-3 }
    }

    /// Fingers on the preview move something: a selected layer, Stack or the captions, or the selected clip
    /// while it is on screen. Otherwise two fingers only zoom the view (nothing moves without being selected).
    var transformTarget: Bool {
        if selectedOverlayID != nil || selectedStackID != nil || captionsSelected { return true }
        return selectedIndex != nil && playheadInSelected
    }

    var playheadInSelected: Bool {
        guard let i = selectedIndex else { return false }
        let start = project.clipStarts[i]
        return currentTime >= start - 0.001 && currentTime <= start + project.clips[i].duration + 0.001
    }

    private var lookSnapshot: Project?

    // The Adjust panel works on the selected overlay when one is selected: its effects (for the whole layer)
    // and its opacity (the fixed value, or the keyframe under the playhead).

    /// Something for the Adjust panel to work on.
    var hasAdjustTarget: Bool { selectedIndex != nil || selectedOverlayIndex != nil || selectedStackIndex != nil }
    var adjustsOverlay: Bool { selectedOverlayIndex != nil }

    /// What the Adjust panel shows: the selected overlay's look, or the selected clip's look at the playhead.
    func adjustLook() -> Look {
        if let k = selectedStackIndex { return project.stacks[k].look(at: stackLocal(k)) }
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            let pose = o.pose(at: currentTime)
            return Look(transform: pose.transform, opacity: pose.opacity, effects: o.effects)
        }
        guard let i = selectedIndex else { return Look() }
        return lookAtPlayhead(i)
    }

    /// Changes the selected overlay's effects and opacity as if they were a clip's look.
    private func applyOverlayLook(_ o: inout Overlay, at now: Double, _ change: (inout Look) -> Void) {
        let pose = o.pose(at: now)
        var l = Look(transform: pose.transform, opacity: pose.opacity, effects: o.effects)
        change(&l)
        o.effects = l.effects
        if abs(l.opacity - pose.opacity) > 1e-9 {
            let v = l.opacity
            o.changePose(at: now) { _, op in op = v }
        }
    }

    /// Slider drag started.
    func lookEditBegan() {
        pause()
        lookSnapshot = project
        if selectedStackIndex != nil { playheadIntoSelected(); return }
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            if currentTime < o.start || currentTime >= o.end { scrub(to: o.start + min(0.05, o.duration / 2)) }
            return
        }
        if let i = selectedIndex, !playheadInSelected { scrub(to: project.clipStarts[i] + 0.01) }
    }

    /// Live slider change (no undo step until the drag ends).
    func editLook(_ change: (inout Look) -> Void) {
        if let k = selectedStackIndex {
            project.stacks[k].editLook(at: stackLocal(k), change)
            publishLook()
            return
        }
        if let oi = selectedOverlayIndex {
            applyOverlayLook(&project.overlays[oi], at: currentTime, change)
            publishLook()
            return
        }
        guard let i = selectedIndex else { return }
        let s = sourceTime(i)
        project.clips[i].editLook(at: s, change)
        publishLook()
    }

    func lookEditEnded() {
        if let s = lookSnapshot, s != project { pushUndo(s) }
        lookSnapshot = nil
        commitLook()
    }

    func resetParam(_ p: LookParam) {
        if let k = selectedStackIndex {
            let here = stackLocal(k)
            mutateLook { pr in pr.stacks[k].editLook(at: here) { p.set(&$0, p.neutral) } }
            return
        }
        if let oi = selectedOverlayIndex {
            let now = currentTime
            mutateLook { pr in self.applyOverlayLook(&pr.overlays[oi], at: now) { p.set(&$0, p.neutral) } }
            return
        }
        guard let i = selectedIndex else { return }
        let s = sourceTime(i)
        mutateLook { pr in pr.clips[i].editLook(at: s) { p.set(&$0, p.neutral) } }
    }

    func resetAllLook() {
        if let k = selectedStackIndex {
            mutateLook { $0.stacks[k].hold(.adjust(AdjustLook())) }
            return
        }
        if let oi = selectedOverlayIndex {
            mutateLook { $0.overlays[oi].effects = Effects() }
            return
        }
        guard let i = selectedIndex else { return }
        mutateLook { $0.clips[i].hold(.adjust(AdjustLook())) }
    }

    /// The Adjust panel's reset: only the values of the tab that is showing, everywhere on the clip (its fixed look
    /// and every keyframe), so the other tabs and the keyframes' timing stay as they are.
    func resetLookTab(_ tab: LookTab) { resetLookTabs([tab]) }

    /// Several tabs at once (hold Reset: all of them), one undo step.
    func resetLookTabs(_ tabs: [LookTab]) {
        func reset(_ l: inout Look) { for t in tabs { t.reset(&l) } }
        func resetKey(_ a: inout AdjustLook) {
            var l = Look(opacity: a.opacity, effects: a.effects)
            reset(&l)
            (a.effects, a.opacity) = (l.effects, l.opacity)
        }
        if let k = selectedStackIndex {
            mutateLook { pr in
                var l = pr.stacks[k].look
                reset(&l)
                pr.stacks[k].look = l
                pr.stacks[k].keyframes.editAdjusts(resetKey)
            }
            return
        }
        if let oi = selectedOverlayIndex {
            // (a layer's opacity isn't among them)
            mutateLook { pr in
                var l = Look(transform: ClipTransform(), opacity: 1, effects: pr.overlays[oi].effects)
                reset(&l)
                pr.overlays[oi].effects = l.effects
            }
            return
        }
        guard let i = selectedIndex else { return }
        mutateLook { pr in
            var st = pr.clips[i].staticLook
            reset(&st)
            pr.clips[i].staticLook = st
            pr.clips[i].keyframes.editAdjusts(resetKey)
        }
    }

    /// Diamond button: add a keyframe at the playhead, or remove the one that is there. Only of the function being
    /// edited (`keyGroup`), the others' keyframes stay as they are.
    func toggleKeyframe() {
        if let k = selectedStackIndex { toggleStackKey(k); return }
        guard let i = selectedIndex else { return }
        if !playheadInSelected { scrub(to: project.clipStarts[i] + 0.01) }
        pause()
        let s = sourceTime(i)
        if let k = keyframeAtPlayhead(i) {
            mutateLook { $0.clips[i].removeKeyframe(k) }
        } else {
            let g = keyGroup
            mutateLook { $0.clips[i].addKeyframe(g, at: s) }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    func jump(toKeyframe kf: Keyframe, in clipID: UUID) {
        guard let i = project.clips.firstIndex(where: { $0.id == clipID }) else { return }
        pause()
        selectedClipID = clipID
        scrub(to: project.clipStarts[i] + project.clips[i].retime.local(atSource: kf.t))
    }

    /// Jump to the previous / next keyframe of what is selected (of the function being edited).
    func stepKeyframe(_ dir: Int) {
        let times = selectedKeyframeTimes(keyGroup)
        let target = dir > 0 ? times.first { $0 > currentTime + 0.03 } : times.last { $0 < currentTime - 0.03 }
        if let target { pause(); scrub(to: target) }
    }

    /// The selected layer when it is a video (it has sound for the Volume panel).
    var selectedVideoLayerIndex: Int? {
        selectedOverlayIndex.flatMap { project.overlays[$0].kind.isVideo ? $0 : nil }
    }

    func setVolume(_ v: Double, live: Bool) {
        if let o = selectedVideoLayerIndex {
            if live { project.overlays[o].volume = v } else { mutate { $0.overlays[o].volume = v } }
            return
        }
        if let k = selectedStackIndex {
            if live { project.stacks[k].volume = v } else { mutate { $0.stacks[k].volume = v } }
            return
        }
        guard let i = selectedIndex else { return }
        if live {
            project.clips[i].volume = v
        } else {
            mutate { $0.clips[i].volume = v }
        }
    }

    /// Whether what's selected is disabled (a layer, a sound, the captions track, a Stack, a clip); nil: nothing to disable.
    var selectionOff: Bool? {
        if let o = selectedOverlayIndex { return project.overlays[o].isOff }
        if let a = selectedAudioIndex { return project.audio[a].isOff }
        if let cue = tappedCaption { return cue.disabled == true }
        if captionsSelected, project.captionTracks.indices.contains(project.activeCaption) {
            return project.captionTracks[project.activeCaption].isOff
        }
        if let k = selectedStackIndex {
            let ids = Set(project.stacks[k].clipIDs)
            return project.clips.filter { ids.contains($0.id) }.allSatisfy(\.isOff)
        }
        if let i = selectedIndex { return project.clips[i].isOff }
        return nil
    }

    /// Disable / Enable: the selection keeps its place on the timeline (nothing moves, snaps or ripples) but shows
    /// nothing and plays nothing. A Stack does it to all its clips. One undo step.
    func toggleDisabled() {
        guard let now = selectionOff else { return }
        let v: Bool? = now ? nil : true
        if let o = selectedOverlayIndex {
            mutate { $0.overlays[o].disabled = v }
        } else if let a = selectedAudioIndex {
            mutate { $0.audio[a].disabled = v }
        } else if let cue = tappedCaption, project.captionTracks.indices.contains(project.activeCaption) {
            // one caption line
            let k = project.activeCaption
            mutateLook { p in
                if let j = p.captionTracks[k].cues.firstIndex(where: { $0.id == cue.id }) { p.captionTracks[k].cues[j].disabled = v }
            }
        } else if captionsSelected, project.captionTracks.indices.contains(project.activeCaption) {
            let k = project.activeCaption
            mutateLook { $0.captionTracks[k].disabled = v }
        } else if let k = selectedStackIndex {
            let ids = Set(project.stacks[k].clipIDs)
            mutate { p in for i in p.clips.indices where ids.contains(p.clips[i].id) { p.clips[i].disabled = v } }
        } else if let i = selectedIndex {
            mutate { $0.clips[i].disabled = v }
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Volume slider: remember the value before dragging so undo restores it.
    private var volumeSnapshot: Project?
    func volumeEditing(_ editing: Bool) {
        if editing {
            volumeSnapshot = project
        } else if let s = volumeSnapshot {
            pushUndo(s)
            volumeSnapshot = nil
            commit()
        }
    }

    func setCanvas(_ c: Canvas) {
        mutate { $0.canvas = c }
    }

    /// The color of the empty space around and behind the clips (nil: black).
    /// Live change while sliding through the spectrum; pair with liveEditBegan / liveEditEnded.
    func editBackground(_ rgb: [Double]) {
        project.background = rgb == [0, 0, 0] ? nil : rgb
        publishLook()
    }

    func setBackground(_ rgb: [Double]?) {
        let v = rgb.flatMap { $0 == [0, 0, 0] ? nil : $0 }
        guard project.background != v else { return }
        mutateLook { $0.background = v }
    }

    /// What is around the clips: one color, their blurred video or their glow (iOS 1.6 19).
    func setBackdrop(_ kind: Backdrop.Kind) {
        guard project.backdrop.kind != kind else { return }
        mutateLook { $0.backdrop.kind = kind }
    }

    /// Live change of its sliders; pair with liveEditBegan / liveEditEnded.
    func editBackdrop(_ change: (inout Backdrop) -> Void) {
        change(&project.backdrop)
        publishLook()
    }

    func rename(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != project.name else { return }
        project.name = n
        project.modified = Date()
        store.save(project)
    }

    // MARK: Captions

    /// Captions being generated in the background while you keep editing.
    struct CaptionJob: Equatable {
        var phase: Transcriber.Phase
        var error: String?
    }
    @Published private(set) var captionJob: CaptionJob?
    @Published var captionsReady = false
    /// Captions were just made: the captions panel's Translate tab glows once (lime outline) to show it's there.
    @Published var hintTranslate = false
    @Published var openCaptions = false
    private var captionTask: Task<Void, Never>?

    /// Clips the captions listen to; nil = all clips.
    @Published var captionClips: Set<UUID>?
    /// Captions opened from a clip's toolbar: the panel shows, generates and regenerates that clip's lines only
    /// (the style still belongs to the whole track). Lines belong to the clip they sit on.
    @Published var captionScope: UUID?

    /// Picking where captions go, with captions already made: the Captions button (edit a track or make a new one),
    /// or Captions on a clip with no lines yet (generate into a track or a new one). The picked track's lane lights
    /// up on the timeline, a new track shows as a dashed lane, so you see where the captions will land.
    struct CaptionTrackPick: Equatable {
        /// The clip (or Stack) the captions are for; nil = the Captions button.
        var clip: UUID?
        /// The track picked; nil = a new track.
        var choice: Int?
    }
    @Published var captionTrackPick: CaptionTrackPick?
    /// Picking a new captions track: the timeline shows a dashed lane for it.
    var captionGhostLane: Bool { captionTrackPick != nil && captionTrackPick?.choice == nil }

    /// The Captions button with captions already made: pick a track or a new one first.
    func startCaptionTrackPick() {
        pause()
        captionTrackPick = CaptionTrackPick(clip: nil, choice: project.activeCaption)
    }

    /// Timeline seconds the picked captions would cover: the clip's (or Stack's) range, else the whole video.
    var captionTrackPickRange: ClosedRange<Double>? {
        guard let p = captionTrackPick else { return nil }
        if let id = p.clip { return clipRange(id) }
        return 0...max(duration, 0.1)
    }

    /// The pick would replace lines already on that track (a clip with lines on the picked track).
    var captionTrackPickReplaces: Bool {
        guard let p = captionTrackPick, let k = p.choice, p.clip != nil, let r = captionTrackPickRange,
              project.captionTracks.indices.contains(k) else { return false }
        return project.captionTracks[k].cues.contains { r.contains(($0.start + $0.end) / 2) }
    }

    func confirmCaptionTrackPick() {
        guard let p = captionTrackPick else { return }
        captionTrackPick = nil
        guard let id = p.clip else {
            if let k = p.choice { openCaptionTrack(k) } else { newCaptionTrack() }
            return
        }
        let ids = project.stacks.first { $0.id == id }?.clipIDs ?? [id]
        if let k = p.choice, project.captionTracks.indices.contains(k) {
            if project.activeCaption != k {
                project.activeCaption = k
                store.save(project)
            }
            captionsNewTrack = false
        } else {
            captionsNewTrack = true
        }
        captionScope = id
        captionClips = Set(ids)
        captionsGenerator = true
        captionTab = 0
        openCaptions = true
    }

    /// Generating now would replace lines already made: the active track (not a new one) has lines on the clips it
    /// listens to. Nothing there yet: no "Generate again", no warning.
    var captionsGenerateReplaces: Bool {
        guard !captionsNewTrack, let caps = project.captions, !caps.cues.isEmpty else { return false }
        guard let only = captionClipsLive else { return true }
        let ranges = only.compactMap { clipRange($0) }
        return caps.cues.contains { c in
            let m = (c.start + c.end) / 2
            return ranges.contains { $0.contains(m) }
        }
    }

    /// A short note over the picture ("Copied"), gone by itself after a moment (`showToast`).
    @Published var toast: EditorToast?

    /// Voiceover mode (see VoiceoverEdits.swift); nil when it's closed.
    @Published var voiceover: VoiceoverState?
    var voiceRecorder: VoiceoverRecorder?
    /// The take's live loudness (not published: the timeline redraws with the playhead anyway).
    var voiceLevels: [Float] = []
    var voiceAnchor: (item: Double, clock: Double, rate: Double)?
    var voiceTask: Task<Void, Never>?
    var voiceObservers: [NSObjectProtocol] = []

    /// Auto Mix listening (0...1 of the sounds done); nil when it isn't running.
    @Published var autoMixWorking: Double?
    var autoMixTask: Task<Void, Never>?

    /// Edit text: the line tapped, else the one under the playhead.
    var captionLineForEditing: UUID? { tappedCaption?.id ?? project.captions?.cue(at: currentTime)?.id }

    /// Captions from a clip's (or Stack's) toolbar. With lines on it already: the same captions panel as
    /// everywhere, on the track those lines are on. Without: the generate page for this clip only.
    func openClipCaptions() {
        let id = selectedStack?.id ?? selectedClipID
        // no lines on it yet, but captions elsewhere: pick the track they go onto (or a new one) first
        if let id, captionTrack(of: id) == nil, !project.captionTracks.isEmpty {
            pause()
            captionTrackPick = CaptionTrackPick(clip: id, choice: project.activeCaption)
            return
        }
        if let id, captionTrack(of: id) != nil {
            pause()
            showTrack(of: id)
            // opened from one clip: Regenerate there is for this clip only (no All / Selected clips choice)
            captionScope = id
            captionClips = Set(selectedStack?.clipIDs ?? [id])
            captionsNewTrack = false
            captionsGenerator = false
            captionsSelected = true
            captionTab = 0
            openCaptions = true
            return
        }
        if let st = selectedStack {
            pause()
            showTrack(of: st.id)
            captionScope = st.id
            captionClips = Set(st.clipIDs)
            let has = clipRange(st.id).map { r in project.captions?.cues.contains { r.contains(($0.start + $0.end) / 2) } ?? false } ?? false
            captionsGenerator = !has
            captionTab = 0
            openCaptions = true
            return
        }
        guard let id = selectedClipID else { return }
        pause()
        showTrack(of: id)
        captionScope = id
        captionClips = [id]
        let has = clipRange(id).map { r in project.captions?.cues.contains { r.contains(($0.start + $0.end) / 2) } ?? false } ?? false
        captionsGenerator = !has
        captionTab = 0
        openCaptions = true
    }

    /// The captions track this clip's lines are on becomes the one the panel works on.
    private func showTrack(of id: UUID) {
        guard let k = captionTrack(of: id), k != project.activeCaption else { return }
        project.activeCaption = k
        store.save(project)
    }

    /// The first track with lines on this clip (or Stack).
    func captionTrack(of id: UUID) -> Int? {
        guard let r = clipRange(id) else { return nil }
        return project.captionTracks.indices.first { k in
            project.captionTracks[k].cues.contains { r.contains(($0.start + $0.end) / 2) }
        }
    }

    /// Moves this clip's (or Stack's) caption lines onto another track, or onto a new one (`to` nil) that starts
    /// with the same look, so they can be styled on their own. Lines already on the target there are replaced.
    /// One undo step; the target becomes the active track.
    func moveClipCaptions(_ id: UUID, to target: Int?) {
        guard let r = clipRange(id), project.captionTracks.indices.contains(project.activeCaption) else { return }
        let from = project.activeCaption
        guard target != from else { return }
        func inRange(_ s: Double, _ e: Double) -> Bool { r.contains((s + e) / 2) }
        var src = project.captionTracks[from]
        src.absorbEdits()
        let cues = src.cues.filter { inRange($0.start, $0.end) }
        guard !cues.isEmpty else { return }
        let words = src.words.filter { inRange($0.start, $0.end) }
        let cuts = (src.cuts ?? []).filter { r.contains($0) }
        src.cues.removeAll { inRange($0.start, $0.end) }
        src.words.removeAll { inRange($0.start, $0.end) }
        src.cuts?.removeAll { r.contains($0) }
        mutateLook { p in
            var dst: Captions
            if let target, p.captionTracks.indices.contains(target) {
                dst = p.captionTracks[target]
                dst.absorbEdits()
                dst.cues.removeAll { inRange($0.start, $0.end) }
                dst.words.removeAll { inRange($0.start, $0.end) }
            } else {
                dst = Captions(language: src.language, words: [], cues: [], style: src.style, templateID: src.templateID)
            }
            dst.cues = (dst.cues + cues).sorted { $0.start < $1.start }
            dst.words = (dst.words + words).sorted { $0.start < $1.start }
            if !cuts.isEmpty { dst.cuts = ((dst.cuts ?? []) + cuts).sorted() }
            p.captionTracks[from] = src
            var to = target ?? p.captionTracks.count
            if let target, p.captionTracks.indices.contains(target) { p.captionTracks[target] = dst }
            else { p.captionTracks.append(dst); to = p.captionTracks.count - 1 }
            // a track left with no lines goes
            if src.cues.isEmpty {
                p.captionTracks.remove(at: from)
                if to > from { to -= 1 }
            }
            p.activeCaption = to
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Where a clip sits on the timeline.
    func clipRange(_ id: UUID) -> ClosedRange<Double>? {
        if let st = project.stacks.first(where: { $0.id == id }), let t = project.stackTime(st) { return t.start...t.end }
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return nil }
        let s = project.clipStarts[i]
        return s...(s + project.clips[i].duration)
    }

    /// The built-in look a new track starts with: the first one no track uses yet (so the two read apart).
    static func newTrackTemplate(_ p: Project) -> CaptionTemplate {
        let used = Set(p.captionTracks.compactMap(\.templateID))
        return CaptionTemplate.builtIns.first { !used.contains($0.id) } ?? CaptionTemplate.builtIns[min(1, CaptionTemplate.builtIns.count - 1)]
    }

    func closeClipCaptions() {
        guard captionScope != nil else { return }
        captionScope = nil
        captionClips = nil
    }
    /// The captions panel shows its generate page even though there are captions ("Regenerate").
    @Published var captionsGenerator = false
    /// The generate page makes a new captions track (its own lines and style) instead of replacing the active one.
    @Published var captionsNewTrack = false

    /// A new captions track: the generate page opens for it (all clips, or the clips you pick), and what it hears
    /// goes onto its own lane with a look of its own, so a project can carry two kinds of captions.
    func newCaptionTrack() {
        pause()
        closeClipCaptions()
        captionsNewTrack = true
        captionsGenerator = true
        captionTab = 0
        openCaptions = true
    }

    /// Caption track k becomes the one the panel works on (its lane selected), the panel staying as it is.
    func pickCaptionTrack(_ k: Int) {
        guard project.captionTracks.indices.contains(k), project.activeCaption != k else { return }
        project.activeCaption = k
        store.save(project)
        captionsSelected = true
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Caption track k becomes the one the panel works on (its lane selected), and the panel opens.
    func openCaptionTrack(_ k: Int) {
        guard project.captionTracks.indices.contains(k) else { return }
        pause()
        closeClipCaptions()
        if project.activeCaption != k {
            project.activeCaption = k
            store.save(project)
        }
        captionsNewTrack = false
        captionsGenerator = false
        captionsSelected = true
        captionTab = 0
        openCaptions = true
    }

    /// The picked clips that still exist (nil when listening to all of them).
    var captionClipsLive: Set<UUID>? {
        guard let ids = captionClips else { return nil }
        let live = ids.intersection(project.clips.map(\.id))
        return live.isEmpty ? nil : live
    }

    /// Time ranges of the picked clips on the timeline.
    private static func ranges(of ids: Set<UUID>, in p: Project) -> [ClosedRange<Double>] {
        let starts = p.clipStarts
        return p.clips.indices.compactMap { i in
            ids.contains(p.clips[i].id) ? starts[i]...(starts[i] + p.clips[i].duration) : nil
        }
    }

    /// Pick the clips the captions should listen to (the captions panel comes back afterwards).
    func startCaptionPick() {
        pause()
        let preset = captionClipsLive ?? (selectedIndex.map { [project.clips[$0].id] } ?? [])
        pick = PickSession(kind: .captions, source: UUID(), picked: preset)
    }

    func startCaptions(language: String, names: String, accurate: Bool = false) {
        if let j = captionJob, j.error == nil { return }   // already running
        // playback stops: on 4 GB iPhones the player and the speech model shouldn't fight for memory
        pause()
        captionTask?.cancel()
        captionsReady = false
        captionJob = CaptionJob(phase: .preparingAudio)
        let only = captionClipsLive
        // listening to some clips only: the others (and the music) are silent for the speech model, but a picked
        // clip's own voice taken out onto the sound lane (Sound from video) is still heard
        let heard = Transcriber.heard(project, only: only)
        let snapshot = project
        // a new track: nothing of the other tracks is replaced, and it starts with another look than the active one
        let newTrack = captionsNewTrack && project.captions != nil
        captionsNewTrack = false
        let old = newTrack ? nil : project.captions
        let home = newTrack ? nil : CaptionHome(project)
        let fresh = newTrack ? Self.newTrackTemplate(project) : CaptionTemplate.builtIns[0]
        var style = (newTrack ? nil : project.captions?.style)
            ?? CaptionPrefs.forNewTrack(fresh.style, canvas: project.canvas)
        if newTrack && only == nil, let a = project.captions?.style, abs(a.y - style.y) < 0.12 {
            // the whole video: it would sit right on the other captions, so it goes a line above them
            style.y = max(0.08, a.y - max(0.08, a.size * Double(a.lines) * 1.35))
        }
        let tid = (newTrack ? nil : project.captions?.templateID) ?? fresh.id
        // some clips only: just the stretch of the timeline they cover is read and heard (not the whole video
        // with the other clips silent), so a short clip is ready in a moment
        let ranges = only.map { Self.ranges(of: $0, in: snapshot) }
        let span: ClosedRange<Double>? = ranges.flatMap { rs in
            guard let a = rs.map(\.lowerBound).min(), let b = rs.map(\.upperBound).max(), b > a else { return nil }
            return a...b
        }
        KeepAwake.begin()
        captionTask = Task {
            defer { KeepAwake.end() }
            do {
                var words = try await Transcriber.run(project: heard, language: language, names: names,
                                                     accurate: accurate, range: span) { p in
                    self.captionJob?.phase = p
                }
                if Task.isCancelled { return }
                if let ranges {
                    // each word inside the clip it was heard in (one stamped a hair before the clip's start used to
                    // be dropped: the first word went missing)
                    words = CaptionFit.words(words, into: ranges)
                }
                guard !words.isEmpty else {
                    captionJob = CaptionJob(phase: .preparingAudio, error: "No speech found.")
                    return
                }
                // the track they are for as it is now: its look and its lines may have been changed meanwhile
                let now = home?.track(in: project).map { project.captionTracks[$0] }
                let still = snapshot.timingKey == project.timingKey
                var caps = Captions(language: language, words: words, cues: [], style: now?.style ?? style,
                                    templateID: now.map(\.templateID) ?? tid)
                caps.recut()
                // the lines end with their clips (the readable tail used to run past a short clip's end)
                if let ranges { caps.cues = CaptionFit.cues(caps.cues, into: ranges) }
                // picked clips only: the captions on the other clips stay as they were (with your edits)
                if let ranges, let old = (still ? now : nil) ?? old {
                    let outside: (Double, Double) -> Bool = { a, b in !ranges.contains { $0.overlaps(a...max(a, b)) } }
                    caps.words = (old.words.filter { outside($0.start, $0.end) } + caps.words).sorted { $0.start < $1.start }
                    caps.cues = (old.cues.filter { outside($0.start, $0.end) } + caps.cues).sorted { $0.start < $1.start }
                }
                // you kept editing meanwhile: move the captions onto the timeline as it is now
                if snapshot.timingKey != project.timingKey { caps = caps.remapped(from: snapshot, to: project) }
                if newTrack {
                    let new = caps
                    mutateLook { p in
                        p.captionTracks.append(new)
                        p.activeCaption = p.captionTracks.count - 1
                    }
                } else {
                    setCaptions(caps, on: home)
                }
                captionJob = nil
                captionsReady = true
                hintTranslate = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                if !Task.isCancelled { captionJob = CaptionJob(phase: .preparingAudio, error: error.localizedDescription) }
            }
        }
    }

    // MARK: One caption line heard again

    /// The line being heard again (its Regenerate button spins).
    @Published private(set) var regeneratingCue: UUID?
    /// What went wrong for a line heard again (shown under it until the next try).
    struct CueNote: Equatable { var id: UUID; var text: String }
    @Published var cueNote: CueNote?

    /// Listens to one caption line again (a little before and after it, for context) and puts what it heard into
    /// that line only. Same language and spelling words as the captions; one undo step.
    func regenerateCue(_ id: UUID) {
        guard regeneratingCue == nil, captionJob == nil || captionJob?.error != nil,
              let caps = project.captions, let cue = caps.cues.first(where: { $0.id == id }) else { return }
        pause()
        regeneratingCue = id
        cueNote = nil
        let snapshot = project
        let lo = max(0, cue.start - 0.6)
        let hi = min(max(snapshot.duration, cue.end), cue.end + 0.6)
        let names = UserDefaults.standard.string(forKey: "captionNames") ?? ""
        KeepAwake.begin()
        Task {
            defer {
                regeneratingCue = nil
                KeepAwake.end()
            }
            do {
                let heard = try await Transcriber.run(project: snapshot, language: caps.language, names: names,
                                                      range: lo...hi) { _ in }
                // the timeline moved meanwhile: the times would be off, leave the line alone
                guard project.timingKey == snapshot.timingKey, var c = project.captions else { return }
                if c.replaceWords(ofCue: id, with: heard) {
                    setCaptions(c)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    cueNote = CueNote(id: id, text: loc("No speech found."))
                }
            } catch {
                cueNote = CueNote(id: id, text: error.localizedDescription)
            }
        }
    }

    // MARK: Caption translation

    struct TranslateJob: Equatable {
        let id = UUID()
        var progress: Double
        var error: String?
    }
    @Published private(set) var translateJob: TranslateJob?
    private var translateTask: Task<Void, Never>?

    /// Translates the captions a sentence at a time (as before: whole sentences read best) and lays the
    /// translation over the same lines and times (one undo step; your edits go with it). `engine` turns texts into
    /// translated texts, reporting progress.
    func translateCaptions(to target: String, asNewTrack: Bool = false,
                           engine: @escaping ([String], @escaping @MainActor (Double) -> Void) async throws -> [String]) async {
        guard var caps = project.captions, !caps.cues.isEmpty, caps.language != target else { return }
        // your edits go into the words first; then whole sentences are translated (with their punctuation, the
        // hint words kept as they are) and shared back out over the same lines: both languages come and go together
        caps.absorbEdits()
        let snapshot = project
        let home = CaptionHome(project)
        let sentences = CaptionTranslate.sentences(caps.words)
        let hints = CaptionTranslate.hints(UserDefaults.standard.string(forKey: "captionNames") ?? "")
        let protected = sentences.map { CaptionTranslate.protect($0.text, hints: hints) }
        let job = TranslateJob(progress: 0)
        translateJob = job
        KeepAwake.begin()
        defer { KeepAwake.end() }
        do {
            let raw = try await engine(protected.map(\.text)) { [weak self] p in self?.translateJob?.progress = p }
            // Cancel came while it was being translated: the captions stay as they are (they were translated anyway)
            guard translateJob?.id == job.id else { throw CancellationError() }
            guard raw.count == sentences.count else { throw CancellationError() }
            var out: [String] = []
            var lost: [Int] = []
            for (i, r) in raw.enumerated() {
                if let t = CaptionTranslate.restore(r, protected[i].names) { out.append(t) } else { out.append(r); lost.append(i) }
            }
            // a sentence whose hint word got mangled: translated again as it is
            if !lost.isEmpty {
                let again = try await engine(lost.map { sentences[$0].text }) { _ in }
                guard translateJob?.id == job.id else { throw CancellationError() }
                for (k, i) in lost.enumerated() where k < again.count { out[i] = again[k] }
            }
            var c = CaptionTranslate.captions(caps, sentences: sentences, translated: out, timedBy: true, language: target)
            // you kept editing meanwhile: move the captions onto the timeline as it is now
            if snapshot.timingKey != project.timingKey { c = c.remapped(from: snapshot, to: project) }
            if asNewTrack {
                // bilingual: the translation is its own track, a line above the original, styled on its own
                c.style.y = max(0.08, caps.style.y - max(0.08, caps.style.size * Double(caps.style.lines) * 1.35))
                c.templateID = nil
                let new = c
                mutateLook { p in
                    p.captionTracks.append(new)
                    p.activeCaption = p.captionTracks.count - 1
                }
            } else {
                setCaptions(c, on: home)
            }
            translateJob = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch is CancellationError {
            // (cancelled: another translation may be running already)
            if translateJob?.id == job.id { translateJob = nil }
        } catch {
            if translateJob?.id == job.id { translateJob = TranslateJob(progress: 0, error: error.localizedDescription) }
        }
    }

    /// With the downloaded language packs (keeps going when the panel closes).
    func translateWithPacks(to target: String, via directions: [String], asNewTrack: Bool = false) {
        guard translateJob == nil || translateJob?.error != nil else { return }
        translateTask = Task {
            await translateCaptions(to: target, asNewTrack: asNewTrack) { texts, progress in
                defer { BergamotEngine.shared.unload() }
                var out: [String] = []
                for start in stride(from: 0, to: texts.count, by: 12) {
                    try Task.checkCancellation()
                    let part = Array(texts[start..<min(start + 12, texts.count)])
                    out += try await BergamotEngine.shared.translate(part, via: directions)
                    progress(Double(out.count) / Double(texts.count))
                }
                return out
            }
        }
    }

    func cancelTranslation() {
        translateTask?.cancel()
        translateTask = nil
        translateJob = nil
    }

    func dismissTranslateError() {
        if translateJob?.error != nil { translateJob = nil }
    }

    func dismissCaptionJob() {
        if captionJob?.error != nil { captionJob = nil }
        captionsReady = false
    }

    /// Zrušit on the captions card: the work stops and the panel is ready for another try.
    func cancelCaptions() {
        captionTask?.cancel()
        captionTask = nil
        captionJob = nil
        captionsReady = false
    }

    /// Tap on a caption in the timeline: go there and open the caption settings.
    /// Tap on a caption in the timeline: select the captions and edit that line.
    /// Tap on the captions lane: tap 1 selects the captions (on that line), tapping the same line again deselects.
    /// The line is remembered, so "Edit text" opens right there.
    func tapCaption(_ cue: CaptionCue, track: Int? = nil) {
        if let track, track != project.activeCaption, project.captionTracks.indices.contains(track) {
            // another track: it becomes the one the captions tools work on
            project.activeCaption = track
            store.save(project)
            captionsSelected = false
        }
        // tapped again (a double tap does the same): edit that line
        if captionsSelected && tappedCue == cue.id {
            openCaption(cue)
            return
        }
        pause()
        if let t = Self.nearestEdge(currentTime, start: cue.start, end: cue.end, lead: 0.01) { scrub(to: t) }
        captionsSelected = true
        tappedCue = cue.id
    }

    /// The caption line tapped last on the timeline ("Edit text" opens it).
    @Published private(set) var tappedCue: UUID?

    func openCaption(_ cue: CaptionCue) {
        pause()
        scrub(to: cue.start + 0.01)
        captionsSelected = true
        captionFocus = cue.id
        openCaptions = true
    }

    /// Plays the first caption once to show the animation, then goes back to its start.
    private var stopAt: Double?
    private var returnTo: Double?
    func previewCaption() {
        guard let cue = project.captions?.cues.first(where: { !$0.isBlank }) else { return }
        pause()
        scrub(to: cue.start)
        stopAt = cue.end + 0.05
        returnTo = cue.start
        player.play()
        isPlaying = true
    }

    /// Plays the selected overlay once from its start so you see its animation, then goes back.
    func previewOverlayAnim() {
        guard let i = selectedOverlayIndex else { return }
        let o = project.overlays[i]
        playOnce(from: o.start, to: o.end, back: currentTime)
    }

    /// Plays the selected clip once so you see its in / out animation.
    func previewClipAnim() {
        if selectedStackIndex != nil, let (a, b) = selectedSpan { playOnce(from: a, to: b, back: currentTime); return }
        guard let i = selectedIndex else { return }
        let start = project.clipStarts[i]
        playOnce(from: start, to: start + project.clips[i].duration, back: currentTime)
    }

    /// Plays the start (way in from black) or the end (way out to black) of the selection.
    func previewEdge(start: Bool) {
        guard let (a, b) = selectedSpan else { return }
        let anim = selectedStack?.anim ?? selectedIndex.map { project.clips[$0].anim } ?? AnimPair()
        let len = (start ? anim.inDur : anim.outDur) + 0.8
        if start { playOnce(from: a, to: min(b, a + len), back: a) } else { playOnce(from: max(a, b - len), to: b, back: max(a, b - 1.0 / 30)) }
    }

    private func playOnce(from a: Double, to b: Double, back: Double) {
        pause()
        // An In / Out animation was usually just picked: the frames the player already drew around here still show
        // the old look (refreshFrame skips itself once playing starts), so the fade in would play from them. Drop them.
        if let item = player.currentItem, let vc = item.videoComposition?.mutableCopy() as? AVVideoComposition {
            item.videoComposition = vc
        }
        scrub(to: a)
        stopAt = b
        returnTo = min(max(back, a), b)
        player.play()
        isPlaying = true
    }

    // MARK: Transitions between clips

    /// The cut being edited: between clip `cut` and clip `cut + 1`.
    @Published var transitionCut: Int?
    /// The Transition panel works on the selected clip's start (true) or its end.
    @Published var transitionAtStart = true
    /// Opened from a half button on the video's start (true) or end (false): the panel shows only that edge's
    /// way in from black / out to black. Nil: the panel works as usual.
    @Published var transitionEdge: Bool?
    @Published var openTransitionPanel = false
    /// The eye on the preview is held: effects off in the editor (see LookStore.bypassEffects).
    @Published private(set) var effectsBypassed = false
    /// A hold (before / after) just ended: the tap that comes with the lift is ignored.
    var justCompared = false
    /// A panel asked for from outside the toolbar (the clip quick menu); the editor opens it.
    @Published var requestedPanel: EditorSheet?
    @Published var openAddClips = false
    @Published var openVolumePanel = false
    /// The selected clip whose quick tools (transition, volume, duplicate, delete) float above it.
    @Published var quickMenuClipID: UUID?

    /// Transition tool for the selected clip: the cut after it (or before it, for the last clip);
    /// the panel switches between its two cuts. One clip: its own in / out animation.
    func openTransitionForSelection() {
        pause()
        transitionEdge = nil
        if let st = selectedStack, let r = project.stackRange(st) {
            // a Stack: the cut into it (or its own way in when it opens the video)
            transitionAtStart = true
            transitionCut = project.isCut(r.lowerBound - 1) ? r.lowerBound - 1 : nil
            openTransitionPanel = true
            return
        }
        if let i = selectedIndex, project.isCut(i) || project.isCut(i - 1) {
            openTransition(cut: project.isCut(i) ? i : i - 1)
        } else {
            transitionCut = nil
            transitionAtStart = true
            openTransitionPanel = true
        }
    }

    func requestAddClips() {
        pause()
        openAddClips = true
    }

    func openTransition(cut k: Int) {
        guard project.isCut(k) else { return }
        pause()
        transitionEdge = nil
        // keep the selection when it is one of the two clips (switching between a clip's two cuts)
        if selectedClipID != project.clips[k].id && selectedClipID != project.clips[k + 1].id {
            selectedClipID = project.clips[k + 1].id
        }
        cutDurationEnded()
        transitionCut = k
        transitionAtStart = selectedClipID == project.clips[k + 1].id
        scrub(to: cutMiddle(k + 1))
        openTransitionPanel = true
    }

    /// The round button on a cut (nothing selected): the Transition panel opens on it. A plain cut stays plain
    /// (None) until a transition is picked there (Krystof, 1.5: no crossfade put in by the tap itself).
    func quickTransition(cut k: Int) {
        guard k >= 0, k + 1 < project.clips.count else { return }
        openTransition(cut: k)
    }

    /// The half button on the video's start or end (nothing selected): the Transition panel opens on that edge (its
    /// clip, or its closed Stack, selected). No way in / out yet stays None until one is picked.
    func quickEdgeTransition(start: Bool) {
        guard let owner = project.edgeOwner(start: start) else { return }
        pause()
        switch owner {
        case .clip(let i): selectedClipID = project.clips[i].id
        case .stack(let k): selectedStackID = project.stacks[k].id
        }
        cutDurationEnded()
        transitionCut = nil
        transitionAtStart = start
        transitionEdge = start
        if let (a, b) = selectedSpan { scrub(to: start ? a : max(a, b - 1.0 / 30)) }
        openTransitionPanel = true
    }

    /// The middle of the transition into clip k.
    func cutMiddle(_ k: Int) -> Double {
        let s = project.cutShape(k)
        return project.clipStarts[k] - s.head + (s.head + s.shrink + s.tail) / 2
    }

    /// Transition panel: the selected clip's start or end. With a clip next to it there, the transition between
    /// the two; at the start or end of the video, the clip's own way in from (or out to) black.
    func openTransitionEdge(start: Bool) {
        transitionEdge = nil
        if let st = selectedStack, let r = project.stackRange(st), let (a, b) = selectedSpan {
            cutDurationEnded()
            transitionAtStart = start
            let k = start ? r.lowerBound - 1 : r.upperBound
            transitionCut = project.isCut(k) ? k : nil
            pause()
            scrub(to: start ? a : max(a, b - 1.0 / 30))
            return
        }
        guard let i = selectedIndex else { return }
        let k = start ? i - 1 : i
        if project.isCut(k) { openTransition(cut: k); return }
        cutDurationEnded()
        transitionCut = nil
        transitionAtStart = start
        pause()
        let a = project.clipStarts[i], b = a + project.clips[i].duration
        scrub(to: start ? a : max(a, b - 1.0 / 30))
    }

    /// The transition at cut k (between clip k and k + 1): the clip after comes in over the clip before,
    /// both playing, so the video gets shorter by the transition's length.
    func cutTransition(_ k: Int) -> CutTransition? {
        guard k >= 0, k + 1 < project.clips.count else { return nil }
        return project.clips[k + 1].cut
    }

    func setCutTransition(_ kind: MotionAnim) {
        guard let k = transitionCut, k + 1 < project.clips.count else { return }
        cutDurationEnded()
        let old = project.clips[k + 1].cut
        mutate { p in
            if kind == .none {
                p.clips[k + 1].cut = nil
            } else {
                // a smooth cut is a few frames; the others start at half a second
                var d = old?.duration ?? Defaults.transitionLength
                if kind == .smooth && old?.kind != .smooth { d = 0.2 }
                if kind != .smooth && old?.kind == .smooth { d = Defaults.transitionLength }
                var c = CutTransition(kind: kind, duration: d)
                // the moves start with the snappiness and blur used last
                if c.moves {
                    c.snap = old?.snap ?? CutMotionMemory.snap
                    c.shutter = old?.shutter ?? CutMotionMemory.shutter
                }
                p.clips[k + 1].cut = c
            }
        }
        if let k2 = transitionCut { scrub(to: project.clipStarts[k2 + 1]) }
    }

    /// Snappiness or motion blur of a zoom, slide or pop (a slider moving: seen when it's let go,
    /// `cutDurationEnded`), remembered for next time.
    func cutMotionChanged(snap: Double? = nil, shutter: Double? = nil) {
        guard let k = transitionCut, k + 1 < project.clips.count, project.clips[k + 1].cut?.moves == true else { return }
        if cutEditBefore == nil { cutEditBefore = project }
        if let snap {
            project.clips[k + 1].cut?.snap = snap
            CutMotionMemory.snap = snap
        }
        if let shutter {
            project.clips[k + 1].cut?.shutter = shutter
            CutMotionMemory.shutter = shutter
        }
        showCutLive()
    }

    /// Puts a transition look (Flash, Shake, Light Leak, Glitch) on the cut being edited, with the settings it was
    /// last used with. Underneath it stays a crossfade (what apps that don't know the look play).
    func setCutStyle(_ kind: CutStyleKind) {
        guard let k = transitionCut, k + 1 < project.clips.count else { return }
        cutDurationEnded()
        let old = project.clips[k + 1].cut
        guard old?.style?.kind != kind else { return }
        mutate { p in
            var d = old?.duration ?? Defaults.transitionLength
            if old?.kind == .smooth { d = Defaults.transitionLength }
            var c = CutTransition(kind: .fade, duration: d)
            c.style = CutStyle.remembered(kind)
            p.clips[k + 1].cut = c
        }
        if let k2 = transitionCut { scrub(to: project.clipStarts[k2 + 1]) }
    }

    /// The look's settings changing (a slider moving: the preview shows it right away through `CutLive`, the
    /// video is built again when it's let go, `cutDurationEnded`), remembered for next time.
    func cutStyleChanged(_ change: (inout CutStyle) -> Void) {
        guard let k = transitionCut, k + 1 < project.clips.count, var st = project.clips[k + 1].cut?.style else { return }
        if cutEditBefore == nil { cutEditBefore = project }
        let hold = st.flashMaskSettings.hold
        change(&st)
        project.clips[k + 1].cut?.style = st
        st.remember()
        showCutLive()
        if st.kind == .flashMask, st.flashMaskSettings.hold != hold { buildSoon() }
    }

    /// A transition slider moved: the preview draws the new look now (the playing loop, or the paused frame).
    private func showCutLive() {
        CutLive.shared.update(project.clips)
        refreshFrame()
    }

    /// The look's factory settings (also what it starts with next time).
    func resetCutStyle() {
        guard let k = transitionCut, k + 1 < project.clips.count, let st = project.clips[k + 1].cut?.style else { return }
        let fresh = CutStyle.factory(st.kind)
        cutStyleChanged { $0 = fresh }
        cutDurationEnded()
    }

    /// Length of the transition at the cut being edited (on release: the clips move).
    /// Length slider moving: the overlap (and the diagonal in the timeline) follows the finger.
    /// `cutDurationEnded` makes it one undo step, moves captions / overlays along and rebuilds the video.
    func cutDurationChanged(_ d: Double) {
        guard let k = transitionCut, k + 1 < project.clips.count, project.clips[k + 1].cut != nil else { return }
        if cutEditBefore == nil { cutEditBefore = project }
        project.clips[k + 1].cut?.duration = d
        project.clips[k + 1].cut?.handles = true
        buildSoon()
    }

    /// The video has to be built again (the length moves the clips, Flash Mask's hold takes its still mask from
    /// another frame): when the finger slows down (every quarter second at most), so the looping preview shows it
    /// while the slider is still held.
    private func buildSoon() {
        lengthBuild?.cancel()
        lengthBuild = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, cutEditBefore != nil else { return }
            rebuild()
        }
    }

    private var lengthBuild: Task<Void, Never>?

    /// A transition slider was touched: the transition starts playing round and round (if it isn't already), so
    /// every change is seen while the slider moves.
    func cutSliderBegan() {
        guard transitionCut != nil, !(isPlaying && loopSelected) else { return }
        previewSelected()
    }

    /// Finishes a length change (slider released, panel closed or another cut picked). Safe to call twice.
    func cutDurationEnded() {
        lengthBuild?.cancel()
        lengthBuild = nil
        guard let before = cutEditBefore else { return }
        cutEditBefore = nil
        guard before != project else { return }
        pushUndo(before)
        project.follow(from: before)
        commit()
    }

    private var cutEditBefore: Project?

    /// The longest the transition at cut k can be: 45 % of the shorter clip, plus what the clips' footage past
    /// the cut adds (see `Project.cutShape`).
    func maxCutDuration(_ k: Int) -> Double {
        guard k >= 0, k + 1 < project.clips.count else { return 0.5 }
        let a = project.clips[k], b = project.clips[k + 1]
        let capA = a.duration * 0.45, capB = b.duration * 0.45
        let most = min(capB + min(b.headHandle, capA), capA + min(a.tailHandle, capB))
        return max(0.1, max(min(capA, capB), most))
    }

    /// Same transition on every cut (the Transition panel's "All cuts"; "Pick cuts" goes through `startPick(.cut)`).
    func applyCutToAll() {
        guard let k = transitionCut, let c = cutTransition(k), project.clips.count > 2 else { return }
        mutate { p in
            for i in 1..<p.clips.count where p.isCut(i - 1) { p.clips[i].cut = c }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// Plays the transition once after a change. Not while it is already playing round and round (a slider was
    /// touched, or Play in the Transition panel): the loop shows the change by itself.
    func previewCut() {
        guard let k = transitionCut, k + 1 < project.clips.count, !(isPlaying && loopSelected) else { return }
        let build = buildTask
        Task {
            // the change just rebuilt the video: play the new one, not the old
            await build?.value
            guard let k2 = transitionCut, k2 == k, k + 1 < project.clips.count else { return }
            let sh = project.cutShape(k + 1)
            let from = project.clipStarts[k + 1] - sh.head, len = sh.head + sh.shrink + sh.tail
            playOnce(from: max(0, from - 0.6), to: min(duration, from + len + 0.6), back: from + len / 2)
        }
    }

    func setClipAnim(_ a: AnimPair) {
        if let k = selectedStackIndex {
            guard project.stacks[k].anim != a else { return }
            mutateLook { $0.stacks[k].anim = a }
            return
        }
        guard let i = selectedIndex, project.clips[i].anim != a else { return }
        mutateLook { $0.clips[i].anim = a }
    }

    func setCaptions(_ c: Captions?) {
        mutateLook { $0.captions = c }
    }

    /// The caption track a longer job (captions, a translation) was started for, found again when the job ends.
    /// A tap on another caption lane makes that one the active track, and the result used to replace it without a
    /// word (audit 1.5.2).
    struct CaptionHome {
        private let index: Int, tracks: Int
        private let cues: Set<UUID>

        /// Nil: there are no captions yet.
        init?(_ p: Project) {
            guard let c = p.captions else { return nil }
            index = p.captionTracks.indices.contains(p.activeCaption) ? p.activeCaption : 0
            tracks = p.captionTracks.count
            cues = Set(c.cues.map(\.id))
        }

        /// Where it is now: the track with its lines, or (cut into new lines meanwhile) the one in its place.
        /// Nil when it was deleted.
        func track(in p: Project) -> Int? {
            let same = p.captionTracks.map { t in t.cues.filter { cues.contains($0.id) }.count }
            if let most = same.max(), most > 0 { return same.indices.contains(index) && same[index] == most ? index : same.firstIndex(of: most) }
            return p.captionTracks.count == tracks && p.captionTracks.indices.contains(index) ? index : nil
        }
    }

    /// What a job made goes into the track it was started for; when that one is gone, it becomes a new track.
    func setCaptions(_ c: Captions, on home: CaptionHome?) {
        mutateLook { p in
            if let k = home?.track(in: p) {
                p.captionTracks[k] = c
            } else {
                p.captionTracks.append(c)
                p.activeCaption = p.captionTracks.count - 1
            }
        }
    }

    /// Live edit (typing, sliders): one undo step for the whole gesture.
    private var liveSnapshot: Project?
    func liveEditBegan() {
        if liveSnapshot == nil { liveSnapshot = project }
    }

    /// Something is being held or typed: it is one undo step, written when it ends.
    var editOpen: Bool { !closed && (liveSnapshot != nil || lookSnapshot != nil || cutEditBefore != nil) }

    /// Typing in a caption or a text (or a slider being held) is written only when it ends. iOS can close the app in
    /// the background with the keyboard still up: every line corrected until then was lost (audit 1.5.2).
    private func saveOpenEdit() {
        guard editOpen else { return }
        var now = project
        now.settleGaps(from: settled)
        now.settleLooks()
        now.modified = Date()
        store.save(now)
    }

    func editCaptions(_ change: (inout Captions) -> Void) {
        guard var c = project.captions else { return }
        change(&c)
        project.captions = c
        publishLook()
    }

    func liveEditEnded() {
        if let s = liveSnapshot, s != project { pushUndo(s) }
        liveSnapshot = nil
        commitLook()
    }

    /// The gesture turned out to be something else (a second finger came down to zoom): nothing of it stays.
    func liveEditCancelled() {
        guard let s = liveSnapshot else { return }
        liveSnapshot = nil
        project = s
        publishLook()
    }

    func seekToCue(_ cue: CaptionCue) {
        pause()
        scrub(to: cue.start + 0.01)
    }

    // MARK: Stabilization & tracking

    /// Live change to the selected clip (sliders); pair with liveEditBegan / liveEditEnded.
    func editClip(_ change: (inout Clip) -> Void) {
        guard let i = selectedIndex else { return }
        change(&project.clips[i])
        publishLook()
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        analysis = nil
    }

    func analyzeStabilization() {
        if let k = selectedStackIndex { analyzeStackStabilization(k); return }
        guard let i = selectedIndex, analysis == nil else { return }
        pause()
        let c = project.clips[i]
        let id = c.id
        let held = holdsSubject
        let wish = c.stabilization?.gyro ?? steadyWants[id]
        stopGyro(id)
        analysis = AnalysisState(title: "Analyzing shake", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    // (the gyro of a camera that writes it down is read after the picture, that is the last bit)
                    let gyro = await GyroCamera.of(c) != nil, part = gyro ? 0.95 : 1
                    let motion = try await Task.detached(priority: .userInitiated) {
                        try await Analyzer.cameraMotion(.file(c.mediaFile), from: c.inPoint, to: c.outPoint, progress: { f in
                            Task { @MainActor in self.analysis?.progress = f * part }
                        }, isCancelled: { flag.isSet })
                    }.value
                    var st = Stabilization(motion, like: c.stabilization)
                    if gyro, !flag.isSet {
                        analysis = AnalysisState(title: "Reading the gyro", progress: part)
                        st = await SteadyBy.lined(c, st, wish: wish, stopped: { flag.isSet })
                    }
                    if flag.isSet { throw CancellationError() }
                    guard let j = project.clips.firstIndex(where: { $0.id == id }) else { return }
                    steadyWants[id] = nil
                    mutateLook {
                        $0.clips[j].stabilization = st
                        if held { $0.clips[j].tracking?.mode = .off }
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

    /// Evening out the sharpness on or off. A clip measured before that existed is measured once more first.
    func setEvenSharp(_ on: Bool) {
        guard let st = editedStabilization, analysis == nil else { return }
        liveEditBegan()
        editStabilization { $0.evenSharp = on ? true : nil }
        liveEditEnded()
        guard on else { return }
        SteadyEvener.warm()
        if st.motion?.hasSharpness != true { measureSharpness() }
    }

    /// How sharp each frame is, for a clip or a Stack measured before that was written down. Nothing else changes, so it is
    /// no undo step.
    private func measureSharpness() {
        guard let old = editedStabilization?.motion, let times = old.frames?.t, let first = times.first, let last = times.last, analysis == nil else { return }
        let what: Analyzer.Source, from: Double, to: Double, cuts: [Double], id: UUID
        if let k = selectedStackIndex, let t = project.stackTime(project.stacks[k]) {
            id = project.stacks[k].id
            (what, from, to, cuts) = (.stack(project, id), 0, t.end - t.start, Analyzer.stackCuts(project, id))
        } else if let i = selectedIndex {
            id = project.clips[i].id
            (what, from, to, cuts) = (.file(project.clips[i].mediaFile), first, last + (last - first) / Double(max(times.count - 1, 1)) / 2, [])
        } else { return }
        pause()
        analysis = AnalysisState(title: "Analyzing shake", progress: 0)
        /// The record of the same clip or Stack, wherever it is by now.
        func change(_ c: (inout Stabilization) -> Void) {
            if let k = project.stacks.firstIndex(where: { $0.id == id }), var st = project.stacks[k].stabilization { c(&st); project.stacks[k].stabilization = st }
            if let i = project.clips.firstIndex(where: { $0.id == id }), var st = project.clips[i].stabilization { c(&st); project.clips[i].stabilization = st }
        }
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let m = try await Task.detached(priority: .userInitiated) {
                        try await Analyzer.cameraMotion(what, from: from, to: to, cuts: cuts, progress: { f in
                            Task { @MainActor in self.analysis?.progress = f }
                        }, isCancelled: { flag.isSet })
                    }.value
                    if flag.isSet || closed { throw CancellationError() }
                    let sharp = m.sharpness ?? [], own = m.frames?.t ?? []
                    guard !sharp.isEmpty, own.count == sharp.count else { throw CompositionBuilder.err("Could not read the clip.") }
                    // (the same frames, or the nearest ones: a Stack may have been read at other moments)
                    let there = StabMotion.pack(sharp: times.map { sharp[SteadyCurve.index(at: $0 + 1e-4, in: own)] })
                    change { $0.take(sharp: there) }
                } catch {
                    change { $0.evenSharp = nil }
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
                if !closed { store.save(project); publishLook() }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
        }
    }

    func removeStabilization() {
        if let k = selectedStackIndex { mutateLook { $0.stacks[k].stabilization = nil }; return }
        guard let i = selectedIndex else { return }
        stopGyro(project.clips[i].id)
        mutateLook { $0.clips[i].stabilization = nil }
    }

    /// Enter "mark the subject" mode on the preview.
    /// The box drawn while picking a subject (preview canvas points) and the canvas it was drawn on.
    @Published var pickRect: CGRect?
    /// Tracking stopped where it lost the subject: the box is fixed on that frame (stepping frame by frame if
    /// needed), then Continue tracks on from there the way it was going. Other places it was lost come after.
    @Published var trackFix: TrackFix?
    /// While tracking: what the tracker has on the frame being followed, the preview shows that frame (TrackView).
    @Published var trackLiveLook: TrackLook?
    @Published var trackLiveTrace: LiveTrack?
    @Published var trackingLive = false
    var lastLive = Date.distantPast
    /// Finished trackings by clip, Stack or overlay, while the app runs.
    var trackTraces: [UUID: TrackTrace] = [:]
    var trackProbes: [UUID: TrackProbe] = [:]
    /// What the tracker would hold on to in the picked box.
    @Published var trackProbe: TrackProbe?
    var probeTask: Task<Void, Never>?
    /// The player's size while picking. When it changes (the panel grows once a subject is picked and the video
    /// gets smaller), the picked box scales with it, so it stays on the subject.
    var pickCanvas: CGSize = .zero {
        didSet {
            guard oldValue.width > 0, oldValue.height > 0, pickCanvas.width > 0, pickCanvas != oldValue else { return }
            let kx = pickCanvas.width / oldValue.width, ky = pickCanvas.height / oldValue.height
            func scaled(_ r: CGRect) -> CGRect {
                CGRect(x: r.minX * kx, y: r.minY * ky, width: r.width * kx, height: r.height * ky)
            }
            if let r = pickRect { pickRect = scaled(r) }
        }
    }

    /// What to do now, while picking a subject.
    var pickHint: String {
        switch pickPhase {
        case .select:
            if stabilizeOnSubject { return "Tap a person or a thing, or box it. It stays in its place, the rest of the picture moves around it." }
            guard let o = pinPickOverlay else { return "Tap or roughly box the subject" }
            // Track on an adjustment layer moves its drawn area
            return project.overlays.first { $0.id == o }?.isAdjustment == true
                ? "Tap or box the spot the area should follow" : "Tap or box the spot the overlay sticks to"
        case .detecting: return "Finding it…"
        case .adjust:
            return trackFix != nil ? "Subject lost. Select it again (step frame by frame if needed), then Continue"
                : "Drag the box to fix it, then Track"
        }
    }

    var pickReady: Bool { pickPhase == .adjust && (pickRect?.width ?? 0) >= 12 && (pickRect?.height ?? 0) >= 12 }

    /// Track with the box as it is now.
    func trackPicked() {
        guard pickReady, let r = pickRect else { return }
        pickRect = nil
        if pinPickOverlay != nil { runPinTracking(canvasRect: r, canvas: pickCanvas) } else { runTracking(canvasRect: r, canvas: pickCanvas) }
    }

    /// The clip the point or subject is being picked in: the selected clip, or (picking a point for an overlay)
    /// the clip under the playhead.
    var pickClipIndex: Int? {
        if pinPickOverlay != nil { return project.clipIndex(at: currentTime)?.index }
        return selectedIndex
    }

    func startTrackPick() {
        if selectedStackIndex != nil {
            // a Stack: the subject is picked on its picture, anywhere in it
            playheadIntoSelected()
            pause()
            pickPhase = .select
            trackPick = true
            return
        }
        guard let hit = project.clipIndex(at: currentTime), !project.clips[hit.index].isGap else { return }
        pause()
        if selectedIndex == nil || !playheadInSelected { selectedClipID = project.clips[hit.index].id }
        pickPhase = .select
        trackPick = true
    }

    func cancelTrackPick() {
        trackFix = nil
        pickRect = nil
        stabilizeOnSubject = false
        pinPickOverlay = nil
        if OverlayStore.shared.hidden != nil { OverlayStore.shared.hidden = nil; refreshFrame() }
        detectTask?.cancel()
        probeTask?.cancel()
        trackProbe = nil
        trackPick = false
        pickPhase = .select
    }

    /// Maps normalized source coordinates (top-left origin) of clip i to preview canvas points,
    /// exactly like the compositor draws the current frame (transform, stabilization, follow).
    func sourceToCanvas(_ i: Int, canvas: CGSize) -> CGAffineTransform {
        let c = project.clips[i]
        let s = sourceTime(i)
        let st = LookStore.shared.state(c.id) ?? c.lookState
        let look = st.look(atSource: s)
        let a = c.aspect ?? project.canvas.aspect
        let src = CGSize(width: 1000 * a, height: 1000)
        let p = FrameCompositor.placement(source: src, fill: c.fill, transform: look.transform,
                                          stab: st.stab.map { $0.pose(at: s) },
                                          follow: st.track.map { $0.follow(at: s) },
                                          flip: st.crop.flipScale,
                                          in: canvas)
        let toPx = CGAffineTransform(a: src.width, b: 0, c: 0, d: -src.height, tx: 0, ty: src.height)
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: canvas.height)
        return toPx.concatenating(p.stab).concatenating(p.place).concatenating(flip)
    }

    static func bounds(_ r: CGRect, _ m: CGAffineTransform) -> CGRect {
        let pts = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                   CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)].map { $0.applying(m) }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Canvas rect -> normalized source rect (clamped to the frame).
    func canvasToSource(_ r: CGRect, clip i: Int, canvas: CGSize) -> CGRect? {
        let b = Self.bounds(r, sourceToCanvas(i, canvas: canvas).inverted())
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !b.isNull, b.width > 0.005, b.height > 0.005 else { return nil }
        return b
    }

    func sourceRectToCanvas(_ r: CGRect, clip i: Int, canvas: CGSize) -> CGRect {
        Self.bounds(r, sourceToCanvas(i, canvas: canvas))
    }

    /// The user marked the subject roughly (a tap is a tiny rect). Finds it and returns a tidy box in canvas points.
    func detectSubject(rough r: CGRect, canvas: CGSize, done: @escaping (CGRect) -> Void) {
        if pinPickOverlay != nil {
            // a point for an overlay: the spot itself (a tap: a small patch around it), no subject finding
            let tap = r.width * r.height < 900
            let side = min(canvas.width, canvas.height) * 0.18
            var out = tap ? CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side) : r
            out = out.intersection(CGRect(origin: .zero, size: canvas))
            pickPhase = .adjust
            UISelectionFeedbackGenerator().selectionChanged()
            done(out)
            return
        }
        if let k = selectedStackIndex { detectStackSubject(k, rough: r, canvas: canvas, done: done); return }
        guard let i = pickClipIndex, let src = canvasToSource(r, clip: i, canvas: canvas) else { return }
        let c = project.clips[i]
        let t = sourceTime(i)
        let tap = r.width * r.height < 900
        pickPhase = .detecting
        detectTask?.cancel()
        detectTask = Task {
            let found = try? await Task.detached(priority: .userInitiated) {
                try await Analyzer.detectSubject(file: c.mediaFile, at: t, rough: src)
            }.value
            if Task.isCancelled { return }
            var out: CGRect
            if let f = found, let j = project.clips.firstIndex(where: { $0.id == c.id }) {
                out = sourceRectToCanvas(f, clip: j, canvas: canvas)
                UISelectionFeedbackGenerator().selectionChanged()
            } else {
                // nothing recognised: use what was drawn (or a box around the tap)
                let side = min(canvas.width, canvas.height) * 0.3
                out = tap ? CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side) : r
            }
            out = out.intersection(CGRect(origin: .zero, size: canvas))
            pickPhase = .adjust
            done(out)
        }
    }

    /// The next tracking is for subject stabilization: hold the subject in place, no borders.
    var stabilizeOnSubject = false
    @Published var openStabilizeSheet = false

    func startSubjectStabilization() {
        playheadIntoSelected()
        startTrackPick()
        stabilizeOnSubject = trackPick
    }

    /// The Stabilize panel is on a subject: the tracking holds it in its place and fills the clip's frame.
    var holdsSubject: Bool {
        guard let tr = editedTracking, tr.mode == .inPlace, tr.noBorders == true else { return false }
        return editedStabilization.map { $0.way == .subject } ?? true
    }

    /// Changes the stabilization and the tracking of what is edited (a clip or a Stack) as one step.
    private func mutateMotion(_ change: (inout Stabilization?, inout Tracking?) -> Void) {
        var st = editedStabilization, tr = editedTracking
        change(&st, &tr)
        if let k = selectedStackIndex {
            mutateLook { $0.stacks[k].stabilization = st; $0.stacks[k].tracking = tr }
        } else if let i = selectedIndex {
            mutateLook { $0.clips[i].stabilization = st; $0.clips[i].tracking = tr }
        }
    }

    /// A mode in the Stabilize panel. False: a subject has to be picked on the preview first.
    func setStabWay(_ way: StabWay) -> Bool {
        let held = holdsSubject
        guard way == .subject else {
            mutateMotion { st, tr in
                st?.use(way)
                if held { tr?.mode = .off }
            }
            return true
        }
        guard editedTracking != nil else { startSubjectStabilization(); return false }
        // it is on already: nothing changes, also not for a subject picked in an older version
        guard !held || (editedStabilization?.way ?? .subject) != .subject else { return true }
        let cuts = selectedStackIndex.map { Analyzer.stackCuts(project, project.stacks[$0].id) }
        mutateMotion { st, tr in
            st?.use(.subject)
            tr?.mode = .inPlace
            tr?.noBorders = true
            tr?.retain = nil
            // (tracked for something else: from now on it stands still)
            if tr?.hold == nil { tr?.hold = SubjectHold(cuts: cuts); tr?.smooth = 0 }
        }
        learnHold()
        return true
    }

    /// Looks up how long a frame of the selected clip lasts for its held subject (no undo step: it says nothing new).
    private func learnHold() {
        guard selectedStackIndex == nil, let i = selectedIndex, let hold = project.clips[i].tracking?.hold, hold.frame == nil else { return }
        let id = project.clips[i].id, url = Paths.mediaURL(project.clips[i].mediaFile)
        Task {
            guard let frame = await Media.frameSeconds(url), !closed, let j = project.clips.firstIndex(where: { $0.id == id }),
                  project.clips[j].tracking?.hold != nil else { return }
            project.clips[j].tracking?.hold?.frame = frame
            store.save(project)
            publishLook()
        }
    }

    /// The tracking goes. When it held a subject for the Stabilize panel, the camera stabilization, if there is one, works again.
    func removeSubjectStabilization() {
        mutateMotion { st, tr in
            tr = nil
            if st?.way == .subject { st?.use(.auto) }
        }
    }

    /// The (adjusted) box on the preview, in canvas points: track forward and backward from here.
    func runTracking(canvasRect r: CGRect, canvas: CGSize) {
        if let k = selectedStackIndex { runStackTracking(k, canvasRect: r, canvas: canvas); return }
        guard let i = selectedIndex, analysis == nil, canvas.width > 0,
              let box = canvasToSource(r, clip: i, canvas: canvas), box.width > 0.01, box.height > 0.01 else { return }
        trackPick = false
        pickPhase = .select
        let c = project.clips[i]
        let anchor = sourceTime(i)
        if let fix = trackFix, fix.clipID == c.id {
            // continuing after a fix: on from here, the way it was going
            trackFix = nil
            runTrackPasses(clip: i, anchor: anchor, box: box, forward: [fix.forward], settings: fix.settings,
                           pending: fix.pending, fresh: false)
            return
        }
        trackFix = nil
        let forStab = stabilizeOnSubject
        stabilizeOnSubject = false
        // (picked again in the Track panel, a subject that is held stays held)
        let hold = forStab || holdsSubject
        let settings = TrackFix.Settings(mode: hold ? .inPlace : (c.tracking?.mode ?? .center),
                                         smooth: hold && c.tracking?.hold == nil ? 0 : c.tracking?.smooth ?? 0.5, forStab: forStab, hold: hold)
        runTrackPasses(clip: i, anchor: anchor, box: box, forward: [true, false], settings: settings, pending: [], fresh: true)
    }

    /// Tracks from `anchor` each way in `forward` (true = towards the clip's end), stopping where the subject is
    /// lost. The preview shows every followed frame. Then: everything found goes into the clip's tracking
    /// (`fresh`: replacing it, else only over the stretch just tracked), and if it was lost anywhere the editor
    /// goes to the first such frame to fix the box (`trackFix`); the rest wait in `pending`.
    private func runTrackPasses(clip i: Int, anchor: Double, box: CGRect, forward: [Bool], settings: TrackFix.Settings,
                                pending: [TrackFix.Lost], fresh: Bool) {
        let c = project.clips[i]
        let id = c.id
        let memory = TrackMemory.frames
        let method = TrackMethod.current
        let file = c.mediaFile
        let lo = c.inPoint, hi = c.outPoint
        analysis = AnalysisState(title: "Tracking", progress: 0)
        beginTrackLive(.clip(id), owner: id, file: file, range: lo...max(hi, lo), at: anchor, fresh: fresh)
        analysisTask = Task {
            let flag = CancelFlag()
            // the way not tracked yet has started: the progress and Cancel are its own now
            var handedOn = false
            await withTaskCancellationHandler {
                do {
                    var runs: [(Bool, TrackRun)] = []
                    // ways not tried because it stopped at the first lost frame: they run after the fix
                    var skipped: [TrackFix.Lost] = []
                    for (k, fwd) in forward.enumerated() {
                        if runs.contains(where: { $0.1.lostAt != nil }) {
                            skipped.append(TrackFix.Lost(t: anchor, forward: fwd, box: box))
                            continue
                        }
                        let share = 1.0 / Double(forward.count)
                        let run = try await Task.detached(priority: .userInitiated) {
                            try await Analyzer.trackRun(file: file, from: anchor, to: fwd ? hi : lo, box: box, memory: memory,
                                                        method: method, stopWhenLost: true,
                                                        live: { t, _, look in
                                                            if let look { Task { @MainActor in self.trackLive(t, look) } }
                                                        },
                                                        progress: { f in
                                                            Task { @MainActor in self.analysis?.progress = (Double(k) + f) * share }
                                                        },
                                                        isCancelled: { flag.isSet })
                        }.value
                        runs.append((fwd, run))
                    }
                    let frame = settings.hold ? await Media.frameSeconds(Paths.mediaURL(file)) : nil
                    guard let j = project.clips.firstIndex(where: { $0.id == id }) else { return }
                    let found = runs.flatMap { $0.1.samples }
                    let ran = runs.map(\.0)
                    let tracked: ClosedRange<Double> = (ran.contains(false) ? lo : anchor)...(ran.contains(true) ? hi : anchor)
                    mutateLook { p in
                        let old = fresh ? [] : (p.clips[j].tracking?.samples ?? []).filter { !tracked.contains($0.t) }
                        // both ways start on the picked frame: one sample per time
                        var all: [TrackSample] = []
                        for x in (old + found).sorted(by: { $0.t < $1.t }) where (all.last.map { x.t - $0.t > 1e-4 } ?? true) {
                            all.append(x)
                        }
                        guard !all.isEmpty else { return }
                        if var tr = p.clips[j].tracking, !fresh {
                            tr.samples = all
                            p.clips[j].tracking = tr
                        } else {
                            p.clips[j].tracking = Tracking(samples: all, mode: settings.mode == .off ? .center : settings.mode,
                                                           smooth: settings.smooth, anchor: anchor,
                                                           noBorders: settings.hold ? true : nil)
                            if settings.hold {
                                p.clips[j].tracking?.hold = SubjectHold(frame: frame)
                                p.clips[j].stabilization?.use(.subject)
                            }
                        }
                    }
                    let lost = runs.compactMap { r in r.1.lostAt.map { TrackFix.Lost(t: $0, forward: r.0) } } + skipped + pending
                    analysis = nil
                    analysisTask = nil
                    defer { if !handedOn { endTrackLive() } }
                    if let first = lost.first, let start = first.box {
                        // nothing to fix: the way not tracked yet, from where it was picked
                        handedOn = true
                        runTrackPasses(clip: j, anchor: first.t, box: start, forward: [first.forward], settings: settings,
                                       pending: Array(lost.dropFirst()), fresh: false)
                        return
                    }
                    if let first = lost.first {
                        // past the lost frame it followed nothing: that part of the trace says nothing
                        trackTraces[id]?.forget(first.forward ? first.t...max(hi, first.t) : min(lo, first.t)...first.t)
                        fixTracking(clip: id, at: first, rest: Array(lost.dropFirst()), settings: settings)
                    } else {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        if settings.forStab { openStabilizeSheet = true } else { openTrackSheet = true }
                    }
                    return
                } catch {
                    trackLiveFailed()
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            guard !handedOn else { return }
            analysis = nil
            analysisTask = nil
            endTrackLive()
        }
    }

    /// The tracker lost the subject at `at`: the playhead goes there with the last good box to fix.
    private func fixTracking(clip id: UUID, at lost: TrackFix.Lost, rest: [TrackFix.Lost], settings: TrackFix.Settings) {
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
        let c = project.clips[i]
        selectedClipID = id
        scrub(to: project.clipStarts[i] + c.retime.local(atSource: lost.t))
        let last = (c.tracking?.samples ?? []).min { abs($0.t - lost.t) < abs($1.t - lost.t) }
        trackFix = TrackFix(clipID: id, forward: lost.forward, pending: rest, settings: settings)
        if let s = last, pickCanvas.width > 0 {
            pickRect = sourceRectToCanvas(CGRect(x: s.x - s.w / 2, y: s.y - s.h / 2, width: s.w, height: s.h), clip: i, canvas: pickCanvas)
        }
        pickPhase = .adjust
        trackPick = true
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    /// Fixing a lost subject: the box as it is now becomes this frame's position, then the playhead moves one
    /// frame (`by` -1 / +1); the box stays put for the next fix.
    func stepFixFrame(_ by: Int) {
        guard let fix = trackFix, let r = pickRect, let i = project.clips.firstIndex(where: { $0.id == fix.clipID }),
              let b = canvasToSource(r, clip: i, canvas: pickCanvas) else { return }
        let t = sourceTime(i)
        let manual = TrackSample(t: t, x: Double(b.midX), y: Double(b.midY), w: Double(b.width), h: Double(b.height))
        mutateLook { p in
            guard var tr = p.clips[i].tracking else { return }
            tr.samples = (tr.samples.filter { abs($0.t - t) > 0.5 / 30 } + [manual]).sorted { $0.t < $1.t }
            p.clips[i].tracking = tr
        }
        trackTraces[fix.clipID]?.forget((t - 0.5 / 30)...(t + 0.5 / 30))
        let c = project.clips[i]
        let next = min(max(currentTime + Double(by) / Self.fps, project.clipStarts[i]), project.clipStarts[i] + c.duration - 0.001)
        scrub(to: onFrame(next))
        UISelectionFeedbackGenerator().selectionChanged()
    }

    // MARK: Overlay tracking

    /// Picking the point the selected overlay should stick to (nil: picking a clip's subject).
    @Published var pinPickOverlay: UUID?

    /// Track on an overlay: pick a point in the clip under the playhead (the overlay hides meanwhile).
    func startPinPick() {
        guard let oi = selectedOverlayIndex else { return }
        let o = project.overlays[oi]
        pause()
        if currentTime < o.start || currentTime >= o.end { scrub(to: onFrame(min(o.start + 0.01, o.end - 0.01))) }
        guard let hit = project.clipIndex(at: currentTime), !project.clips[hit.index].still else {
            showNote(loc(o.isAdjustment ? "Put the adjustment layer over a video clip to track it" : "Put the overlay over a video clip to track it"))
            return
        }
        pinPickOverlay = o.id
        OverlayStore.shared.hidden = o.id
        refreshFrame()
        pickPhase = .select
        trackPick = true
    }

    /// The (adjusted) box on the preview: follow that patch of the clip, and stick the overlay to it.
    func runPinTracking(canvasRect r: CGRect, canvas: CGSize) {
        guard let oid = pinPickOverlay, let oi = project.overlays.firstIndex(where: { $0.id == oid }),
              let i = pickClipIndex, analysis == nil, canvas.width > 0,
              let box = canvasToSource(r, clip: i, canvas: canvas), box.width > 0.005, box.height > 0.005 else { return }
        trackPick = false
        pickPhase = .select
        pinPickOverlay = nil
        let o = project.overlays[oi]
        let c = project.clips[i]
        let cs = project.clipStarts[i]
        let anchor = sourceTime(i)
        // the part of the clip the overlay is over (a little more on both sides, for trims later)
        let rt = c.retime
        let from = rt.source(atLocal: max(0, max(o.start, cs) - 0.5 - cs))
        let to = rt.source(atLocal: min(c.duration, min(o.end, cs + c.duration) + 0.5 - cs))
        let (t0, t1) = (min(from, to, anchor), max(from, to, anchor))
        let keep = o.pin
        let pickTime = currentTime
        analysis = AnalysisState(title: "Tracking", progress: 0)
        beginTrackLive(.clip(c.id), owner: oid, file: c.mediaFile, range: t0...t1, at: anchor, fresh: true)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let samples = try await Task.detached(priority: .userInitiated) {
                        try await Analyzer.pin(file: c.mediaFile, from: t0, to: t1, anchor: anchor, box: box, live: { t, look in
                            Task { @MainActor in self.trackLive(t, look) }
                        }, progress: { f in
                            Task { @MainActor in self.analysis?.progress = f }
                        }, isCancelled: { flag.isSet })
                    }.value
                    // back on the picked frame, the overlay in sight again
                    pinTrackEnded(at: pickTime)
                    guard let j = project.overlays.firstIndex(where: { $0.id == oid }) else { return }
                    var pin = OverlayPin(media: c.mediaFile, ref: anchor, samples: samples, box: box.size)
                    if let keep { pin.position = keep.position; pin.rotation = keep.rotation; pin.scale = keep.scale }
                    // picked again: it stays where it showed on the new picked frame (its own placement is the truth there)
                    let o2 = project.overlays[j]
                    let here = keep != nil && !o2.keyframes.has(.move) ? OverlayStore.shared.shown(o2, at: pickTime) : nil
                    mutateLook {
                        if let here { $0.overlays[j].transform = here }
                        $0.overlays[j].pin = pin
                    }
                    selectOverlay(oid)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    requestedPanel = .overlayTrack
                } catch {
                    pinTrackEnded(at: pickTime)
                    trackLiveFailed()
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
            endTrackLive()
        }
    }

    /// The overlay was hidden while its point was followed, so the points could be seen.
    private func pinTrackEnded(at t: Double) {
        guard OverlayStore.shared.hidden != nil else { return }
        OverlayStore.shared.hidden = nil
        scrub(to: t)
        refreshFrame()
    }

    /// Gaps already tracked (or tried) for pinned overlays, so an edit never asks twice for the same part.
    private var pinGapsTried: Set<String> = []

    /// After an edit: a pinned overlay now shows footage its point was never tracked in (it got longer, a clip
    /// under it was slipped or trimmed outwards, it moved onto another part of the same footage). That part is
    /// tracked on, joined onto what is known, with the usual Tracking popup; only when it is really missing.
    private func checkPinFootage() {
        guard analysis == nil, !trackPick, pinPickOverlay == nil else { return }
        let missing = OverlayStore.shared.missingPins
        guard !missing.isEmpty else { return }
        for o in project.overlays {
            guard let m = missing[o.id] else { continue }
            let key = "\(o.id)/\(Int(((m.low ?? 0) * 10).rounded()))/\(Int(((m.high ?? 0) * 10).rounded()))"
            if pinGapsTried.contains(key) { continue }
            pinGapsTried.insert(key)
            let id = o.id
            DispatchQueue.main.async { [weak self] in self?.trackPinGap(id, m) }
            return
        }
    }

    /// Tracks the point on into the source seconds in `gap`, starting from the nearest tracked sample (its spot,
    /// turn and size carry on, so the two parts join up), and adds that to every overlay following the same point.
    private func trackPinGap(_ id: UUID, _ gap: PinMissing) {
        guard analysis == nil, let oi = project.overlays.firstIndex(where: { $0.id == id }),
              let pin = project.overlays[oi].pin, let media = project.pinMedia(pin),
              let first = pin.samples.first, let last = pin.samples.last,
              let footage = project.clips.first(where: { $0.mediaFile == media }) else { return }
        pause()
        let end = footage.sourceDuration
        let size = CGSize(width: pin.box?.first ?? 0.15, height: pin.box?.last ?? 0.15)
        // before the tracked part (backwards from its first sample), after it (forwards from its last)
        var runs: [(from: Double, to: Double, seed: PinSample)] = []
        if let lo = gap.low, lo < first.t { runs.append((max(0, lo - 0.5), first.t, first)) }
        if let hi = gap.high, hi > last.t { runs.append((last.t, min(end, hi + 0.5), last)) }
        guard !runs.isEmpty else { return }
        let plan = runs
        analysis = AnalysisState(title: "Tracking", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    var added: [PinSample] = []
                    for (k, run) in plan.enumerated() {
                        let seed = run.seed
                        let z = exp(seed.z)
                        let w = min(size.width * z, 0.9), h = min(size.height * z, 0.9)
                        let box = CGRect(x: min(max(seed.x - w / 2, 0), 1 - w), y: min(max(seed.y - h / 2, 0), 1 - h),
                                         width: w, height: h)
                        let part = Double(k), count = Double(plan.count)
                        let got = try await Task.detached(priority: .userInitiated) {
                            try await Analyzer.pin(file: media, from: run.from, to: run.to, anchor: seed.t, box: box,
                                                   progress: { f in
                                Task { @MainActor in self.analysis?.progress = (part + f) / count }
                            }, isCancelled: { flag.isSet })
                        }.value
                        // the new part starts at the seed: its turn and size go on from there
                        added += got.filter { $0.t < first.t - 1e-3 || $0.t > last.t + 1e-3 }.map {
                            PinSample(t: $0.t, x: $0.x, y: $0.y, a: $0.a + seed.a, z: $0.z + seed.z)
                        }
                    }
                    if !added.isEmpty { addPinSamples(media: media, ref: pin.ref, samples: pin.samples, added: added) }
                } catch {
                    if !(error is CancellationError) { showNote(error.localizedDescription) }
                }
            } onCancel: { flag.set() }
            analysis = nil
            analysisTask = nil
        }
    }

    /// Joins newly tracked samples onto every pin that follows the same point (both halves of a split overlay,
    /// copies), here and in the undo history, so undo / redo never need to track it again. Not an undo step:
    /// it only fills in where the point is in the footage.
    private func addPinSamples(media: String, ref: Double, samples: [PinSample], added: [PinSample]) {
        let all = (samples + added).sorted { $0.t < $1.t }
        func fill(_ p: inout Project) {
            for i in p.overlays.indices {
                guard let pin = p.overlays[i].pin, p.pinMedia(pin) == media, abs(pin.ref - ref) < 1e-6,
                      pin.samples.count <= all.count else { continue }
                p.overlays[i].pin?.samples = all
                p.overlays[i].pin?.media = media
            }
        }
        fill(&project)
        for k in undoStack.indices { fill(&undoStack[k]) }
        for k in redoStack.indices { fill(&redoStack[k]) }
        commitLook()
    }

    /// Which of the point's moves the overlay follows (on the picked frame it sits where it was placed either way).
    func setPinFollows(position: Bool? = nil, rotation: Bool? = nil, scale: Bool? = nil) {
        guard let oi = selectedOverlayIndex, project.overlays[oi].pin != nil else { return }
        guard var pin = project.overlays[oi].pin else { return }
        if let position { pin.position = position }
        if let rotation { pin.rotation = rotation }
        if let scale { pin.scale = scale }
        let new = pin
        mutateLook { $0.overlays[oi].pin = new }
    }

    func removePin() {
        guard let oi = selectedOverlayIndex, project.overlays[oi].pin != nil else { return }
        mutateLook { $0.overlays[oi].pin = nil }
    }

    func setFollow(_ m: FollowMode) {
        if let k = selectedStackIndex, project.stacks[k].tracking != nil { mutateLook { $0.stacks[k].tracking?.mode = m }; return }
        guard let i = selectedIndex, project.clips[i].tracking != nil else { return }
        mutateLook { $0.clips[i].tracking?.mode = m }
    }

    func setNoBorders(_ on: Bool) {
        if let k = selectedStackIndex, project.stacks[k].tracking != nil {
            mutateLook { $0.stacks[k].tracking?.noBorders = on; $0.stacks[k].tracking?.retain = nil }
            return
        }
        guard let i = selectedIndex, project.clips[i].tracking != nil else { return }
        mutateLook {
            $0.clips[i].tracking?.noBorders = on
            $0.clips[i].tracking?.retain = nil
        }
    }

    /// Retain size: the subject keeps the size it has on the frame under the playhead (tapped again on another
    /// frame, that frame becomes the reference).
    func setRetainSize() {
        if let k = selectedStackIndex, project.stacks[k].tracking != nil {
            let here = stackLocal(k)
            mutateLook { $0.stacks[k].tracking?.retain = here }
            return
        }
        guard let i = selectedIndex, project.clips[i].tracking != nil else { return }
        let s = sourceTime(i)
        mutateLook { $0.clips[i].tracking?.retain = s }
    }

    /// The playhead is on the frame whose subject size Retain size keeps.
    var onRetainFrame: Bool {
        if let k = selectedStackIndex {
            guard let r = project.stacks[k].tracking?.retain, playheadInSelectedStack else { return false }
            return abs(stackLocal(k) - r) < 0.5 / Self.fps + 1e-3
        }
        guard let i = selectedIndex, let r = project.clips[i].tracking?.retain, playheadInSelected else { return false }
        let local = project.clips[i].retime.local(atSource: r)
        return abs(currentTime - project.clipStarts[i] - local) < 0.5 / Self.fps + 1e-3
    }

    /// While a bottom panel is open, dragging on the preview scrubs instead of moving the clip:
    /// through the selected clip, or the whole timeline when nothing is selected.
    /// Playing then loops the selected clip (`togglePlay`); closing the panel lets it play on.
    @Published var previewScrubs = false { didSet { if !previewScrubs { loopSelected = false } } }
    /// Captions > Style > Layout is open: a dashed outline marks the captions in the preview and a finger on them
    /// moves them (anywhere else it still scrubs).
    @Published var captionLayoutOpen = false
    /// The Track panel is open (the tracked box is only drawn then).
    @Published var trackPanelOpen = false
    /// An overlay's Track panel is open (its followed point is drawn then).
    @Published var pinPanelOpen = false
    /// An adjustment layer's Area panel is open (iOS 1.5.2 28): its drawn area gets handles on the preview.
    @Published var areaPanelOpen = false
    /// The Mask panel is open: the selected clip's subject gets a lime outline in the preview.
    @Published var maskPanelOpen = false {
        didSet {
            if maskPanelOpen != oldValue { outlineHidden = false; updateMaskOutline() }
        }
    }
    /// The Chroma Key panel is open (its own tool since 1.5; the matte view ends with it).
    @Published var keyPanelOpen = false {
        didSet { if !keyPanelOpen && keyMatteOn { keyMatteOn = false } }
    }
    /// Chroma Key panel: the key's matte shown in black and white on the preview (white stays).
    @Published var keyMatteOn = false { didSet { if keyMatteOn != oldValue { updateKeyMatte() } } }
    private var outlineHidden = false
    /// Timeline: the edge a dragged block snapped to (a soft lime line marks it), nil when not snapped.
    @Published private(set) var snapTime: Double?
    /// Timeline: where the finger is on screen while a block (overlay, sound, caption) is dragged or trimmed,
    /// and how far the strip scrolled by itself meanwhile (the finger at a screen edge keeps going).
    @Published private(set) var laneFinger: CGFloat?
    @Published var laneAuto: Double = 0
    /// Remove silence: the loudness of clips read so far (by `silenceKey`), and whether it's reading.
    @Published var silenceLevels: [String: [Float]] = [:]
    @Published var silenceReading = false
    /// The clips the panel asked for last (read next when a reading is still going).
    var silenceWanted: [Clip] = []
    var cueSnapshot: Project?
    /// The AutoZoom panel is open: paused, the clip shows unzoomed with its first and last framing drawn over it.
    @Published var autoZoomPanelOpen = false { didSet { if autoZoomPanelOpen != oldValue { updateFraming() } } }
    /// AutoZoom panel: setting the last frame's framing (else the first's).
    @Published var autoZoomEditsEnd = false
    /// A menu with its own text field is open over a panel (Save as filter): the keyboard is for it, so the panel
    /// keeps its normal form instead of folding into its typing form.
    @Published var textMenuOpen = false
    /// The selected Stack (a closed Stack is selected as one; see ClipStack).
    /// The selected Stack's quick menu is up (its second tap).
    @Published var quickMenuStackID: UUID?
    @Published var selectedStackID: UUID? {
        didSet {
            guard selectedStackID != oldValue else { return }
            if quickMenuStackID != nil && quickMenuStackID != selectedStackID { quickMenuStackID = nil }
            if selectedStackID != nil {
                if selectedClipID != nil { selectedClipID = nil }
                if selectedOverlayID != nil { selectedOverlayID = nil }
                if captionsSelected { captionsSelected = false }
                if selectedAudioID != nil { selectedAudioID = nil }
            }
            if autoZoomPanelOpen || cropPanelOpen { updateFraming() }
        }
    }
    var stackStart: ClipTransform?
    /// The Crop panel is open: the selected clip shows whole in the preview, with its crop frame to drag.
    /// The crop is being edited on the preview: the Transform panel is open on its Crop tab.
    @Published var cropPanelOpen = false { didSet { if cropPanelOpen != oldValue { updateFraming() } } }
    /// Censor Blur's settings are open (its area is drawn on the preview to move and resize).
    @Published var censorPanelOpen = false
    /// The effect the Effects panel's Adjust is open on (effects stack, iOS 1.5 13).
    @Published var fxFocus: FXKind?
    /// A panel that keyframes opacity (Adjust, a layer's Composite) is open: the diamond is about that.
    @Published var opacityPanelOpen = false
    @Published var blendTabOpen = false
    /// The part of a layer's panel that shows (Easing closes back into it).
    var overlayTabShown: String?
    /// The Easing panel came from another panel: it stays with that one's function.
    @Published var easingGroup: KeyGroup?
    /// The Transform panel (Transform | Crop | 3D) is open.
    @Published var transformPanelOpen = false { didSet { cropPanelOpen = transformPanelOpen && transformTab == .crop } }
    /// The Transform panel's tab (kept while the app runs: the panel opens where it was left).
    @Published var transformTab: TransformTab = TransformTab.last {
        didSet {
            TransformTab.last = transformTab
            cropPanelOpen = transformPanelOpen && transformTab == .crop
        }
    }
    /// The Spin-That-Shit trigger is listening to the timeline (how far, 0...1), and what it found last.
    @Published var spinListening: Double?
    @Published var spinNote: String?
    var spinTask: Task<Void, Never>?
    /// Slip: the selected clip's content slides inside its place on the timeline.
    @Published private(set) var slip: SlipState?
    @Published var slipView: SlipView?
    var slipSnapshot: Project?
    let slipFirst = LiveFrameGrabber()
    let slipLast = LiveFrameGrabber()
    /// Painting a custom mask on the preview (fingers paint instead of scrubbing).
    @Published var maskPaint = false
    /// The brush keeps (true) or removes what it touches.
    @Published var paintAdds = true
    /// Magic Mask is finding the object on the painted frame (the first time also loading the model).
    @Published var magicBusy = false
    /// Tab the overlay panel should open on (an `OverlaySheet.Tab` raw value), set by the overlay toolbar.
    @Published var overlayTab: String?

    /// The outline goes away once the mask's settings are being tuned, so their effect shows; picking a kind or
    /// painting brings it back.
    var maskOutlineHidden: Bool {
        get { outlineHidden }
        set { guard outlineHidden != newValue else { return }; outlineHidden = newValue; updateMaskOutline() }
    }

    func updateMaskOutline() {
        let show = maskPanelOpen && !outlineHidden
        let id = show ? (selectedClipID ?? selectedStackID) : nil
        let oid = show ? selectedOverlayID : nil
        guard LookStore.shared.outlineClip != id || OverlayStore.shared.outlineOverlay != oid else { return }
        LookStore.shared.outlineClip = id
        OverlayStore.shared.outlineOverlay = oid
        refreshFrame()
    }
    /// Range being scrubbed (shown as a slim bar on the preview), nil when not scrubbing.
    @Published private(set) var scrubRange: ClosedRange<Double>?
    private var scrubStart: Double?
    func previewScrub(dx: CGFloat, width: CGFloat, ended: Bool) {
        guard width > 0, duration > 0 else { return }
        var lo = 0.0, hi = duration
        if let i = selectedIndex {
            lo = project.clipStarts[i]
            hi = lo + project.clips[i].duration
        }
        let len = hi - lo
        if scrubStart == nil {
            pause()
            scrubStart = min(max(currentTime, lo), hi)
            scrubRange = lo...hi
        }
        let t = scrubStart! + Double(dx / width) * len
        scrub(to: min(max(t, lo), lo + max(len - 1.0 / 30, 0)))
        if ended {
            scrubStart = nil
            withAnimation(.easeOut(duration: 0.3).delay(0.5)) { scrubRange = nil }
        }
    }

    func removeTracking() { removeSubjectStabilization() }

    // MARK: Speed

    func setSpeed(_ v: Double) {
        guard let i = selectedIndex else { return }
        let v = min(max(v, 0.1), 100)
        guard project.clips[i].hasCurve || abs(project.clips[i].speed - v) > 1e-6 else { return }
        mutate {
            $0.clips[i].speed = v
            $0.clips[i].speedCurve = nil
        }
    }

    func setCurve(_ pts: [SpeedPoint]) {
        guard let i = selectedIndex, project.clips[i].speedCurve != pts else { return }
        mutate { $0.clips[i].speedCurve = pts }
    }

    /// Speech settings of the selected clip (the cleaned sound is made in the background).
    func setSpeech(_ fx: SpeechFX) {
        if let st = selectedStack {
            // a Stack: every clip in it
            let v: SpeechFX? = fx.isActive ? fx : nil
            let ids = Set(st.clipIDs)
            guard project.clips.contains(where: { ids.contains($0.id) && $0.speech != v }) else { return }
            speechChange { mutate { p in for j in p.clips.indices where ids.contains(p.clips[j].id) { p.clips[j].speech = v } } }
            return
        }
        guard let i = selectedIndex else { return }
        let v: SpeechFX? = fx.isActive ? fx : nil
        guard project.clips[i].speech != v else { return }
        speechChange { mutate { $0.clips[i].speech = v } }
    }

    // MARK: Audio FX

    /// What the Audio FX panel works on: the selected sound, video layer, Stack (every clip in it) or clip.
    enum SoundTarget: Equatable {
        case clip(Int), stack(Int), sound(Int), layer(Int)
    }

    var soundTarget: SoundTarget? {
        if let i = selectedAudioIndex { return .sound(i) }
        if let i = selectedOverlayIndex { return project.overlays[i].hasSound ? .layer(i) : nil }
        if let k = selectedStackIndex { return stackFirstIndex == nil ? nil : .stack(k) }
        guard let i = selectedIndex, !project.clips[i].still else { return nil }
        return .clip(i)
    }

    /// The clips of a Stack that have a sound.
    private func soundClips(_ k: Int) -> [Int] {
        let ids = Set(project.stacks[k].clipIDs)
        return project.clips.indices.filter { ids.contains(project.clips[$0].id) && !project.clips[$0].still }
    }

    /// The effects and the voice settings there now (a Stack: its first clip's).
    var editedSound: (speech: SpeechFX?, chain: [AudioFXItem]) {
        switch soundTarget {
        case .clip(let i)?: return (project.clips[i].speech, project.clips[i].audioFX ?? [])
        case .stack(let k)?:
            guard let i = soundClips(k).first ?? stackFirstIndex else { return (nil, []) }
            return (project.clips[i].speech, project.clips[i].audioFX ?? [])
        case .sound(let i)?: return (project.audio[i].speech, project.audio[i].audioFX ?? [])
        case .layer(let i)?: return (project.overlays[i].speech, project.overlays[i].audioFX ?? [])
        case nil: return (nil, [])
        }
    }

    /// What has to be made for it.
    var editedSoundSources: [SpeechSource] {
        let all: [SpeechSource?]
        switch soundTarget {
        case .clip(let i)?: all = [project.soundSource(clip: i)]
        case .stack(let k)?: all = soundClips(k).map { project.soundSource(clip: $0) }
        case .sound(let i)?: all = [project.soundSource(project.audio[i], end: duration)]
        case .layer(let i)?: all = [project.soundSource(project.overlays[i], end: duration)]
        case nil: all = []
        }
        return all.compactMap { $0 }
    }

    /// Where it is on the timeline, with the seconds its last effect rings on.
    var editedSoundSpan: (Double, Double)? {
        let a: Double, b: Double
        switch soundTarget {
        case .clip?, .stack?:
            guard let s = selectedSpan else { return nil }
            (a, b) = s
        case .sound(let i)?: (a, b) = (project.audio[i].start, project.audio[i].end)
        case .layer(let i)?: (a, b) = (project.overlays[i].start, project.overlays[i].end)
        case nil: return nil
        }
        let end = min(b + min(AudioFX.tail(editedSound.chain), 2), duration)
        return end - a > 0.1 ? (a, end) : nil
    }

    /// One change of the effects or of Autotune: one undo step. The sound is made in the background, nothing waits for
    /// it, and `play` starts it as soon as it is there.
    func changeSound(play: Bool, _ change: (inout SpeechFX?, inout [AudioFXItem]) -> Void) {
        guard let t = soundTarget else { return }
        var p = project
        func changed(_ speech: SpeechFX?, _ chain: [AudioFXItem]?) -> (SpeechFX?, [AudioFXItem]?) {
            var s = speech, c = chain ?? []
            change(&s, &c)
            return (s?.isActive == true ? s : nil, c.isEmpty ? nil : c)
        }
        switch t {
        case .clip(let i): (p.clips[i].speech, p.clips[i].audioFX) = changed(p.clips[i].speech, p.clips[i].audioFX)
        case .stack(let k):
            // every clip in it gets the same effects, and keeps its own other voice settings
            let first = editedSound
            let (speech, chain) = changed(first.speech, first.chain)
            for i in soundClips(k) {
                var s = p.clips[i].speech ?? SpeechFX()
                s.autotune = speech?.autotune
                p.clips[i].speech = s.isActive ? s : nil
                p.clips[i].audioFX = chain
            }
        case .sound(let i): (p.audio[i].speech, p.audio[i].audioFX) = changed(p.audio[i].speech, p.audio[i].audioFX)
        case .layer(let i): (p.overlays[i].speech, p.overlays[i].audioFX) = changed(p.overlays[i].speech, p.overlays[i].audioFX)
        }
        guard p != project else { return }
        let was = isPlaying || playAfterBuild
        if isPlaying { pause(); soundRest = currentTime }
        playAfterBuild = false   // what was to play is older than this change
        mutate { $0 = p }
        soundPlays = play || was ? t : nil
        playEditedSound()
    }

    /// The Audio FX panel is open: playing goes round and round in the sound it is on.
    @Published var audioFXPanelOpen = false { didSet { if !audioFXPanelOpen { soundPlays = nil; soundRest = nil } } }
    /// Play this one once its sound being made is there.
    private var soundPlays: SoundTarget?
    /// Where the playhead stayed after the last time it was played like this (somewhere else now: the user moved it).
    private var soundRest: Double?
    /// Where it was played from the last time.
    private var soundFrom: Double?

    /// Plays what the panel is on when nothing of it is being made any more: a short one from its start, a long one
    /// from the playhead.
    private func playEditedSound() {
        guard let want = soundPlays, audioFXPanelOpen else { return }
        guard want == soundTarget, let (a, b) = editedSoundSpan else { soundPlays = nil; return }
        let cleanup = SpeechCleanup.shared
        let sources = editedSoundSources
        guard !sources.contains(where: { $0.steps.contains { cleanup.needsWork($0) } }) else { return }
        soundPlays = nil
        // it could not be made: nothing new to hear
        if !sources.isEmpty, sources.allSatisfy({ SpeechCleanup.sound($0) == nil }) { return }
        if isPlaying { pause() }
        let moved = soundRest.map { abs($0 - currentTime) > 0.05 } ?? true
        let from = b - a <= 20 || currentTime < a || currentTime > b - 0.5 ? a : moved ? currentTime : soundFrom ?? currentTime
        soundFrom = from
        scrub(to: from)
        loopSelected = true
        // the new sound comes with the item being built
        if building || swappingItem { playAfterBuild = true } else { startPlayer(); isPlaying = true }
    }

    // MARK: Waiting for the voice

    /// Cleaned sounds every clip and sound in the project plays now (by cache key).
    var speechKeys: Set<String> {
        Set(project.soundSources.compactMap { $0 }.flatMap(\.steps).compactMap { SpeechCleanup.key($0) })
    }

    /// A voice change (Remove noise, Enhance voice, Audio Mix) that needs sound made: the editor waits for it with a
    /// progress card (`SpeechWaitCard`), nothing else can be tapped, Stop undoes the change.
    struct SpeechWait: Equatable {
        var keys: Set<String>
        var undoDepth: Int
    }
    @Published var speechWait: SpeechWait?

    /// Runs a speech change and, if it needs new cleaned sound, waits for it.
    private func speechChange(_ on: Bool = true, _ change: () -> Void) {
        guard on else { change(); return }
        pause()
        // (Audio FX on the voice are made after it, in the background: nobody waits for them)
        let keysOf = { Set(SpeechCleanup.shared.missing(in: self.project).filter { $0.effects == nil }.compactMap { SpeechCleanup.key($0) }) }
        let before = keysOf()
        change()
        let new = keysOf().subtracting(before)
        guard !new.isEmpty else { return }
        speechWait = SpeechWait(keys: new, undoDepth: undoStack.count)
    }

    /// Every awaited sound is made (or failed, or isn't wanted any more).
    func speechWaitDone(_ w: SpeechWait) -> Bool {
        let cleanup = SpeechCleanup.shared
        let wanted = speechKeys
        return w.keys.allSatisfy { k in
            cleanup.progress[k] == nil && (cleanup.failed.contains(k) || !wanted.contains(k)
                || FileManager.default.fileExists(atPath: SpeechCleanup.url(forKey: k).path))
        }
    }

    /// A sound the wait card waits for that nobody is making (its work was stopped and not started again, or iOS
    /// emptied the Caches folder with the cleaned sounds): it is made again, so the card can't wait forever.
    func reviveSpeechWait() {
        guard let w = speechWait else { return }
        let cleanup = SpeechCleanup.shared
        let wanted = speechKeys
        let orphaned = w.keys.contains { k in
            cleanup.progress[k] == nil && !cleanup.failed.contains(k) && wanted.contains(k)
                && !FileManager.default.fileExists(atPath: SpeechCleanup.url(forKey: k).path)
        }
        guard orphaned else { return }
        let work = cleanup.missing(in: project)
        guard !work.isEmpty else { return }
        cleanup.process(sources: work) { [weak self] in self?.backgroundReady() }
    }

    /// Stop: the change is undone (its work is dropped as nobody wants it any more).
    func stopSpeechWait() {
        guard let w = speechWait else { return }
        speechWait = nil
        if undoStack.count == w.undoDepth { undo() }
    }

    func setSmoothSlowMo(_ on: Bool) {
        guard let i = selectedIndex, project.clips[i].smoothSlowMo != on else { return }
        mutate { $0.clips[i].smoothSlowMo = on }
    }

    /// Also remembered for new clips (Settings > Defaults).
    func setPitch(_ on: Bool) {
        Defaults.keepPitch = on
        guard let i = selectedIndex, project.clips[i].pitchCorrect != on else { return }
        mutate { $0.clips[i].pitchCorrect = on }
    }

    /// Stick to frames (on) or stretch with the clip (off) for the selected clip's speed curve, remembered as the
    /// default too.
    func setCurveSticks(_ on: Bool) {
        Defaults.stickSpeedCurve = on
        guard let i = selectedIndex, project.clips[i].sticksCurve != on || project.clips[i].curveSticks == nil else { return }
        mutate { $0.clips[i].curveSticks = on }
    }

    // MARK: Ripple trim

    func trimBegan(_ id: UUID, leading: Bool) {
        pause()
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
        let c = project.clips[i]
        trimSnapshot = project
        trimOriginal = c
        // a closed Stack's outer edge: the Stack stays selected
        if project.stack(of: id)?.open != false { selectedClipID = id }
        trim = TrimState(id: id, leading: leading, startDuration: c.duration)
        trimView = TrimView(leading: leading)

        grabEdge(c, leading: leading)
    }

    /// delta = seconds of timeline movement of the dragged edge since the drag began.
    func trimChanged(_ id: UUID, leading: Bool, delta rawDelta: Double) {
        guard let o = trimOriginal, let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
        var c = project.clips[i]
        // the dragged edge snaps to the playhead
        var delta = rawDelta
        let edge0 = project.clipStarts[i] + (leading ? 0 : o.duration)
        // the dragged edge snaps to the playhead and to the edges of texts, pictures, videos, sounds and captions
        var hit = clipEdgeSnap(edge0 + rawDelta)
        // a GIF: the edge lands on the end of a whole loop first (in between still works, away from the marks)
        if let l = o.gifLoop, let e = GifLoop.snap(edge0 + rawDelta, origin: project.clipStarts[i] - o.inPoint / o.rate,
                                                   loop: l, rate: o.rate, reach: loopReach) { hit = e }
        if let e = hit { delta = e - edge0 }
        setSnap(hit)
        trim?.snapped = hit != nil
        let rt = o.retime
        var hitLimit = false
        if leading {
            let srcDelta = delta * rt.speed(atLocal: 0)
            let target = o.inPoint + srcDelta
            c.inPoint = min(max(0, target), o.outPoint - 0.1)
            hitLimit = target < 0
        } else {
            let srcDelta = delta * rt.speed(atLocal: rt.outDuration)
            let target = o.outPoint + srcDelta
            c.outPoint = max(min(o.sourceDuration, target), o.inPoint + 0.1)
            hitLimit = target > o.sourceDuration
        }
        if o.hasCurve && o.sticksCurve { c.speedCurve = c.stuckCurve(from: o) }
        project.clips[i] = c
        // a Stack's layers ride on its footage while the edge moves (back to where they were, then pinned again)
        if let s = trimSnapshot, project.stack(of: id)?.layerIDs.isEmpty == false {
            var live = project
            live.overlays = s.overlays
            live.pinStackLayers(from: s)
            project.overlays = live.overlays
        }
        if hitLimit && trim?.atLimit == false {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        }
        trim?.atLimit = hitLimit
        trimView?.delta = c.duration - o.duration
        grabEdge(c, leading: leading)
    }

    private func grabEdge(_ c: Clip, leading: Bool) {
        let t = leading ? c.inPoint : max(c.inPoint, c.outPoint - 0.04)
        // until the sharp frame arrives, the filmstrip's nearest thumbnail stands in (never a black preview)
        if leading, trimView?.right == nil { trimView?.right = ThumbnailCache.shared.image(file: c.mediaFile, at: t) }
        if !leading, trimView?.left == nil { trimView?.left = ThumbnailCache.shared.image(file: c.mediaFile, at: t) }
        edgeGrabber.grab(file: c.mediaFile, at: t) { [weak self] img in
            guard let self, self.trimView != nil else { return }
            if leading { self.trimView?.right = img } else { self.trimView?.left = img }
        }
    }

    func trimEnded(_ id: UUID, leading: Bool) {
        // the precise popup took the trim over (or it already ended): the handle's release does nothing
        guard let tr = trim, tr.id == id else { return }
        if let s = trimSnapshot, s != project {
            pushUndo(s)
            // the Stack's layers were moved live while dragging: the final remap starts from where they were
            project.overlays = s.overlays
            project.follow(from: s, trimmed: true)
        }
        trimSnapshot = nil
        trimOriginal = nil
        trim = nil
        trimView = nil
        edgeGrabber.reset()
        setSnap(nil)
        if let i = project.clips.firstIndex(where: { $0.id == id }) {
            let start = project.clipStarts[i]
            currentTime = leading ? start : start + project.clips[i].duration - 0.001
        }
        commit()
    }

    /// The trim turns into a roll (the handle was held still): undo whatever the first touch did, quietly.
    func trimCancelled() {
        if let s = trimSnapshot { project = s }
        trimSnapshot = nil
        trimOriginal = nil
        trim = nil
        trimView = nil
        edgeGrabber.reset()
        setSnap(nil)
    }

    // MARK: Precise trim

    /// A second tap anywhere while a clip's trim handle is held: the popup for typing the length. The held
    /// handle stops trimming from here on (its moves and its release are ignored).
    func openPreciseTrim() {
        if trim == nil, laneTrim != nil { openPreciseLayerTrim(); return }
        guard preciseTrim == nil, let tr = trim, let o = trimOriginal, let s = trimSnapshot,
              let c = project.clips.first(where: { $0.id == tr.id }) else { return }
        let range = o.trimLengthRange(leading: tr.leading)
        preciseSnapshot = s
        preciseOriginal = o
        preciseTrim = PreciseTrimState(id: tr.id, leading: tr.leading, startLength: o.duration, length: c.duration,
                                       minLength: range.lowerBound, maxLength: range.upperBound)
        trimSnapshot = nil
        trimOriginal = nil
        trim = nil
        // the edge frame stays in the preview: it follows the wheels
        trimView?.precise = true
        setSnap(nil)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// The popup's wheels moved: the clip (or layer) takes that length right away, underneath, so you see it in
    /// the timeline and the preview. Nothing is saved or undoable until the check.
    func previewPreciseTrim(length: Double) {
        guard let p = preciseTrim else { return }
        if p.layer { previewPreciseLayer(length: length); return }
        guard let o = preciseOriginal, let j = project.clips.firstIndex(where: { $0.id == p.id }) else { return }
        let c = o.trimmed(toLength: min(max(length, p.minLength), p.maxLength), leading: p.leading)
        project.clips[j] = c
        trimView?.delta = c.duration - o.duration
        grabEdge(c, leading: p.leading)
    }

    private func previewPreciseLayer(length: Double) {
        guard let p = preciseTrim, p.layer, let s = preciseSnapshot,
              let o0 = s.overlays.first(where: { $0.id == p.id }) else { return }
        let l = min(max(length, p.minLength), p.maxLength)
        overlayTimingSnapshot = s
        overlayTimingCore(p.id, start: p.leading ? o0.end - l : o0.start, duration: l, done: false)
    }

    /// OK in the precise popup: the clip trimmed on the grabbed side to `length`, one undo step.
    func applyPreciseTrim(length: Double) {
        if preciseTrim?.layer == true { applyPreciseLayerTrim(length: length); return }
        guard let p = preciseTrim, let s = preciseSnapshot, let o = preciseOriginal,
              let i = s.clips.firstIndex(where: { $0.id == p.id }) else { cancelPreciseTrim(); return }
        var next = s
        next.clips[i] = o.trimmed(toLength: min(max(length, p.minLength), p.maxLength), leading: p.leading)
        project = next
        if s != project {
            pushUndo(s)
            project.follow(from: s, trimmed: true)
        }
        closePreciseTrim()
        trimView = nil
        edgeGrabber.reset()
        let start = project.clipStarts[i]
        currentTime = p.leading ? start : start + project.clips[i].duration - 0.001
        commit()
    }

    /// Cancel in the precise popup: back to how it was before the handle was grabbed.
    func cancelPreciseTrim() {
        let layer = preciseTrim?.layer == true
        if let s = preciseSnapshot, s != project { project = s }
        closePreciseTrim()
        trimView = nil
        edgeGrabber.reset()
        layerEdge = nil
        if layer { overlayTimingSnapshot = nil; publishLook() }
    }

    // MARK: Layer edges (texts, pictures, videos)

    func laneTrimBegan(_ id: UUID, leading: Bool) {
        guard preciseTrim == nil else { return }
        laneTrim = (id, leading)
        // the preview shows the frame at the edge being trimmed, like trimming a clip (1.5)
        guard let o = project.overlays.first(where: { $0.id == id }) else { return }
        layerEdge = (id, leading)
        if o.kind.isVideo { trimView = TrimView(leading: leading) }
        showLayerEdge(o)
    }

    /// The finger let go of a layer's edge: the playhead goes to the trimmed edge, like after trimming a clip
    /// (set before the layer's change is saved, so a video layer's rebuild keeps it there).
    func laneTrimEnded() {
        if laneTrim != nil, let e = layerEdge, let o = project.overlays.first(where: { $0.id == e.id }) {
            laneAuto = 0   // the strip follows the playhead to the edge instead of staying where it scrolled
            if e.leading ? o.start < 0 : o.end > duration { edgeBeyond = e.leading }
            scrub(to: e.leading ? o.start : min(o.end, duration) - 0.001)
        }
        laneTrim = nil
        endLayerEdge()
    }

    /// The layer whose edge the preview follows (kept while the precise popup is open).
    private var layerEdge: (id: UUID, leading: Bool)?
    /// The trimmed edge (true: the head) was let go outside the video as long as it was until then.
    private var edgeBeyond: Bool?

    private func endLayerEdge() {
        guard layerEdge != nil else { return }
        layerEdge = nil
        trimView = nil
        edgeGrabber.reset()
    }

    /// The frame at the layer's trimmed edge: a video or GIF layer's own frame there (in the trim viewer, the
    /// composition only has its new part after the change is saved); for a text or picture the preview itself
    /// goes there (the strip doesn't follow while the finger is down).
    private func showLayerEdge(_ o: Overlay) {
        guard let e = layerEdge, e.id == o.id else { return }
        let at = e.leading ? o.start : max(o.start, o.end - 1 / Self.fps)
        guard case .video(let file, _, _) = o.kind else {
            scrub(to: at)
            return
        }
        if let s = (overlayTimingSnapshot ?? preciseSnapshot)?.overlays.first(where: { $0.id == o.id }) {
            trimView?.delta = o.duration - s.duration
        }
        let src = o.sourceTime(at: at)
        let leading = e.leading
        if leading, trimView?.right == nil { trimView?.right = ThumbnailCache.shared.image(file: file, at: src) }
        if !leading, trimView?.left == nil { trimView?.left = ThumbnailCache.shared.image(file: file, at: src) }
        edgeGrabber.grab(file: file, at: src) { [weak self] img in
            guard let self, self.layerEdge?.id == o.id, self.trimView != nil else { return }
            if leading { self.trimView?.right = img } else { self.trimView?.left = img }
        }
    }

    /// The second tap while a layer's edge is held: its length typed in the same popup as a clip's.
    private func openPreciseLayerTrim() {
        guard preciseTrim == nil, let lt = laneTrim, let s = overlayTimingSnapshot,
              let o0 = s.overlays.first(where: { $0.id == lt.id }),
              let o = project.overlays.first(where: { $0.id == lt.id }) else { return }
        // how far each end can go: a video not past its footage, an adjustment layer not past the video; the others may
        // start before the first clip and end after the last one
        let free = o0.holdsVideo, longestLayer = 600.0
        var earliest = free ? o0.end - longestLayer : 0
        if case .video(_, _, let inPoint) = o0.kind {
            let back = o0.curveRetime.map { $0.local(atSource: inPoint) } ?? inPoint / max(o0.speed, 0.05)
            earliest = max(earliest, o0.start - back)
        }
        let longest = lt.leading ? o0.end - earliest : min(o0.maxDuration ?? .infinity, free ? longestLayer : max(0.2, duration - o0.start))
        preciseSnapshot = s
        overlayTimingSnapshot = nil
        laneTrim = nil
        setSnap(nil)
        preciseTrim = PreciseTrimState(id: lt.id, leading: lt.leading, layer: true, startLength: o0.duration,
                                       length: o.duration, minLength: 0.2, maxLength: max(0.2, longest))
        trimView?.precise = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// OK for a layer: the grabbed end moves so the layer lasts `length`, the other end stays. One undo step.
    private func applyPreciseLayerTrim(length: Double) {
        guard let p = preciseTrim, let s = preciseSnapshot,
              let o0 = s.overlays.first(where: { $0.id == p.id }) else { cancelPreciseTrim(); return }
        let l = min(max(length, p.minLength), p.maxLength)
        project = s
        overlayTimingSnapshot = s
        closePreciseTrim()
        endLayerEdge()
        // the playhead goes to the trimmed end (set first: the rebuild after a video layer keeps it there)
        currentTime = p.leading ? onFrame(max(0, o0.end - l)) : min(o0.start + l, duration) - 0.001
        if p.leading ? o0.end - l < 0 : o0.start + l > duration { edgeBeyond = p.leading }
        overlayTimingCore(p.id, start: p.leading ? o0.end - l : o0.start, duration: l, done: true)
    }

    private func closePreciseTrim() {
        preciseTrim = nil
        preciseSnapshot = nil
        preciseOriginal = nil
    }

    // MARK: Roll edit

    /// Can the edge of this clip roll (is there a clip on the other side of it)?
    func canRoll(_ id: UUID, leading: Bool) -> Bool {
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return false }
        return project.isCut(leading ? i - 1 : i)   // (an empty place next to it has nothing to give)
    }

    /// Hold a clip's edge handle still, then drag: the cut between it and its neighbour slides.
    @discardableResult
    func rollBegan(_ id: UUID, leading: Bool) -> Bool {
        // the held handle belongs to the precise popup now
        guard preciseTrim == nil else { return false }
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return false }
        let l = leading ? i - 1 : i, r = l + 1
        guard project.isCut(l) else { return false }
        pause()
        trimSnapshot = project
        rollOriginal = (left: project.clips[l], right: project.clips[r])
        roll = RollState(leftID: project.clips[l].id, rightID: project.clips[r].id, leading: leading,
                         startCut: project.clipStarts[r])
        trimView = TrimView(leading: leading, roll: true)
        grabRoll(project.clips[l], project.clips[r])
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        return true
    }

    /// delta = seconds of timeline the finger moved the cut since the roll began (+ = right).
    func rollChanged(delta raw: Double) {
        guard let o = rollOriginal, let st = roll,
              let l = project.clips.firstIndex(where: { $0.id == st.leftID }),
              let r = project.clips.firstIndex(where: { $0.id == st.rightID }) else { return }
        let ra = o.left.retime, rb = o.right.retime
        let sa = max(ra.speed(atLocal: ra.outDuration), 0.01)
        let sb = max(rb.speed(atLocal: 0), 0.01)
        // how far each side can go: the left clip's footage after its end, the right one's before its start,
        // and neither shorter than a tenth of a second
        let lo = max(-(o.left.outPoint - o.left.inPoint - 0.1) / sa, -o.right.inPoint / sb)
        let hi = min((o.left.sourceDuration - o.left.outPoint) / sa, (o.right.outPoint - o.right.inPoint - 0.1) / sb)
        var delta = raw
        // the cut snaps to the playhead (not when the playhead sits where the cut started) and to the edges of
        // the blocks in the other lanes
        let hit = clipEdgeSnap(st.startCut + raw, skipPlayhead: abs(st.startCut - currentTime) < snapReach)
        if let e = hit { delta = e - st.startCut }
        setSnap(hit)
        let snap = hit != nil
        let clamped = lo <= hi ? min(max(delta, lo), hi) : 0
        let hitLimit = abs(clamped - delta) > 1e-6
        if hitLimit && !st.atLimit { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
        var a = o.left, b = o.right
        a.outPoint = o.left.outPoint + clamped * sa
        b.inPoint = o.right.inPoint + clamped * sb
        if o.left.hasCurve && o.left.sticksCurve { a.speedCurve = a.stuckCurve(from: o.left) }
        if o.right.hasCurve && o.right.sticksCurve { b.speedCurve = b.stuckCurve(from: o.right) }
        project.clips[l] = a
        project.clips[r] = b
        roll?.delta = clamped
        roll?.atLimit = hitLimit
        roll?.snapped = snap
        trimView?.delta = clamped
        grabRoll(a, b)
    }

    func rollEnded() {
        let rightID = roll?.rightID
        if let s = trimSnapshot, s != project {
            pushUndo(s)
            project.follow(from: s, trimmed: true)
        }
        trimSnapshot = nil
        rollOriginal = nil
        roll = nil
        trimView = nil
        edgeGrabber.reset()
        rollGrabber.reset()
        setSnap(nil)
        if let id = rightID, let r = project.clips.firstIndex(where: { $0.id == id }) {
            currentTime = project.clipStarts[r]
        }
        commit()
    }

    /// The two frames that meet at the cut: the left clip's last and the right clip's first.
    private func grabRoll(_ a: Clip, _ b: Clip) {
        if trimView?.left == nil { trimView?.left = ThumbnailCache.shared.image(file: a.mediaFile, at: a.outPoint) }
        if trimView?.right == nil { trimView?.right = ThumbnailCache.shared.image(file: b.mediaFile, at: b.inPoint) }
        edgeGrabber.grab(file: a.mediaFile, at: max(a.inPoint, a.outPoint - 0.04)) { [weak self] img in
            guard let self, self.trimView?.roll == true else { return }
            self.trimView?.left = img
        }
        rollGrabber.grab(file: b.mediaFile, at: b.inPoint) { [weak self] img in
            guard let self, self.trimView?.roll == true else { return }
            self.trimView?.right = img
        }
    }

    // MARK: Audio lane

    @Published var selectedAudioID: UUID? {
        didSet {
            if selectedAudioID != nil {
                if selectedStackID != nil { selectedStackID = nil }
                if selectedClipID != nil { selectedClipID = nil }
                if selectedOverlayID != nil { selectedOverlayID = nil }
                if captionsSelected { captionsSelected = false }
            }
        }
    }
    @Published var audioBusy = false
    @Published var openAudioPanel = false
    @Published var audioError: String?
    /// The Filters panel asks the editor for its Files picker (one importer per view) to add .cube LUTs.
    @Published var requestLUTImport = false
    /// The captions panel or the caption track's tools ask the editor for its Files picker to import an .srt.
    @Published var requestSRTImport: CaptionImport.Mode?
    /// Bumped when LUTs were added or removed, so the Filters panel lists them again.
    @Published var lutsVersion = 0
    private var audioSnapshot: Project?

    var selectedAudioIndex: Int? { project.audio.firstIndex { $0.id == selectedAudioID } }

    func selectAudio(_ id: UUID?) {
        selectedAudioID = id
        if let i = selectedAudioIndex {
            let a = project.audio[i]
            if let t = Self.nearestEdge(currentTime, start: a.start, end: a.end, lead: 0.05) { pause(); scrub(to: t) }
        }
    }

    /// Music or sound from Files (audio files, or the sound of a video file), at the playhead.
    /// `name`: the sound's name on the timeline (default: the file's name). Also a Bombo Library sound: copied
    /// into the project like any file, so it's a normal sound (Volume, Fades, Split, Speed, Effects) and exports.
    func addAudioFile(_ url: URL, name: String? = nil) async {
        audioBusy = true
        defer { audioBusy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let (file, d) = try await AudioExtract.importFile(url)
            placeAudio(file: file, name: name ?? url.deletingPathExtension().lastPathComponent, sourceDuration: d, at: currentTime)
        } catch {
            audioError = error.localizedDescription
        }
    }

    /// The sound of a video picked from Photos, at the playhead (the video itself is not kept).
    func addAudioFromVideo(_ url: URL) async {
        audioBusy = true
        defer { audioBusy = false }
        do {
            let (file, d) = try await AudioExtract.extract(from: url)
            try? FileManager.default.removeItem(at: url)
            placeAudio(file: file, name: loc("Video sound"), sourceDuration: d, at: currentTime)
        } catch {
            audioError = error.localizedDescription
        }
    }

    /// Takes the selected clip's sound out onto the audio lane, right under the clip, and mutes the clip.
    func extractClipAudio() async {
        guard let i = selectedIndex else { return }
        let c = project.clips[i]
        let start = project.clipStarts[i]
        audioBusy = true
        defer { audioBusy = false }
        do {
            // a speed curve: the sound comes out already retimed along it (a sound item plays at one speed);
            // the clip's speech settings come along with it
            let (file, d, speech) = try await AudioExtract.clipSound(c)
            var a = AudioItem(file: file, name: loc("Clip sound"), sourceDuration: d, start: start, duration: c.duration)
            a.speech = speech
            a.audioFX = c.audioFX
            a.speed = c.hasCurve ? 1 : c.rate
            a.duration = c.hasCurve ? min(d, c.duration) : c.duration
            a.volume = c.volume
            let id = c.id
            mutate { p in
                p.audio.append(a)
                if let j = p.clips.firstIndex(where: { $0.id == id }) { p.clips[j].volume = 0 }
            }
            selectedAudioID = a.id
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            audioError = error.localizedDescription
        }
    }

    private func placeAudio(file: String, name: String, sourceDuration d: Double, at time: Double) {
        let start = min(max(0, time), max(0, duration - 0.2))
        let a = AudioItem(file: file, name: name, sourceDuration: d, start: start, duration: min(d, max(0.2, duration - start)))
        mutate { $0.audio.append(a) }
        selectedAudioID = a.id
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// Moving / trimming on the audio lane (done = finger lifted: one undo step, rebuild).
    func audioTiming(_ id: UUID, start: Double, duration: Double, inPoint: Double? = nil, done: Bool) {
        guard let i = project.audio.firstIndex(where: { $0.id == id }) else { return }
        if audioSnapshot == nil { audioSnapshot = project }
        var a = project.audio[i]
        if let inPoint { a.inPoint = min(max(0, inPoint), a.sourceDuration - 0.1) }
        let maxLen = (a.sourceDuration - a.inPoint) / max(a.speed, 0.01)
        a.start = min(max(0, start), max(0, self.duration - 0.2))
        a.duration = min(max(0.2, duration), maxLen, max(0.2, self.duration - a.start))
        project.audio[i] = a
        if done {
            // a robo song moved: the project grid goes along (part of the same undo step)
            if a.isRobo { Self.syncGrid(&project, to: a) }
            if let s = audioSnapshot, s != project { pushUndo(s) }
            audioSnapshot = nil
            commit()
        }
    }

    /// The selected sound, as it is now.
    var selectedAudio: AudioItem? { selectedAudioIndex.map { project.audio[$0] } }

    /// The volume slider let go: whatever the sound has now becomes one undo step.
    func audioVolumeDone() {
        guard let v = selectedAudio?.volume else { audioSnapshot = nil; return }
        setAudioVolume(v, done: true)
    }

    func setAudioVolume(_ v: Double, done: Bool) {
        guard let i = selectedAudioIndex else { return }
        if audioSnapshot == nil { audioSnapshot = project }
        project.audio[i].volume = v
        if done {
            if let s = audioSnapshot, s != project { pushUndo(s) }
            audioSnapshot = nil
            commit()
        }
    }

    /// A sound cut in two at timeline time `t` (nil when either piece would be too short). The fades stay at
    /// the outer ends.
    static func audioHalves(_ x: AudioItem, at t: Double) -> (AudioItem, AudioItem)? {
        guard t > x.start + 0.1, t < x.end - 0.1 else { return nil }
        var a = x, b = x
        b.id = UUID()
        a.duration = t - x.start
        b.start = t
        b.duration = x.end - t
        b.inPoint = x.inPoint + (t - x.start) * x.speed
        a.fadeOut = nil
        b.fadeIn = nil
        return (a, b)
    }

    /// Splits the selected sound at the playhead; the second piece is selected.
    func splitAudio() {
        guard let i = selectedAudioIndex else { return }
        guard let (a, b) = Self.audioHalves(project.audio[i], at: onFrame(currentTime)) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        mutate { p in
            p.audio[i] = a
            p.audio.insert(b, at: i + 1)
        }
        selectedAudioID = b.id
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Fade in / out of the selected sound, in seconds (live while a slider moves; done = one undo step).
    func setAudioFade(in fin: Double? = nil, out fout: Double? = nil, done: Bool) {
        guard let i = selectedAudioIndex else { return }
        if audioSnapshot == nil { audioSnapshot = project }
        if let fin { project.audio[i].fadeIn = fin < 0.05 ? nil : fin }
        if let fout { project.audio[i].fadeOut = fout < 0.05 ? nil : fout }
        if done {
            if let s = audioSnapshot, s != project { pushUndo(s) }
            audioSnapshot = nil
            commit()
        }
    }

    /// Plays the selected sound faster or slower (pitch kept): the same stretch of the file, so it gets
    /// shorter or longer (never past the video's end or the file's end).
    func setAudioSpeed(_ v: Double) {
        guard let i = selectedAudioIndex else { return }
        let a = project.audio[i]
        guard abs(a.speed - v) > 0.001 else { return }
        let span = a.duration * a.speed
        let fileLeft = (a.sourceDuration - a.inPoint) / v
        let room = max(0.2, duration - a.start)
        mutate { p in
            p.audio[i].speed = v
            p.audio[i].duration = min(span / v, fileLeft, room)
        }
    }

    /// Fade in / out of the selected clip's sound (live while a slider moves; pair with volumeEditing).
    func setClipFade(in fin: Double? = nil, out fout: Double? = nil) {
        if let k = selectedStackIndex {
            if let fin { project.stacks[k].fadeIn = fin < 0.05 ? 0 : fin }
            if let fout { project.stacks[k].fadeOut = fout < 0.05 ? 0 : fout }
            return
        }
        guard let i = selectedIndex else { return }
        if let fin { project.clips[i].fadeIn = fin < 0.05 ? 0 : fin }
        if let fout { project.clips[i].fadeOut = fout < 0.05 ? 0 : fout }
    }

    /// Speech settings of the selected sound (the cleaned sound is made in the background).
    func setAudioSpeech(_ fx: SpeechFX) {
        guard let i = selectedAudioIndex else { return }
        let v: SpeechFX? = fx.isActive ? fx : nil
        guard project.audio[i].speech != v else { return }
        speechChange { mutate { $0.audio[i].speech = v } }
    }

    /// Making the reversed copy of a sound.
    @Published private(set) var reversingAudio = false

    /// Reverse for a sound: the same stretch of it plays backwards (a reversed copy of the file stands in), or
    /// forwards again. Its place, length, speed, fades and speech settings stay.
    func reverseAudio() {
        guard let i = selectedAudioIndex, !reversingAudio else { return }
        let a = project.audio[i]
        let span = a.duration * a.speed
        if let fwd = a.reverse {
            // the part that plays, mirrored back onto the forward file
            let back = a.sourceDuration - (a.inPoint + span)
            mutate { p in
                p.audio[i].file = fwd.file
                p.audio[i].sourceDuration = fwd.sourceDuration
                p.audio[i].inPoint = min(max(0, back), max(0, fwd.sourceDuration - span))
                p.audio[i].reverse = nil
            }
            return
        }
        pause()
        reversingAudio = true
        Task {
            defer { reversingAudio = false }
            do {
                let (file, length) = try await AudioReverser.reverse(a.file)
                guard let k = project.audio.firstIndex(where: { $0.id == a.id }) else { return }
                let cur = project.audio[k]
                let flipped = length - (cur.inPoint + cur.duration * cur.speed)
                mutate { p in
                    p.audio[k].reverse = AudioReverse(file: cur.file, sourceDuration: cur.sourceDuration)
                    p.audio[k].file = file
                    p.audio[k].sourceDuration = length
                    p.audio[k].inPoint = min(max(0, flipped), max(0, length - cur.duration * cur.speed))
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } catch {
                audioError = error.localizedDescription
            }
        }
    }

    func deleteAudio() {
        guard let i = selectedAudioIndex else { return }
        mutate { $0.audio.remove(at: i) }
        selectedAudioID = nil
    }

    func duplicateAudio() {
        guard let i = selectedAudioIndex else { return }
        var a = project.audio[i]
        a.id = UUID()
        a.start = min(a.end, max(0, duration - 0.2))
        mutate { $0.audio.insert(a, at: i + 1) }
        selectedAudioID = a.id
    }

    // MARK: Motion blur

    func setMotionBlur(_ v: Double) {
        if let k = selectedStackIndex {
            project.stacks[k].motionBlur = min(max(v, 0.01), 1)
            project.syncStackSpeeds()
            publishLook()
            return
        }
        editClip { $0.motionBlur = min(max(v, 0.01), 1) }
    }

    func setMotionBlurOn(_ on: Bool) {
        if let k = selectedStackIndex {
            guard project.stacks[k].motionBlurOn != on else { return }
            mutateLook { $0.stacks[k].motionBlurOn = on }
            return
        }
        guard let i = selectedIndex, project.clips[i].motionBlurOn != on else { return }
        mutateLook { $0.clips[i].motionBlurOn = on }
    }

    func setBlurDirection(_ d: BlurDirection) {
        if let k = selectedStackIndex {
            guard project.stacks[k].blurDirection != d else { return }
            mutateLook { $0.stacks[k].blurDirection = d }
            return
        }
        guard let i = selectedIndex, project.clips[i].blurDirection != d else { return }
        mutateLook { $0.clips[i].blurDirection = d }
    }

    /// What the Motion blur panel shows: the selected Stack's or clip's setting.
    var editedBlur: (on: Bool, amount: Double, direction: BlurDirection)? {
        if let st = selectedStack { return (st.motionBlurOn, st.motionBlur, st.blurDirection) }
        guard let i = selectedIndex else { return nil }
        let c = project.clips[i]
        return (c.motionBlurOn, c.motionBlur, c.blurDirection)
    }

    // MARK: Apply a panel's settings to other clips

    enum ApplyKind: String {
        case motionBlur, adjust, speed, volume, mask, overlayStyle, animation, speech
        case overlayAdjust, overlayMask, overlaySpeed, autoZoom
        /// Not a copy: picks the clips (and texts, pictures, videos over them) to put into a Stack.
        case stack
        /// Not a copy: picks what the Stack `source` holds, its clips and its layers (texts, pictures, videos over
        /// its clips). Clips and layers go in and out of a Stack only here (Krystof 2026-12-22).
        case stackLayers
        case crop
        /// Only the filter (and its strength and film effects), from the Filters panel.
        case filter, overlayFilter
        /// Not a copy: picks the clips the captions listen to.
        case captions
        /// Layers: their placement (move, scale, rotation, 3D) and its keyframes. Texts only: the font.
        case overlayTransform, textFont
        /// Texts only: the whole text look (font, colors, outline, shadow, box, size), not where it sits.
        case textStyle
        /// Sounds: Remove noise / Enhance voice; their fade in and fade out.
        case soundSpeech, soundFade
        /// The transition on a cut (look and length included): each picked clip gets it on the cut in front of it.
        case cut
        /// The clip's effect (Effects panel) with its settings; no effect takes it off.
        case fx
        /// The same for texts, pictures and videos (each layer that takes that effect, iOS 1.4.1).
        case overlayFX
        /// The crop of a picture or video layer, its keyframes too (iOS 1.4.1).
        case overlayCrop
        /// A clip's or a Stack's placement (move, scale, rotation, 3D), from the Transform panel (iOS 1.5 24).
        case transform
        /// Audio FX with Autotune: clips, Stacks and video layers; sounds (iOS 1.6).
        case audioFX, soundAudioFX

        var title: String {
            switch self {
            case .motionBlur: return "Motion blur"
            case .adjust: return "Adjust"
            case .speed: return "Speed"
            case .volume: return "Volume"
            case .mask: return "Mask"
            case .overlayStyle: return "Look of the overlay"
            case .animation: return "Transition"
            case .speech: return "Speech"
            case .captions: return "Captions"
            case .overlayAdjust: return "Adjust"
            case .overlayMask: return "Mask"
            case .overlaySpeed: return "Speed"
            case .autoZoom: return "AutoZoom"
            case .stack: return "Group settings"
            case .stackLayers: return "Group layers"
            case .crop, .overlayCrop: return "Crop"
            case .filter, .overlayFilter: return "Filters"
            case .overlayTransform: return "Transform"
            case .textFont: return "Font"
            case .textStyle: return "Style"
            case .soundSpeech: return "Speech"
            case .soundFade: return "Fades"
            case .cut: return "Transition"
            case .fx, .overlayFX: return "Effects"
            case .transform: return "Transform"
            case .audioFX, .soundAudioFX: return "Audio FX"
            }
        }
        /// Copies between overlays instead of clips.
        var forOverlays: Bool {
            [.overlayStyle, .overlayAdjust, .overlayMask, .overlaySpeed, .overlayFilter, .overlayTransform, .textFont, .textStyle,
             .overlayFX, .overlayCrop].contains(self)
        }
        /// Copies between sounds instead of clips.
        var forSounds: Bool { self == .soundSpeech || self == .soundFade || self == .soundAudioFX }
        /// Clips can be picked (tapped or painted across).
        var picksClips: Bool { (!forOverlays && !forSounds) || copyProp != nil }
        /// Texts, pictures and videos can be picked.
        var picksLayers: Bool { forOverlays || self == .stack || self == .stackLayers || copyProp != nil }
        /// Stacks can be picked (properties that go between item types, iOS 1.5 24).
        var picksStacks: Bool { copyProp != nil }
        /// Only texts take it (from a text).
        var textsOnly: Bool { self == .textFont || self == .textStyle }
        /// Changes clip lengths (captions and overlays follow, the video rebuilds). A transition does too: the clips
        /// overlap at the cut, so the video is built again with it (1.4.1: picked cuts showed it only in the timeline).
        var retimes: Bool { self == .speed || self == .speech || self == .cut }
        /// Built again after it is applied, so the player shows it on every clip at once (a crop makes a clip
        /// see-through outside it; 1.4.1, like the transitions).
        /// The sound (a clip's volume, a sound's fades or voice, a video layer's speed) is mixed when the video is
        /// built: those build again too (1.4.1: a volume, a full mute above all, given to other clips was saved but
        /// the preview still played the old one).
        var rebuilds: Bool {
            retimes || self == .crop || self == .overlayCrop || self == .volume || self == .overlaySpeed || self == .audioFX || forSounds
        }
    }

    struct PickSession: Equatable {
        var kind: ApplyKind
        var source: UUID
        var picked: Set<UUID>
    }

    /// Picking clips in the timeline to receive the settings of `source`.
    @Published private(set) var pick: PickSession?

    private func copy(_ kind: ApplyKind, from s: Clip, look: Look, to c: inout Clip) {
        switch kind {
        case .motionBlur:
            c.motionBlur = s.motionBlur
            c.motionBlurOn = s.motionBlurOn
            c.blurDirection = s.blurDirection
        case .adjust:
            c.hold(.adjust(AdjustLook(effects: look.effects, opacity: look.opacity)))
            c.filter = s.filter
        case .speed:
            c.speed = s.speed
            c.speedCurve = s.speedCurve
            c.pitchCorrect = s.pitchCorrect
            c.smoothSlowMo = s.smoothSlowMo
        case .volume:
            c.volume = s.volume
        case .mask:
            c.mask = s.mask
        case .animation:
            c.anim = s.anim
        case .speech:
            c.speech = SpeechFX.voiceCopy(s.speech, onto: c.speech)
        case .autoZoom:
            c.autoZoom = s.autoZoom
        case .crop:
            Self.copyCrop(from: s, to: &c)
        case .filter:
            c.filter = s.filter
        case .cut:
            c.cut = s.cut
        case .fx:
            c.fxs = s.fxs   // the whole stack, in its order (iOS 1.5 13)
        case .transform:
            // the placement as it is at the playhead, all the time
            c.hold(.move(look.transform))
        case .audioFX:
            c.audioFX = s.audioFX
            c.speech = SpeechFX.tuneCopy(s.speech, onto: c.speech)
        case .overlayStyle, .overlayAdjust, .overlayMask, .overlaySpeed, .overlayFilter, .captions, .stack, .stackLayers,
             .overlayTransform, .textFont, .textStyle, .soundSpeech, .soundFade, .overlayFX, .overlayCrop, .soundAudioFX:
            break
        }
    }

    /// Crop > Apply to: the whole crop (shape kind, edges, ellipse, curve, soft edge, mirror). A keyframed crop
    /// comes with its keyframes, put at the same part of each clip (a keyframe halfway through the source lands
    /// halfway through the target); the target's own crop and its keyframes are gone, its other keyframes stay.
    static func copyCrop(from s: Clip, to c: inout Clip) {
        c.crop = s.crop
        c.keyframes.drop(.crop)
        let srt = s.retime, crt = c.retime
        let sl = max(s.duration, 1e-6), cl = max(c.duration, 1e-6)
        for var k in s.keyframes.of(.crop).renewed {
            k.t = crt.source(atLocal: min(max(srt.local(atSource: k.t) / sl, 0), 1) * cl)
            c.keyframes.insert(k)
        }
    }

    /// The same for picture and video layers (keyframes at the same part of the layer).
    static func copyCrop(from s: Overlay, to o: inout Overlay) {
        o.crop = s.crop
        o.keyframes.drop(.crop)
        let sl = max(s.duration, 1e-6), ol = max(o.duration, 1e-6)
        for var k in s.keyframes.of(.crop).renewed {
            k.t = min(max(k.t / sl, 0), 1) * ol
            o.keyframes.insert(k)
        }
    }

    /// One overlay's settings to another: its Adjust effects, its cut-out (pictures and videos), its speed (videos,
    /// the length follows), or its look: text look (font, colors, size, box...), blend, opacity and "behind subject".
    private func copyOverlay(_ kind: ApplyKind, from s: Overlay, to o: inout Overlay, timeline: Double) {
        switch kind {
        case .overlayAdjust:
            o.effects = s.effects
            if o.takesFilter { o.filter = s.filter }
            return
        case .overlayFilter:
            if o.takesFilter { o.filter = s.filter }
            return
        case .overlayFX:
            // the whole stack; a text skips the effects it doesn't take (VHS, Dadcam), and a layer that takes none
            // of them stays as it was; no effect takes them off
            let fit = s.fxs.filter { $0.kind.fits(o) }
            guard s.fxs.isEmpty || !fit.isEmpty else { return }
            o.fxs = fit
            return
        case .overlayCrop:
            guard o.isMedia, s.isMedia else { return }
            Self.copyCrop(from: s, to: &o)
            return
        case .overlayMask:
            guard o.isMedia else { return }
            // custom picks belong to the picture they were painted on
            if s.mask?.kind.painted == true && s.mask?.picks != nil && s.kind.mediaFile != o.kind.mediaFile { return }
            o.mask = s.mask
            return
        case .overlaySpeed:
            guard o.kind.isVideo else { return }
            Self.setSpeed(&o, s.speed, timeline: timeline)
            return
        case .textStyle:
            guard o.isText, s.isText else { return }
            var st = s.style
            st.x = o.style.x
            st.y = o.style.y
            st.rotation = o.style.rotation
            let was = o.style.asText.motion
            o.style = st
            o.restyled(from: was)
            return
        case .textFont:
            guard o.isText, s.isText else { return }
            o.style.font = s.style.font
            o.style.fontName = s.style.fontName
            o.style.fontWeight = s.style.fontWeight
            // the Font tab also holds size and spacing
            o.style.size = s.style.size
            o.style.tracking = s.style.tracking
            o.style.lineSpacing = s.style.lineSpacing
            // and the second font and capitals
            o.style.mixFontName = s.style.mixFontName
            o.style.mixFontWeight = s.style.mixFontWeight
            o.style.caps = s.style.caps
            return
        case .overlayTransform:
            guard !o.isAdjustment else { return }
            // the placement as it is at the playhead; keyframed moves come along (same times from the layer's start,
            // keyframes of its own, inbox 2026-12-17). Its opacity and crop keep theirs.
            o.hold(.move(s.pose(at: overlaySourceTime(s)).transform))
            for k in s.keyframes.of(.move).renewed { o.keyframes.insert(k) }
            if s.isText, o.isText {
                o.style.x = s.style.x
                o.style.y = s.style.y
                o.style.rotation = s.style.rotation
            }
            return
        default:
            break
        }
        if case .text = s.kind, case .text = o.kind {
            var st = s.style
            st.x = o.style.x
            st.y = o.style.y
            st.rotation = o.style.rotation
            let was = o.style.asText.motion
            o.style = st
            o.restyled(from: was)
        }
        if !o.isAdjustment { o.blend = s.blend }
        o.hold(.adjust(AdjustLook(opacity: s.opacity)))
        if !o.isAdjustment { o.behindSubject = s.behindSubject }
        o.anim = o.isAdjustment ? s.anim.fadesOnly : s.anim
    }

    /// Timeline time to read a source layer's placement at: the playhead when it's on the layer, else its start.
    private func overlaySourceTime(_ o: Overlay) -> Double {
        currentTime >= o.start && currentTime < o.end ? currentTime : o.start
    }

    /// Who can take settings of this kind: clips, layers (texts only for the font) or sounds.
    /// What can be picked for it (`source`: the Stack, for Stack layers; the item whose settings go out, else).
    /// Only what really takes it: a text takes no filter, cut-out, crop or speed (iOS 1.4.1, the toast counts these).
    private func pickable(_ kind: ApplyKind, source: UUID? = nil) -> [UUID] {
        // a property that goes between item types (iOS 1.5 24): clips, layers and Stacks that can take it
        if let prop = kind.copyProp, let source, let src = CrossCopy.ref(source, in: project) {
            // a layer with a clip panel's property (AutoZoom, iOS 1.5 26): the other layers take it the cross way too
            let crossSame: Bool
            switch src {
            case .stack: crossSame = true
            case .overlay: crossSame = !kind.forOverlays
            case .clip: crossSame = false
            }
            let same: [UUID] = crossSame ? [] : sameTypePickable(kind, source: source)
            let cross = CrossCopy.takers(prop, from: source, in: project, at: currentTime)
                .filter { !$0.sameType(src) || crossSame }
                .map(\.id)
            return same + cross
        }
        return sameTypePickable(kind, source: source)
    }

    /// The same type as the source (the panels' own copies): clips, layers (texts only for the font) or sounds.
    private func sameTypePickable(_ kind: ApplyKind, source: UUID? = nil) -> [UUID] {
        if kind.forSounds { return project.audio.map(\.id) }
        if kind == .stackLayers {
            guard let st = project.stacks.first(where: { $0.id == source }) else { return [] }
            return project.overlays.filter { project.layerFits($0, in: st) }.map(\.id)
        }
        if kind == .stack { return project.footage.map(\.id) + project.overlays.map(\.id) }
        if kind == .cut { return project.clips.indices.dropFirst().filter { project.isCut($0 - 1) }.map { project.clips[$0].id } }
        if kind.forOverlays {
            let src = project.overlays.first { $0.id == source }
            return project.overlays.filter { o in
                switch kind {
                case .overlayFX: return src.map { s in s.fxs.isEmpty || s.fxs.contains { $0.kind.fits(o) } } ?? true
                case .overlayCrop: return o.isMedia
                case .overlayFilter: return o.takesFilter
                case .overlayMask:
                    guard o.isMedia else { return false }
                    // custom picks belong to the picture they were painted on
                    if let m = src?.mask, m.kind.painted, m.picks != nil { return o.kind.mediaFile == src?.kind.mediaFile }
                    return true
                case .overlaySpeed: return o.kind.isVideo
                case .overlayTransform: return !o.isAdjustment
                default: return kind.textsOnly ? o.isText : true
                }
            }.map(\.id)
        }
        if kind == .audioFX { return project.clips.filter { !$0.still }.map(\.id) }
        if kind == .mask, let s = project.clips.first(where: { $0.id == source }),
           let m = s.mask, m.kind.painted, m.picks != nil {
            // a painted cut-out only fits the same footage
            return project.footage.filter { $0.mediaFile == s.mediaFile }.map(\.id)
        }
        return project.footage.map(\.id)
    }

    /// What one "Apply to" did (iOS 1.4.1): how many of the targets really changed and how many could take it.
    struct ApplyOutcome: Equatable {
        var changed: Int
        var eligible: Int
    }

    /// The change one "Apply to" makes: the settings of `source` to each of `ids` that takes them.
    private func applyChange(_ kind: ApplyKind, from source: UUID, to ids: Set<UUID>) -> ((inout Project) -> Void)? {
        // between item types (iOS 1.5 24): the same type keeps its panel's own copy, the others take what they can
        if let prop = kind.copyProp, let src = CrossCopy.ref(source, in: project) {
            let all = Set(pickable(kind, source: source)).intersection(ids).subtracting([source])
            let mine: Set<UUID>
            switch src {
            case .clip: mine = Set(project.clips.map(\.id))
            case .overlay: mine = kind.forOverlays ? Set(project.overlays.map(\.id)) : []
            case .stack: mine = []
            }
            let same = all.intersection(mine), other = all.subtracting(mine)
            let sameChange: ((inout Project) -> Void)? = same.isEmpty ? nil : plainApplyChange(kind, from: source, to: same)
            let time = currentTime
            let before = project
            return { p in
                sameChange?(&p)
                // the source's property as it was (a same-type copy never changes the source)
                var probe = before
                let skipped = CrossCopy.copy(prop, from: source, to: other, in: &probe, at: time)
                for r in CrossCopy.all(in: probe) where other.contains(r.id) {
                    switch r {
                    case .clip(let id):
                        if let a = p.clips.firstIndex(where: { $0.id == id }), let b = probe.clips.first(where: { $0.id == id }) { p.clips[a] = b }
                    case .overlay(let id):
                        if let a = p.overlays.firstIndex(where: { $0.id == id }), let b = probe.overlays.first(where: { $0.id == id }) { p.overlays[a] = b }
                    case .stack(let id):
                        guard let a = p.stacks.firstIndex(where: { $0.id == id }), let b = probe.stacks.first(where: { $0.id == id }) else { continue }
                        p.stacks[a] = b
                        // a Stack's sound is its clips'
                        if prop == .audioFX { for i in p.clips.indices where b.clipIDs.contains(p.clips[i].id) { p.clips[i] = probe.clips[i] } }
                    }
                }
                if skipped > 0 { self.applySkipped = skipped }
            }
        }
        return plainApplyChange(kind, from: source, to: ids)
    }

    /// Effects left out by the last Apply to (they don't fit there), for its note.
    private var applySkipped = 0

    /// The same-type copy of each panel.
    private func plainApplyChange(_ kind: ApplyKind, from source: UUID, to ids: Set<UUID>) -> ((inout Project) -> Void)? {
        let targets = Set(sameTypePickable(kind, source: source)).intersection(ids).subtracting([source])
        if kind.forSounds {
            guard let s = project.audio.first(where: { $0.id == source }) else { return nil }
            return { p in
                for j in p.audio.indices where targets.contains(p.audio[j].id) {
                    switch kind {
                    case .soundFade:
                        // the same seconds (a short sound gets at most half its length each, as always)
                        p.audio[j].fadeIn = s.fadeIn
                        p.audio[j].fadeOut = s.fadeOut
                    case .soundAudioFX:
                        p.audio[j].audioFX = s.audioFX
                        p.audio[j].speech = SpeechFX.tuneCopy(s.speech, onto: p.audio[j].speech)
                    default:
                        p.audio[j].speech = SpeechFX.voiceCopy(s.speech, onto: p.audio[j].speech)
                    }
                }
            }
        }
        if kind.forOverlays {
            guard let s = project.overlays.first(where: { $0.id == source }) else { return nil }
            let total = duration
            return { p in
                for j in p.overlays.indices where targets.contains(p.overlays[j].id) {
                    self.copyOverlay(kind, from: s, to: &p.overlays[j], timeline: total)
                }
            }
        }
        guard let i = project.clips.firstIndex(where: { $0.id == source }) else { return nil }
        let s = project.clips[i]
        let look = sourceLook(i)
        return { p in
            for j in p.clips.indices where targets.contains(p.clips[j].id) {
                // the first clip has no cut in front of it
                if kind == .cut && j == 0 { continue }
                self.copy(kind, from: s, look: look, to: &p.clips[j])
            }
        }
    }

    /// The source clip's look where the playhead is (keyframed looks copy what you see now).
    private func sourceLook(_ i: Int) -> Look {
        let c = project.clips[i]
        guard !c.keyframes.isEmpty else { return c.staticLook }
        let local = min(max(currentTime - project.clipStarts[i], 0), c.duration)
        return c.look(atSource: c.retime.source(atLocal: local))
    }

    /// How many of `ids` came out different.
    nonisolated static func changedCount(_ kind: ApplyKind, before: Project, after: Project, ids: Set<UUID>) -> Int {
        func count<T: Identifiable & Equatable>(_ a: [T], _ b: [T]) -> Int where T.ID == UUID {
            var old: [UUID: T] = [:]
            for x in a where ids.contains(x.id) { old[x.id] = x }
            return b.filter { ids.contains($0.id) && old[$0.id] != $0 }.count
        }
        if kind.forSounds { return count(before.audio, after.audio) }
        if kind == .audioFX {
            // a Stack counts when one of its clips changed
            let clips = Dictionary(before.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let changed = Set(after.clips.filter { clips[$0.id] != $0 }.map(\.id))
            return count(before.clips, after.clips) + count(before.overlays, after.overlays)
                + after.stacks.filter { ids.contains($0.id) && !changed.isDisjoint(with: $0.clipIDs) }.count
        }
        // between item types: clips, layers and Stacks all count
        if kind.copyProp != nil {
            return count(before.clips, after.clips) + count(before.overlays, after.overlays) + count(before.stacks, after.stacks)
        }
        if kind.forOverlays { return count(before.overlays, after.overlays) }
        return count(before.clips, after.clips)
    }

    /// "Apply to" (All or the picked ones), one shared way for every panel (iOS 1.4.1, Krystof 2026-12-11: it said
    /// done when it wasn't, a full mute above all). The change is worked out first; only a real change is an undo
    /// step, and it is committed the way the panel's own edit is (the sound, the speed, a crop or a transition build
    /// the video again, the rest only redraw). The toast says how many really took it.
    @discardableResult
    private func runApply(_ kind: ApplyKind, from source: UUID, to ids: Set<UUID>) -> ApplyOutcome? {
        applySkipped = 0
        guard let change = applyChange(kind, from: source, to: ids) else { return nil }
        let targets = Set(pickable(kind, source: source)).intersection(ids).subtracting([source])
        var after = project
        change(&after)
        let skipped = applySkipped
        let out = ApplyOutcome(changed: Self.changedCount(kind, before: project, after: after, ids: targets),
                               eligible: targets.count)
        if out.changed > 0 {
            let done = after
            speechChange(kind == .speech || kind == .soundSpeech) {
                if kind.rebuilds { mutate { $0 = done } } else { mutateLook { $0 = done } }
            }
        }
        reportApply(kind, out, targets: targets, skipped: skipped)
        return out
    }

    private func reportApply(_ kind: ApplyKind, _ out: ApplyOutcome, targets: Set<UUID> = [], skipped: Int = 0) {
        if out.changed > 0 {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            // between item types: "items" when they are of more than one type
            let types = Set(targets.compactMap { CrossCopy.ref($0, in: project) }.map { r -> Int in
                switch r { case .clip: return 0; case .overlay: return 1; case .stack: return 2 }
            })
            let format = kind.forSounds ? "Applied to %lld sounds" : kind.textsOnly ? "Applied to %lld texts"
                : types.count > 1 ? "Applied to %lld items"
                : types == [2] ? "Applied to %lld groups"
                : types == [1] || (types.isEmpty && kind.forOverlays) ? "Applied to %lld overlays" : "Applied to %lld clips"
            var text = String(format: loc(format), out.changed)
            if skipped > 0 { text += ". " + loc("Effects that don't fit there were left out.") }
            showToast(text, seconds: skipped > 0 ? 3 : 2)
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showToast(loc(out.eligible > 0 ? "Nothing changed, they already have it" : "None of them can take it"), seconds: 2)
        }
    }

    @discardableResult
    func applyToAll(_ kind: ApplyKind) -> ApplyOutcome? {
        guard let id = applySource(kind) else { return nil }
        // All: every item of the source's own type (all clips, all layers, all Stacks); other types are picked
        let mine: Set<UUID>
        switch CrossCopy.ref(id, in: project) {
        case .stack?: mine = Set(project.stacks.map(\.id))
        case .overlay?:
            // an adjustment layer: all adjustment layers; a text, picture or video: all of those
            let adj = project.overlays.first { $0.id == id }?.isAdjustment ?? false
            mine = Set(project.overlays.filter { $0.isAdjustment == adj }.map(\.id))
        case .clip?: mine = Set(project.clips.map(\.id))
        case nil: mine = Set(project.audio.map(\.id))
        }
        return runApply(kind, from: id, to: Set(pickable(kind, source: id)).intersection(mine))
    }

    /// Whose settings go out: the selected sound, layer, Stack or clip.
    func applySource(_ kind: ApplyKind) -> UUID? {
        if kind.forSounds { return selectedAudioID }
        if kind.forOverlays { return selectedOverlayID }
        if let id = selectedOverlayID, kind.copyProp != nil { return id }
        if let id = selectedStackID, kind.copyProp != nil { return id }
        return selectedIndex.map { project.clips[$0].id }
    }

    /// How many items of the source's own type there are (the source included), for "All".
    func applySameTypeCount(_ kind: ApplyKind) -> Int {
        guard let id = applySource(kind) else { return 0 }
        switch CrossCopy.ref(id, in: project) {
        case .stack?: return project.stacks.count
        case .overlay?: return project.overlays.filter { $0.isAdjustment == project.overlays.first { $0.id == id }?.isAdjustment }.count
        case .clip?: return project.footage.count
        case nil: return project.audio.count
        }
    }

    /// How many items could take it (the source included), for the Apply to row.
    func applyTakersCount(_ kind: ApplyKind) -> Int {
        guard let id = applySource(kind) else { return 0 }
        return pickable(kind, source: id).filter { $0 != id }.count + 1
    }

    /// Close the panel and pick clips in the timeline.
    func startPick(_ kind: ApplyKind) {
        if kind == .cut {
            // the clip after the cut the panel is on carries its transition
            guard let k = transitionCut, k + 1 < project.clips.count else { return }
            pause()
            pick = PickSession(kind: kind, source: project.clips[k + 1].id, picked: [])
            return
        }
        guard let id = applySource(kind) else { return }
        pause()
        pick = PickSession(kind: kind, source: id, picked: [])
    }

    /// A hold that picked clips just let go: the tap its finger makes coming up doesn't toggle a clip again.
    private var pickTapsMutedUntil = Date.distantPast
    func mutePickTaps() { pickTapsMutedUntil = Date().addingTimeInterval(0.3) }

    func togglePick(_ id: UUID) {
        guard var p = pick, id != p.source, Date() >= pickTapsMutedUntil else { return }
        if p.kind == .stackLayers {
            toggleStackMember(id, in: &p)
            return
        }
        guard p.picked.contains(id) || pickable(p.kind, source: p.source).contains(id) else {
            // between item types: say why it doesn't take it (iOS 1.5 24)
            if p.kind.copyProp != nil {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                showNote(loc("This one can't take it."))
            }
            return
        }
        if p.picked.contains(id) { p.picked.remove(id) } else { p.picked.insert(id) }
        pick = p
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A Stack's Layers (iOS 1.5.2 33): a tap puts a clip or a layer in, or takes it out. A clip goes in with the
    /// clips between (a Stack holds neighbours) and leaves only from an end; a layer must sit over the clips.
    private func toggleStackMember(_ id: UUID, in p: inout PickSession) {
        func refuse(_ note: String) {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showNote(loc(note))
        }
        if project.clips.contains(where: { $0.id == id }) {
            if p.picked.contains(id) {
                guard canLeaveStack(id, picked: p.picked) else { return refuse("Only a clip at either end can leave the group.") }
                p.picked.remove(id)
            } else {
                p.picked.insert(id)
            }
            p.picked = stackPickTidied(p)
        } else if p.picked.contains(id) {
            p.picked.remove(id)
        } else {
            var q = p
            q.picked.insert(id)
            guard let (_, dropped) = stackAsPicked(p.source, q.picked), dropped == 0 else {
                return refuse("Only a layer over the group's clips can join it.")
            }
            p.picked.insert(id)
        }
        pick = p
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// The clips between the picked ones picked too, the layers no longer over the clips let go (with a note).
    private func stackPickTidied(_ p: PickSession, quiet: Bool = false) -> Set<UUID> {
        guard let (st, dropped) = stackAsPicked(p.source, p.picked) else { return p.picked }
        if dropped > 0 && !quiet { showNote(loc("Only a layer over the group's clips can join it.")) }
        return Set(st.clipIDs).union(st.layerIDs)
    }

    /// Drag selection across the timeline.
    func setPicked(_ ids: Set<UUID>) {
        guard var p = pick else { return }
        if p.kind == .stackLayers {
            // painting across the clips: the layers picked by tapping stay picked
            let clipIDs = Set(project.clips.map(\.id))
            p.picked = ids.intersection(clipIDs).union(p.picked.subtracting(clipIDs))
            p.picked = stackPickTidied(p)
        } else if p.kind == .stack {
            // painting across the clips: the layers picked by tapping stay picked
            let clipIDs = Set(project.clips.map(\.id))
            p.picked = ids.intersection(clipIDs).union(p.picked.subtracting(clipIDs))
        } else if p.kind == .cut {
            p.picked = ids.intersection(pickable(.cut)).subtracting([p.source])
        } else if p.kind.copyProp != nil {
            // painting across the clips: the layers and Stacks picked by tapping stay picked, only takers
            let clipIDs = Set(project.clips.map(\.id))
            let takers = Set(pickable(p.kind, source: p.source))
            p.picked = ids.intersection(clipIDs).intersection(takers).union(p.picked.subtracting(clipIDs)).subtracting([p.source])
        } else {
            p.picked = ids.subtracting([p.source])
        }
        pick = p
    }

    func pickAll() {
        guard var p = pick else { return }
        if p.kind == .stackLayers {
            // a Stack's Layers: its clips stay, every layer over them joins (a Stack of layers only: every layer
            // over its time, not every layer of the project)
            let clips = p.picked.intersection(Set(project.clips.map(\.id)))
            var all = p
            if clips.isEmpty, let st = project.stacks.first(where: { $0.id == p.source }) {
                all.picked = p.picked.union(project.overlays.filter { project.layerFits($0, in: st) }.map(\.id))
            } else {
                all.picked = clips.union(project.overlays.map(\.id))
            }
            p.picked = stackPickTidied(all, quiet: true)
            pick = p
            return
        }
        // a Stack: all the clips (layers are tapped in one by one); with one clip or none the layers too
        let clips = project.footage.map(\.id)
        let all = p.kind == .stack && clips.count > 1 ? clips : pickable(p.kind, source: p.source)
        p.picked = Set(all).subtracting([p.source])
        pick = p
    }

    /// The pick can be applied: a Stack needs two clips, or one clip and a layer (inbox 2026-11-29), a Stack's
    /// layers may be none (all taken out), the rest one.
    func pickIsEnough(_ p: PickSession) -> Bool {
        switch p.kind {
        case .stack:
            let clips = project.clips.filter { p.picked.contains($0.id) }.count
            let layers = project.overlays.filter { p.picked.contains($0.id) }.count
            // layers only (iOS 1.5 24): two or more
            return clips >= 2 || (clips == 1 && layers > 0) || (clips == 0 && layers >= 2)
        case .stackLayers:
            // a Stack's Layers: something must stay in it (Unstack takes it apart)
            return project.clips.contains { p.picked.contains($0.id) } || project.overlays.contains { p.picked.contains($0.id) }
        default: return p.picked.count >= 1
        }
    }

    func finishPick(apply ok: Bool) {
        guard let p = pick else { return }
        pick = nil
        if p.kind == .stack {
            if ok { stackClips(p.picked) }
            return
        }
        if p.kind == .stackLayers {
            if ok { setStackMembers(p.source, p.picked) }
            return
        }
        if p.kind == .captions {
            if ok { captionClips = p.picked.isEmpty ? nil : p.picked }
            openCaptions = true
            return
        }
        guard ok, !p.picked.isEmpty else { return }
        runApply(p.kind, from: p.source, to: p.picked)
    }

    // MARK: Overlays

    @Published var selectedOverlayID: UUID? {
        didSet {
            if maskPanelOpen && selectedOverlayID != oldValue { updateMaskOutline() }
            if maskPaint && selectedOverlayID != oldValue { maskPaint = false }
            if cropPanelOpen && selectedOverlayID != oldValue { updateFraming() }
        }
    }
    /// A text was just added: its panel opens with the keyboard up.
    var focusNewText = false
    @Published private(set) var overlayGuides: Set<Guide> = []
    private var overlayStart: ClipTransform?
    private var overlaySnapshot: Project?

    var selectedOverlayIndex: Int? { project.overlays.firstIndex { $0.id == selectedOverlayID } }

    func selectOverlay(_ id: UUID?) {
        // a layer of a closed Stack: the Stack is what gets picked (open it to edit the layer on its own)
        if let id, let st = project.stack(ofLayer: id), !st.open {
            selectedOverlayID = nil
            selectedClipID = nil
            captionsSelected = false
            selectedAudioID = nil
            selectStack(st.id)
            return
        }
        selectedOverlayID = id
        if id != nil { selectedClipID = nil; selectedStackID = nil; captionsSelected = false; selectedAudioID = nil }
        // put the playhead on it so you see what you edit
        if let i = selectedOverlayIndex {
            let o = project.overlays[i]
            if let t = Self.nearestEdge(currentTime, start: o.start, end: o.end, lead: 0.05) { pause(); scrub(to: t) }
        }
    }

    /// The start of the frame on screen at time t: an overlay starting there shows on the paused frame (starting a
    /// hair later, it only appeared one frame on).
    static func frameFloor(_ t: Double) -> Double { max(0, (t * fps + 1e-6).rounded(.down) / fps) }

    /// Where t lands on whole frames. A cut rarely falls on a whole frame, and the frame on screen right at the cut
    /// still belongs to the clip before it: a time on a cut goes to the first whole frame of the clip after it.
    /// Any other time goes to the frame on screen (`exactOnly`: left as it is).
    func onFrame(_ t: Double, exactOnly: Bool = false) -> Double {
        if t > 0, project.clipStarts.contains(where: { abs($0 - t) < 0.002 }) {
            return min((t * Self.fps - 1e-6).rounded(.up) / Self.fps, duration)
        }
        return exactOnly ? t : Self.frameFloor(t)
    }

    /// Where a new layer goes: at the playhead, as long as it likes but not past the end of the video. With the playhead
    /// on the very end it goes after everything and the video gets longer by it, and in an empty project it is the
    /// beginning (iOS 1.6 05).
    func newLayerPlace(at time: Double? = nil, length: Double) -> (start: Double, duration: Double) {
        let t = time ?? currentTime
        if duration <= 0 { return (0, length) }
        if t >= lastFrameTime - 1e-3 { return (duration, length) }
        let start = onFrame(min(t, max(0, duration - 0.5)))
        return (start, min(length, max(0.5, duration - start)))
    }

    /// Text overlay at the playhead (3 s). A pasted text comes in as it is, without opening the keyboard.
    func addText(_ text: String? = nil) {
        let at = newLayerPlace(length: Defaults.layerLength)
        var o = Overlay(kind: .text(text ?? loc("Text")), start: at.start, duration: at.duration)
        focusNewText = text == nil
        o.transform.y = -0.15
        mutateLook { p in
            var n = o
            p.placeNewOverlay(&n)
            p.overlays.append(n)
        }
        selectOverlay(o.id)
        openOverlayPanel = text == nil
    }

    /// A drawn GIF tapped in the library: it goes on the video in its default color. Without one yet nothing happens
    /// but the question for the color (returned), `gifColorPicked` does the rest (iOS 1.6 14).
    func gifTapped(_ sticker: Sticker, _ defaults: UserDefaults = .standard) -> GifColorAsk? {
        guard GifColors.picked(sticker, defaults) != nil else { return GifColorAsk(sticker: sticker, adds: true) }
        addSticker(sticker, defaults)
        return nil
    }

    /// The color picked in that window: the GIF's default from now on. GIFs already on the video keep theirs.
    func gifColorPicked(_ color: RGBA, _ ask: GifColorAsk, _ defaults: UserDefaults = .standard) {
        GifColors.pick(color, for: ask.sticker, defaults)
        if ask.adds { addSticker(ask.sticker, defaults) }
    }

    /// A Bombo sticker at the playhead (3 s) in its default color, a bit smaller than the canvas, selected (1.5).
    func addSticker(_ sticker: Sticker, _ defaults: UserDefaults = .standard) {
        let at = newLayerPlace(length: 3)
        let color = GifColors.color(of: sticker, defaults)
        var o = Overlay(kind: .sticker(sticker.id, color: color), start: at.start, duration: at.duration)
        o.aspect = 1
        o.transform.scale = 0.5
        mutateLook { p in
            var n = o
            p.placeNewOverlay(&n)
            p.overlays.append(n)
        }
        selectOverlay(o.id)
    }

    /// A layer of one color over the whole frame at the playhead, its Color panel open (iOS 1.6 10). The project's
    /// background stays as it is.
    func addSolid() {
        let at = newLayerPlace(length: Defaults.layerLength)
        let o = Overlay(kind: .sticker(Sticker.solid.id, color: .lime), start: at.start, duration: at.duration)
        mutateLook { p in
            var n = o
            p.placeNewOverlay(&n)
            p.overlays.append(n)
        }
        selectOverlay(o.id)
        overlayTab = OverlaySheet.Tab.style.rawValue
        openOverlayPanel = true
    }

    /// Adjustment layer at the playhead (Defaults.layerLength), on top of whatever it covers, panel open on Adjust.
    func addAdjustment() {
        guard duration > 0 else { return }   // nothing under it
        let start = onFrame(min(currentTime, max(0, duration - 0.5)))
        let o = Overlay(kind: .adjustment, start: start, duration: min(Defaults.layerLength, max(0.5, duration - start)))
        mutateLook { p in
            var n = o
            p.placeNewOverlay(&n)
            p.overlays.append(n)
        }
        selectOverlay(o.id)
    }

    /// Picture or video from Photos, placed at the playhead. `filter`: the conversion of a video shot in LOG.
    func addMediaOverlay(url: URL, isVideo: Bool, at time: Double? = nil, fitCanvas: Bool = false,
                         blend: BlendMode = .normal, asset: String? = nil, filter: LookFilter? = nil, gif tile: String? = nil) async {
        let when = time ?? currentTime
        var o: Overlay
        if isVideo {
            guard let info = try? await Media.probe(url), info.duration > 0.05 else { return }
            let at = newLayerPlace(at: when, length: info.duration)
            o = Overlay(kind: .video(file: url.lastPathComponent, sourceDuration: info.duration, inPoint: 0),
                        start: at.start, duration: min(info.duration, at.duration))
            if info.size.height > 0 { o.aspect = info.size.width / info.size.height }
            if fitCanvas { o.transform.scale = 1 / 0.7 }   // same size as a fitted clip
            o.blend = blend
            o.asset = asset
            o.filter = filter
            let new = o
            mutate { p in var n = new; p.placeNewOverlay(&n); p.overlays.append(n) }     // video needs its own track: rebuild
        } else if GifVideo.isAnimated(url) {
            // an animated GIF: a video layer repeating it (whole loops, see GifVideo)
            showNote(loc("Turning the GIF into a clip…"))
            let made = try? await GifVideo.make(from: url)
            hideNote()
            guard let gif = made, let info = try? await Media.probe(gif.url), info.duration > 0.05 else { return }
            let at = newLayerPlace(at: when, length: info.duration)
            o = Overlay(kind: .video(file: gif.url.lastPathComponent, sourceDuration: info.duration, inPoint: 0), start: at.start,
                        duration: GifLoop.startLength(loop: gif.loop, atLeast: min(Defaults.layerLength, at.duration), most: at.duration))
            o.loop = gif.loop
            o.gif = tile
            o.volume = 0
            if gif.size.height > 0 { o.aspect = gif.size.width / gif.size.height }
            o.blend = blend
            let new = o
            mutate { p in var n = new; p.placeNewOverlay(&n); p.overlays.append(n) }
        } else {
            guard let img = UIImage(contentsOfFile: url.path) else { return }
            let at = newLayerPlace(at: when, length: Defaults.layerLength)
            o = Overlay(kind: .image(file: url.lastPathComponent), start: at.start, duration: at.duration)
            if img.size.height > 0 { o.aspect = img.size.width / img.size.height }
            o.gif = tile
            o.asset = asset
            let new = o
            mutateLook { p in var n = new; p.placeNewOverlay(&n); p.overlays.append(n) }
        }
        selectOverlay(o.id)
    }

    @Published var openOverlayPanel = false

    /// Live change to the selected overlay (sliders, typing); pair with liveEditBegan / liveEditEnded.
    func editOverlay(_ change: (inout Overlay) -> Void) {
        guard let i = selectedOverlayIndex else { return }
        change(&project.overlays[i])
        publishLook()
    }

    /// One-step change with undo.
    func setOverlay(_ change: (inout Overlay) -> Void) {
        guard let i = selectedOverlayIndex else { return }
        let video = project.overlays[i].kind.isVideo
        let before = project.overlays[i]
        var o = before
        change(&o)
        guard o != before else { return }
        let timing = o.start != before.start || o.duration != before.duration || o.kind != before.kind
        if video && timing { mutate { $0.overlays[i] = o } } else { mutateLook { $0.overlays[i] = o } }
    }

    // MARK: Replace a GIF (iOS 1.6 10, see GifReplaceEdits.swift)

    /// The tile whose movie is being made.
    @Published var gifLoading: String?
    var gifTask: Task<Void, Never>?
    /// Movies made for tiles since the project was opened, by tile.
    var gifMovies: [String: GifPicture] = [:]
    /// The tries in the Replace panel: the layer before the first one, and how the project looked after the last. They
    /// are one undo step.
    private var gifTries: (before: Overlay, steps: Int, after: [Overlay])?

    func gifTriesEnded() { gifTries = nil }

    /// The layer as it was before the tries, while nothing else was changed (or undone) since the last one.
    func gifBefore(_ id: UUID) -> Overlay? {
        guard let t = gifTries, t.before.id == id, undoStack.count == t.steps, project.overlays == t.after else { return nil }
        return t.before
    }

    /// Another GIF in the layer (nil: the one from before the tries, and their undo step goes).
    func swapGif(_ id: UUID, to picture: GifPicture?, id tile: String) {
        guard let i = project.overlays.firstIndex(where: { $0.id == id }) else { return }
        let tried = gifBefore(id)
        let old = project.overlays[i]
        if let picture {
            if tried == nil { pushUndo(project) } else { redoStack.removeAll() }
            // always from the layer as it was, so a GIF in between loses nothing
            project.overlays[i] = (tried ?? old).showing(picture, id: tile, canvasAspect: project.canvas.aspect)
        } else {
            guard let tried else { return }
            project.overlays[i] = tried
            undoStack.removeLast()
        }
        // a movie needs its own track: the video is built again
        if old.kind.isVideo || project.overlays[i].kind.isVideo { commit() } else { commitLook() }
        gifTries = picture == nil ? nil : (tried ?? old, undoStack.count, project.overlays)
    }

    /// Opacity slider: the fixed value, or the keyframe at the playhead.
    func editOverlayOpacity(_ v: Double) {
        guard let i = selectedOverlayIndex else { return }
        let now = currentTime
        project.overlays[i].changePose(at: now) { _, op in op = v }
        publishLook()
    }

    var overlayKeyAtPlayhead: Int? {
        guard let i = selectedOverlayIndex else { return nil }
        return project.overlays[i].keyframe(keyGroup, at: currentTime - project.overlays[i].start)
    }

    /// Diamond with an overlay selected: add a keyframe here, or remove the one that is here (of the function being edited).
    func toggleOverlayKey() {
        guard let i = selectedOverlayIndex else { return }
        let o = project.overlays[i]
        pause()
        if currentTime < o.start || currentTime > o.end { scrub(to: o.start + min(0.01, o.duration / 2)) }
        if let k = overlayKeyAtPlayhead {
            mutateLook { $0.overlays[i].removeKeyframe(k) }
        } else {
            let g = keyGroup, s = o.keyTime(currentTime)
            mutateLook { $0.overlays[i].addKeyframe(g, at: s) }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    /// Held and dragged up or down in its lane: to another row, or a new one (see `Project.moveOverlay`).
    func moveOverlayRow(_ id: UUID, to row: Int) {
        guard let o = project.overlays.first(where: { $0.id == id }) else { return }
        if o.kind.isVideo { mutate { $0.moveOverlay(id, toRow: row) } } else { mutateLook { $0.moveOverlay(id, toRow: row) } }
        selectedOverlayID = id
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func deleteOverlay() {
        guard let i = selectedOverlayIndex else { return }
        let video = project.overlays[i].kind.isVideo
        if video { mutate { $0.overlays.remove(at: i) } } else { mutateLook { $0.overlays.remove(at: i) } }
        selectedOverlayID = nil
    }

    func duplicateOverlay() {
        guard let i = selectedOverlayIndex else { return }
        var o = project.overlays[i]
        o.id = UUID()
        o.keyframes = o.keyframes.renewed
        // exactly where the original is (same place, same time); it lands in its own row
        let video = o.kind.isVideo
        if video { mutate { $0.overlays.insert(o, at: i + 1) } } else { mutateLook { $0.overlays.insert(o, at: i + 1) } }
        selectedOverlayID = o.id
    }

    /// Drag on the timeline: move (both) or trim (one edge). Times in timeline seconds; live until `done`.
    private var overlayTimingSnapshot: Project?
    func overlayTiming(_ id: UUID, start: Double, duration: Double, done: Bool) {
        // the precise popup took this layer's trim over: the held edge does nothing more
        if let p = preciseTrim, p.layer, p.id == id { return }
        overlayTimingCore(id, start: start, duration: duration, done: done)
    }

    private func overlayTimingCore(_ id: UUID, start: Double, duration: Double, done: Bool) {
        guard let i = project.overlays.firstIndex(where: { $0.id == id }) else { return }
        if overlayTimingSnapshot == nil { overlayTimingSnapshot = project }
        var o = project.overlays[i]
        var d = max(0.2, duration)
        if let m = o.maxDuration { d = min(d, m) }
        // on a clip edge: exactly there (iOS 1.5.2 36), also a moved block's end; elsewhere whole frames, so a block
        // starting at the playhead shows on the frame there
        let before = overlayTimingSnapshot?.overlays.first(where: { $0.id == id })
        let moving = before.map { abs($0.duration - duration) < 1e-6 } ?? true
        // a text, picture, video or GIF may go in front of the first clip and past the last one, the video begins and
        // ends with it then (iOS 1.6 05, `Project.settleGaps` when the finger lets go); an adjustment layer stays inside
        let free = o.holdsVideo
        let lowest = free ? -Clip.gapLength : 0
        var s0 = TimelineSnap.place(start: free ? start : min(max(0, start), max(0, self.duration - 0.2)), length: moving ? duration : nil,
                                    clipEdges: clipEdgeTimes, kept: before?.start, fps: Self.fps, lowest: lowest)
        // a head trim keeps the end where it was
        if let snap = overlayTimingSnapshot?.overlays.first(where: { $0.id == id }), abs(start + duration - snap.end) < 0.02,
           abs(start - snap.start) > 1e-6 {
            if case .video(let file, let srcDur, let snapIn) = snap.kind {
                // a video keeps every frame on the moment it was on: trimming the head moves its in point along,
                // and it can reach back only as far as its footage goes
                if let rt = snap.curveRetime {
                    let off = rt.local(atSource: snapIn)
                    s0 = min(max(s0, snap.start - off), snap.end - 0.2)
                    o.kind = .video(file: file, sourceDuration: srcDur, inPoint: rt.source(atLocal: off + (s0 - snap.start)))
                } else {
                    let v = max(snap.speed, 0.05)
                    s0 = min(max(s0, snap.start - snapIn / v), snap.end - 0.2)
                    o.kind = .video(file: file, sourceDuration: srcDur, inPoint: max(0, snapIn + (s0 - snap.start) * v))
                }
            }
            d = max(0.2, snap.end - s0)
            if let m = o.maxDuration { d = min(d, m) }
        }
        o.duration = free ? d : min(d, max(0.2, self.duration - s0))
        o.start = s0
        // trimming the head keeps keyframes on the same moments; moving the whole block takes them along
        if let snap = overlayTimingSnapshot?.overlays.first(where: { $0.id == id }), !snap.keyframes.isEmpty {
            let headTrim = abs(o.start - snap.start) > 1e-6 && abs(o.end - snap.end) < 0.02
            o.keyframes = headTrim ? snap.keyframes.shifted(snap.start - o.start) : snap.keyframes
        }
        // and so do words with times of their own
        if o.isText, let snap = overlayTimingSnapshot?.overlays.first(where: { $0.id == id }), snap.textWords != nil {
            o.textWords = snap.textWords
            if abs(o.start - snap.start) > 1e-6 && abs(o.end - snap.end) < 0.02 { o.moveWords(by: o.start - snap.start) }
        }
        project.overlays[i] = o
        publishLook()
        if !done { showLayerEdge(o) }
        if done {
            let video = o.kind.isVideo
            if let s = overlayTimingSnapshot, s != project { pushUndo(s) }
            overlayTimingSnapshot = nil
            if video { commit() } else { commitLook() }
            // an edge trimmed out over the video's old start or end: the playhead goes to it now that it is there
            if let leading = edgeBeyond, let o = project.overlays.first(where: { $0.id == id }) {
                scrub(to: leading ? o.start : min(o.end, self.duration) - 0.001)
            }
            edgeBeyond = nil
        }
    }

    /// Empty places a dragged layer is about to open in front of the first clip and after the last one: shown on the
    /// main track while the finger is down.
    var openingGaps: [ClosedRange<Double>] {
        guard let base = clipLift?.base ?? overlayTimingSnapshot else { return [] }
        let id = clipLift?.overlayID ?? project.overlays.first { o in base.overlays.first { $0.id == o.id }.map { $0.start != o.start || $0.end != o.end } ?? false }?.id
        guard let o = project.overlays.first(where: { $0.id == id }), o.holdsVideo else { return [] }
        var out: [ClosedRange<Double>] = []
        if o.start < -Project.gapMin { out.append(o.start...0) }
        if o.end > duration + Project.gapMin { out.append(duration...o.end) }
        return out
    }

    /// Fingers on the preview move the selected overlay when the playhead is on it.
    private func overlayTransformBegan() -> Bool {
        guard let i = selectedOverlayIndex else { return false }
        let o = project.overlays[i]
        // no picture to move: fingers work the view as usual (a drawn area moves like a layer, iOS 1.5.2 28)
        guard !o.isAdjustment || o.hasDrawnArea else { return false }
        guard currentTime >= o.start - 0.01, currentTime < o.end + 0.01 else { return false }
        pause()
        overlayStart = OverlayStore.shared.shown(o, at: currentTime)
        overlaySnapshot = project
        overlayGuides = []
        movingTitle = true
        return true
    }

    /// A title moving into the area the picked app covers with its buttons and texts (when the layout is on).
    @Published private(set) var titleInDanger = false

    static func outsideSafeArea(center c: CGPoint, size: CGSize, rotation: Double, canvas: CGSize) -> Bool {
        let d = UserDefaults.standard
        guard d.bool(forKey: "safeZoneAlways"),
              let zone = SafeZone(rawValue: d.string(forKey: "safeZone") ?? "reels"), let r = zone.rect(in: canvas) else { return false }
        let co = CGFloat(abs(cos(rotation))), si = CGFloat(abs(sin(rotation)))
        let w: CGFloat = size.width * co + size.height * si
        let h: CGFloat = size.width * si + size.height * co
        let box = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
        return !r.insetBy(dx: -1, dy: -1).contains(box)
    }

    private func overlayTransformChanged(_ g: CGAffineTransform, canvas: CGSize) {
        guard let s0 = overlayStart, let i = selectedOverlayIndex, canvas.width > 0 else { return }
        let w = canvas.width, h = canvas.height
        let b0 = OverlayRenderer.shared.baseSize(project.overlays[i], canvas: canvas, canvasAspect: project.canvas.aspect, at: currentTime)
        // the anchor follows the fingers; scale and turn go around it
        var t = s0.moved(by: g, b0.width, b0.height, canvas: canvas)
        var guides = Set<Guide>()
        let quarter = Double.pi / 2
        let turns = (t.rotation / quarter).rounded()
        if abs(t.rotation - turns * quarter) < 5 * .pi / 180 { t.rotation = turns * quarter; guides.insert(.angle) }
        if abs(t.x * w) < 7 { t.x = 0; guides.insert(.centerX) }
        if abs(t.y * h) < 7 { t.y = 0; guides.insert(.centerY) }
        if abs(t.scale - 1) < 0.035 { t.scale = 1; guides.insert(.scale) }
        let base = OverlayRenderer.shared.baseSize(project.overlays[i], canvas: canvas, canvasAspect: project.canvas.aspect, at: currentTime)
        titleInDanger = Self.outsideSafeArea(center: CGPoint(x: w / 2 + t.x * w, y: h / 2 + t.y * h),
                                             size: CGSize(width: base.width * t.scale, height: base.height * t.scale),
                                             rotation: t.rotation, canvas: canvas)
        if !guides.subtracting(overlayGuides).isEmpty { UISelectionFeedbackGenerator().selectionChanged() }
        overlayGuides = guides
        let now = currentTime
        // pinned: what is dragged is where it shows; its own placement is that minus the point's motion
        let own = OverlayStore.shared.base(t, project.overlays[i], at: now)
        project.overlays[i].changePose(at: now) { tr, _ in tr = own }
        OverlayStore.shared.update(project)
        refreshFrame()
    }

    private func overlayTransformEnded() {
        titleInDanger = false
        overlayStart = nil
        overlayGuides = []
        movingTitle = false
        if let s = overlaySnapshot, s != project { pushUndo(s) }
        overlaySnapshot = nil
        commitLook()
    }

    // MARK: Titles on the preview (grabbed where you touch them, like CapCut)

    /// A title (overlay or captions) is being moved: the preview shows guides and the safe zone.
    @Published private(set) var movingTitle = false
    @Published private(set) var movingCaptions = false
    @Published var safeZoneFlash = false
    private var captionStart: CaptionStyle?

    enum PreviewHit { case overlay(UUID), captions }

    /// The overlay or captions under a point of the preview (canvas points), topmost first.
    func hit(_ p: CGPoint, canvas: CGSize) -> PreviewHit? {
        guard canvas.width > 0, !project.clips.isEmpty else { return nil }
        for o in project.overlays.reversed() where currentTime >= o.start - 0.01 && currentTime < o.end + 0.01 && !o.isAdjustment {
            let base = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: project.canvas.aspect, at: currentTime)
            let t = OverlayStore.shared.shown(o, at: currentTime)
            if ClipTransform.inside(p, t.corners(base.width, base.height, canvas: canvas), pad: 14) { return .overlay(o.id) }
        }
        if let b = captionBox(canvas: canvas), Self.inside(p, center: b.center, size: b.size, rotation: b.rotation) { return .captions }
        return nil
    }

    /// Where the caption on screen sits (canvas points).
    func captionBox(canvas: CGSize) -> (center: CGPoint, size: CGSize, rotation: Double)? {
        guard let caps = project.captions, let cue = caps.cue(at: currentTime),
              let img = CaptionRenderer.shared.textImage(cue.text, style: caps.style, canvas: canvas) else { return nil }
        let st = caps.style
        return (CGPoint(x: canvas.width / 2 + st.x * canvas.width, y: st.y * canvas.height), img.extent.size, st.rotation)
    }

    private static func inside(_ p: CGPoint, center c: CGPoint, size: CGSize, rotation: Double) -> Bool {
        let d = CGPoint(x: p.x - c.x, y: p.y - c.y).applying(CGAffineTransform(rotationAngle: -rotation))
        let pad: CGFloat = 14   // small titles stay easy to grab
        return abs(d.x) <= size.width / 2 + pad && abs(d.y) <= size.height / 2 + pad
    }

    /// Tap on the preview: the text selected in the timeline, tapped, opens with the keyboard up, ready to type.
    /// A text that isn't selected doesn't catch the tap (Krystof: it opened the editor when he only wanted to
    /// play); everything is chosen in the timeline, a tap anywhere else plays / pauses.
    func tapTitle(_ p: CGPoint, canvas: CGSize) -> Bool {
        guard let id = textHit(p, canvas: canvas), id == selectedOverlayID else { return false }
        // a text of a closed Stack is part of the Stack's picture (open the Stack to edit it)
        if let st = project.stack(ofLayer: id), !st.open { return false }
        pause()
        selectOverlay(id)
        focusNewText = true          // read when the panel opens
        editTextRequest += 1         // the panel is already open: it switches to Text and raises the keyboard
        openOverlayPanel = true
        UISelectionFeedbackGenerator().selectionChanged()
        return true
    }

    /// Asks an open text panel to show the Text tab with the keyboard up.
    @Published private(set) var editTextRequest = 0

    /// The topmost text overlay on screen under a point of the preview (canvas points).
    private func textHit(_ p: CGPoint, canvas: CGSize) -> UUID? {
        guard canvas.width > 0, !project.clips.isEmpty else { return nil }
        for o in project.overlays.reversed() where currentTime >= o.start - 0.01 && currentTime < o.end + 0.01 {
            guard case .text = o.kind else { continue }
            let pose = o.pose(at: currentTime)
            guard pose.opacity > 0.02 else { continue }
            let t = OverlayStore.shared.shown(o, at: currentTime)
            let base = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: project.canvas.aspect, at: currentTime)
            if ClipTransform.inside(p, t.corners(base.width, base.height, canvas: canvas), pad: 14) { return o.id }
        }
        return nil
    }

    func showSafeZoneForDemo() { safeZoneFlash = true }

    /// Shows the picked safe zone for a moment.
    func flashSafeZone() {
        safeZoneFlash = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            safeZoneFlash = false
        }
    }

    /// A finger on the captions in the preview while Layout is open (canvas points): true when it grabbed them.
    func captionDragBegan(at p: CGPoint, canvas: CGSize) -> Bool {
        guard captionLayoutOpen, let b = captionBox(canvas: canvas),
              Self.inside(p, center: b.center, size: b.size, rotation: b.rotation) else { return false }
        captionTransformBegan()
        return captionStart != nil
    }

    /// The finger moved this far (canvas points) since it grabbed the captions.
    func captionDragChanged(_ d: CGSize, canvas: CGSize) {
        captionMove = d
        applyCaptionGesture(canvas)
    }

    private var captionMove: CGSize = .zero
    private var captionScale: CGFloat = 1

    /// A second finger pinching while the captions are held: they grow or shrink (the same size as in Style >
    /// Font). False when the captions aren't held (the pinch zooms the view as usual).
    func captionPinchChanged(_ k: CGFloat, canvas: CGSize) -> Bool {
        guard captionStart != nil else { return false }
        captionScale = k
        applyCaptionGesture(canvas)
        return true
    }

    /// Move and size together: the captions' middle follows the finger, their size the pinch.
    private func applyCaptionGesture(_ canvas: CGSize) {
        guard let s0 = captionStart, canvas.width > 0 else { return }
        let c0 = CGPoint(x: canvas.width / 2 + s0.x * canvas.width, y: s0.y * canvas.height)
        let k = captionScale
        let g = CGAffineTransform(a: k, b: 0, c: 0, d: k,
                                  tx: c0.x * (1 - k) + captionMove.width, ty: c0.y * (1 - k) + captionMove.height)
        captionTransformChanged(g, canvas: canvas)
    }

    func captionDragEnded() {
        guard captionStart != nil else { return }
        captionTransformEnded()
    }

    private func captionTransformBegan() {
        guard let caps = project.captions else { return }
        captionMove = .zero
        captionScale = 1
        pause()
        captionStart = caps.style
        overlaySnapshot = project
        overlayGuides = []
        movingTitle = true
        movingCaptions = true
    }

    private func captionTransformChanged(_ g: CGAffineTransform, canvas: CGSize) {
        guard let s0 = captionStart, canvas.width > 0, project.captions != nil else { return }
        let w = canvas.width, h = canvas.height
        let c1 = CGPoint(x: w / 2 + s0.x * w, y: s0.y * h).applying(g)
        var st = s0
        st.x = (c1.x - w / 2) / w
        st.y = min(max(c1.y / h, 0.02), 0.98)
        st.size = min(max(s0.size * Double(hypot(g.a, g.b)), 0.02), 0.3)
        st.rotation = s0.rotation + Double(atan2(g.b, g.a))
        var guides = Set<Guide>()
        let quarter = Double.pi / 2
        let turns = (st.rotation / quarter).rounded()
        if abs(st.rotation - turns * quarter) < 5 * .pi / 180 { st.rotation = turns * quarter; guides.insert(.angle) }
        if abs(st.x * w) < 7 { st.x = 0; guides.insert(.centerX) }
        if abs((st.y - 0.5) * h) < 7 { st.y = 0.5; guides.insert(.centerY) }
        if let caps = project.captions, let cue = caps.cue(at: currentTime),
           let img = CaptionRenderer.shared.textImage(cue.text, style: st, canvas: canvas) {
            titleInDanger = Self.outsideSafeArea(center: CGPoint(x: w / 2 + st.x * w, y: st.y * h),
                                                 size: img.extent.size, rotation: st.rotation, canvas: canvas)
        }
        if !guides.subtracting(overlayGuides).isEmpty { UISelectionFeedbackGenerator().selectionChanged() }
        overlayGuides = guides
        project.captions?.style = st
        CaptionStore.shared.update(project.captionTracks)
        refreshFrame()
    }

    private func captionTransformEnded() {
        titleInDanger = false
        captionStart = nil
        overlayGuides = []
        movingTitle = false
        movingCaptions = false
        if let s = overlaySnapshot, s != project { pushUndo(s) }
        overlaySnapshot = nil
        commitLook()
    }

    // MARK: Move / scale / rotate on the preview

    private var lastGuides: Set<Guide> = []

    /// Fingers on the preview move only what is selected in the timeline: the selected overlay, the
    /// captions, or the selected clip (when the playhead is on it). Nothing selected: the clip at the playhead.
    func transformBegan(at p: CGPoint? = nil, canvas: CGSize = .zero) {
        if selectedOverlayID != nil { _ = overlayTransformBegan(); return }
        if selectedStackID != nil { stackTransformBegan(); return }
        if captionsSelected { captionTransformBegan(); return }
        if selectedIndex != nil && !playheadInSelected { return }
        guard !fullscreen, trim == nil, let found = project.clipIndex(at: currentTime),
              selectedIndex != nil || !project.clips[found.index].isGap else { return }
        // the selected clip wins at a cut between two clips
        let hit = selectedIndex.map { (index: $0, start: project.clipStarts[$0]) } ?? (index: found.index, start: found.start)
        pause()
        let c = project.clips[hit.index]
        selectedClipID = c.id
        liveGen += 1
        let src = c.retime.source(atLocal: currentTime - hit.start)
        let look = c.look(atSource: src)
        liveStart = look.transform
        lastGuides = []
        let keepFrame = live?.clipID == c.id ? live?.frame : nil
        live = LiveTransform(clipID: c.id, frame: keepFrame, t: look.transform, fill: c.fill,
                             aspect: c.aspect ?? project.canvas.aspect, flip: c.crop.flipScale)
        gestureSnapshot = project
        liveSource = src
        liveGrabber.grab(file: c.mediaFile, at: src) { [weak self] img in
            guard let self, self.live?.clipID == c.id else { return }
            self.live?.frame = EffectsRenderer.still(img, look.effects, c.filter, log: c.log)
        }
    }

    /// g = how the fingers moved the picture on screen since the gesture began (move + scale + turn
    /// around the fingers). The clip center follows g; scale and angle take g's scale and angle.
    func transformChanged(gesture g: CGAffineTransform, canvas: CGSize) {
        if overlayStart != nil { overlayTransformChanged(g, canvas: canvas); return }
        if stackStart != nil { stackTransformChanged(g, canvas: canvas); return }
        if captionStart != nil { captionTransformChanged(g, canvas: canvas); return }
        guard var l = live, l.active, let s0 = liveStart, canvas.width > 0, canvas.height > 0 else { return }
        let w = canvas.width, h = canvas.height
        let th: CGFloat = 7
        let A = project.canvas.aspect
        let base = Clip.baseFraction(aspect: l.aspect, fill: l.fill, canvasAspect: A)
        // the anchor follows the fingers; scale and turn go around it (the picture's middle by default)
        var t = s0.moved(by: g, base.width * w, base.height * h, canvas: canvas)
        var guides = Set<Guide>()

        // Rotation snaps to straight angles.
        let quarter = Double.pi / 2
        let turns = (t.rotation / quarter).rounded()
        if abs(t.rotation - turns * quarter) < 5 * .pi / 180 {
            t.rotation = turns * quarter
            guides.insert(.angle)
        }

        // Scale snaps to 100% and to the size where the clip exactly fills / fits the canvas.
        let other = Clip.baseFraction(aspect: l.aspect, fill: !l.fill, canvasAspect: A)
        let otherScale = other.width / max(base.width, 1e-6)
        for target in [1.0, otherScale] where abs(t.scale - target) < 0.035 * target {
            t.scale = target
            guides.insert(.scale)
        }

        // Position snaps: canvas center, and canvas edges when the clip is upright.
        if abs(t.x * w) < th { t.x = 0; guides.insert(.centerX) }
        if abs(t.y * h) < th { t.y = 0; guides.insert(.centerY) }
        if guides.contains(.angle) && !t.anchored {
            var bw = base.width * w * t.scale * t.stretchX, bh = base.height * h * t.scale * t.stretchY
            if Int(turns) % 2 != 0 { swap(&bw, &bh) }
            if !guides.contains(.centerX) {
                let left = w / 2 + t.x * w - bw / 2
                if abs(left) < th { t.x = (bw / 2 - w / 2) / w; guides.insert(.left) }
                else if abs(left + bw - w) < th { t.x = (w / 2 - bw / 2) / w; guides.insert(.right) }
            }
            if !guides.contains(.centerY) {
                let top = h / 2 + t.y * h - bh / 2
                if abs(top) < th { t.y = (bh / 2 - h / 2) / h; guides.insert(.top) }
                else if abs(top + bh - h) < th { t.y = (h / 2 - bh / 2) / h; guides.insert(.bottom) }
            }
        }

        if !guides.subtracting(lastGuides).isEmpty { UISelectionFeedbackGenerator().selectionChanged() }
        lastGuides = guides
        l.t = t
        l.guides = guides
        live = l
        // the real render follows the fingers too (exact, with effects, stabilization and tracking)
        if let i = project.clips.firstIndex(where: { $0.id == l.clipID }), let s = liveSource {
            project.clips[i].editLook(at: s) { $0.transform = t }
            LookStore.shared.patch(project.clips[i])
            refreshFrame()
        }
    }

    func transformEnded() {
        if overlayStart != nil { overlayTransformEnded(); return }
        if stackStart != nil { stackTransformEnded(); return }
        if captionStart != nil { captionTransformEnded(); return }
        guard var l = live, l.active else { return }
        liveStart = nil
        l.active = false
        l.guides = []
        live = l
        let before = gestureSnapshot
        gestureSnapshot = nil
        liveSource = nil
        guard let b = before, b != project else {
            live = nil
            return
        }
        clearLiveGen = liveGen
        pushUndo(b)
        commitLook()
    }

    /// The transform currently shown for a clip (live while dragging, keyframed or stored otherwise).
    func shownTransform(_ c: Clip) -> ClipTransform {
        if let l = live, l.clipID == c.id { return l.t }
        guard let i = project.clips.firstIndex(where: { $0.id == c.id }) else { return c.transform }
        return lookAtPlayhead(i).transform
    }
}

/// Thread-safe cancel flag handed to background analysis.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

// MARK: Overlays get clip tools: speed (videos) and cut-out (pictures and videos), custom masks painted on the preview

extension EditorModel {
    /// A video overlay at a new speed: the same footage plays, so its length (and its keyframes) follow.
    static func setSpeed(_ o: inout Overlay, _ v: Double, timeline: Double) {
        guard o.kind.isVideo else { return }
        let v = min(max(v, 0.1), 10)
        if o.isCurved {
            // a constant speed replaces the curve: the footage it plays now stays, at the new speed
            if case .video(let f, let d, let inPoint) = o.kind {
                let full = o.sourceTime(at: o.end) - inPoint
                o.speedCurve = nil; o.curveIn = nil; o.curveSpan = nil
                o.kind = .video(file: f, sourceDuration: d, inPoint: inPoint)
                o.speed = max(full / max(o.duration, 0.01), 0.05)
            }
        }
        guard abs(o.speed - v) > 1e-6 else { return }
        let ratio = o.speed / v
        o.speed = v
        let len = min(o.duration * ratio, o.maxDuration ?? .infinity, max(0.2, timeline - o.start))
        o.duration = max(0.2, len)
        let d = o.duration
        o.keyframes = o.keyframes.map { var k = $0; k.t = min(k.t * ratio, d); return k }
    }

    func setOverlaySpeed(_ v: Double) {
        guard let i = selectedOverlayIndex, project.overlays[i].kind.isVideo else { return }
        var o = project.overlays[i]
        Self.setSpeed(&o, v, timeline: duration)
        guard o != project.overlays[i] else { return }
        mutate { $0.overlays[i] = o }
    }

    /// Cut-out of the selected picture / video overlay (nil: off). Custom starts painting right away.
    func setOverlayMask(_ kind: SubjectMask.Kind?) {
        guard let i = selectedOverlayIndex, project.overlays[i].isMedia else { return }
        guard let kind else {
            maskPaint = false
            mutateLook { $0.overlays[i].mask = nil }
            return
        }
        mutateLook { p in
            var m = p.overlays[i].mask ?? SubjectMask(kind: kind)
            m.kind = kind
            m.feather = p.overlays[i].mask?.feather ?? 0
            p.overlays[i].mask = m
        }
        maskOutlineHidden = false
        if kind == .custom { startPaint() }
        if kind == .magic { magicStart() }
    }

    /// Clip mask kind from the Mask panel (custom starts painting right away).
    func setClipMask(_ kind: SubjectMask.Kind?) {
        if let k = selectedStackIndex {
            guard let kind else { mutateLook { $0.stacks[k].mask = nil }; return }
            mutateLook { p in
                var n = p.stacks[k].mask ?? SubjectMask()
                n.kind = kind
                p.stacks[k].mask = n
            }
            maskOutlineHidden = false
            return
        }
        guard let i = selectedIndex else { return }
        guard let kind else {
            maskPaint = false
            mutateLook { $0.clips[i].mask = nil }
            return
        }
        mutateLook { p in
            var n = p.clips[i].mask ?? SubjectMask()
            n.kind = kind
            p.clips[i].mask = n
        }
        maskOutlineHidden = false
        if kind == .custom { startPaint() }
        if kind == .magic { magicStart() }
    }

    /// The mask the Mask panel works on: the selected overlay's, or the selected clip's.
    var editedMask: SubjectMask? {
        if let oi = selectedOverlayIndex { return project.overlays[oi].mask }
        if let st = selectedStack { return st.mask }
        if let i = selectedIndex { return project.clips[i].mask }
        return nil
    }

    /// Live change to the edited mask (sliders); pair with liveEditBegan / liveEditEnded.
    func editMask(_ change: (inout SubjectMask) -> Void) {
        if let oi = selectedOverlayIndex {
            guard var m = project.overlays[oi].mask else { return }
            change(&m)
            project.overlays[oi].mask = m
            publishLook()
            return
        }
        if let k = selectedStackIndex {
            guard var m = project.stacks[k].mask else { return }
            change(&m)
            project.stacks[k].mask = m
            publishLook()
            return
        }
        guard let i = selectedIndex, var m = project.clips[i].mask else { return }
        change(&m)
        project.clips[i].mask = m
        publishLook()
    }

    /// One-step change to the edited mask.
    func setMask(_ change: @escaping (inout SubjectMask) -> Void) {
        if let oi = selectedOverlayIndex {
            guard project.overlays[oi].mask != nil else { return }
            mutateLook { p in if var m = p.overlays[oi].mask { change(&m); p.overlays[oi].mask = m } }
            return
        }
        if let k = selectedStackIndex {
            guard project.stacks[k].mask != nil else { return }
            mutateLook { p in if var m = p.stacks[k].mask { change(&m); p.stacks[k].mask = m } }
            return
        }
        guard let i = selectedIndex, project.clips[i].mask != nil else { return }
        mutateLook { p in if var m = p.clips[i].mask { change(&m); p.clips[i].mask = m } }
    }

    // MARK: Painting a custom mask

    /// Source seconds of the frame being painted on (clip, video overlay; 0 for a picture).
    var paintSourceTime: Double? {
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            return o.kind.isVideo ? o.sourceTime(at: min(max(currentTime, o.start), o.end - 0.001)) : 0
        }
        if let i = selectedIndex { return sourceTime(i) }
        return nil
    }

    /// Normalized points on the painted picture (upright source, top-left origin) to preview canvas points.
    func paintTransform(canvas: CGSize) -> CGAffineTransform? {
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            let base = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: project.canvas.aspect, at: currentTime)
            let t = OverlayStore.shared.shown(o, at: currentTime)
            let bw = base.width, bh = base.height
            guard bw * t.scale > 1, bh * t.scale > 1 else { return nil }
            // strokes stay on the raw footage (like on a clip); the layer shows it reframed by its tracking
            return OverlayStore.shared.reframeUnit(o, at: currentTime)
                .concatenating(CGAffineTransform(translationX: -0.5, y: -0.5))
                .concatenating(CGAffineTransform(scaleX: bw, y: bh))
                .concatenating(t.onCanvas(bw, bh, canvas: canvas))
        }
        guard let i = selectedIndex else { return nil }
        return sourceToCanvas(i, canvas: canvas)
    }

    /// Paint on the preview: the playhead goes onto what is being masked, fingers paint instead of scrubbing.
    func startPaint() {
        pause()
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            if currentTime < o.start || currentTime >= o.end { scrub(to: o.start + min(0.05, o.duration / 2)) }
        } else if let i = selectedIndex, !playheadInSelected {
            scrub(to: project.clipStarts[i] + 0.01)
        }
        maskOutlineHidden = false
        maskPaint = true
    }

    /// The strokes to draw on the preview (only on the frame they were painted on).
    var visibleStrokes: [MaskStroke] {
        guard let picks = editedMask?.picks, let s = paintSourceTime, abs(picks.anchor - s) < 0.03 else { return [] }
        return picks.strokes
    }

    /// A finished stroke, in preview canvas points. Painting on another frame than before starts over there.
    func addStroke(_ points: [CGPoint], canvas: CGSize) {
        guard let m = paintTransform(canvas: canvas), let s = paintSourceTime, !points.isEmpty else { return }
        let inv = m.inverted()
        var flat: [Double] = []
        var last: CGPoint?
        for p in points {
            let q = p.applying(inv)
            guard q.x > -0.02, q.x < 1.02, q.y > -0.02, q.y < 1.02 else { continue }
            let c = CGPoint(x: min(max(q.x, 0), 1), y: min(max(q.y, 0), 1))
            if let l = last, hypot(c.x - l.x, c.y - l.y) < 0.012 { continue }
            flat += [(Double(c.x) * 10000).rounded() / 10000, (Double(c.y) * 10000).rounded() / 10000]
            last = c
        }
        guard !flat.isEmpty else { return }
        if flat.count > 160 {
            // long scribbles: every other point is plenty
            flat = stride(from: 0, to: flat.count - 1, by: 4).flatMap { [flat[$0], flat[$0 + 1]] }
        }
        let stroke = MaskStroke(add: paintAdds, xy: flat)
        setMask { mask in
            var picks = mask.picks ?? MaskPicks(anchor: s)
            if abs(picks.anchor - s) > 0.02 { picks = MaskPicks(anchor: s) }
            picks.strokes.append(stroke)
            picks.samples = []
            mask.picks = picks
            if mask.kind != .magic { mask.kind = .custom }
        }
        UISelectionFeedbackGenerator().selectionChanged()
        if editedMask?.kind == .magic { refreshMagicPrompt() }
    }

    func clearStrokes() {
        setMask { $0.picks = nil; $0.magic = nil }
    }

    /// The edited mask needs following through moving footage (a clip that isn't a still, or a video overlay).
    var maskMoves: Bool {
        if let oi = selectedOverlayIndex { return project.overlays[oi].kind.isVideo }
        if let i = selectedIndex { return !project.clips[i].still }
        return false
    }

    /// Done painting: on moving footage the picks are followed through it.
    func finishPaint() {
        maskPaint = false
        guard editedMask?.kind != .magic else { return }   // Magic Mask: analyzed when asked (Analyze clip)
        guard maskMoves, let picks = editedMask?.picks, !picks.isEmpty, !picks.followed else { return }
        followPicks()
    }

    /// Follows the painted objects through the clip (or the video overlay), like tracking does.
    func followPicks() {
        guard analysis == nil, let mask = editedMask, mask.kind == .custom, let picks = mask.picks, !picks.isEmpty else { return }
        let file: String, t0: Double, t1: Double
        let overlayID = selectedOverlayID, clipID = selectedClipID
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            guard case .video(let f, let srcDur, let inPoint) = o.kind else { return }
            file = f
            t0 = inPoint
            t1 = min(srcDur, o.isCurved ? o.sourceTime(at: o.end) : inPoint + o.duration * o.speed)
        } else if let i = selectedIndex {
            let c = project.clips[i]
            guard !c.still else { return }
            file = c.mediaFile
            t0 = c.inPoint
            t1 = c.outPoint
        } else {
            return
        }
        pause()
        analysis = AnalysisState(title: "Following your picks", progress: 0)
        analysisTask = Task {
            let flag = CancelFlag()
            await withTaskCancellationHandler {
                do {
                    let samples = try await Task.detached(priority: .userInitiated) {
                        try await Analyzer.followPicks(file: file, from: t0, to: t1, picks: picks, progress: { f in
                            Task { @MainActor in self.analysis?.progress = f }
                        }, isCancelled: { flag.isSet })
                    }.value
                    // only if the strokes are still the ones that were followed
                    let apply: (inout SubjectMask?) -> Void = { m in
                        guard var mm = m, mm.picks?.strokes == picks.strokes, mm.picks?.anchor == picks.anchor else { return }
                        mm.picks?.samples = samples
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

// MARK: Timeline lanes: snapping, scrolling at the screen edges, captions moved and trimmed in the timeline

extension EditorModel {
    enum SnapKind { case overlay, audio, caption }

    /// Edges a block can snap to: the playhead, the start and end, every clip's edges, and the edges of every other
    /// block on the timeline: texts, pictures, videos, sounds and caption lines all snap to each other (a text used
    /// to snap only to texts and clips, never to the caption it goes with). Clip edges are marked: they pull harder
    /// (iOS 1.5.2 36), and the playhead resting on the first frame after a cut stands for the cut itself.
    func snapTargets(_ kind: SnapKind, excluding id: UUID?) -> [TimelineSnap.Target] {
        let clipEdges = clipEdgeTimes
        let head = TimelineSnap.playhead(currentTime, clipEdges: clipEdges, fps: Self.fps)
        var t: [TimelineSnap.Target] = [.init(t: head, clip: head != currentTime, at: currentTime), .init(t: 0, clip: true), .init(t: duration, clip: true)]
        t += clipEdges.map { .init(t: $0, clip: true) }
        var other = beatTimes(excluding: kind == .audio ? id : nil)
        for o in project.overlays where o.id != id { other.append(o.start); other.append(o.end) }
        for a in project.audio where a.id != id { other.append(a.start); other.append(a.end) }
        for caps in project.captionTracks { for c in caps.cues where c.id != id { other.append(c.start); other.append(c.end) } }
        t += other.map { .init(t: $0, clip: false) }
        return t
    }

    /// Every clip edge (where each clip starts and ends), exactly.
    var clipEdgeTimes: [Double] { TimelineSnap.clipEdges(starts: project.clipStarts, durations: project.clips.map(\.duration)) }

    var snapReach: Double { TimelineSnap.reachPoints / Double(max(pxPerSec, 1)) }
    /// Clip edges and cuts: a trim toward one stops on it, a bit more movement takes it past.
    var clipSnapReach: Double { TimelineSnap.clipReachPoints / Double(max(pxPerSec, 1)) }
    /// A GIF's loop ends pull a little harder than other edges.
    private var loopReach: Double { 14 / Double(max(pxPerSec, 1)) }

    /// What snaps to the beat: the project's own BPM grid when it's on (it wins over the beats found in music, see
    /// decisions 2026-12-02), otherwise the beats of every sound with Beats on (a sound being moved doesn't snap
    /// to its own).
    func beatTimes(excluding id: UUID? = nil) -> [Double] {
        if let g = project.tempo, g.on { return g.times(from: 0, to: project.contentEnd + g.beat * Double(g.beatsPerBar)) }
        return project.audio.filter { $0.id != id }.flatMap(\.timelineBeats)
    }

    /// Beats on the selected sound: its beats are found (once, then kept) and marked on it; clip edges, cuts,
    /// texts and other sounds snap to them. Again: off.
    func toggleBeats() {
        guard let i = selectedAudioIndex else { return }
        setBeats(project.audio[i].beatsOn != true)
    }

    /// The Beats panel: marks on (found if needed) or off for the selected sound.
    func setBeats(_ on: Bool) {
        guard let i = selectedAudioIndex, (project.audio[i].beatsOn == true) != on else { return }
        mutateLook { $0.audio[i].beatsOn = on ? true : nil }
        guard on else { return }
        let file = project.audio[i].file
        if let b = BeatCache.shared.beats(file) {
            beatsFound(b, file: file)
        } else {
            showNote(loc("Finding the beats…"))
            Task { [weak self] in
                while BeatCache.shared.reading.contains(file) { try? await Task.sleep(for: .milliseconds(150)) }
                self?.beatsFound(BeatCache.shared.known(file) ?? [], file: file)
            }
        }
    }

    /// Which beats the selected sound marks (1/1 to 1/16); picking one turns Beats on.
    func setBeatNote(_ note: Int) {
        guard let i = selectedAudioIndex else { return }
        if (project.audio[i].beatNote ?? 4) != note {
            mutateLook { $0.audio[i].beatNote = note == 4 ? nil : note }
            UISelectionFeedbackGenerator().selectionChanged()
        }
        setBeats(true)
    }

    private func beatsFound(_ beats: [Double], file: String) {
        guard project.audio.contains(where: { $0.file == file && $0.beatsOn == true }) else { return }
        if beats.count < 4 {
            showNote(loc("No steady beat found in this sound."))
        } else {
            let bpm = beats.count > 1 ? 60 * Double(beats.count - 1) / max(beats.last! - beats.first!, 0.01) : 0
            showNote(String(format: loc("Beats marked (%d BPM). Cuts, texts and sounds snap to them."), Int(bpm.rounded())))
        }
        objectWillChange.send()
    }

    /// A clip edge (trim) or a cut (roll) at `t`: the nearest playhead / block edge within reach, if any.
    func clipEdgeSnap(_ t: Double, skipPlayhead: Bool = false) -> Double? {
        var edges: [Double] = skipPlayhead ? [] : [currentTime]
        edges += beatTimes()
        for o in project.overlays { edges.append(o.start); edges.append(o.end) }
        for a in project.audio { edges.append(a.start); edges.append(a.end) }
        for caps in project.captionTracks { for c in caps.cues { edges.append(c.start); edges.append(c.end) } }
        guard let e = edges.min(by: { abs($0 - t) < abs($1 - t) }), abs(e - t) < snapReach else { return nil }
        return e
    }

    /// A layer moved out over the video's start or end: held there first, then on past it (iOS 1.6 05).
    func pastEnds(start: Double, length: Double) -> Double {
        TimelineSnap.past(start: start, length: length, end: duration, hold: endHold)
    }

    /// The same for one edge being trimmed.
    func pastEnds(_ t: Double) -> Double { TimelineSnap.past(t, end: duration, hold: endHold) }

    private var endHold: Double { TimelineSnap.holdPoints / Double(max(pxPerSec, 1)) }

    func setSnap(_ t: Double?, clip: Bool = false) {
        if let t, snapTime.map({ abs($0 - t) > 1e-6 }) ?? true {
            // onto a clip edge: a light tap you feel, so you know the layer sits exactly on it
            if clip { UIImpactFeedbackGenerator(style: .light).impactOccurred() } else { UISelectionFeedbackGenerator().selectionChanged() }
        }
        if snapTime != t { snapTime = t }
    }

    /// A block being moved to start at `start`: its start or its end lands on the nearest edge within reach
    /// (exactly on it: a clip edge stays a clip edge, see `TimelineSnap`).
    func snapMove(start: Double, length: Double, _ kind: SnapKind, id: UUID) -> Double {
        let hit = TimelineSnap.move(start: start, length: length, snapTargets(kind, excluding: id),
                                    reach: snapReach, clipReach: clipSnapReach)
        setSnap(hit?.at.t, clip: hit?.at.clip ?? false)
        return hit?.start ?? start
    }

    /// One edge being trimmed to `t`: onto the nearest edge within reach (clip edges hold it from further away).
    func snapEdge(_ t: Double, _ kind: SnapKind, id: UUID) -> Double {
        // a GIF layer: its own loop ends come first (where they were when the drag began)
        if kind == .overlay, let o = (overlayTimingSnapshot ?? project).overlays.first(where: { $0.id == id }),
           let l = o.gifLoop,
           let e = GifLoop.snap(t, origin: o.footageOrigin, loop: l, rate: o.speed, reach: loopReach) {
            setSnap(e)
            return e
        }
        if let e = TimelineSnap.nearest(t, snapTargets(kind, excluding: id), reach: snapReach, clipReach: clipSnapReach) {
            setSnap(e.t, clip: e.clip)
            return e.t
        }
        setSnap(nil)
        return t
    }

    func laneDragBegan(_ x: CGFloat) {
        pause()
        laneAuto = 0
        laneFinger = x
    }

    func laneDragMoved(_ x: CGFloat) { if laneFinger != nil { laneFinger = x } }

    func laneDragEnded() {
        laneFinger = nil
        setSnap(nil)
    }

    // MARK: Captions in the timeline

    /// A caption line moved (same length) or trimmed (one edge), live until `done`. It stays between its neighbours,
    /// and its words go along, so the edit holds when the captions are cut again.
    func cueTiming(track k: Int, _ id: UUID, start: Double, end: Double, done: Bool) {
        guard project.captionTracks.indices.contains(k),
              let i = project.captionTracks[k].cues.firstIndex(where: { $0.id == id }) else { return }
        if cueSnapshot == nil { cueSnapshot = project }
        var caps = project.captionTracks[k]
        let old = caps.cues[i]
        let room = caps.room
        let lo = i > 0 ? caps.cues[i - 1].end + room : 0
        let hi = i + 1 < caps.cues.count ? caps.cues[i + 1].start - room : max(duration, old.end)
        let len = old.end - old.start
        let least = min(Captions.leastCue, len)
        var s = start, e = end
        if abs((end - start) - len) < 1e-6 {
            s = min(max(lo, s), max(lo, hi - len))
            e = s + len
        } else {
            s = min(max(lo, s), old.end - least)
            e = max(min(hi, e), s + least)
        }
        if abs(s - old.start) > 1e-6 || abs(e - old.end) > 1e-6 {
            let f = (e - s) / max(len, 1e-6)
            func map(_ t: Double) -> Double { s + (t - old.start) * f }
            var n = old
            n.start = s
            n.end = e
            n.words = old.words.map { w in var q = w; q.start = map(w.start); q.end = map(w.end); q.big = nil; return q }
            caps.cues[i] = n
            project.captionTracks[k] = caps
            publishLook()
        }
        if done {
            if let snap = cueSnapshot, snap != project { pushUndo(snap) }
            cueSnapshot = nil
            commitLook()
        }
    }

    /// A caption line dragged up into the layers: a copy of it as a text, with the captions' look, where it was
    /// dropped (the caption itself stays).
    func cueToText(track k: Int, _ id: UUID, at start: Double) {
        guard project.captionTracks.indices.contains(k),
              let cue = project.captionTracks[k].cues.first(where: { $0.id == id }) else { return }
        let st = project.captionTracks[k].style
        let len = cue.end - cue.start
        let s0 = onFrame(min(max(0, start), max(0, duration - 0.2)))
        var o = Overlay(kind: .text(cue.text), start: s0, duration: max(0.2, min(len, duration - s0)))
        // it keeps its animation, with every word when it was said
        var style = st
        style.motion = TextMotion(anim: st.anim)
        style.anim = .none
        style.maxWords = nil
        style.punctuation = true
        style.lines = max(style.lines, cue.text.split(separator: "\n").count, 3)
        style.maxChars = max(style.maxChars, 60)
        style.x = 0
        style.y = 0.5
        style.rotation = 0
        o.style = style
        if cue.words.count == TextPlan.words(cue.text).count, !cue.words.isEmpty {
            var own = TextWords()
            own.starts = cue.words.map { max(0, $0.start - cue.start) }
            own.length = len
            if cue.words.contains(where: { $0.big != nil }) { own.big = cue.words.map(\.big) }
            o.textWords = own
        }
        o.transform.x = st.x
        o.transform.y = st.y - 0.5
        o.transform.rotation = st.rotation
        mutateLook { p in
            var n = o
            p.placeNewOverlay(&n)
            p.overlays.append(n)
            // the line it came from is switched off, so the words don't show twice (one undo step with the text)
            if let j = p.captionTracks[k].cues.firstIndex(where: { $0.id == id }) { p.captionTracks[k].cues[j].disabled = true }
        }
        captionsSelected = false
        selectOverlay(o.id)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

// MARK: Easing between keyframes, AutoZoom

extension EditorModel {
    // Keyframes belong to one function each (iOS 1.6 11): the diamond, the arrows, Easing and the values that show lime
    // are about the function whose panel is open. Without a panel that is Transform, like the fingers on the preview.

    /// The function being edited.
    var keyGroup: KeyGroup {
        var g = easingGroup ?? (cropPanelOpen ? .crop : opacityPanelOpen || blendTabOpen ? .adjust : .move)
        // a layer that has no such thing (an adjustment layer without a drawn area can't be moved)
        if let oi = selectedOverlayIndex, !project.overlays[oi].canKey(g) { g = project.overlays[oi].restGroup }
        return g
    }

    /// The keyframes of what is selected.
    var selectedKeyframes: [Keyframe] {
        if let oi = selectedOverlayIndex { return project.overlays[oi].keyframes }
        if let k = selectedStackIndex { return project.stacks[k].keyframes }
        return selectedIndex.map { project.clips[$0].keyframes } ?? []
    }

    /// The selection's own time under the playhead (what its keyframes count in).
    private var selectedKeyTime: Double {
        if let oi = selectedOverlayIndex { return currentTime - project.overlays[oi].start }
        if let k = selectedStackIndex { return stackLocal(k) }
        return selectedIndex.map(sourceTime) ?? 0
    }

    /// Index of the keyframe under the playhead, in `selectedKeyframes`.
    private var keyAtPlayhead: Int? {
        if selectedOverlayIndex != nil { return overlayKeyAtPlayhead }
        if let k = selectedStackIndex { return stackKeyAtPlayhead(k) }
        return selectedIndex.flatMap { keyframeAtPlayhead($0) }
    }

    /// The keyframe whose easing the Easing panel edits (the ease runs from it to the next one of its function): the
    /// keyframe under the playhead, or the one the playhead is moving away from.
    private var easeKey: Keyframe? {
        let keys = selectedKeyframes.of(keyGroup)
        guard keys.count >= 2 else { return nil }
        let last = keys.count - 2
        if let k = keyAtPlayhead, let j = keys.firstIndex(where: { $0.id == selectedKeyframes[k].id }) { return keys[min(j, last)] }
        let s = selectedKeyTime
        return keys[min(max(keys.lastIndex { $0.t <= s } ?? 0, 0), last)]
    }

    /// Two or more keyframes of the function being edited: there is something to ease.
    var canEase: Bool { easeKey != nil }

    /// The easing the panel shows.
    var currentEase: (ease: Ease, dir: EaseDir)? { easeKey.map { ($0.ease, $0.easeDir ?? .both) } }

    /// The easing from the current keyframe to the next (or between all keyframes of the function).
    func setEasing(_ e: Ease, _ dir: EaseDir, all: Bool = false) {
        guard let key = easeKey else { return }
        func ease(_ keys: inout [Keyframe]) {
            for j in keys.indices where keys[j].group == key.group && (all || keys[j].id == key.id) {
                keys[j].setEase(e, dir)
            }
        }
        mutateLook { p in
            if let oi = selectedOverlayIndex { ease(&p.overlays[oi].keyframes) }
            else if let s = selectedStackIndex { ease(&p.stacks[s].keyframes) }
            else if let i = selectedIndex { ease(&p.clips[i].keyframes) }
        }
    }

    /// Previous / next keyframe of what is selected.
    func stepAnyKeyframe(_ dir: Int) { stepKeyframe(dir) }

    // MARK: Keyframe bar above a panel

    /// What is selected takes keyframes (a clip, a Stack or an overlay).
    var keysSelection: Bool {
        selectedStackIndex != nil || selectedOverlayIndex != nil || selectedIndex != nil
    }

    /// A keyframe of what is selected sits under the playhead (of the function being edited).
    var keyHere: Bool { keyAtPlayhead != nil }

    func toggleAnyKeyframe() {
        if selectedOverlayIndex != nil { toggleOverlayKey() } else { toggleKeyframe() }
    }

    /// There is a keyframe of the selection before (dir < 0) or after (dir > 0) the playhead.
    func canStepKey(_ dir: Int) -> Bool {
        let times = selectedKeyframeTimes(keyGroup)
        return dir > 0 ? times.contains { $0 > currentTime + 0.03 } : times.contains { $0 < currentTime - 0.03 }
    }

    /// The playhead is on a keyframe and `p` is animated by the keyframes: its value changes from one keyframe to
    /// another (with a single keyframe, when that keyframe holds it away from neutral, ready for the next one).
    /// Shown as a lime value and slider handle. Overlays key only their opacity (their effects are whole-layer).
    func isKeyed(_ p: LookParam) -> Bool {
        if selectedOverlayIndex != nil, p != .opacity { return false }
        let here: Int?
        if let oi = selectedOverlayIndex { here = project.overlays[oi].keyframe(.adjust, at: selectedKeyTime) }
        else if let k = selectedStackIndex { here = stackKeyAtPlayhead(k, .adjust) }
        else { here = selectedIndex.flatMap { keyframeAtPlayhead($0, .adjust) } }
        guard let here else { return false }
        func value(_ k: Keyframe) -> Double { k.adjust.map { p.get(Look(opacity: $0.opacity, effects: $0.effects)) } ?? p.neutral }
        let now = value(selectedKeyframes[here]), all = selectedKeyframes.of(.adjust).map(value)
        if all.count == 1 { return abs(now - p.neutral) > 0.0005 }
        return all.contains { abs($0 - now) > 0.0005 }
    }

    // MARK: AutoZoom

    func setAutoZoom(_ z: AutoZoom?) {
        if let oi = autoZoomLayerIndex {
            guard project.overlays[oi].autoZoom != z else { return }
            mutateLook { $0.overlays[oi].autoZoom = z }
            return
        }
        if let k = selectedStackIndex {
            guard project.stacks[k].autoZoom != z else { return }
            mutateLook { $0.stacks[k].autoZoom = z }
            return
        }
        guard let i = selectedIndex, project.clips[i].autoZoom != z else { return }
        mutateLook { $0.clips[i].autoZoom = z }
    }

    /// AutoZoom panel: the framing being set, the first frame's (false) or the last frame's (true). The playhead
    /// sits on that frame, so the preview shows the picture that framing is for.
    func selectAutoZoomFraming(end: Bool) {
        autoZoomEditsEnd = end
        guard let (a, b) = autoZoomSpan else { return }
        pause()
        scrub(to: end ? max(a, b - 1.0 / 30) : a + 0.001)
    }

    /// The framing being set, changed live (dragging on the preview, a slider); pair with liveEditBegan / liveEditEnded.
    func editAutoZoomFraming(_ change: (inout AutoZoom.Framing) -> Void) {
        let end = autoZoomEditsEnd
        editAutoZoom { z in if end { change(&z.end) } else { change(&z.start) } }
    }

    /// Live change while a slider moves; pair with liveEditBegan / liveEditEnded.
    func editAutoZoom(_ change: (inout AutoZoom) -> Void) {
        if let oi = autoZoomLayerIndex {
            guard var z = project.overlays[oi].autoZoom else { return }
            change(&z)
            project.overlays[oi].autoZoom = z
            publishLook()
            return
        }
        if let k = selectedStackIndex, var z = project.stacks[k].autoZoom {
            change(&z)
            project.stacks[k].autoZoom = z
            publishLook()
            return
        }
        guard let i = selectedIndex, var z = project.clips[i].autoZoom else { return }
        change(&z)
        project.clips[i].autoZoom = z
        publishLook()
    }
}

// MARK: AutoZoom framing, Slip, Stacks

extension EditorModel {
    func updateFraming() {
        let target = selectedStackID ?? selectedClipID
        // a layer's AutoZoom (iOS 1.5 26): its framings show on the layer as placed
        let zoomTarget = autoZoomLayerIndex.map { project.overlays[$0].id } ?? target
        let id = autoZoomPanelOpen && !isPlaying ? zoomTarget : nil
        let crop = cropPanelOpen ? (target ?? selectedOverlayID) : nil
        guard LookStore.shared.framingClip != id || LookStore.shared.cropEditClip != crop else { return }
        LookStore.shared.framingClip = id
        LookStore.shared.cropEditClip = crop
        refreshFrame()
    }

    // MARK: Crop

    func setCrop(_ c: CropRect?) {
        storeCrop((c?.isEmpty ?? true) ? nil : c)
    }

    /// A shape change in the Crop panel (tab, invert, reset of one shape): kept as it is, so a curve with no
    /// points yet stays a curve and the other shapes keep their settings. One undo step.
    func setCropShape(_ c: CropRect) {
        storeCrop(c == CropRect() ? nil : c)
    }

    /// Mirror (Transform panel): for the whole clip, layer or Stack. It is stored with the crop, so the crop's keyframes
    /// all turn with it, and none is added (the Transform panel never touches another function's keyframes).
    func setMirror(x: Bool, y: Bool) {
        func turn<T: Keyframed>(_ v: inout T) {
            var c = v.crop ?? CropRect()
            (c.flipX, c.flipY) = (x, y)
            v.crop = c == CropRect() ? nil : c
            for k in v.keyframes.indices {
                guard var c = v.keyframes[k].crop else { continue }
                (c.flipX, c.flipY) = (x, y)
                v.keyframes[k].crop = c
            }
        }
        mutateLook { p in
            if let oi = selectedOverlayIndex {
                if p.overlays[oi].isMedia { turn(&p.overlays[oi]) }
            } else if let k = selectedStackIndex {
                turn(&p.stacks[k])
            } else if let i = selectedIndex {
                turn(&p.clips[i])
            }
        }
    }

    private func storeCrop(_ v: CropRect?) {
        if let oi = selectedOverlayIndex {
            guard project.overlays[oi].isMedia else { return }
            let now = currentTime
            if !project.overlays[oi].keyframes.has(.crop) {
                guard project.overlays[oi].crop != v else { return }
                mutateLook { $0.overlays[oi].crop = v }
            } else {
                // with crop keyframes it belongs to the one at the playhead (iOS 1.4.1)
                guard project.overlays[oi].crop(at: now) != v else { return }
                mutateLook { $0.overlays[oi].set(.crop(v ?? CropRect()), at: $0.overlays[oi].keyTime(now)) }
            }
            return
        }
        if let k = selectedStackIndex {
            let here = stackLocal(k)
            if !project.stacks[k].keyframes.has(.crop) {
                guard project.stacks[k].crop != v else { return }
                mutateLook { $0.stacks[k].crop = v }
            } else {
                guard project.stacks[k].crop(at: here) != v else { return }
                mutateLook { $0.stacks[k].editCrop(at: here) { $0 = v ?? CropRect() } }
            }
            return
        }
        guard let i = selectedIndex else { return }
        let s = sourceTime(i)
        if !project.clips[i].keyframes.has(.crop) {
            guard project.clips[i].crop != v else { return }
            mutateLook { $0.clips[i].crop = v }
        } else {
            // with crop keyframes it belongs to the one at the playhead, so it can change over time
            guard project.clips[i].crop(atSource: s) != v else { return }
            mutateLook { $0.clips[i].editCrop(atSource: s) { $0 = v ?? CropRect() } }
        }
    }

    /// Live change (dragging an edge, a slider); pair with liveEditBegan / liveEditEnded.
    func editCrop(_ change: (inout CropRect) -> Void) {
        if let oi = selectedOverlayIndex {
            guard project.overlays[oi].isMedia else { return }
            project.overlays[oi].editCrop(at: project.overlays[oi].keyTime(currentTime), change)
            publishLook()
            return
        }
        if let k = selectedStackIndex {
            project.stacks[k].editCrop(at: stackLocal(k), change)
            publishLook()
            return
        }
        guard let i = selectedIndex else { return }
        project.clips[i].editCrop(atSource: sourceTime(i), change)
        publishLook()
    }

    /// Whose crop is being edited (nil: nothing's).
    var selectedForCrop: UUID? { selectedOverlayID ?? selectedStackID ?? selectedClipID }

    /// A shape or a point of the drawn mask added or deleted, on all keyframes of the mask, and the shapes that cross
    /// merged (`aspect`: the picture's width / height). One undo step.
    func editCurve(_ e: CurveEdit, aspect: Double) {
        cropStep { v, t in
            // a stroke that went past its beginning, or a shape closed over itself, is cleaned up too
            var new: Int?
            switch e {
            case .add: new = v.shapes(at: t).count
            case .close(let s): new = s
            default: break
            }
            v.editCurve(at: t, e)
            v.mergeCurve(aspect: aspect, clean: new)
        }
    }

    /// A point or a shape was dragged into another one (still inside the live edit, so it is the same undo step).
    func mergeCurve(aspect: Double) {
        func merged<T: Keyframed>(_ v: inout T) { v.mergeCurve(aspect: aspect) }
        if let oi = selectedOverlayIndex {
            merged(&project.overlays[oi])
        } else if let k = selectedStackIndex {
            merged(&project.stacks[k])
        } else if let i = selectedIndex {
            merged(&project.clips[i])
        }
    }

    /// Reset of the drawn mask: it starts over, on all its keyframes. One undo step.
    func resetCurve() {
        cropStep { v, t in v.clearCurve(at: t) }
    }

    private func cropStep(_ change: (inout any Keyframed, Double) -> Void) {
        func changed<T: Keyframed>(_ v: T, _ t: Double) -> T? {
            var n: any Keyframed = v
            change(&n, t)
            guard let n = n as? T, n.crop != v.crop || n.keyframes != v.keyframes else { return nil }
            return n
        }
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            if o.isMedia, let n = changed(o, o.keyTime(currentTime)) { mutateLook { $0.overlays[oi] = n } }
        } else if let k = selectedStackIndex {
            if let n = changed(project.stacks[k], stackLocal(k)) { mutateLook { $0.stacks[k] = n } }
        } else if let i = selectedIndex {
            if let n = changed(project.clips[i], sourceTime(i)) { mutateLook { $0.clips[i] = n } }
        }
    }

    // MARK: Slip

    /// Room to slip: footage before or after the part that plays.
    var canSlip: Bool {
        if let i = selectedAudioIndex { return Self.canSlip(project.audio[i]) }
        if let o = selectedOverlayIndex { return Self.canSlip(project.overlays[o]) }
        guard let i = selectedIndex else { return false }
        let c = project.clips[i]
        return !c.still && c.sourceDuration - (c.outPoint - c.inPoint) > 0.05
    }

    /// A sound with more of its file before or after the part that plays.
    static func canSlip(_ a: AudioItem) -> Bool { a.sourceDuration - a.duration * a.speed > 0.05 }

    /// A video layer with more of its file before or after the part that plays (not on a speed curve).
    static func canSlip(_ o: Overlay) -> Bool {
        guard case .video(_, let srcDur, _) = o.kind, o.curveRetime == nil else { return false }
        return srcDur - o.duration * o.speed > 0.05
    }

    func startSlip() {
        if let i = selectedAudioIndex {
            let a = project.audio[i]
            guard Self.canSlip(a) else { return }
            pause()
            slipSnapshot = project
            slip = SlipState(id: a.id, dragFrom: a.inPoint, audio: true)
            return
        }
        if let i = selectedOverlayIndex {
            let o = project.overlays[i]
            guard Self.canSlip(o), case .video(_, _, let inPoint) = o.kind else { return }
            pause()
            slipSnapshot = project
            slip = SlipState(id: o.id, dragFrom: inPoint, layer: true)
            slipView = SlipView()
            grabSlip(o)
            return
        }
        guard let i = selectedIndex, canSlip else { return }
        pause()
        let c = project.clips[i]
        slipSnapshot = project
        slip = SlipState(id: c.id, dragFrom: c.inPoint)
        slipView = SlipView()
        grabSlip(c)
    }

    /// The finger moved `dx` points along the timeline since this drag began (dragging left brings later footage
    /// into the clip, like pulling the film through); `done` = finger lifted.
    func slipDrag(_ dx: CGFloat, done: Bool) {
        if slip?.audio == true { slipAudio(dx, done: done); return }
        if slip?.layer == true { slipLayer(dx, done: done); return }
        guard var st = slip, let i = project.clips.firstIndex(where: { $0.id == st.id }),
              let c0 = slipSnapshot?.clips.first(where: { $0.id == st.id }) else { return }
        let len = c0.outPoint - c0.inPoint
        let ratio = len / max(c0.duration, 1e-6)              // source seconds per timeline second
        let want = st.dragFrom - Double(dx / max(pxPerSec, 1)) * ratio
        let newIn = min(max(0, want), c0.sourceDuration - len)
        let limit = want < 0 || want > c0.sourceDuration - len
        if limit && !st.atLimit { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
        st.atLimit = limit
        var c = project.clips[i]
        let shift = newIn - c0.inPoint
        c.inPoint = newIn
        c.outPoint = newIn + len
        if c0.hasCurve && c0.sticksCurve { c.speedCurve = c.stuckCurve(from: c0) }
        // keyframes stay where they are in the clip (they are kept in source time)
        c.keyframes = c0.keyframes.shifted(shift)
        project.clips[i] = c
        publishLook()
        slipView?.delta = shift
        grabSlip(c)
        if done { st.dragFrom = newIn }
        slip = st
    }

    /// Slip on a sound: its file slides under the block (same place, same length), the waveform shows the new part.
    private func slipAudio(_ dx: CGFloat, done: Bool) {
        guard var st = slip, let i = project.audio.firstIndex(where: { $0.id == st.id }),
              let a0 = slipSnapshot?.audio.first(where: { $0.id == st.id }) else { return }
        let span = a0.duration * a0.speed
        let want = st.dragFrom - Double(dx / max(pxPerSec, 1)) * a0.speed
        let most = max(0, a0.sourceDuration - span)
        let newIn = min(max(0, want), most)
        let limit = want < 0 || want > most
        if limit && !st.atLimit { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
        st.atLimit = limit
        project.audio[i].inPoint = newIn
        // a robo song: the project grid slides with the song (bar lines stay on its bars)
        if project.audio[i].isRobo { Self.syncGrid(&project, to: project.audio[i]) }
        if done { st.dragFrom = newIn }
        slip = st
    }

    /// Slip on a video layer: its file slides under the block (same place, same length, keyframes stay on the
    /// block); the preview shows the new first and last frame, the video is rebuilt on ✓.
    private func slipLayer(_ dx: CGFloat, done: Bool) {
        guard var st = slip, let i = project.overlays.firstIndex(where: { $0.id == st.id }),
              let o0 = slipSnapshot?.overlays.first(where: { $0.id == st.id }),
              case .video(let file, let srcDur, let in0) = o0.kind else { return }
        let span = o0.duration * o0.speed
        let want = st.dragFrom - Double(dx / max(pxPerSec, 1)) * o0.speed
        let most = max(0, srcDur - span)
        let newIn = min(max(0, want), most)
        let limit = want < 0 || want > most
        if limit && !st.atLimit { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
        st.atLimit = limit
        project.overlays[i].kind = .video(file: file, sourceDuration: srcDur, inPoint: newIn)
        slipView?.delta = newIn - in0
        grabSlip(project.overlays[i])
        if done { st.dragFrom = newIn }
        slip = st
    }

    private func grabSlip(_ o: Overlay) {
        guard case .video(let file, _, let inPoint) = o.kind else { return }
        let end = inPoint + o.duration * o.speed
        slipFirst.grab(file: file, at: inPoint) { [weak self] img in self?.slipView?.first = img }
        slipLast.grab(file: file, at: max(inPoint, end - 0.04)) { [weak self] img in self?.slipView?.last = img }
    }

    private func grabSlip(_ c: Clip) {
        slipFirst.grab(file: c.mediaFile, at: c.inPoint) { [weak self] img in self?.slipView?.first = img }
        slipLast.grab(file: c.mediaFile, at: max(c.inPoint, c.outPoint - 0.04)) { [weak self] img in self?.slipView?.last = img }
    }

    /// ✓ keeps the new part (captions and overlays on it follow the footage), ✕ puts it back.
    func finishSlip(apply: Bool) {
        guard let snap = slipSnapshot else { return }
        slip = nil
        slipView = nil
        slipSnapshot = nil
        slipFirst.reset()
        slipLast.reset()
        if apply && snap != project {
            pushUndo(snap)
            if snap.clips != project.clips { project.follow(from: snap) }
            commit()
        } else {
            project = snap
            publishLook()
        }
    }

    // MARK: Stacks

    /// Clips to stack are picked like clips to copy settings to.
    func startStackPick() {
        pause()
        selectedClipID = nil
        pick = PickSession(kind: .stack, source: UUID(), picked: [])
    }

    /// Layers: pick what the selected Stack holds, its clips and the texts, pictures and videos over them. A tap
    /// puts one in or takes it out (iOS 1.5.2 33, the only way in and out of a Stack).
    func startStackLayersPick() {
        guard let st = selectedStack else { return }
        pause()
        pick = PickSession(kind: .stackLayers, source: st.id, picked: Set(st.clipIDs).union(st.layerIDs))
    }

    var selectedIsStack: Bool { selectedIndex.map { project.clips[$0].stack != nil } ?? false }

    /// The picked clips (and any between them) become a Stack: nothing is rendered, they are held together and
    /// act as one clip (a clip already in another Stack moves over to this one).
    /// Picked texts, pictures and videos join it too; one that sits over other clips brings the clips between along
    /// (`Project.stackOf`). Layers only make a Stack of layers (iOS 1.5 24).
    func stackClips(_ ids: Set<UUID>) {
        guard let new = project.stackOf(ids) else {
            showNote(loc("Only a layer over the group's clips can join it."))
            return
        }
        // clips (and layers) that were in another Stack move over to this one, cleanly (`Project.putStack`)
        if leavesSound(new.stack) { mutate { $0.putStack(new.stack) } } else { mutateLook { $0.putStack(new.stack) } }
        selectStack(new.stack.id)
        if new.dropped > 0 { showNote(loc("Only a layer over the group's clips can join it.")) }
        else if new.reached { showNote(loc("The clips between joined the group too.")) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// The Stack's clips come back exactly as they were.
    func unstackSelected() {
        if let k = selectedStackIndex {
            let st = project.stacks[k]
            let rebuildSound = abs(st.volume - 1) > 0.001 || abs(st.speed - 1) > 1e-6 || st.fadeIn > 0 || st.fadeOut > 0
            let change: (inout Project) -> Void = { $0.stacks.remove(at: k); $0.syncStackSpeeds() }
            if rebuildSound { mutate(change) } else { mutateLook(change) }
            selectedStackID = nil
            if let first = st.clipIDs.first { selectedClipID = first }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            return
        }
        guard let i = selectedIndex, let inner = project.clips[i].stack, !inner.isEmpty else { return }
        var parts = inner
        parts[0].cut = project.clips[i].cut
        pushUndo(project)
        project.clips.replaceSubrange(i...i, with: parts)
        commit()
        selectedClipID = parts[0].id
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}

extension EditorModel {
    /// The playhead onto the selected clip (so the preview shows what a panel works on).
    func playheadIntoSelected() {
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            if currentTime < o.start || currentTime >= o.end { pause(); scrub(to: onFrame(o.start) + 0.01) }
            return
        }
        if let (a, b) = selectedSpan, selectedStackIndex != nil {
            if currentTime < a || currentTime >= b { pause(); scrub(to: a + 0.01) }
            return
        }
        guard let i = selectedIndex, !playheadInSelected else { return }
        pause()
        scrub(to: project.clipStarts[i] + 0.01)
    }
}

// MARK: Deleting one caption line, splitting overlays

extension EditorModel {
    /// The caption line picked in the timeline, when there is one.
    var tappedCaption: CaptionCue? {
        guard captionsSelected, let id = tappedCue else { return nil }
        return project.captions?.cues.first { $0.id == id }
    }

    /// The line the caption tools work on: the one under the playhead on the active track, else the one tapped.
    private var cueForTools: CaptionCue? {
        guard captionsSelected, let caps = project.captions else { return nil }
        return caps.cue(at: currentTime) ?? tappedCaption
    }

    var canSplitCaption: Bool { (cueForTools?.words.count ?? 0) >= 2 }
    var canMergeCaption: Bool {
        guard let c = cueForTools, let caps = project.captions else { return false }
        return caps.next(after: c.id) != nil || caps.previous(before: c.id) != nil
    }

    /// While picking: the lines the picked one can merge with (before and after it).
    var mergeNeighbours: [UUID] {
        guard let id = mergePick, let caps = project.captions else { return [] }
        return [caps.previous(before: id)?.id, caps.next(after: id)?.id].compactMap { $0 }
    }

    /// Split (scissors, ⌘B with the captions selected): the line under the playhead is cut in two in the gap
    /// between the words nearest the playhead. One undo step; the part under the playhead stays selected.
    func splitCaption() {
        guard let cue = cueForTools, var caps = project.captions,
              let keep = caps.splitCue(cue.id, at: currentTime) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        mergePick = nil
        setCaptions(caps)
        tappedCue = keep
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Whether a new line fits at the playhead (or right after the line under it). Not while captions are being made:
    /// they would replace it.
    var canAddCaption: Bool {
        guard captionsSelected, captionJob == nil || captionJob?.error != nil else { return false }
        return project.captions?.freePlace(at: currentTime, until: duration) != nil
    }

    /// Add (the plus with the captions selected): an empty line at the playhead on the active track, selected, with the
    /// keyboard up to write it. One undo step.
    func addCaption() {
        // a line still being typed is its own undo step
        if liveSnapshot != nil { liveEditEnded() }
        guard canAddCaption, var caps = project.captions, let cue = caps.addBlank(at: currentTime, until: duration) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        mergePick = nil
        captionsGenerator = false
        captionsNewTrack = false
        setCaptions(caps)
        tappedCue = cue.id
        openCaption(cue)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Merge: the line's neighbours light up and you pick which one it joins (tap Merge again, or anywhere
    /// else, to stop).
    func mergeCaption() {
        if mergePick != nil { mergePick = nil; return }
        guard let cue = cueForTools, canMergeCaption else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        pause()
        tappedCue = cue.id
        mergePick = cue.id
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// The playhead moved while the captions track is selected. Merging: reaching one of the two lines it can join
    /// merges with that one (like tapping it). Otherwise, leaving the picked line lets go of the line (its ends
    /// and the merge pick) while the track stays selected, so the captions tools stay.
    func captionPlayheadMoved(from old: Double, to t: Double) {
        guard captionsSelected, let caps = project.captions else { return }
        if mergePick != nil {
            guard !isPlaying else { return }
            for id in mergeNeighbours {
                guard let c = caps.cues.first(where: { $0.id == id }) else { continue }
                let inNow = t >= c.start && t < c.end, inBefore = old >= c.start && old < c.end
                if inNow && !inBefore { finishMerge(with: id); return }
            }
            return
        }
        guard laneFinger == nil, edgeHeld == false, let id = tappedCue,
              let c = caps.cues.first(where: { $0.id == id }) else { return }
        if t < c.start - 0.05 || t >= c.end + 0.05 { tappedCue = nil }
    }

    /// The neighbour was tapped: the two lines become one (one undo step).
    func finishMerge(with other: UUID) {
        guard let id = mergePick, var caps = project.captions else { mergePick = nil; return }
        mergePick = nil
        let first = caps.previous(before: id)?.id == other ? other : id
        guard caps.mergeCue(first) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        setCaptions(caps)
        tappedCue = first
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Only this line goes (it stays gone when the captions are cut again).
    func deleteTappedCue() {
        guard let cue = tappedCaption, var caps = project.captions else { return }
        caps.cues.removeAll { $0.id == cue.id }
        tappedCue = nil
        setCaptions(caps)
    }

    /// Split the selected text / picture / video at the playhead: two blocks in the same row, the second one
    /// carrying on where the first stops (a video continues its footage), keyframes shared out, the way in
    /// on the first and the way out on the second.
    func splitOverlay() {
        guard let i = selectedOverlayIndex else { return }
        let o = project.overlays[i]
        guard let (a, b) = Self.overlayHalves(o, at: onFrame(currentTime)) else { return }
        let video = o.kind.isVideo
        let change: (inout Project) -> Void = { p in
            p.overlays[i] = a
            p.overlays.insert(b, at: i + 1)
            // a layer of a Stack: both halves stay in it (the one that no longer sits over its clips drops out)
            if let k = p.stacks.firstIndex(where: { $0.layerIDs.contains(o.id) }) { p.stacks[k].layerIDs.append(b.id) }
        }
        if video { mutate(change) } else { mutateLook(change) }
        selectedOverlayID = b.id
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// A text, picture or video cut in two at timeline time `cut` (nil when either piece would be too short).
    static func overlayHalves(_ o: Overlay, at cut: Double) -> (Overlay, Overlay)? {
        guard cut > o.start + 0.1, cut < o.end - 0.1 else { return nil }
        let local = cut - o.start
        var a = o, b = o
        b.id = UUID()
        a.duration = local
        b.start = cut
        b.duration = o.duration - local
        if case .video(let file, let srcDur, let inPoint) = o.kind {
            b.kind = .video(file: file, sourceDuration: srcDur, inPoint: o.isCurved ? o.sourceTime(at: cut) : inPoint + local * o.speed)
        }
        // each half keeps its keyframes, and both get one at the cut so nothing jumps
        let keys = o.keyframes.halves(at: local)
        a.keyframes = keys.first
        b.keyframes = keys.second.shifted(-local)
        a.anim.outAnim = .none
        b.anim.inAnim = .none
        // an animated text goes on over the cut
        a.moveWords(by: 0, whole: o.duration)
        b.moveWords(by: local, whole: o.duration)
        return (a, b)
    }
}

// MARK: Copy a clip as an overlay

extension EditorModel {
    /// The selected clip as a video overlay right above it: the same file and the same part of it (not a render),
    /// where it sits, with what an overlay can carry: placement and opacity (with their keyframes), the Adjust
    /// effects, speed (with its curve), in / out animation and the subject mask (as a cut-out). It starts muted: the
    /// clip under it still plays the same sound (Volume on the overlay turns it up).
    func copyClipAsOverlay() {
        guard let i = selectedIndex, let o = overlay(from: project.clips[i], at: project.clipStarts[i]) else { return }
        mutate { p in
            var n = o
            p.placeNewOverlay(&n)
            p.overlays.append(n)
        }
        selectOverlay(o.id)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// A selected clip swiped up: the same as Copy as overlay, with the copy under the finger. The clip stays
    /// where it is; its copy sits in the layers, sliding with the finger, snapping and taking a row next to the
    /// other overlays. Let go: the copy stays (one undo step). Back down: no copy.
    struct ClipLift {
        let overlay: Overlay
        let base: Project        // before: no copy yet
        var overlayID: UUID { overlay.id }
    }

    @discardableResult
    func liftBegin(_ clipID: UUID) -> Bool {
        guard clipLift == nil,
              let i = project.clips.firstIndex(where: { $0.id == clipID }),
              let o = overlay(from: project.clips[i], at: project.clipStarts[i]) else { return false }
        pause()
        quickMenuClipID = nil
        clipLift = ClipLift(overlay: o, base: project)
        placeLift(at: o.start)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        return true
    }

    /// The finger moved `dt` seconds sideways since the swipe began: the overlay's start, snapped.
    func liftMove(by dt: Double) {
        guard let l = clipLift else { return }
        let s = snapMove(start: pastEnds(start: l.overlay.start + dt, length: l.overlay.duration), length: l.overlay.duration, .overlay, id: l.overlayID)
        placeLift(at: s)
    }

    /// Let go (`keep`) or back down.
    func liftEnd(keep: Bool) {
        guard let l = clipLift else { return }
        clipLift = nil
        snapTime = nil
        if keep {
            pushUndo(l.base)
            commit()
            selectOverlay(l.overlayID)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            project = l.base
        }
    }

    /// Recomputed from the project without the copy every time, so the other overlays' rows follow it live.
    private func placeLift(at start: Double) {
        guard let l = clipLift else { return }
        var p = l.base
        var n = l.overlay
        n.start = TimelineSnap.place(start: start, length: n.duration, clipEdges: clipEdgeTimes, fps: Self.fps, lowest: -Clip.gapLength)
        p.placeNewOverlay(&n)
        p.overlays.append(n)
        project = p
    }

    /// The clip as a video overlay: same file and part (not rendered), placement, look, speed, mask. Muted.
    private func overlay(from c: Clip, at start: Double) -> Overlay? {
        let A = project.canvas.aspect
        let len = c.duration
        guard len > 0.05 else { return nil }
        var o = Overlay(kind: .video(file: c.mediaFile, sourceDuration: c.sourceDuration, inPoint: c.inPoint),
                        start: start, duration: len)
        o.aspect = c.aspect ?? A
        o.desqueeze = c.desqueeze
        o.loop = c.reversed == nil ? c.loop : nil   // a GIF stays a GIF (its loop ends still snap)
        // the same file as the Photos item (not a reversed copy, not a held picture made into video)
        o.asset = c.reversed == nil && !c.still ? c.asset : nil
        o.speed = min(max((c.outPoint - c.inPoint) / len, 0.1), 10)
        if c.hasCurve {
            // the speed curve comes along (the composition plays it like the clip's)
            o.speedCurve = c.speedCurve
            o.curveIn = c.inPoint
            o.curveSpan = c.outPoint - c.inPoint
        }
        // the same size on the canvas: a clip fits (or fills) the canvas, an overlay starts at 70 % of it
        let clipW = c.baseFraction(canvasAspect: A).width
        let overW = max(o.baseFraction(canvasAspect: A).width, 1e-6)
        let k = Double(clipW / overW)
        func placed(_ t: ClipTransform) -> ClipTransform { var n = t; n.scale = t.scale * k; return n }
        // (a layer's Adjust is for the whole layer: the first keyframe's)
        let color = c.keyframes.first { $0.group == .adjust }?.adjust ?? AdjustLook(effects: c.effects, opacity: c.opacity)
        o.transform = placed(c.keyframes.first { $0.group == .move }?.transform ?? c.transform)
        o.opacity = color.opacity
        o.effects = color.effects
        o.log = c.log
        o.fxs = c.fxs   // its effects come along (layers take every effect a clip has, iOS 1.4.1)
        // and what Audio FX does to its sound, for when it is turned up (the Speech settings stay with the clip)
        o.audioFX = c.audioFX
        if let tune = c.speech?.autotune {
            o.speech = SpeechFX()
            o.speech?.autotune = tune
        }
        if !c.keyframes.isEmpty {
            let rt = c.retime
            o.keyframes = c.keyframes.renewed.map { var k = $0; k.t = min(max(rt.local(atSource: k.t), 0), len); return k }
            o.keyframes.editTransforms { $0 = placed($0) }
            o.keyframes.editAdjusts { $0.effects = Effects() }
            // only its colors changed: nothing a layer has keyframes for
            if o.keyframes.of(.adjust).allSatisfy({ $0.adjust?.opacity == color.opacity }) { o.keyframes.drop(.adjust) }
        }
        o.volume = 0   // the clip stays and plays the same sound: twice would be louder, or an echo once moved
        o.anim = c.anim
        if var m = c.mask {
            m.blur = 0; m.dim = 0; m.desaturate = 0     // an overlay's mask is a cut-out: no background to treat
            o.mask = m
        }
        // the clip's motion work and framing come along, not rendered: stabilization and subject tracking are baked
        // into the layer's own picture (they reframe what is inside it, not where it is), then crop and mask on that
        o.stabilization = c.stabilization
        o.tracking = c.tracking
        o.crop = c.crop
        o.filter = c.filter
        o.autoZoom = c.autoZoom
        return o
    }
}

// MARK: Stacks (held together, not rendered)

extension EditorModel {
    var selectedStackIndex: Int? { selectedStackID.flatMap { id in project.stacks.firstIndex { $0.id == id } } }
    var selectedStack: ClipStack? { selectedStackIndex.map { project.stacks[$0] } }

    /// Where the selection plays on the timeline: the selected Stack, or the selected clip.
    /// What Play loops while a panel is open: the transition (with a little before and after) while the
    /// Transition panel is on a cut, otherwise the selected clip or Stack.
    var loopSpan: (Double, Double)? {
        // (set only while the Transition panel is open on a cut; closing the panel ends the loop, `previewScrubs`)
        if let k = transitionCut, k + 1 < project.clips.count { return cutSpan(k) }
        if autoZoomPanelOpen, autoZoomLayerIndex != nil { return autoZoomSpan }
        if audioFXPanelOpen, let s = editedSoundSpan { return s }
        return selectedSpan
    }

    /// The transition at cut k on the timeline, 0.4 s before and after it.
    func cutSpan(_ k: Int) -> (Double, Double) {
        let sh = project.cutShape(k + 1)
        let from = project.clipStarts[k + 1] - sh.head, len = sh.head + sh.shrink + sh.tail
        return (max(0, from - 0.4), min(duration, from + len + 0.4))
    }

    var selectedSpan: (Double, Double)? {
        if let st = selectedStack, let t = project.stackTime(st) { return (t.start, t.end) }
        guard let i = selectedIndex else { return nil }
        let start = project.clipStarts[i]
        return (start, start + project.clips[i].duration)
    }

    var playheadInSelectedStack: Bool {
        guard selectedStackIndex != nil, let (a, b) = selectedSpan else { return false }
        return currentTime >= a - 0.001 && currentTime <= b + 0.001
    }

    func selectStack(_ id: UUID?) {
        selectedStackID = id
        if id != nil { quickMenuClipID = nil }
        if let (a, b) = selectedSpan, id != nil, let t = Self.nearestEdge(currentTime, start: a, end: b, lead: 0.01) {
            pause()
            scrub(to: t)
        }
    }

    /// Open: the clips inside can be edited one by one (the Stack still holds them and keeps its layer).
    /// Closed: it acts as one clip again.
    func toggleStackOpen(_ id: UUID) {
        guard let k = project.stacks.firstIndex(where: { $0.id == id }) else { return }
        let open = !project.stacks[k].open
        project.stacks[k].open = open
        store.save(project)
        if open {
            selectedStackID = nil
        } else {
            if let c = selectedClipID, project.stacks[k].clipIDs.contains(c) { selectedClipID = nil }
            selectStack(id)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// The Stack and every clip in it go.
    func deleteSelectedStack() {
        guard let k = selectedStackIndex else { return }
        let ids = Set(project.stacks[k].clipIDs)
        let layers = Set(project.stacks[k].layerIDs)
        let first = project.clips.firstIndex { ids.contains($0.id) } ?? 0
        mutate { p in
            p.clips.removeAll { ids.contains($0.id) }
            p.overlays.removeAll { layers.contains($0.id) }
            p.stacks.remove(at: k)
        }
        selectedStackID = nil
        let cut = first < project.clips.count ? project.clipStarts[first] : duration
        scrub(to: min(max(0, cut), duration))
    }

    func resetStackTransform() {
        guard let k = selectedStackIndex else { return }
        let here = stackLocal(k)
        mutateLook { $0.stacks[k].editLook(at: here) { $0.transform = ClipTransform() } }
    }

    // MARK: Moving a Stack on the preview

    fileprivate func stackTransformBegan() {
        guard let k = selectedStackIndex else { return }
        playheadIntoSelected()
        guard playheadInSelectedStack else { return }
        pause()
        stackStart = project.stacks[k].look(at: stackLocal(k)).transform
        overlaySnapshot = project
        overlayGuides = []
    }

    fileprivate func stackTransformChanged(_ g: CGAffineTransform, canvas: CGSize) {
        guard let s0 = stackStart, let k = selectedStackIndex, canvas.width > 0 else { return }
        let w = canvas.width, h = canvas.height
        var t = s0.moved(by: g, w, h, canvas: canvas)
        var guides = Set<Guide>()
        let quarter = Double.pi / 2
        let turns = (t.rotation / quarter).rounded()
        if abs(t.rotation - turns * quarter) < 5 * .pi / 180 { t.rotation = turns * quarter; guides.insert(.angle) }
        if abs(t.x * w) < 7 { t.x = 0; guides.insert(.centerX) }
        if abs(t.y * h) < 7 { t.y = 0; guides.insert(.centerY) }
        if abs(t.scale - 1) < 0.035 { t.scale = 1; guides.insert(.scale) }
        if !guides.subtracting(overlayGuides).isEmpty { UISelectionFeedbackGenerator().selectionChanged() }
        overlayGuides = guides
        project.stacks[k].editLook(at: stackLocal(k)) { $0.transform = t }
        StackStore.shared.update(project)
        refreshFrame()
    }

    fileprivate func stackTransformEnded() {
        stackStart = nil
        overlayGuides = []
        if let s = overlaySnapshot, s != project { pushUndo(s) }
        overlaySnapshot = nil
        commitLook()
    }
}

extension EditorModel {
    /// What the Crop, AutoZoom and Volume panels work on: the selected Stack, or the selected clip.
    var editsStackOrClip: Bool { selectedStackIndex != nil || selectedIndex != nil }

    /// What the Crop panel works on: the selected Stack, clip, or picture / video overlay.
    /// What the Transform panel works on: everything with a Crop panel, and text layers (Transform and 3D only).
    var editsTransform: Bool {
        editsCrop || selectedOverlayIndex.map { project.overlays[$0].isText } == true
    }

    var editsCrop: Bool {
        editsStackOrClip || selectedOverlayIndex.map { project.overlays[$0].isMedia } == true
    }

    var editedCrop: CropRect? {
        if let oi = selectedOverlayIndex { return project.overlays[oi].crop(at: currentTime) }
        if let k = selectedStackIndex { return project.stacks[k].crop(at: stackLocal(k)) }
        return selectedIndex.flatMap { project.clips[$0].crop(atSource: sourceTime($0)) }
    }

    /// The selected layer, when AutoZoom works on it: a picture, video, GIF or text, not an adjustment layer.
    var autoZoomLayerIndex: Int? {
        guard let oi = selectedOverlayIndex, !project.overlays[oi].isAdjustment else { return nil }
        return oi
    }

    /// The time AutoZoom runs over: the selected layer's, Stack's or clip's.
    var autoZoomSpan: (Double, Double)? {
        if let oi = autoZoomLayerIndex { return (project.overlays[oi].start, project.overlays[oi].end) }
        return selectedSpan
    }

    /// What the AutoZoom panel works on: a Stack, a clip or a layer (iOS 1.5 26).
    var editsAutoZoom: Bool { editsStackOrClip || autoZoomLayerIndex != nil }

    var editedAutoZoom: AutoZoom? {
        if let oi = autoZoomLayerIndex { return project.overlays[oi].autoZoom }
        if let st = selectedStack { return st.autoZoom }
        return selectedIndex.flatMap { project.clips[$0].autoZoom }
    }

    var editedVolume: Double? {
        if let o = selectedVideoLayerIndex { return project.overlays[o].volume }
        if let st = selectedStack { return st.volume }
        return selectedIndex.map { project.clips[$0].volume }
    }
}


// MARK: Quick menu

extension EditorModel {
    /// The quick menu's actions for the selected clip: the ones picked in Settings that fit this clip.
    func quickActions(for clip: Clip) -> [QuickAction] {
        Defaults.quickActions.filter { a in
            // Slip stays in the menu even when there's nothing to slide (dimmed, it says why), so the menu
            // always looks the way it was set up
            (!a.pro || UIMode.isPro) && (!clip.still || a.forStills)
        }
    }

    /// Does what the toolbar button of the same name does.
    func performQuick(_ a: QuickAction) {
        quickMenuClipID = nil
        func panel(_ s: EditorSheet) { pause(); requestedPanel = s }
        switch a {
        case .split: split()
        case .adjust: panel(.adjust)
        case .filters: panel(.filters)
        case .speed: panel(.speed)
        case .slip:
            guard canSlip else {
                showNote(loc("Slip slides the footage inside a trimmed clip. This clip plays all of it: trim it first."))
                return
            }
            requestedPanel = nil
            startSlip()
        case .crop:
            pause(); playheadIntoSelected()
            if transformTab == .crop { transformTab = .transform }
            requestedPanel = .crop
        case .autoZoom: panel(.autoZoom)
        case .captions: openClipCaptions()
        case .track: panel(.track)
        case .mask: panel(.mask)
        case .chromaKey: panel(.chromaKey)
        case .stabilize: panel(.stabilize)
        case .motionBlur: panel(.motionBlur)
        case .transition: openTransitionForSelection()
        case .freeze: freezeFrame()
        case .reverse: reverseSelected()
        case .fill: fitClip(fill: true)
        case .duplicate: duplicateSelected()
        case .copyAsOverlay: copyClipAsOverlay()
        case .soundFromVideo: pause(); Task { await extractClipAudio() }
        case .speech: panel(.speech)
        case .volume: pause(); openVolumePanel = true
        case .delete: deleteSelected()
        case .silence: panel(.silence)
        case .disable: toggleDisabled()
        }
    }
}


// MARK: Before / after

extension EditorModel {
    /// Any Adjust effects, filters or effects from the Effects library (Camera Shake, VHS, Contact Shadow...) in the
    /// project: the eye on the preview shows only then (Krystof 2026-12-13: it was missing with only an effect on).
    var hasAnyEffects: Bool {
        func on(_ e: Effects) -> Bool { e.hasColor || e.hasCanvasFX }
        return project.clips.contains { on($0.staticLook.effects) || $0.keyframes.contains { $0.adjust.map { on($0.effects) } ?? false } || $0.filter != nil
                                        || !$0.fxs.isEmpty }
            || project.overlays.contains { on($0.effects) || $0.filter != nil || !$0.shownFXs.isEmpty }
            || project.stacks.contains { on($0.effects) || $0.filter != nil || !$0.shownFXs.isEmpty }
    }

    /// Holding the eye: everything without its effects, until the finger lifts.
    func setEffectsBypassed(_ on: Bool) {
        guard effectsBypassed != on else { return }
        effectsBypassed = on
        if !on {
            // the lift that ends a hold must not count as a tap (play / pause)
            justCompared = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                self.justCompared = false
            }
        }
        LookStore.shared.bypassEffects = on
        if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        publishLook()
    }
}


// MARK: Eyedropper

/// A color control asked for a color from the video.
struct EyedropperRequest {
    let id = UUID()
    let pick: (RGBA) -> Void
}

extension EditorModel {
    /// The preview turns into a color picker: the frame on screen (with everything on it) is grabbed, a finger on
    /// the video shows the color under it, lifting it hands the color to the control that asked.
    func startEyedropper(_ pick: @escaping (RGBA) -> Void) {
        pause()
        // a color layer covers the video the color is picked from: out of the way meanwhile
        if let i = selectedOverlayIndex, project.overlays[i].kind.isSolid, OverlayStore.shared.hidden == nil {
            OverlayStore.shared.hidden = project.overlays[i].id
            refreshFrame()
        }
        eyedropper = EyedropperRequest(pick: pick)
        eyedropperFrame = nil
        guard let item = player.currentItem else { return }
        let t = CMTime(seconds: currentTime, preferredTimescale: 600)
        let id = eyedropper?.id
        let player = self.player
        Task {
            // the very frame the player shows (its own pixels), or a fresh render of it
            var px = await Self.shownFrame(item, player: player, at: t)
            if px == nil { px = await Self.renderedFrame(item, at: t) }
            if eyedropper?.id == id { eyedropperFrame = px }
        }
    }

    /// The frame on screen, read from the player itself: a video output catches the composed frame as it is drawn
    /// (exactly what the preview shows: background, clips, layers, captions). Nil if none arrives in time.
    private static func shownFrame(_ item: AVPlayerItem, player: AVPlayer, at t: CMTime) async -> FramePixels? {
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        item.add(out)
        defer { item.remove(out) }
        // the paused player draws the frame again, so the output gets it
        _ = await player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        for _ in 0..<25 {
            let now = item.currentTime()
            if let pb = out.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) {
                return FramePixels(composed: pb)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    /// Fallback: the composition renders the frame once more.
    private static func renderedFrame(_ item: AVPlayerItem, at t: CMTime) async -> FramePixels? {
        let gen = AVAssetImageGenerator(asset: item.asset)
        gen.videoComposition = item.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        guard let cg = try? await gen.image(at: t).image else { return nil }
        return FramePixels(cg)
    }

    /// Lifted on a color (or cancelled with nil).
    func finishEyedropper(_ c: RGBA?) {
        if let c, let r = eyedropper { r.pick(c) }
        eyedropper = nil
        eyedropperFrame = nil
        if let id = OverlayStore.shared.hidden, project.overlays.first(where: { $0.id == id })?.kind.isSolid == true {
            OverlayStore.shared.hidden = nil
            refreshFrame()
        }
        if LookStore.shared.bypassKey {
            LookStore.shared.bypassKey = false
            refreshFrame()
        }
    }
}

/// A frame's pixels (sRGB, 8 bits) to read colors from.
final class FramePixels {
    let width: Int
    let height: Int
    private var data: [UInt8]

    /// A frame straight from the compositor: its bytes are Rec. 709 (`FrameCompositor` renders in that space),
    /// whatever the buffer says, so they are read as such and turned into sRGB, the space every color control
    /// uses (the exact inverse of how a picked color is drawn).
    convenience init?(composed pb: CVPixelBuffer) {
        guard let space = CGColorSpace(name: CGColorSpace.itur_709),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: space])
        guard let cg = FramePixels.context.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: srgb) else { return nil }
        self.init(cg)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    init(_ cg: CGImage) {
        width = max(1, cg.width)
        height = max(1, cg.height)
        data = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        data.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                   space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
    }

    /// The color at a point given as fractions of the frame (0...1 from the top left), averaged over a few pixels.
    func color(u: Double, v: Double) -> RGBA {
        let cx = Int((min(max(u, 0), 1) * Double(width - 1)).rounded())
        let cy = Int((min(max(v, 0), 1) * Double(height - 1)).rounded())
        var r = 0, g = 0, b = 0, n = 0
        for y in max(0, cy - 1)...min(height - 1, cy + 1) {
            for x in max(0, cx - 1)...min(width - 1, cx + 1) {
                let i = (y * width + x) * 4
                r += Int(data[i]); g += Int(data[i + 1]); b += Int(data[i + 2]); n += 1
            }
        }
        let k = 255.0 * Double(max(n, 1))
        return RGBA(r: Double(r) / k, g: Double(g) / k, b: Double(b) / k)
    }
}

// MARK: Filters

extension EditorModel {
    /// Filters work on the selected clip, Stack, or picture / video layer.
    var filterTarget: Bool {
        if selectedStackIndex != nil { return true }
        if let oi = selectedOverlayIndex { return project.overlays[oi].takesFilter }
        return selectedIndex != nil
    }

    var editedFilter: LookFilter? {
        if let k = selectedStackIndex { return project.stacks[k].filter }
        if let oi = selectedOverlayIndex { return project.overlays[oi].filter }
        return selectedIndex.flatMap { project.clips[$0].filter }
    }

    private func storeFilter(_ f: LookFilter?, in p: inout Project) {
        if let k = selectedStackIndex {
            p.stacks[k].filter = f
        } else if let oi = selectedOverlayIndex {
            guard p.overlays[oi].takesFilter else { return }
            p.overlays[oi].filter = f
        } else if let i = selectedIndex {
            p.clips[i].filter = f
        }
    }

    /// Picks a filter (nil removes it): one undo step.
    func setFilter(_ f: LookFilter?) {
        guard filterTarget, editedFilter != f else { return }
        mutateLook { p in self.storeFilter(f, in: &p) }
    }

    /// The strength slider moving (pair with liveEditBegan / liveEditEnded).
    func editFilterStrength(_ v: Double) {
        guard var f = editedFilter else { return }
        f.strength = min(max(v, 0), 1)
        storeFilter(f, in: &project)
        publishLook()
    }

    /// A film effect slider of the filter's Adjust menu moving (pair with liveEditBegan / liveEditEnded).
    func editFilterFX(_ change: (inout FilterFX) -> Void) {
        guard var f = editedFilter, var fx = f.shownFX else { return }
        change(&fx)
        f.fx = fx
        storeFilter(f, in: &project)
        publishLook()
    }

    /// A saved filter's slider moving (pair with liveEditBegan / liveEditEnded).
    func editFilterTweak(_ p: LookParam, _ v: Double) {
        guard var f = editedFilter, f.own != nil else { return }
        var t = f.tweaks ?? [:]
        t[p.rawValue] = min(max(v, p.range.lowerBound), p.range.upperBound)
        f.tweaks = t
        storeFilter(f, in: &project)
        publishLook()
    }

    /// The filter's own strength and film effects back (one undo step).
    func resetFilterSettings() {
        guard let f = editedFilter else { return }
        setFilter(LookFilter(id: f.id, own: f.own))
    }

    /// Saves the selected item's Adjust look (at the playhead) as a filter of your own, with the sliders picked.
    /// The item keeps its adjustments. Returns the new filter.
    @discardableResult
    func saveLookAsFilter(name: String, sliders: [LookParam]) -> MyFilter? {
        let e = MyFilter.look(adjustLook().effects)
        guard !MyFilter.changed(e).isEmpty || e.hasCurves || e.hasHSL || e.hasWheels else { return nil }
        let f = MyFilter(id: "my:" + UUID().uuidString, name: name, effects: e, sliders: sliders.map(\.rawValue))
        MyFilterStore.add(f)
        lutsVersion += 1
        return f
    }

    /// The Filters panel's "Apply to" buttons: a single clip or a media layer is selected (Stacks have none).
    var filterApplyKind: ApplyKind? {
        if selectedStackIndex != nil { return nil }
        if let oi = selectedOverlayIndex {
            return project.overlays[oi].takesFilter && project.overlays.filter(\.takesFilter).count > 1 ? .overlayFilter : nil
        }
        return selectedIndex != nil && project.clips.count > 1 ? .filter : nil
    }

    /// With no filter on, another clip (or layer) still has one: "Apply to" then takes theirs off (iOS 1.4.1).
    func othersHaveFilter(_ kind: ApplyKind) -> Bool {
        if kind == .overlayFilter { return project.overlays.contains { $0.id != selectedOverlayID && $0.takesFilter && $0.filter != nil } }
        return project.clips.contains { $0.id != selectedClipID && $0.filter != nil }
    }

    /// What the filter tiles are made with besides that frame: on log footage its Adjust, which goes before the filter and
    /// decides a lot there (a flat log picture a stop darker is another picture after a LUT). Nothing on ordinary
    /// footage, or with Adjust from an older version: the tiles show the filters alone, as they always did.
    /// `isLog`: the frame is a log picture (the file or the filter on it says so), see `LogGrade.frame`.
    var filterTileLook: (effects: Effects, log: LogCurve?, isLog: Bool) {
        var e = Effects(), filter: LookFilter?, log: LogCurve?
        if let k = selectedStackIndex {
            e = project.stacks[k].look(at: stackLocal(k)).effects
            filter = project.stacks[k].filter
            log = project.log(of: project.stacks[k])
        } else if let oi = selectedOverlayIndex {
            guard project.overlays[oi].isMedia else { return (Effects(), nil, false) }
            e = project.overlays[oi].effects
            filter = project.overlays[oi].filter
            log = project.overlays[oi].log
        } else if let i = selectedIndex {
            e = lookAtPlayhead(i).effects
            filter = project.clips[i].filter
            log = project.clips[i].log
        }
        let isLog = LogCurve.of(filter, file: log) != nil
        guard isLog, !e.countsOldWay else { return (Effects(), log, isLog) }
        var colors = Effects()
        for p in LookParam.basic where p != .opacity {
            var l = Look(); l.effects = colors
            var from = Look(); from.effects = e
            p.set(&l, p.get(from))
            colors = l.effects
        }
        colors.curve = e.curve; colors.curveR = e.curveR; colors.curveG = e.curveG; colors.curveB = e.curveB
        colors.hslHue = e.hslHue; colors.hslSat = e.hslSat; colors.hslLum = e.hslLum
        colors.wheels = e.wheels
        return (colors, log, true)
    }

    /// The picture the filter tiles show: the selected clip's (or the clip under the playhead in a Stack, or the
    /// layer's own) frame at the playhead, before any effects, small.
    func filterSourceFrame() async -> CGImage? {
        var file: String?
        var time = 0.0
        var still = false
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            switch o.kind {
            case .image(let f): file = f; still = true
            case .video(let f, _, _): file = f; time = o.sourceTime(at: currentTime)
            case .text: return nil
            case .sticker(let id, let color):
                return Sticker(id: id).flatMap { StickerRenderer.cgImage($0, color: color, t: max(0, currentTime - o.start), side: 360) }
            case .adjustment:
                // what it changes: the clip under the playhead
                guard let i = project.clipIndex(at: currentTime)?.index else { return nil }
                file = project.clips[i].mediaFile
                time = sourceTime(i)
            }
        } else if let i = selectedIndex ?? (selectedStackIndex != nil ? project.clipIndex(at: currentTime)?.index : nil) {
            file = project.clips[i].mediaFile
            time = sourceTime(i)
        }
        guard let file else { return nil }
        let url = Paths.mediaURL(file)
        if still {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 360,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 360, height: 360)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return try? await gen.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)).image
    }
}

// MARK: Remove silence

extension EditorModel {
    /// The clips Remove silence works on: the selected clip, or every clip with sound.
    func silenceTargets(all: Bool) -> [Clip] {
        let list = all || selectedIndex == nil ? project.clips : selectedIndex.map { [project.clips[$0]] } ?? []
        return list.filter { !$0.still }
    }

    nonisolated static func silenceKey(_ c: Clip) -> String {
        "\(c.mediaFile)|\(c.inPoint)|\(c.outPoint)|\(c.speech?.renders == true ? "fx" : "")"
    }

    /// Reads the loudness of these clips (once per clip as it is cut), for the panel's picture and the cuts.
    func readSilence(_ clips: [Clip]) {
        silenceWanted = clips
        let want = clips.filter { silenceLevels[Self.silenceKey($0)] == nil }
        guard !want.isEmpty, !silenceReading else { return }
        silenceReading = true
        Task { [weak self] in
            for c in want {
                let lv = await Silence.levels(c) ?? []
                await MainActor.run { self?.silenceLevels[Self.silenceKey(c)] = lv }
            }
            await MainActor.run {
                guard let self else { return }
                self.silenceReading = false
                // clips asked for while it was reading
                self.readSilence(self.silenceWanted)
            }
        }
    }

    /// Whether the sound of all these clips has been read.
    func silenceRead(_ clips: [Clip]) -> Bool { clips.allSatisfy { silenceLevels[Self.silenceKey($0)] != nil } }

    /// What would go from a clip with these settings (seconds from its in point), nil while it's being read.
    func silenceCuts(_ c: Clip, _ s: Silence.Settings) -> [ClosedRange<Double>]? {
        guard let lv = silenceLevels[Self.silenceKey(c)] else { return nil }
        guard !lv.isEmpty else { return [] }
        let thr = s.threshold ?? Silence.autoThreshold(lv)
        let len = c.outPoint - c.inPoint
        return Silence.cuts(Silence.quiet(lv, threshold: thr, minSilence: s.minSilence), length: len, settings: s)
    }

    /// Cuts the pauses out of these clips in one undo step; everything after moves up, captions, texts and
    /// sounds stay with their footage.
    /// With `stack`, the pieces of each clip become one Stack (iOS 1.5.2 35, Krystof: "Sloučit do Stacku"), in the
    /// same undo step as the cut. A clip already in a Stack keeps its pieces in that Stack (no Stack in a Stack).
    func removeSilence(_ clips: [Clip], _ s: Silence.Settings, stack: Bool = false) {
        pause()
        var plan: [UUID: [Clip]] = [:]
        var pauses = 0
        var saved = 0.0
        var holes: [ClosedRange<Double>] = []
        for c in clips {
            guard let cuts = silenceCuts(c, s), !cuts.isEmpty, let pieces = Silence.pieces(c, cutting: cuts, fade: s.fade)
            else { continue }
            plan[c.id] = pieces
            pauses += cuts.count
            saved += c.duration - pieces.reduce(0) { $0 + $1.duration }
            holes += project.timeline(cuts, of: c)
        }
        guard !plan.isEmpty else {
            showNote(loc("No pauses to cut with these settings."))
            return
        }
        mutate { p in
            // a word whose time begins a little early, still in the pause, is said after the cut: its caption stays
            for k in p.captionTracks.indices { p.captionTracks[k].startAfter(holes) }
            for i in p.clips.indices.reversed() {
                let c = p.clips[i]
                guard let pieces = plan[c.id] else { continue }
                let inStack = p.stacks.contains { $0.clipIDs.contains(c.id) }
                p.clips.replaceSubrange(i...i, with: pieces)
                if inStack {
                    for q in pieces where q.id != c.id { p.joinStack(q.id, with: c.id) }
                } else if stack && pieces.count > 1 {
                    p.putStack(ClipStack(clipIDs: pieces.map(\.id)))
                }
            }
        }
        selectedClipID = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showNote(String(format: loc("Cut pauses: %d, %@ shorter."), pauses, Fmt.duration(saved)))
    }
}
