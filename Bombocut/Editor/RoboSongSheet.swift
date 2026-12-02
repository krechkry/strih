import SwiftUI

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
    @State private var task: Task<Void, Never>?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                searchField
                Label(loc("Song search is online. Your videos never leave your phone."), systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let making {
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
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(loc("Robo song"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(loc("Cancel")) { task?.cancel(); dismiss() }
                }
            }
        }
        .onAppear { typing = true }
        .onDisappear { task?.cancel() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(loc("Any song: title and artist"), text: $text)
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

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(hits) { h in
                    Button { pick(h) } label: { row(h) }
                        .buttonStyle(.plain)
                }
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
            Text(loc(["Finding the tempo and key…", "Finding the verses, choruses and drops…", "The robots are playing the whole song…"][min(makingStep, 2)]))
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
        guard model.duration >= 1 else {
            error = loc("Add a video first, then the robo song goes under it.")
            hits = []
            return
        }
        typing = false
        task?.cancel()
        making = h
        task = Task {
            makingStep = 0
            let map = await RoboAnalysis.map(for: h) { makingStep = $0 }
            if Task.isCancelled { making = nil; return }
            makingStep = 2
            do {
                try await model.addRoboSong(map)
                dismiss()
            } catch {
                making = nil
                self.error = error.localizedDescription
            }
        }
    }
}

