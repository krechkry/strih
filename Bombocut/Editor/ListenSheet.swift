import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Listen ("Shazam for cutting"): the real song plays out loud, BOMBOCUT listens through the microphone for about
/// 10 seconds and lines the robo song up with it. Or it reads a screen recording or a song file, faster than it
/// plays. The sound is only held in memory and dropped right after reading it.
@MainActor
final class SongListener: ObservableObject {
    enum Phase: Equatable { case ready, listening, reading, done, failed(String) }
    @Published var phase = Phase.ready
    @Published var seconds = 0.0
    @Published var level: Float = 0
    /// Seconds of the song heard (after it started, or since listening began once ShazamKit placed it).
    @Published var songHeard = 0.0
    /// What ShazamKit recognized ("Song by Artist") and where in the song the listening started.
    @Published var recognized: String?
    @Published var songTimeAtStart: Double?
    /// ShazamKit heard another song than the robo one.
    @Published var otherSong: String?
    /// Where the song started in the recording (without ShazamKit: the song is started after Start).
    @Published var musicStartAt: Double?
    @Published var result: (map: SongMap, report: ListenReport)?
    private var recorder: MicRecorder?
    private var timer: Timer?
    private var map: SongMap?
    /// Recognizing was on (the song could start anywhere).
    private var recognizing = false
    private var asking = false
    private var tries = 0
    /// ShazamKit's last answer for the same song: a place only counts when two answers in a row agree (from a few
    /// seconds it now and then picks a repeated part of the song elsewhere).
    private var lastPlace: Double?
    private var lastStartCheck = 0.0
    /// Stop listening after this long whatever happened.
    static let giveUp = 25.0
    static let maxTries = 6

    /// ShazamKit has given up (or isn't asked): the song's start in the recording places it instead.
    private var recognizeDone: Bool { !recognizing || (tries >= Self.maxTries && !asking) }

    func start(_ map: SongMap, recognize: Bool) async {
        guard await VoiceoverSession.permission() else { phase = .failed(ListenError.denied.localizedDescription); return }
        do {
            try MicRecorder.activateSession()
            let r = MicRecorder()
            self.map = map
            recognizing = recognize
            songTimeAtStart = nil
            recognized = nil
            otherSong = nil
            musicStartAt = nil
            asking = false
            tries = 0
            lastPlace = nil
            lastStartCheck = 0
            try r.start()
            recorder = r
            seconds = 0
            songHeard = 0
            phase = .listening
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } catch {
            VoiceoverSession.deactivate()
            phase = .failed(error.localizedDescription)
        }
    }

    private func tick() {
        guard phase == .listening, let r = recorder, let map else { return }
        let p = r.progress
        seconds = p.seconds
        level = p.level
        // ShazamKit: what was heard so far, 3.5 s in and every 3 s after, until it says where in the song this is
        if recognizing, songTimeAtStart == nil, !asking, tries < Self.maxTries, seconds >= 3.5 + Double(tries) * 3 {
            asking = true
            tries += 1
            let x = r.snapshot()
            let want = (map.title, map.artist)
            Task {
                let m = await RoboShazam.songTime(of: x, sampleRate: MicRecorder.sampleRate)
                self.asking = false
                guard self.phase == .listening, self.songTimeAtStart == nil, let m else { return }
                if RoboShazam.same((m.title, m.artist), want) {
                    self.recognized = String(format: loc("%@ by %@"), m.title, m.artist)
                    self.otherSong = nil
                    if let last = self.lastPlace, abs(last - m.at) < 0.06 { self.songTimeAtStart = m.at }
                    self.lastPlace = m.at
                } else {
                    self.otherSong = String(format: loc("%@ by %@"), m.title, m.artist)
                }
            }
        }
        // where the song starts in the recording (twice a second, until found)
        if musicStartAt == nil, seconds - lastStartCheck >= 0.5 {
            lastStartCheck = seconds
            musicStartAt = ListenAnalysis.musicStart(r.snapshot(), sampleRate: MicRecorder.sampleRate)
        }
        let placed = songTimeAtStart != nil || (recognizeDone && musicStartAt != nil)
        songHeard = placed ? seconds - (musicStartAt ?? 0) : 0
        if (placed && songHeard >= ListenAnalysis.quickSeconds) || seconds >= Self.giveUp {
            Task { await finish() }
        }
    }

    /// Stops listening and reads what was heard. The samples are dropped when this returns.
    func finish() async {
        guard phase == .listening, let r = recorder, let map else { return }
        timer?.invalidate()
        timer = nil
        let x = r.stop()
        recorder = nil
        VoiceoverSession.deactivate()
        phase = .reading
        // no two answers agreed in time: the last one, unless the song's start in the recording places it
        let start = songTimeAtStart ?? (musicStartAt == nil ? lastPlace : nil)
        let sr = MicRecorder.sampleRate
        let out: Result<(SongMap, ListenReport), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let a = try BeatThis.activations(x)
                return .success(try ListenAnalysis.applyQuick(x, sampleRate: sr, to: map, songTimeAtStart: start, activations: a))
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

    /// Reads a screen recording or a song file: the whole song, faster than it plays. `deleteAfter`: the file is
    /// BOMBOCUT's own temp copy (from Photos) and is deleted right after reading; a file from Files stays where it
    /// is and is only read.
    func read(_ url: URL, map: SongMap, recognize: Bool, scoped: Bool, deleteAfter: Bool) async {
        self.map = map
        recognizing = recognize
        phase = .reading
        let sr = BeatThis.sampleRate
        let out: Result<(SongMap, ListenReport), Error> = await Task.detached(priority: .userInitiated) {
            let x = await BeatDetector.samples(url)
            if deleteAfter { try? FileManager.default.removeItem(at: url) }
            if scoped { url.stopAccessingSecurityScopedResource() }
            do {
                guard let x, x.count > Int(sr) else { throw ListenError.noSound }
                // where in the song the file starts (ShazamKit), while Beat This! reads the beats
                async let place = recognize ? RoboShazam.songTime(of: x, sampleRate: sr) : nil
                let a = try BeatThis.activations(x)
                var start: Double?
                if let m = await place, RoboShazam.same((m.title, m.artist), (map.title, map.artist)) { start = m.at }
                if Double(x.count) / sr >= 20 {
                    return .success(try ListenAnalysis.apply(x, sampleRate: sr, to: map, songTimeAtStart: start, activations: a))
                }
                return .success(try ListenAnalysis.applyQuick(x, sampleRate: sr, to: map, songTimeAtStart: start, activations: a))
            } catch { return .failure(error) }
        }.value
        switch out {
        case .success(let r):
            result = (r.0, r.1)
            phase = .done
        case .failure(let e):
            if (e as? ListenAnalysis.Failure) == .noStart {
                phase = .failed(loc("Couldn't tell where in the song the recording starts. Turn on recognizing the song, or record the song from its beginning."))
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
    }

    static func message(_ e: Error) -> String {
        switch e as? ListenAnalysis.Failure {
        case .tooShort: return loc("Too little of the song heard. Turn it up or hold the phone closer.")
        case .noBeat: return loc("No steady beat heard. Turn the song up or hold the phone closer.")
        case .noStart: return loc("The song was already playing. Press Start first, then start the song from the beginning.")
        case nil: return e.localizedDescription
        }
    }
}

/// A screen recording picked in Photos, copied to temp for reading (deleted right after).
struct ListenMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("listen-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return ListenMovie(url: dest)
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
    @State private var movieItem: PhotosPickerItem?
    @State private var pickingFile = false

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
                    EndButton(end: .close, inBar: true, label: "Cancel") { listen.cancel(); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(listen.phase == .listening || listen.phase == .reading)
        .onDisappear { listen.cancel() }
        .onChange(of: movieItem) { _, item in
            guard let item else { return }
            movieItem = nil
            Task {
                listen.phase = .reading
                guard let m = try? await item.loadTransferable(type: ListenMovie.self) else {
                    listen.phase = .failed(ListenError.noSound.localizedDescription)
                    return
                }
                await listen.read(m.url, map: map, recognize: recognize, scoped: false, deleteAfter: true)
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.audio, .movie]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            Task { await listen.read(url, map: map, recognize: recognize, scoped: scoped, deleteAfter: false) }
        }
    }

    private var ready: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "ear.badge.waveform").font(.system(size: 44, weight: .bold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                Text(String(format: loc("Play \"%@\" out loud and hold your phone near it. About 10 seconds are enough to line up the beats and bars of the whole song."), map.title))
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
                big(loc("Start")) { Task { await listen.start(map, recognize: recognize) } }
                    .padding(.top, 4)
                Text(loc("Or read the song from a screen recording or a song file. It takes a few seconds, the sound isn't kept."))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                HStack(spacing: 10) {
                    PhotosPicker(selection: $movieItem, matching: .videos, preferredItemEncoding: .current) {
                        small("rectangle.on.rectangle", loc("Screen recording"))
                    }
                    Button { pickingFile = true } label: { small("doc.badge.waveform", loc("Song file")) }
                }
                .buttonStyle(.plain)
            }
        }
        .scrollIndicators(.hidden)
    }

    private var listening: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle().fill(Theme.accent.opacity(0.18))
                    .frame(width: 120 + CGFloat(min(1, listen.level * 3)) * 80, height: 120 + CGFloat(min(1, listen.level * 3)) * 80)
                    .animation(.easeOut(duration: 0.1), value: listen.level)
                Circle().trim(from: 0, to: min(1, listen.songHeard / ListenAnalysis.quickSeconds))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 128, height: 128)
                    .animation(.linear(duration: 0.1), value: listen.songHeard)
                Circle().fill(Theme.accent).frame(width: 110, height: 110)
                Image(systemName: "ear.fill").font(.system(size: 44, weight: .bold)).foregroundStyle(.black)
            }
            .frame(height: 210)
            Text(String(format: loc("Listening… %@"), RoboText.clock(listen.seconds)))
                .font(.headline.weight(.bold).monospacedDigit()).foregroundStyle(.white)
            Group {
                if let r = listen.recognized, let at = listen.songTimeAtStart {
                    Text(String(format: loc("Recognized: %@ at %@"), r, RoboText.clock(at + listen.seconds)))
                        .foregroundStyle(Theme.accent)
                } else if let r = listen.recognized {
                    Text(String(format: loc("Recognized: %@. Checking where in the song…"), r))
                        .foregroundStyle(Theme.accent)
                } else if let o = listen.otherSong {
                    Text(String(format: loc("That sounds like %@. Is the right song playing?"), o))
                        .foregroundStyle(.orange)
                } else if recognize, listen.musicStartAt == nil || listen.songHeard == 0 {
                    Text(loc("Recognizing the song…")).foregroundStyle(Theme.muted)
                } else if listen.musicStartAt == nil {
                    Text(loc("Waiting for the song to start…")).foregroundStyle(Theme.muted)
                } else {
                    Text(loc("Got the start. A few more seconds…")).foregroundStyle(Theme.muted)
                }
            }
            .font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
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
                Text(String(format: loc("%@ BPM, heard %@"),
                            r.map.bpm == r.map.bpm.rounded() ? String(Int(r.map.bpm)) : String(format: "%.2f", r.map.bpm),
                            RoboText.clock(r.report.heard)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                if r.report.tempoPinned {
                    Text(loc("Tempo checked between two places in the song, the beat holds to the end."))
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                if r.report.bigMoments > 0 {
                    Text(String(format: loc("Big moments: %lld"), r.report.bigMoments))
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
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

    private func small(_ icon: String, _ title: String) -> some View {
        Label(title, systemImage: icon)
            .font(.footnote.weight(.bold)).foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// A quiet tip while the robo song is only a rough guess (from the song's details: no sound of it heard yet).
struct RoboRoughHint: View {
    let map: SongMap

    var body: some View {
        if map.gridFrom != "listen" {
            Label {
                Text(loc("Rough guess for now. Play Listen or pick a screen recording so the beats land."))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "sparkles").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
                         : loc("About 10 seconds, or a screen recording. Makes the beat and bars exact."))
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
