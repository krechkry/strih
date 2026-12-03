import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Mac (block 34): Music as a tab of the workspace left of the video, like the music browser of a Mac editor.
/// The same Music as on the iPhone (`RoboSongSheet`): search a song, click it to hear its robo version, add it to
/// the sound track. Listen runs right here: the Mac's microphone (with ShazamKit, if on), or a song file or screen
/// recording dragged in from the Finder. Song search only gets the song's details from Deezer and iTunes, never any
/// sound (docs/music-zdroje.md); LRCLIB stays off (`SongMapSource.lrclibOn`).
struct MacMusicPanel: View {
    @ObservedObject var model: EditorModel
    @Environment(\.mac) private var mac
    @State private var text = ""
    @State private var hits: [SongHit] = []
    @State private var searching = false
    @State private var error: String?
    @State private var making: SongHit?
    /// 0 tempo and key, 1 the song's parts, 2 the robots play it.
    @State private var makingStep = 0
    /// The song clicked and its robo version, ready to hear and add.
    @State private var ready: Ready?
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var task: Task<Void, Never>?
    @StateObject private var listen = SongListener()
    @State private var recognize = RoboShazam.available
    @State private var pickingFile = false
    @FocusState private var typing: Bool

    struct Ready: Equatable {
        var hit: SongHit
        var map: SongMap
        var file: String
    }

    /// What Listen lines up: the song picked here (not added yet), or the robo song selected on the timeline.
    private enum Target { case picked(Ready), timeline(AudioItem) }

    private var target: Target? {
        if let ready { return .picked(ready) }
        if let i = model.selectedAudioIndex, model.project.audio[i].isRobo { return .timeline(model.project.audio[i]) }
        return nil
    }

    private var targetMap: SongMap? {
        switch target {
        case .picked(let r): return r.map
        case .timeline(let a): return a.robo
        case nil: return nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: mac.pt(10)) {
                searchField
                Label(loc("Song search is online. Your videos never leave this Mac."), systemImage: "lock.shield")
                    .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let ready {
                    readyView(ready)
                } else if let making {
                    makingView(making)
                } else {
                    if case .timeline(let a)? = target, let map = a.robo { timelineSong(a, map) }
                    if let error {
                        Text(verbatim: error)
                            .font(.pFootnote.weight(.semibold)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if hits.isEmpty {
                        if target == nil { intro }
                    } else {
                        results
                    }
                }
            }
            .padding(.horizontal, mac.pt(12))
            .padding(.vertical, mac.pt(10))
        }
        .contentMargins(.trailing, mac.pt(8), for: .scrollContent)
        // a song file or a screen recording from the Finder: read it for the beat (nothing kept)
        .fileDrop(targetMap == nil ? "Pick a song first, then drop its file here" : "Read the beat from this file") { urls in
            readFile(urls.first, copied: true)
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.audio, .movie]) { result in
            guard case .success(let url) = result else { return }
            readFile(url, copied: false)
        }
        .onDisappear { task?.cancel(); stop(); listen.cancel() }
        .onChange(of: model.selectedAudioID) { _, _ in
            // another sound picked on the timeline: Listen starts over for it
            if ready == nil, listen.phase != .listening, listen.phase != .reading { listen.phase = .ready }
        }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: mac.pt(8)) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(loc("Search any song"), text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
                .onSubmit(search)
                .font(.pSubheadline)
                .foregroundStyle(.white)
            if searching { ProgressView().controlSize(.small).tint(.white) }
            if !text.isEmpty && !searching {
                Button { text = ""; hits = []; error = nil; typing = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help(loc("Clear"))
            }
        }
        .padding(.horizontal, mac.pt(10))
        .frame(height: mac.pt(32))
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(8)))
        .disabled(making != nil)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: mac.pt(8)) {
            Text(loc("Cut to any famous song"))
                .font(.pHeadline.weight(.bold)).foregroundStyle(.white)
            Text(loc("Robo songs are Bombocut's own silly stand-ins. They only copy the song's tempo, key and structure, so you can cut to the beat. Add the real song when you post."))
                .font(.pFootnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(loc("Your export goes out without the robo song. Then pick the real song in Instagram or TikTok, the cuts land on its beat."))
                .font(.pFootnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, mac.pt(4))
    }

    private var results: some View {
        LazyVStack(spacing: mac.pt(4)) {
            ForEach(hits) { h in
                Button { pick(h) } label: { row(h) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .contextMenu {
                        Button { pick(h) } label: { Label(loc("Hear the robo version"), systemImage: "play.fill") }
                        Button { pick(h, thenAdd: true) } label: {
                            Label(loc("Add to the sound track"), systemImage: "plus.circle")
                        }
                    }
            }
            credits
        }
    }

    private func row(_ h: SongHit) -> some View {
        HStack(spacing: mac.pt(10)) {
            cover(h).frame(width: mac.pt(40), height: mac.pt(40))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: h.title).font(.pSubheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                Text(verbatim: h.artist).font(.pFootnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            if h.duration > 0 {
                Text(verbatim: RoboText.clock(h.duration))
                    .font(.pFootnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
        }
        .padding(mac.pt(6))
        .background(Theme.panel2.opacity(0.6), in: RoundedRectangle(cornerRadius: mac.pt(10)))
        .contentShape(Rectangle())
    }

    private func cover(_ h: SongHit) -> some View {
        AsyncImage(url: h.cover) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Theme.panel2.overlay(Image(systemName: "music.note").foregroundStyle(Theme.muted))
        }
        .clipShape(RoundedRectangle(cornerRadius: mac.pt(6)))
    }

    /// Where the song data comes from (the services ask to be named): under the results.
    private var credits: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(loc("Song search by Deezer."))
            if hits.contains(where: { $0.source == .itunes }) {
                Text(loc("Some results provided courtesy of iTunes."))
            }
            if SongMapSource.lrclibOn {
                Text(loc("Song parts from the times of lyrics at LRCLIB (lrclib.net)."))
            }
        }
        .font(.pCaption2).foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, mac.pt(6))
    }

    private func makingView(_ h: SongHit) -> some View {
        VStack(spacing: mac.pt(10)) {
            cover(h).frame(width: mac.pt(96), height: mac.pt(96))
            Text(verbatim: h.title).font(.pHeadline.weight(.bold)).foregroundStyle(.white).multilineTextAlignment(.center)
            ProgressView().tint(Theme.accent)
            Text(loc(["Getting the song details…", "Finding the verses, choruses and drops…", "The robots are playing the whole song…"][min(makingStep, 2)]))
                .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button(loc("Cancel")) { task?.cancel(); making = nil }
                .buttonStyle(.plain).font(.pFootnote.weight(.bold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, mac.pt(16))
    }

    // MARK: A song picked

    private func readyView(_ r: Ready) -> some View {
        VStack(alignment: .leading, spacing: mac.pt(10)) {
            Button { stop(); listen.cancel(); listen.phase = .ready; ready = nil } label: {
                Label(loc("Results"), systemImage: "chevron.left").font(.pFootnote.weight(.bold))
            }
            .buttonStyle(.plain).foregroundStyle(.white)
            HStack(alignment: .center, spacing: mac.pt(12)) {
                cover(r.hit).frame(width: mac.pt(72), height: mac.pt(72))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: r.hit.title).font(.pHeadline.weight(.bold)).foregroundStyle(.white).lineLimit(2)
                    Text(verbatim: r.hit.artist).font(.pFootnote).foregroundStyle(Theme.muted).lineLimit(1)
                    Text(verbatim: info(r.map)).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                Button { togglePlay(r) } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: mac.pt(16), weight: .bold)).foregroundStyle(.black)
                        .frame(width: mac.pt(40), height: mac.pt(40))
                        .background(Theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .help(loc(playing ? "Pause" : "Play"))
            }
            Button { add(r.map) } label: {
                Label(loc("Add to the sound track"), systemImage: "plus")
                    .font(.pSubheadline.weight(.heavy)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: mac.pt(34))
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: mac.pt(10)))
            }
            .buttonStyle(.plain)
            RoboRoughHint(map: r.map)
            listenBox(r.map)
            Text(loc("Robo songs are Bombocut's own silly stand-ins. They only copy the song's tempo, key and structure, so you can cut to the beat. Add the real song when you post."))
                .font(.pCaption).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The robo song selected on the timeline: Listen lines it up where it is.
    private func timelineSong(_ a: AudioItem, _ map: SongMap) -> some View {
        VStack(alignment: .leading, spacing: mac.pt(8)) {
            HStack(spacing: mac.pt(6)) {
                Image(systemName: "music.quarternote.3").foregroundStyle(Theme.accent)
                Text(verbatim: map.title).font(.pSubheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(verbatim: info(map)).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            RoboRoughHint(map: map)
            listenBox(map)
        }
        .padding(mac.pt(10))
        .background(Theme.panel2.opacity(0.5), in: RoundedRectangle(cornerRadius: mac.pt(12)))
    }

    private func info(_ map: SongMap) -> String {
        String(format: loc("Robo version: %@ BPM, %@, %@"),
               map.bpm == map.bpm.rounded() ? String(Int(map.bpm)) : String(format: "%.1f", map.bpm),
               map.keyName, RoboText.clock(map.duration))
    }

    // MARK: Listen (the Mac's microphone, or a file from the Finder)

    @ViewBuilder
    private func listenBox(_ map: SongMap) -> some View {
        VStack(alignment: .leading, spacing: mac.pt(8)) {
            HStack(spacing: mac.pt(6)) {
                Image(systemName: "ear.badge.waveform").foregroundStyle(Theme.accent)
                Text(loc("Listen to the real song")).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
            }
            switch listen.phase {
            case .ready: listenReady(map)
            case .listening: listening
            case .reading:
                HStack(spacing: mac.pt(8)) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text(loc("Reading the beats…")).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            case .done: heard
            case .failed(let e):
                Text(verbatim: e).font(.pFootnote.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                smallButton("arrow.clockwise", loc("Try again")) { listen.phase = .ready }
            }
        }
        .padding(mac.pt(10))
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(12)))
    }

    @ViewBuilder
    private func listenReady(_ map: SongMap) -> some View {
        Text(map.gridFrom == "listen" ? loc("Beat heard in the real song. Listen again any time.")
             : String(format: loc("Play \"%@\" out loud near this Mac. About 10 seconds are enough to line up the beats and bars of the whole song."), map.title))
            .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        if RoboShazam.available {
            Toggle(isOn: $recognize) {
                Text(loc("Recognize the song (needs the internet)")).font(.pFootnote.weight(.semibold)).foregroundStyle(.white)
            }
            .tint(Theme.accent)
        }
        Text(recognize ? loc("Start the song anywhere.") : loc("Press Start, then start the song from the beginning."))
            .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
        HStack(spacing: mac.pt(8)) {
            smallButton("mic.fill", loc("Start"), lime: true) { stop(); Task { await listen.start(map, recognize: recognize) } }
            smallButton("doc.badge.waveform", loc("Song file…")) { pickingFile = true }
        }
        Text(loc("Or drag a song file or a screen recording here from the Finder. It is only read on this Mac, the sound isn't kept."))
            .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        Text(recognize
             ? loc("The sound stays in memory only and is deleted right after. Recognizing sends a sound fingerprint (not the sound) to Apple's Shazam.")
             : loc("The sound stays in memory only and is deleted right after. Nothing is saved or sent."))
            .font(.pCaption2.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var listening: some View {
        VStack(alignment: .leading, spacing: mac.pt(6)) {
            HStack(spacing: mac.pt(10)) {
                ZStack {
                    Circle().fill(Theme.accent.opacity(0.2))
                        .frame(width: mac.pt(28) + CGFloat(min(1, listen.level * 3)) * mac.pt(14))
                        .animation(.easeOut(duration: 0.1), value: listen.level)
                    Image(systemName: "ear.fill").font(.system(size: mac.pt(14), weight: .bold)).foregroundStyle(Theme.accent)
                }
                .frame(width: mac.pt(44), height: mac.pt(44))
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: loc("Listening… %@"), RoboText.clock(listen.seconds)))
                        .font(.pSubheadline.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                    ProgressView(value: min(1, listen.songHeard / ListenAnalysis.quickSeconds)).tint(Theme.accent)
                }
            }
            Group {
                if let r = listen.recognized, let at = listen.songTimeAtStart {
                    Text(String(format: loc("Recognized: %@ at %@"), r, RoboText.clock(at + listen.seconds))).foregroundStyle(Theme.accent)
                } else if let r = listen.recognized {
                    Text(String(format: loc("Recognized: %@. Checking where in the song…"), r)).foregroundStyle(Theme.accent)
                } else if let o = listen.otherSong {
                    Text(String(format: loc("That sounds like %@. Is the right song playing?"), o)).foregroundStyle(.orange)
                } else if recognize, listen.musicStartAt == nil || listen.songHeard == 0 {
                    Text(loc("Recognizing the song…")).foregroundStyle(Theme.muted)
                } else if listen.musicStartAt == nil {
                    Text(loc("Waiting for the song to start…")).foregroundStyle(Theme.muted)
                } else {
                    Text(loc("Got the start. A few more seconds…")).foregroundStyle(Theme.muted)
                }
            }
            .font(.pFootnote.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            smallButton("stop.fill", loc("Stop")) { Task { await listen.finish() } }
        }
    }

    @ViewBuilder private var heard: some View {
        if let r = listen.result {
            Label(r.report.barSure ? loc("Beats and bars lined up with the real song.") : loc("Beats lined up. Check where the bar starts."),
                  systemImage: "checkmark.circle.fill")
                .font(.pFootnote.weight(.bold)).foregroundStyle(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
            Text(String(format: loc("%@ BPM, heard %@"),
                        r.map.bpm == r.map.bpm.rounded() ? String(Int(r.map.bpm)) : String(format: "%.2f", r.map.bpm),
                        RoboText.clock(r.report.heard)))
                .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            if r.report.bigMoments > 0 {
                Text(String(format: loc("Big moments: %lld"), r.report.bigMoments))
                    .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: mac.pt(8)) {
                smallButton("checkmark", loc("Use it"), lime: true) { use(r.map) }
                smallButton("arrow.clockwise", loc("Try again")) { listen.phase = .ready }
            }
        }
    }

    private func smallButton(_ icon: String, _ title: String, lime: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.pFootnote.weight(.bold)).foregroundStyle(lime ? .black : .white)
                .padding(.horizontal, mac.pt(12))
                .frame(minHeight: mac.pt(28))
                .background(lime ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: mac.pt(8)))
        }
        .buttonStyle(.plain)
    }

    /// A file from the Finder or the file window: read for the beat, then let go (a copy of ours is deleted).
    private func readFile(_ url: URL?, copied: Bool) {
        guard let url else { return }
        guard let map = targetMap else {
            error = loc("Pick a song first, then drop its file here.")
            return
        }
        guard listen.phase != .listening, listen.phase != .reading else { return }
        stop()
        let scoped = url.startAccessingSecurityScopedResource()
        // a dropped file the system only lent us is copied to our temp folder first: that copy goes right after
        let ours = copied && url.path.hasPrefix(FileManager.default.temporaryDirectory.path)
        Task { await listen.read(url, map: map, recognize: recognize, scoped: scoped, deleteAfter: ours) }
    }

    /// The map lined up with the real song: a new robo version of the picked song, or the song on the timeline.
    private func use(_ map: SongMap) {
        listen.phase = .ready
        listen.result = nil
        switch target {
        case .picked(let r):
            stop()
            task = Task {
                do {
                    let file = try await EditorModel.makeRoboFile(map)
                    ready = Ready(hit: r.hit, map: map, file: file)
                    play(file, from: map.labelledSections.first { $0.kind == .chorus || $0.kind == .drop }?.start ?? 0)
                } catch {
                    self.error = error.localizedDescription
                }
            }
        case .timeline(let a):
            Task { await model.replaceRoboMap(a.id, with: map) }
        case nil:
            break
        }
    }

    // MARK: Actions

    private func search() {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        task?.cancel()
        searching = true
        error = nil
        task = Task {
            defer { searching = false }
            do {
                let found = try await SongSearch.search(q)
                if Task.isCancelled { return }
                hits = found
            } catch is CancellationError {
            } catch {
                hits = []
                self.error = error.localizedDescription
            }
        }
    }

    private func pick(_ h: SongHit, thenAdd: Bool = false) {
        typing = false
        task?.cancel()
        stop()
        listen.cancel()
        listen.phase = .ready
        making = h
        error = nil
        task = Task {
            makingStep = 0
            let map = await RoboAnalysis.map(for: h) { makingStep = $0 }
            if Task.isCancelled { making = nil; return }
            makingStep = 2
            do {
                let file = try await EditorModel.makeRoboFile(map)
                making = nil
                if thenAdd {
                    add(map)
                } else {
                    ready = Ready(hit: h, map: map, file: file)
                    play(file, from: map.labelledSections.first { $0.kind == .chorus || $0.kind == .drop }?.start ?? 0)
                }
            } catch {
                making = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func add(_ map: SongMap) {
        guard model.duration >= 1 else {
            error = loc("Add a video first, then the robo song goes under it.")
            ready = nil
            return
        }
        stop()
        Task {
            do {
                try await model.addRoboSong(map)
                ready = nil
                model.showNote(String(format: loc("Robo: %@"), map.title))
            } catch {
                self.error = error.localizedDescription
                ready = nil
            }
        }
    }

    // MARK: Hearing the robo version (only the robo track, never the original)

    private func togglePlay(_ r: Ready) {
        if playing { player?.pause(); playing = false } else if let p = player { model.pause(); p.play(); playing = true } else {
            play(r.file, from: 0)
        }
    }

    private func play(_ file: String, from t: Double) {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: Paths.mediaURL(file)) else { return }
        model.pause()
        p.currentTime = min(t, max(0, p.duration - 1))
        p.play()
        player = p
        playing = true
    }

    private func stop() {
        player?.stop()
        player = nil
        playing = false
    }
}
