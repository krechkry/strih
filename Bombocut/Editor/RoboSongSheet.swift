import AVFoundation
import SwiftUI

/// Music (the Music library screen): search any song like on Instagram, tap one to hear its robo version, Add puts it on the sound lane.
/// Robo song: search any famous song, get BOMBOCUT's own 8-bit robo stand-in with the same tempo and key on the
/// timeline (beats marked, project BPM set), cut to it, export without it, add the real song when posting.
struct RoboSongSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var hits: [SongHit] = []
    @State private var searching = false
    @State private var error: String?
    @State private var making: SongHit?
    /// 0 tempo and key, 1 the song's parts, 2 the robots play it.
    @State private var makingStep = 0
    /// The song tapped and its robo version, ready to hear and add.
    @State private var ready: (hit: SongHit, map: SongMap, file: String)?
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    /// Which shelf: famous songs as robo versions (online search), or the Bombo Library (AUD-04, coming).
    @State private var shelf = Shelf.songs
    enum Shelf: Hashable { case songs, library }
    @State private var task: Task<Void, Never>?
    @State private var listening = false
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $shelf) {
                    Text(loc("Famous songs")).tag(Shelf.songs)
                    Text(loc("Bombo Library")).tag(Shelf.library)
                }
                .pickerStyle(.segmented)
                .disabled(making != nil || ready != nil)
                if shelf == .library {
                    libraryPlaceholder
                } else {
                    songsShelf
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(loc("Music"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EndButton(end: .close, inBar: true, label: "Cancel") { task?.cancel(); stop(); dismiss() }
                }
            }
        }
        .onAppear { typing = true }
        .onDisappear { task?.cancel(); stop() }
        .sheet(isPresented: $listening) {
            if let r = ready {
                ListenSheet(map: r.map) { heard in relisten(r.hit, heard) }
            }
        }
    }

    /// The robo version again, on the song as it was heard.
    private func relisten(_ h: SongHit, _ map: SongMap) {
        stop()
        task = Task {
            do {
                let file = try await EditorModel.makeRoboFile(map)
                ready = (h, map, file)
                play(file, from: map.labelledSections.first { $0.kind == .chorus || $0.kind == .drop }?.start ?? 0)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The Bombo Library's place (AUD-04): free CC0 and public domain music and sounds that may stay in the export.
    private var libraryPlaceholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(loc("Free music and sound effects"))
                .font(.headline.weight(.bold)).foregroundStyle(.white)
            Text(loc("Hand-picked tracks and sounds you can keep in your export, no credits needed. Coming soon."))
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var songsShelf: some View {
        searchField
        Label(loc("Song search is online. Your videos never leave your phone."), systemImage: "lock.shield")
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        if let ready {
            readyView(ready.hit, ready.map, ready.file)
        } else if let making {
            makingView(making)
        } else if let error {
            Text(verbatim: error)
                .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        } else if hits.isEmpty {
            intro
            Spacer()
        } else {
            results
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(loc("Search any song"), text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
                .onSubmit(search)
                .foregroundStyle(.white)
            if searching { ProgressView().tint(.white) }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .disabled(making != nil)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(loc("Cut to any famous song"))
                .font(.headline.weight(.bold)).foregroundStyle(.white)
            Text(loc("Robo songs are Bombocut's own silly stand-ins. They only copy the song's tempo, key and structure, so you can cut to the beat. Add the real song when you post."))
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(loc("Your export goes out without the robo song. Then pick the real song in Instagram or TikTok, the cuts land on its beat."))
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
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
        .font(.caption2).foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(hits) { h in
                    Button { pick(h) } label: { row(h) }
                        .buttonStyle(.plain)
                }
                credits
            }
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func row(_ h: SongHit) -> some View {
        HStack(spacing: 12) {
            cover(h).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: h.title).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                Text(verbatim: h.artist).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            if h.duration > 0 {
                Text(verbatim: String(format: "%d:%02d", Int(h.duration) / 60, Int(h.duration) % 60))
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
        }
        .padding(8)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    private func cover(_ h: SongHit) -> some View {
        AsyncImage(url: h.cover) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Theme.panel2.overlay(Image(systemName: "music.note").foregroundStyle(Theme.muted))
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func makingView(_ h: SongHit) -> some View {
        VStack(spacing: 14) {
            Spacer()
            cover(h).frame(width: 120, height: 120)
            Text(verbatim: h.title).font(.headline.weight(.bold)).foregroundStyle(.white).multilineTextAlignment(.center)
            ProgressView().tint(Theme.accent)
            Text(loc(["Getting the song details…", "Finding the verses, choruses and drops…", "The robots are playing the whole song…"][min(makingStep, 2)]))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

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

    private func pick(_ h: SongHit) {
        typing = false
        task?.cancel()
        stop()
        making = h
        task = Task {
            makingStep = 0
            let map = await RoboAnalysis.map(for: h) { makingStep = $0 }
            if Task.isCancelled { making = nil; return }
            makingStep = 2
            do {
                let file = try await EditorModel.makeRoboFile(map)
                making = nil
                ready = (h, map, file)
                play(file, from: map.labelledSections.first { $0.kind == .chorus || $0.kind == .drop }?.start ?? 0)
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
                dismiss()
            } catch {
                self.error = error.localizedDescription
                ready = nil
            }
        }
    }

    // MARK: Hearing the robo version (only the robo track, never the original)

    private func play(_ file: String, from t: Double) {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: Paths.mediaURL(file)) else { return }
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

    private func readyView(_ h: SongHit, _ map: SongMap, _ file: String) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button { stop(); ready = nil } label: {
                    Label(loc("Results"), systemImage: "chevron.left").font(.subheadline.weight(.bold))
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                Spacer()
            }
            Spacer(minLength: 0)
            cover(h).frame(width: 150, height: 150)
            VStack(spacing: 2) {
                Text(verbatim: h.title).font(.headline.weight(.bold)).foregroundStyle(.white).multilineTextAlignment(.center)
                Text(verbatim: h.artist).font(.subheadline).foregroundStyle(Theme.muted)
            }
            Text(verbatim: String(format: loc("Robo version: %@ BPM, %@, %@"),
                                  map.bpm == map.bpm.rounded() ? String(Int(map.bpm)) : String(format: "%.1f", map.bpm),
                                  map.keyName, RoboText.clock(map.duration)))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            Button {
                if playing { player?.pause(); playing = false } else if let p = player { p.play(); playing = true } else {
                    play(file, from: 0)
                }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.bold)).foregroundStyle(.black)
                    .frame(width: 64, height: 64)
                    .background(Theme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            RoboRoughHint(map: map)
            ListenButton(map: map) { stop(); listening = true }
            Spacer(minLength: 0)
            Text(loc("Robo songs are Bombocut's own silly stand-ins. They only copy the song's tempo, key and structure, so you can cut to the beat. Add the real song when you post."))
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { add(map) } label: {
                Text(loc("Add")).font(.headline.weight(.heavy)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
        }
    }
}
