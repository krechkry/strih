import AVFoundation
import SwiftUI

/// Listen ("Shazam for cutting"): the real song plays out loud, BOMBOCUT listens through the microphone and lines
/// the robo song up with it. The sound is only held in memory while listening and dropped right after reading it.
@MainActor
final class SongListener: ObservableObject {
    enum Phase: Equatable { case ready, listening, reading, done, failed(String) }
    @Published var phase = Phase.ready
    @Published var seconds = 0.0
    @Published var level: Float = 0
    /// What ShazamKit recognized ("Song by Artist") and where in the song the listening started.
    @Published var recognized: String?
    @Published var songTimeAtStart: Double?
    /// ShazamKit heard another song than the robo one.
    @Published var otherSong: String?
    @Published var result: (map: SongMap, report: ListenReport)?
    private var recorder: MicRecorder?
    private var timer: Timer?
    private var stream: RoboShazam.Stream?
    /// Recognizing was on (the song could start anywhere).
    private var recognizing = false

    func start(_ map: SongMap, recognize: Bool) async {
        guard await VoiceoverSession.permission() else { phase = .failed(ListenError.denied.localizedDescription); return }
        do {
            try MicRecorder.activateSession()
            let r = MicRecorder()
            recognizing = recognize
            songTimeAtStart = nil
            recognized = nil
            otherSong = nil
            if recognize, let s = RoboShazam.Stream(title: map.title, artist: map.artist) {
                stream = s
                s.onMatch = { [weak self] m in
                    Task { @MainActor in
                        guard let self, self.songTimeAtStart == nil else { return }
                        if m.sameSong {
                            self.songTimeAtStart = m.songTimeAtStart
                            self.recognized = String(format: loc("%@ by %@"), m.title, m.artist)
                        } else {
                            self.otherSong = String(format: loc("%@ by %@"), m.title, m.artist)
                        }
                    }
                }
                r.onBuffer = { buf, when in s.append(buf, at: when) }
            }
            try r.start()
            recorder = r
            seconds = 0
            phase = .listening
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick(map) }
            }
        } catch {
            VoiceoverSession.deactivate()
            phase = .failed(error.localizedDescription)
        }
    }

    private func tick(_ map: SongMap) {
        guard phase == .listening, let p = recorder?.progress else { return }
        seconds = p.seconds
        level = p.level
        // the song is over: stop by itself
        let end = songTimeAtStart.map { map.duration - $0 + 2 } ?? map.duration + 15
        if seconds >= end || seconds >= MicRecorder.maxSeconds { Task { await finish(map) } }
    }

    /// Stops listening and reads what was heard. The samples are dropped when this returns.
    func finish(_ map: SongMap) async {
        guard phase == .listening, let r = recorder else { return }
        timer?.invalidate()
        timer = nil
        let x = r.stop()
        recorder = nil
        stream = nil
        VoiceoverSession.deactivate()
        phase = .reading
        let start = songTimeAtStart
        let sr = MicRecorder.sampleRate
        let out: Result<(SongMap, ListenReport), Error> = await Task.detached(priority: .userInitiated) {
            do {
                guard Double(x.count) / sr >= 20 else { throw ListenAnalysis.Failure.tooShort }
                let a = try BeatThis.activations(x)
                return .success(try ListenAnalysis.apply(x, sampleRate: sr, to: map, songTimeAtStart: start, activations: a))
            } catch { return .failure(error) }
        }.value
        switch out {
        case .success(let r):
            result = (r.0, r.1)
            phase = .done
        case .failure(let e):
            if recognizing, start == nil, (e as? ListenAnalysis.Failure) == .noStart {
                phase = .failed(loc("The song wasn't recognized (is the internet on?). Press Start, then start the song from the beginning."))
            } else {
                phase = .failed(Self.message(e))
            }
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        if let r = recorder { _ = r.stop(); VoiceoverSession.deactivate() }
        recorder = nil
        stream = nil
    }

    static func message(_ e: Error) -> String {
        switch e as? ListenAnalysis.Failure {
        case .tooShort: return loc("Too short. Listen to at least 20 seconds of the song.")
        case .noBeat: return loc("No steady beat heard. Turn the song up or hold the phone closer.")
        case .noStart: return loc("The song was already playing. Press Start first, then start the song from the beginning.")
        case nil: return e.localizedDescription
        }
    }
}

struct ListenSheet: View {
    let map: SongMap
    /// The map lined up with the real song.
    let onDone: (SongMap) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var listen = SongListener()
    @State private var recognize = RoboShazam.available

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                switch listen.phase {
                case .ready: ready
                case .listening: listening
                case .reading: reading
                case .done: done
                case .failed(let e): failed(e)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(loc("Listen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(loc("Cancel")) { listen.cancel(); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(listen.phase == .listening || listen.phase == .reading)
        .onDisappear { listen.cancel() }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "ear.badge.waveform").font(.system(size: 44, weight: .bold)).foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
            Text(String(format: loc("Play \"%@\" out loud and hold your phone near it. BOMBOCUT listens to the whole song and lines up the beats, bars and big moments."), map.title))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            line("speaker.wave.2.fill", loc("On another phone or a speaker, or in Spotify or Apple Music on this iPhone (it keeps playing)."))
            if RoboShazam.available {
                Toggle(isOn: $recognize) {
                    Text(loc("Recognize the song (needs the internet)")).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                }
                .tint(Theme.accent)
            }
            line("play.fill", recognize ? loc("Start the song anywhere.") : loc("Press Start, then start the song from the beginning."))
            line("lock.shield", recognize
                 ? loc("The sound stays in memory only and is deleted right after. Recognizing sends a sound fingerprint (not the sound) to Apple's Shazam.")
                 : loc("The sound stays in memory only and is deleted right after. Nothing is saved or sent."))
            Spacer(minLength: 0)
            big(loc("Start")) { Task { await listen.start(map, recognize: recognize) } }
        }
    }

    private var listening: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle().fill(Theme.accent.opacity(0.18))
                    .frame(width: 120 + CGFloat(min(1, listen.level * 3)) * 80, height: 120 + CGFloat(min(1, listen.level * 3)) * 80)
                    .animation(.easeOut(duration: 0.1), value: listen.level)
                Circle().fill(Theme.accent).frame(width: 110, height: 110)
                Image(systemName: "ear.fill").font(.system(size: 44, weight: .bold)).foregroundStyle(.black)
            }
            .frame(height: 210)
            Text(String(format: loc("Listening… %@"), RoboText.clock(listen.seconds)))
                .font(.headline.weight(.bold).monospacedDigit()).foregroundStyle(.white)
            if let r = listen.recognized, let at = listen.songTimeAtStart {
                Text(String(format: loc("Recognized: %@ at %@"), r, RoboText.clock(at + listen.seconds)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).multilineTextAlignment(.center)
            } else if let o = listen.otherSong {
                Text(String(format: loc("That sounds like %@. Is the right song playing?"), o))
                    .font(.footnote.weight(.semibold)).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            Text(String(format: loc("Heard %@ of %@. Press Done when the song ends, or any time after 20 seconds."),
                        RoboText.clock(listen.seconds), RoboText.clock(map.duration)))
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            big(loc("Done")) { Task { await listen.finish(map) } }
                .disabled(listen.seconds < 20)
                .opacity(listen.seconds < 20 ? 0.5 : 1)
        }
    }

    private var reading: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView().tint(Theme.accent)
            Text(loc("Reading the beats…")).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            Spacer()
        }
    }

    @ViewBuilder private var done: some View {
        if let r = listen.result {
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "checkmark.circle.fill").font(.system(size: 56, weight: .bold)).foregroundStyle(Theme.accent)
                Text(r.report.barSure ? loc("Beats and bars lined up with the real song.") : loc("Beats lined up. Check where the bar starts."))
                    .font(.headline.weight(.bold)).foregroundStyle(.white).multilineTextAlignment(.center)
                Text(String(format: loc("%@ BPM, heard %@, big moments: %lld"),
                            r.map.bpm == r.map.bpm.rounded() ? String(Int(r.map.bpm)) : String(format: "%.2f", r.map.bpm),
                            RoboText.clock(r.report.heard), r.report.bigMoments))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                Spacer()
                big(loc("Use it")) { onDone(r.map); dismiss() }
            }
        }
    }

    private func failed(_ e: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "ear.trianglebadge.exclamationmark").font(.system(size: 44, weight: .bold)).foregroundStyle(.orange)
            Text(verbatim: e).font(.subheadline.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            big(loc("Try again")) { listen.phase = .ready }
        }
    }

    private func line(_ icon: String, _ text: String) -> some View {
        Label {
            Text(verbatim: text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).foregroundStyle(Theme.accent)
        }
    }

    private func big(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(.headline.weight(.heavy)).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

/// "Listen to the real song": opens Listen. Says whether the beat was already heard.
struct ListenButton: View {
    let map: SongMap
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "ear.badge.waveform").font(.title3.weight(.bold)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(loc("Listen to the real song")).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    Text(map.gridFrom == "listen" ? loc("Beat heard in the real song. Listen again any time.")
                         : loc("Makes the beat, bars and drops exact."))
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}
