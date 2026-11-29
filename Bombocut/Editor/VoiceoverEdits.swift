import AVFoundation
import SwiftUI
import UIKit

/// Live voiceover (AUD-02): the Voiceover button puts the editor into recording mode. The bottom bar becomes
/// ✕, a hint, the big record button and the options; tapping record counts 3-2-1, plays the video from the
/// playhead and records the mic. A red block grows on a sound row under the timeline while it records. Tap again
/// (or let the video end) and the take becomes a normal sound item, one undo step per take. The mode stays open
/// for the next take until ✕; a take over an existing sound lands on its own row.
struct VoiceoverState: Equatable {
    enum Phase: Equatable { case ready, countdown(Int), recording }
    var phase: Phase = .ready
    /// Where the picture started playing for this take (timeline seconds).
    var from: Double = 0
    /// The video's sound off while recording (default when there are no headphones: the speaker would leak in).
    var muteSound: Bool
    var countdownOn: Bool
    /// The mic in use (an AVAudioSession port uid).
    var input: String?

    var recording: Bool { phase == .recording }
    var busy: Bool { phase != .ready }
}

extension EditorModel {
    static let voiceoverCountdownKey = "voiceoverCountdown"

    /// The Voiceover button: asks for the mic once, switches the sound to play-and-record, enters the mode.
    func openVoiceover() {
        pause()
        Task { @MainActor in
            guard await VoiceoverSession.permission() else {
                showNote(loc("BOMBOCUT can't use the microphone. Allow it in Settings."), seconds: 6)
                return
            }
            do {
                try VoiceoverSession.activate()
            } catch {
                showNote(loc("Could not start the microphone."))
                return
            }
            selectedClipID = nil
            selectedStackID = nil
            selectedOverlayID = nil
            selectedAudioID = nil
            captionsSelected = false
            let d = UserDefaults.standard
            voiceover = VoiceoverState(muteSound: !VoiceoverSession.headphones,
                                       countdownOn: d.object(forKey: Self.voiceoverCountdownKey) as? Bool ?? true,
                                       input: VoiceoverSession.currentInput)
            watchVoiceoverInterruptions()
        }
    }

    /// ✕: a take being recorded is kept, the normal sound comes back.
    func closeVoiceover() {
        guard voiceover != nil else { return }
        stopVoiceover(keep: true)
        voiceover = nil
        for o in voiceObservers { NotificationCenter.default.removeObserver(o) }
        voiceObservers = []
        VoiceoverSession.deactivate()
    }

    /// The big button: record, cancel the countdown, or stop.
    func toggleVoiceoverRecording() {
        guard let v = voiceover else { return }
        switch v.phase {
        case .ready: beginVoiceover()
        case .countdown: stopVoiceover(keep: false)
        case .recording: stopVoiceover(keep: true)
        }
    }

    func setVoiceoverMute(_ on: Bool) {
        voiceover?.muteSound = on
        if voiceover?.recording == true { player.isMuted = on }
    }

    func setVoiceoverCountdown(_ on: Bool) {
        voiceover?.countdownOn = on
        UserDefaults.standard.set(on, forKey: Self.voiceoverCountdownKey)
    }

    func setVoiceoverInput(_ uid: String) {
        guard voiceover?.busy == false else { return }
        VoiceoverSession.choose(uid)
        voiceover?.input = VoiceoverSession.currentInput ?? uid
        // AirPods in or out changes whether the speaker would leak into the mic
        voiceover?.muteSound = !VoiceoverSession.headphones
    }

    private func beginVoiceover() {
        guard var v = voiceover, v.phase == .ready, !project.clips.isEmpty else { return }
        let rec = VoiceoverRecorder()
        rec.onLevel = { [weak self] l in
            guard let self, self.voiceover?.recording == true else { return }
            self.voiceLevels.append(l)
        }
        rec.onBroken = { [weak self] in
            // headphones pulled out, the mic gone: keep what was recorded
            guard let self, self.voiceover?.busy == true else { return }
            self.stopVoiceover(keep: true)
        }
        do {
            try rec.start()
        } catch {
            rec.cancel()
            showNote(loc("Could not start the microphone."))
            return
        }
        voiceRecorder = rec
        voiceLevels = []
        voiceAnchor = nil
        v.phase = v.countdownOn ? .countdown(3) : .recording
        voiceover = v
        let countdown = v.countdownOn
        voiceTask = Task { @MainActor [weak self] in
            if countdown {
                for n in [3, 2, 1] {
                    self?.voiceover?.phase = .countdown(n)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                }
            }
            guard let self, self.voiceover != nil, self.voiceRecorder === rec else { return }
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            // the mic writes from a moment before the picture moves; the pre-roll is skipped with the in point
            rec.arm()
            self.player.isMuted = self.voiceover?.muteSound ?? false
            self.voiceover?.phase = .recording
            if !self.isPlaying { self.togglePlay() }
            self.voiceover?.from = self.currentTime
            // read the player's clock once it really moves (the first frames can take a moment)
            for _ in 0..<120 {
                if Task.isCancelled { return }
                if let a = VoiceoverSession.anchor(self.player.currentItem) { self.voiceAnchor = a; return }
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
        }
    }

    /// Playback stopped while recording (the end of the video, a tap elsewhere): the take ends there.
    func voiceoverPlaybackStopped() {
        guard voiceover?.recording == true else { return }
        Task { @MainActor [weak self] in self?.stopVoiceover(keep: true) }
    }

    /// Ends the countdown or the take. `keep`: the take becomes a sound item (one undo step); else it's thrown away.
    func stopVoiceover(keep: Bool) {
        guard var v = voiceover else { return }
        voiceTask?.cancel()
        voiceTask = nil
        let wasRecording = v.recording
        // set before pausing, so the isPlaying hook doesn't come back here
        v.phase = .ready
        voiceover = v
        let anchor = voiceAnchor
        voiceAnchor = nil
        let rec = voiceRecorder
        voiceRecorder = nil
        if isPlaying { pause() }
        player.isMuted = false
        voiceLevels = []
        guard let rec else { return }
        guard keep, wasRecording else { rec.cancel(); return }
        guard let take = rec.finish() else { return }
        guard let a = anchor ?? VoiceoverSession.anchor(player.currentItem) else {
            try? FileManager.default.removeItem(at: take.url)
            showNote(loc("Could not line up the recording with the video."))
            return
        }
        let first = VoiceoverTiming.timeline(atHost: take.firstHeard, anchorItem: a.item, anchorClock: a.clock, rate: a.rate)
        guard let spot = VoiceoverTiming.place(firstTimeline: first, from: v.from, takeLength: take.duration,
                                               projectDuration: duration) else {
            // too short to be a take
            try? FileManager.default.removeItem(at: take.url)
            return
        }
        let n = project.audio.filter { $0.file.hasPrefix("voiceover-") }.count + 1
        var item = AudioItem(file: take.url.lastPathComponent, name: String(format: loc("Voice %lld"), n),
                             sourceDuration: take.duration, start: spot.start, duration: spot.duration)
        item.inPoint = spot.inPoint
        mutate { $0.audio.append(item) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// A call, Siri or leaving the app ends the take (what was recorded stays).
    private func watchVoiceoverInterruptions() {
        for o in voiceObservers { NotificationCenter.default.removeObserver(o) }
        let nc = NotificationCenter.default
        voiceObservers = [
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                MainActor.assumeIsolated { self?.stopVoiceover(keep: true) }
            },
            nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.voiceover?.busy == true { self?.stopVoiceover(keep: true) } }
            },
        ]
    }
}

// MARK: UI

/// The bottom bar in voiceover mode.
struct VoiceoverBar: View {
    @ObservedObject var model: EditorModel
    let state: VoiceoverState

    var body: some View {
        HStack(spacing: 10) {
            Button { model.closeVoiceover() } label: {
                Image(systemName: "xmark").font(.system(size: 18, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 46, height: 46).background(Theme.panel2, in: Circle())
            }
            .accessibilityLabel(loc("Close"))
            Text(hint)
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
            Button { model.toggleVoiceoverRecording() } label: { recordButton }
                .accessibilityLabel(loc(state.busy ? "Stop" : "Record"))
            options
        }
        .buttonStyle(.plain)
        .containerRelativeFrame(.horizontal) { w, _ in w - 20 }
    }

    private var hint: String {
        switch state.phase {
        case .ready: return loc("Tap to record your voice over the video")
        case .countdown: return loc("Get ready…")
        case .recording: return loc("Recording, tap to stop")
        }
    }

    private var recordButton: some View {
        ZStack {
            Circle().strokeBorder(.white, lineWidth: 3).frame(width: 54, height: 54)
            if state.busy {
                RoundedRectangle(cornerRadius: 5).fill(Color.red).frame(width: 22, height: 22)
            } else {
                Circle().fill(Color.red).frame(width: 40, height: 40)
            }
        }
        .frame(width: 56, height: 56)
        .animation(.spring(duration: 0.25), value: state.busy)
    }

    private var options: some View {
        Menu {
            Toggle(loc("Mute project sound"), isOn: Binding(get: { state.muteSound }, set: { model.setVoiceoverMute($0) }))
            Toggle(loc("Countdown"), isOn: Binding(get: { state.countdownOn }, set: { model.setVoiceoverCountdown($0) }))
            let inputs = VoiceoverSession.inputs
            if inputs.count > 1 && !state.busy {
                Picker(loc("Microphone"), selection: Binding(get: { state.input ?? "" }, set: { model.setVoiceoverInput($0) })) {
                    ForEach(inputs, id: \.uid) { p in Text(p.portName).tag(p.uid) }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                .frame(width: 46, height: 46).background(Theme.panel2, in: Circle())
        }
        .accessibilityLabel(loc("Options"))
    }
}

/// The take while it records: a red block on its own sound row, growing with the playhead, with the live level.
struct VoiceoverLiveRow: View {
    let from: Double
    let now: Double
    let levels: [Float]
    let px: CGFloat
    let totalWidth: CGFloat

    var body: some View {
        let w = max(4, CGFloat(max(0, now - from)) * px)
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: totalWidth, height: AudioLane.rowHeight)
            ZStack(alignment: .leading) {
                Color.red.opacity(0.85)
                SwiftUI.Canvas { ctx, size in
                    guard !levels.isEmpty else { return }
                    let col: CGFloat = 1.5
                    let cols = max(1, Int(size.width / col))
                    for c in 0..<cols {
                        let lo = c * levels.count / cols, hi = max(lo + 1, (c + 1) * levels.count / cols)
                        let peak = levels[lo..<min(hi, levels.count)].max() ?? 0
                        let h = max(1, CGFloat(peak) * size.height * 0.7)
                        ctx.fill(Path(CGRect(x: CGFloat(c) * col, y: size.height - h, width: col, height: h)),
                                 with: .color(.black.opacity(0.45)))
                    }
                }
                HStack(spacing: 4) {
                    Image(systemName: "mic.fill").font(.system(size: 10, weight: .bold))
                    Text("REC").font(.system(size: 9, weight: .heavy))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .fixedSize()
            }
            .frame(width: w, height: AudioLane.rowHeight)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .offset(x: CGFloat(from) * px)
        }
        .allowsHitTesting(false)
    }
}

/// Over the picture: 3-2-1, then a red REC with the take's length.
struct VoiceoverStatusView: View {
    let state: VoiceoverState
    let now: Double

    var body: some View {
        switch state.phase {
        case .ready:
            EmptyView()
        case .countdown(let n):
            Text("\(n)")
                .font(.system(size: 96, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 12)
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(duration: 0.3), value: n)
                .allowsHitTesting(false)
        case .recording:
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 10, height: 10)
                Text("REC").font(.subheadline.weight(.heavy))
                Text(Self.clock(now - state.from)).font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(.black.opacity(0.75)))
            .allowsHitTesting(false)
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
