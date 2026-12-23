import AVFoundation
import SwiftUI

/// Sound library (Bombo Library, AUD-04): free music and sound effects, CC0 or public domain, so they stay in the
/// export. A big window over the editor (like Fonts): Music / Sound effects switch, search, the heart filter for
/// liked sounds, categories with icons (an overview of tiles first, then the sounds grouped by subtype). Tap a row to
/// hear it (that downloads only that one file and keeps it for offline), + puts it at the playhead as a normal sound.
struct SoundLibrarySheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var library = SoundLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("soundLibrary.tab") private var tabRaw = SoundLibrary.Tab.sfx.rawValue
    @State private var category: String?
    @State private var likedOnly = false
    @State private var search = ""
    @State private var player: AVAudioPlayer?
    @State private var playingID: String?
    @State private var loadingID: String?
    @State private var error: String?
    @State private var info: LibraryItem?

    private var tab: SoundLibrary.Tab { tabRaw == SoundLibrary.Tab.music.rawValue ? .music : .sfx }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(loc("Sound library")).font(.title3.weight(.heavy)).foregroundStyle(.white)
                Spacer()
                DoneCheck(size: 32, fill: Theme.check, ink: Theme.bg, label: "Close") { stop(); dismiss() }
            }
            kindSwitch
            searchField
            chips
            if let error {
                Text(verbatim: error)
                    .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .background(Theme.bg.ignoresSafeArea())
        .task { await library.refresh() }
        .onDisappear { stop() }
        .sheet(item: $info) { item in LibraryInfo(item: item).presentationDetents([.medium]) }
    }

    /// Music or sound effects: two big halves, so it's always clear which library you are in.
    private var kindSwitch: some View {
        HStack(spacing: 6) {
            kindButton(.music, "Music", "music.note")
            kindButton(.sfx, "Sound effects", "waveform")
        }
        .padding(4)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private func kindButton(_ t: SoundLibrary.Tab, _ title: String, _ icon: String) -> some View {
        let on = tab == t
        return Button {
            guard !on else { return }
            tabRaw = t.rawValue
            category = nil
        } label: {
            Label(loc(title), systemImage: icon)
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity).frame(height: 38)
                .foregroundStyle(on ? .black : .white.opacity(0.85))
                .background(on ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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

    /// The heart (only liked sounds), All (the overview), then the categories with their icons.
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button { likedOnly.toggle() } label: {
                    Image(systemName: likedOnly ? "heart.fill" : "heart")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 18)
                        .padding(.horizontal, 11).frame(height: 30)
                        .foregroundStyle(likedOnly ? .black : .white)
                        .background(likedOnly ? Theme.accent : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Liked"))
                .accessibilityAddTraits(likedOnly ? .isSelected : [])
                chip(nil)
                ForEach(library.categories(tab), id: \.self) { chip($0) }
            }
        }
    }

    private func chip(_ c: String?) -> some View {
        let on = category == c
        return Button { category = c } label: {
            HStack(spacing: 5) {
                if let c { Image(systemName: library.icon(category: c)).font(.system(size: 11, weight: .bold)) }
                Text(verbatim: c.map(library.categoryName) ?? loc("All"))
            }
            .font(.footnote.weight(.bold))
            .padding(.horizontal, 11).frame(height: 30)
            .foregroundStyle(on ? .black : .white)
            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var content: some View {
        let browsing = category == nil && search.isEmpty && !likedOnly
        if browsing && !library.categories(tab).isEmpty {
            ScrollView { overview.padding(.bottom, 24) }
                .scrollDismissesKeyboard(.immediately)
        } else {
            list
        }
    }

    /// The first look: one tile per category, its icon, name, how many sounds and its subtypes.
    private var overview: some View {
        LazyVGrid(columns: Device.grid(2, spacing: 8, padMin: 220), spacing: 8) {
            ForEach(library.categories(tab), id: \.self) { c in
                let count = library.list(tab, category: c, search: "").count
                Button { category = c } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: library.icon(category: c))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Theme.accent)
                            .frame(height: 28)
                        Text(verbatim: library.categoryName(c))
                            .font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Text(verbatim: subtitle(c, count: count))
                            .font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                    .padding(12)
                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func subtitle(_ c: String, count: Int) -> String {
        let subs = library.category(c)?.subtypes?.map(\.displayName) ?? []
        let n = String(format: loc("Sounds: %lld"), count)
        return subs.isEmpty ? n : n + " · " + subs.joined(separator: ", ")
    }

    @ViewBuilder private var list: some View {
        let items = library.list(tab, category: category, search: search, likedOnly: likedOnly)
        let gone = likedOnly && search.isEmpty && category == nil ? library.goneLiked : []
        if items.isEmpty && gone.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(loc(likedOnly ? "Tap the heart on a sound to keep it here." : "Nothing found."))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                if !library.online && !likedOnly {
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
                    if likedOnly {
                        ForEach(items) { row($0) }
                        ForEach(gone, id: \.id) { goneRow(id: $0.id, title: $0.title) }
                    } else {
                        ForEach(library.sections(items, category: category)) { section in
                            if let t = section.title {
                                HStack(spacing: 6) {
                                    if let i = sectionIcon(section) {
                                        Image(systemName: i).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                                    }
                                    Text(verbatim: t)
                                        .font(.caption.weight(.heavy)).foregroundStyle(Theme.muted)
                                        .textCase(.uppercase)
                                }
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

    /// The icon of a section: the subtype's inside a category, the category's in a search.
    private func sectionIcon(_ s: SoundLibrary.Section) -> String? {
        guard let first = s.items.first else { return nil }
        if category != nil, let sub = first.subtype { return library.icon(category: first.category, subtype: sub) }
        return library.icon(category: first.category)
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
                            Image(systemName: playing ? "stop.fill" : library.icon(item))
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(playing ? Theme.accent : .white)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .overlay(alignment: .bottomTrailing) {
                        if !busy && !playing {
                            Image(systemName: "play.fill").font(.system(size: 7, weight: .black))
                                .foregroundStyle(.black).padding(3)
                                .background(Theme.accent, in: Circle()).offset(x: 3, y: 3)
                        }
                    }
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
                guard loadingID == item.id else { return }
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
