import AVFoundation
import SwiftUI

/// Sound library (Bombo Library, AUD-04): free music and sound effects, CC0 or public domain, so they stay in the
/// export. Tabs Music / Sound effects / Liked, categories, search. Tap a row to hear it, + puts it at the playhead
/// as a normal sound, the heart keeps it in Liked. The starter set is in the app; the rest downloads once and then
/// works offline.
struct SoundLibrarySheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var library = SoundLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab = SoundLibrary.Tab.music
    @State private var category: String?
    @State private var search = ""
    @State private var player: AVAudioPlayer?
    @State private var playingID: String?
    @State private var loadingID: String?
    @State private var error: String?
    @State private var info: LibraryItem?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Picker("", selection: $tab) {
                    Text(loc("Music")).tag(SoundLibrary.Tab.music)
                    Text(loc("Sound effects")).tag(SoundLibrary.Tab.sfx)
                    Text(loc("Liked")).tag(SoundLibrary.Tab.liked)
                }
                .pickerStyle(.segmented)
                .onChange(of: tab) { category = nil }
                searchField
                if tab != .liked { categoryChips }
                if let error {
                    Text(verbatim: error)
                        .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                list
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(loc("Sound library"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(loc("Close")) { stop(); dismiss() }
                }
            }
        }
        .task { await library.refresh() }
        .onDisappear { stop() }
        .sheet(item: $info) { item in LibraryInfo(item: item).presentationDetents([.medium]) }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(loc("Search sounds"), text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).frame(height: 40)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(nil)
                ForEach(library.categories(tab), id: \.self) { chip($0) }
            }
        }
    }

    private func chip(_ c: String?) -> some View {
        let on = category == c
        return Button { category = c } label: {
            Text(verbatim: c.map(library.categoryName) ?? loc("All"))
                .font(.footnote.weight(.bold))
                .padding(.horizontal, 12).frame(height: 30)
                .foregroundStyle(on ? .black : .white)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var list: some View {
        let items = library.list(tab, category: category, search: search)
        let gone = tab == .liked && search.isEmpty ? library.goneLiked : []
        if items.isEmpty && gone.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(loc(tab == .liked ? "Tap the heart on a sound to keep it here." : "Nothing found."))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                if !library.online && tab != .liked {
                    Text(loc("Only the sounds inside the app for now. Connect to the internet for the whole library."))
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(.top, 12)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if tab == .liked {
                        ForEach(items) { row($0) }
                        ForEach(gone, id: \.id) { goneRow(id: $0.id, title: $0.title) }
                    } else {
                        ForEach(library.sections(items, category: category)) { section in
                            if let t = section.title {
                                Text(verbatim: t)
                                    .font(.caption.weight(.heavy)).foregroundStyle(Theme.muted)
                                    .textCase(.uppercase)
                                    .padding(.top, 14).padding(.bottom, 2)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(section.items) { row($0) }
                        }
                    }
                    footer
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var footer: some View {
        Text(loc("Every sound here is CC0 or public domain: it can stay in your video, no credits needed."))
            .font(.caption).foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 16)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: LibraryItem) -> some View {
        let playing = playingID == item.id
        let busy = loadingID == item.id || library.downloading.contains(item.id)
        return HStack(spacing: 10) {
            Button { preview(item) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(Theme.panel2)
                        if busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: playing ? "stop.fill" : "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(playing ? Theme.accent : .white)
                        }
                    }
                    .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.displayTitle)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(verbatim: "\(library.subtypeName(item) ?? library.categoryName(item.category)) · \(Self.length(item.duration))")
                            if library.localFile(item) == nil {
                                Image(systemName: "icloud.and.arrow.down").accessibilityLabel(loc("Not downloaded"))
                            }
                        }
                        .font(.caption).foregroundStyle(Theme.muted)
                        if item.mayGetFlagged {
                            Label(loc("Platforms may flag it by mistake"), systemImage: "exclamationmark.triangle")
                                .font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.displayTitle)
            .accessibilityHint(loc(playing ? "Stops the preview" : "Plays a preview"))
            Button { info = item } label: {
                Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    .frame(width: 32, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("License"))
            Button { library.toggleLike(item) } label: {
                Image(systemName: library.isLiked(item) ? "heart.fill" : "heart")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(library.isLiked(item) ? Theme.accent : .white)
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc(library.isLiked(item) ? "Unlike" : "Like"))
            Button { add(item) } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel(loc("Add at the playhead"))
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    /// A liked sound that left the library: named, can't be played or added, the heart takes it away.
    private func goneRow(id: String, title: String?) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Theme.panel2)
                Image(systemName: "speaker.slash").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title ?? loc("Sound"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Text(loc("No longer in the library"))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            Button { library.forget(id) } label: {
                Image(systemName: "heart.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Unlike"))
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    static func length(_ s: Double) -> String {
        s < 10 ? String(format: "%.1f s", s) : String(format: "%d:%02d", Int(s) / 60, Int(s) % 60)
    }

    // MARK: Actions

    private func preview(_ item: LibraryItem) {
        if playingID == item.id { stop(); return }
        stop()
        error = nil
        loadingID = item.id
        Task {
            defer { if loadingID == item.id { loadingID = nil } }
            do {
                let url = try await library.file(item)
                guard loadingID == item.id else { return }   // another row was tapped meanwhile
                let p = try AVAudioPlayer(contentsOf: url)
                p.play()
                player = p
                playingID = item.id
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    private func add(_ item: LibraryItem) {
        stop()
        error = nil
        loadingID = item.id
        Task {
            defer { loadingID = nil }
            do {
                let url = try await library.file(item)
                await model.addAudioFile(url, name: item.displayTitle)
                if model.audioError == nil { dismiss() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Where a library sound comes from: license, author, source page.
private struct LibraryInfo: View {
    let item: LibraryItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: item.displayTitle).font(.headline.weight(.bold)).foregroundStyle(.white)
            line("License", item.licenseName)
            line("Author", item.author)
            if let pack = item.pack { line("Pack", pack) }
            if let checked = item.checked { line("Checked", checked) }
            if let u = URL(string: item.source) {
                Link(destination: u) { Label(loc("Source page"), systemImage: "safari") }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            if item.mayGetFlagged {
                Text(loc("This piece is public domain, so you may use it. Famous classical music is still sometimes flagged by platform bots (Content ID and similar) by mistake; you can dispute such a claim."))
                    .font(.footnote).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(loc("CC0 and public domain: free to use in your videos, also commercially, no credits needed."))
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg.ignoresSafeArea())
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(loc(label)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 90, alignment: .leading)
            Text(verbatim: value).font(.subheadline).foregroundStyle(.white)
        }
    }
}
